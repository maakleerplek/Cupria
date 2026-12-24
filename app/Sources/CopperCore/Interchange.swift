import Foundation
#if canImport(FoundationXML)
// On Linux, XMLParser lives in FoundationXML; on Apple platforms it is part of Foundation.
import FoundationXML
#endif

public enum DXFParser {
  public static func parse(_ text: String, name: String = "Drawing") throws -> Layer {
    // Split on one line break at a time: CRLF must not produce an extra empty line.
    let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
      .components(separatedBy: "\n").map {
      $0.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var pairs: [(Int, String)] = []
    var i = 0
    while i + 1 < lines.count {
      guard let code = Int(lines[i]) else {
        throw CAMError.invalid("DXF bevat een ongeldige groepscode op regel \(i+1).")
      }
      pairs.append((code, lines[i + 1]))
      i += 2
    }
    var factor = 1.0
    var notes: [String] = []
    if let ix = pairs.firstIndex(where: { $0.1 == "$INSUNITS" }), ix + 1 < pairs.count {
      switch pairs[ix + 1].1 {
      case "1": factor = 25.4
      case "4": factor = 1
      case "5": factor = 10
      case "6": factor = 1000
      case "0": notes.append("Unitless DXF geïnterpreteerd als mm.")
      default: throw CAMError.unsupported("Niet-ondersteunde DXF-eenheid.")
      }
    } else {
      notes.append("DXF zonder INSUNITS geïnterpreteerd als mm.")
    }
    var paths: [Contour] = []
    var inEntities = false
    var index = 0
    while index < pairs.count {
      let pair = pairs[index]
      if pair.0 == 2 && pair.1 == "ENTITIES" {
        inEntities = true
        index += 1
        continue
      }
      if pair.0 == 0 && pair.1 == "ENDSEC" { inEntities = false }
      guard inEntities, pair.0 == 0 else {
        index += 1
        continue
      }
      let type = pair.1
      var end = index + 1
      while end < pairs.count && pairs[end].0 != 0 { end += 1 }
      let fields = Array(pairs[(index + 1)..<end])
      func d(_ code: Int, _ fallback: Double = 0) -> Double {
        fields.first { $0.0 == code }.flatMap { Double($0.1) } ?? fallback
      }
      func p(_ x: Int, _ y: Int) -> Point { Point(d(x) * factor, d(y) * factor) }
      switch type {
      case "LINE": paths.append(Contour([p(10, 20), p(11, 21)], closed: false))
      case "CIRCLE":
        guard d(40) > 0 else { throw CAMError.invalid("DXF-cirkel met ongeldige straal.") }
        paths.append(.circle(center: p(10, 20), radius: d(40) * factor))
      case "ARC":
        let center = p(10, 20)
        let r = d(40) * factor
        let a = d(50) * Double.pi / 180
        let b = d(51) * Double.pi / 180
        let start = Point(center.x + r * cos(a), center.y + r * sin(a))
        let finish = Point(center.x + r * cos(b), center.y + r * sin(b))
        paths.append(
          Contour(
            [start] + (try Geometry.arc(from: start, to: finish, center: center, clockwise: false)),
            closed: false))
      case "LWPOLYLINE":
        if fields.contains(where: { $0.0 == 42 && abs(Double($0.1) ?? 0) > 0 }) {
          throw CAMError.unsupported(
            "DXF-polyline met bulge nog niet ondersteund. Exporteer afzonderlijke ARC-entiteiten.")
        }
        var vertices: [Point] = []
        var x: Double?
        for (code, value) in fields {
          if code == 10 { x = Double(value) }
          if code == 20, let xx = x, let yy = Double(value) {
            vertices.append(Point(xx * factor, yy * factor))
            x = nil
          }
        }
        guard let flags = d(70).parsedInteger else {
          throw CAMError.invalid("Ongeldige DXF-polylinevlaggen.")
        }
        paths.append(Contour(vertices, closed: flags & 1 == 1))
      default:
        throw CAMError.unsupported(
          "DXF-entiteit \(type) wordt nog niet ondersteund; geen gedeeltelijke import.")
      }
      index = end
    }
    guard !paths.isEmpty else { throw CAMError.invalid("Geen DXF-geometrie gevonden.") }
    try Geometry.validate(paths)
    return Layer(name: name, kind: .geometry, contours: paths, notes: notes)
  }
}

public enum SVGParser {
  public static func parse(_ text: String, name: String = "Artwork") throws -> Layer {
    guard let data = text.data(using: .utf8) else { throw CAMError.invalid("Ongeldige SVG-tekst.") }
    let delegate = SVGDelegate()
    let parser = XMLParser(data: data)
    parser.shouldResolveExternalEntities = false
    parser.delegate = delegate
    guard parser.parse(), delegate.failure == nil else {
      throw delegate.failure
        ?? CAMError.invalid(parser.parserError?.localizedDescription ?? "Ongeldige SVG.")
    }
    guard !delegate.paths.isEmpty else {
      throw CAMError.invalid("SVG bevat geen ondersteunde geometrie.")
    }
    let paths = delegate.paths.map {
      $0.map {
        Point(
          ($0.x - delegate.minX) * delegate.factorX + delegate.origin.x,
          (delegate.height - ($0.y - delegate.minY)) * delegate.factorY + delegate.origin.y)
      }
    }
    try Geometry.validate(paths)
    return Layer(
      name: name, kind: .geometry, contours: paths,
      notes: [
        "SVG wordt als padgeometrie geïmporteerd; strokes en fill-stijlen zijn geen fysieke koperbreedtes."
      ])
  }
}
private final class SVGDelegate: NSObject, XMLParserDelegate {
  var paths: [Contour] = [], failure: Error?, factorX = 1.0, factorY = 1.0, minX = 0.0, minY = 0.0,
    height = 0.0
  var origin = Point(0, 0)  // board position of the viewBox lower-left corner (Cupria exports)
  var ignoredDepth = 0
  func fail(_ parser: XMLParser, _ message: String) {
    failure = CAMError.unsupported(message)
    parser.abortParsing()
  }
  func parser(
    _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
    qualifiedName: String?, attributes a: [String: String]
  ) {
    if ignoredDepth > 0 {
      ignoredDepth += 1
      return
    }
    if ["metadata", "title", "desc"].contains(name) {
      ignoredDepth = 1
      return
    }
    if a["transform"] != nil {
      fail(
        parser,
        "SVG-transformaties zijn nog niet ondersteund. Exporteer met toegepaste/afgevlakte transformaties."
      )
      return
    }
    func n(_ key: String, _ fallback: Double = 0) -> Double { Double(a[key] ?? "") ?? fallback }
    func length(_ key: String) -> Double? {
      guard let raw = a[key], let v = raw.captures("^([+-]?[0-9.]+)(mm|cm|in|px|pt)?$").first,
        let d = Double(v[1])
      else { return nil }
      switch v[2] {
      case "mm": return d
      case "cm": return d * 10
      case "in": return d * 25.4
      case "pt": return d * 25.4 / 72
      default: return d * 25.4 / 96
      }
    }
    switch name {
    case "svg":
      let o = (a["data-cupria-origin"] ?? "").split(separator: " ").compactMap { Double($0) }
      if o.count == 2, o.allSatisfy(\.isFinite) { origin = Point(o[0], o[1]) }
      let box = (a["viewBox"] ?? "").split { $0 == " " || $0 == "," }.compactMap { Double($0) }
      if box.count == 4 {
        guard box[2] > 0, box[3] > 0 else {
          fail(parser, "Ongeldige SVG-viewBox.")
          return
        }
        minX = box[0]
        minY = box[1]
        height = box[3]
        factorX = (length("width") ?? box[2] * 25.4 / 96) / box[2]
        factorY = (length("height") ?? box[3] * 25.4 / 96) / box[3]
      } else {
        factorX = 25.4 / 96
        factorY = factorX
        height = (length("height") ?? 0) / factorY
      }
    case "g": break
    case "rect":
      let w = n("width")
      let h = n("height")
      if n("rx") > 0 || n("ry") > 0 {
        fail(parser, "SVG rounded rectangles moeten naar paden geconverteerd worden.")
        return
      }
      if w > 0 && h > 0 {
        paths.append(Bounds(minX: n("x"), minY: n("y"), maxX: n("x") + w, maxY: n("y") + h).polygon)
      }
    case "circle", "ellipse":
      let rx = n(name == "circle" ? "r" : "rx")
      let ry = n(name == "circle" ? "r" : "ry")
      if rx > 0 && ry > 0 {
        paths.append(
          Contour.circle(center: Point(0, 0), radius: 1).map {
            Point(n("cx") + $0.x * rx, n("cy") + $0.y * ry)
          })
      }
    case "line":
      paths.append(Contour([Point(n("x1"), n("y1")), Point(n("x2"), n("y2"))], closed: false))
    case "polygon", "polyline":
      // SVG numbers need no separator before a sign or a second decimal point ("10-5", "1.5.5").
      let number = "[+-]?(?:[0-9]+\\.?[0-9]*|\\.[0-9]+)(?:[eE][+-]?[0-9]+)?"
      let points = a["points"] ?? ""
      let values = points.captures(number).compactMap { Double($0[0]) }
      let rest = points.replacingOccurrences(of: number, with: "", options: .regularExpression)
      guard values.count % 2 == 0, rest.allSatisfy({ $0.isWhitespace || $0 == "," }) else {
        fail(parser, "Ongeldige SVG-puntenlijst.")
        return
      }
      paths.append(
        Contour(
          stride(from: 0, to: values.count, by: 2).map { Point(values[$0], values[$0 + 1]) },
          closed: name == "polygon"))
    case "path":
      do { paths += try path(a["d"] ?? "") } catch {
        failure = error
        parser.abortParsing()
      }
    default:
      fail(
        parser,
        "SVG-element \(name) wordt nog niet ondersteund. Converteer tekst en symbolen naar paden.")
    }
  }
  func parser(
    _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
    qualifiedName: String?
  ) { if ignoredDepth > 0 { ignoredDepth -= 1 } }
  func path(_ d: String) throws -> [Contour] {
    let tokens = d.captures("[A-Za-z]|[+-]?(?:[0-9]+\\.?[0-9]*|\\.[0-9]+)(?:[eE][+-]?[0-9]+)?").map
    { $0[0] }
    var i = 0
    var cmd = ""
    var p = Point(0, 0)
    var start = Point(0, 0)
    var points: [Point] = []
    var out: [Contour] = []
    func num() throws -> Double {
      guard i < tokens.count, let n = Double(tokens[i]), n.isFinite else {
        throw CAMError.invalid("Ongeldige SVG-padcoördinaat.")
      }
      i += 1
      return n
    }
    while i < tokens.count {
      if tokens[i].first!.isLetter {
        cmd = tokens[i]
        i += 1
      }
      let relative = cmd == cmd.lowercased()
      func point() throws -> Point {
        let q = Point(try num(), try num())
        return relative ? p + q : q
      }
      switch cmd.uppercased() {
      case "M":
        if !points.isEmpty { out.append(Contour(points, closed: false)) }
        p = try point()
        start = p
        points = [p]
        cmd = relative ? "l" : "L"
      case "L":
        p = try point()
        points.append(p)
      case "H":
        let x = try num()
        p = Point(relative ? p.x + x : x, p.y)
        points.append(p)
      case "V":
        let y = try num()
        p = Point(p.x, relative ? p.y + y : y)
        points.append(p)
      case "C":
        let a = try point()
        let b = try point()
        let end = try point()
        let from = p
        for j in 1...48 {
          let t = Double(j) / 48
          let u = 1 - t
          points.append(
            Point(
              u * u * u * from.x + 3 * u * u * t * a.x + 3 * u * t * t * b.x + t * t * t * end.x,
              u * u * u * from.y + 3 * u * u * t * a.y + 3 * u * t * t * b.y + t * t * t * end.y))
        }
        p = end
      case "Q":
        let a = try point()
        let end = try point()
        let from = p
        for j in 1...48 {
          let t = Double(j) / 48
          let u = 1 - t
          points.append(
            Point(
              u * u * from.x + 2 * u * t * a.x + t * t * end.x,
              u * u * from.y + 2 * u * t * a.y + t * t * end.y))
        }
        p = end
      case "Z":
        if !points.isEmpty {
          out.append(Contour(points))
          points = []
        }
        p = start
        cmd = ""
      default:
        throw CAMError.unsupported(
          "SVG-padcommando \(cmd) nog niet ondersteund (ondersteund: M/L/H/V/C/Q/Z).")
      }
    }
    if !points.isEmpty { out.append(Contour(points, closed: false)) }
    return out
  }
}

public enum GCodeParser {
  public static func parse(_ text: String, name: String = "G-code") throws -> Layer {
    var unit = 1.0
    var absolute = true
    var mode = 0
    var p = Point(0, 0)
    var z = 0.0
    var paths: [Contour] = []
    var path: [Point] = []
    var drills: [Drill] = []
    var plunged = false  // fed to Z <= 0 at p without XY movement since
    var hitHere = false
    var active: Double?  // diameter of the tool in use; nil until a "(Tool diameter N mm)" comment
    var fresh = false  // diameter comment seen with no motion since (it may precede its M6)
    var assumed = false  // at least one hit used the 0.8 mm fallback
    func hit(_ at: Point) {
      if !hitHere {
        drills.append(Drill(at, diameter: active ?? 0.8))
        if active == nil { assumed = true }
      }
      hitHere = true
      plunged = false
    }
    func flush() {
      if path.count > 1 {
        paths.append(Contour(path, closed: false))
        path = []
      }
    }
    for raw in text.components(separatedBy: .newlines) {
      let c = raw.replacingOccurrences(of: "\\([^)]*\\)", with: "", options: .regularExpression)
        .components(separatedBy: ";")[0].uppercased()
      let upper = raw.uppercased()
      let stated = upper.captures("TOOL DIAMETER\\s*([0-9]+(?:\\.[0-9]+)?)\\s*MM")
        .first.flatMap { Double($0[1]) }.flatMap { $0 > 0 ? $0 : nil }
      let swap = !upper.captures("\\(\\s*T[0-9]+\\s*[:)]").isEmpty
        || !c.captures("(?:^|[^A-Z])M0*6(?![0-9])").isEmpty
      if stated != nil || (swap && !fresh) {
        if plunged { hit(p) }  // finish the hole under the previous tool
        active = stated
        fresh = stated != nil
      }
      let gs = c.captures("G([0-9]+(?:\\.[0-9]+)?)").compactMap { Double($0[1]) }
      var skip = false
      for g in gs {
        switch g {
        case 4, 28, 30: skip = true  // dwell/home: X/Y/Z words are not a feed move
        case 40, 43, 49, 61, 64, 80, 98, 99: break
        case 0, 1, 2, 3: mode = Int(g)
        case 20: unit = 25.4
        case 21: unit = 1
        case 90: absolute = true
        case 91: absolute = false
        case 17, 54, 94: break
        default:
          throw CAMError.unsupported(
            "G-code preview ondersteunt G\(g) nog niet; geen gedeeltelijk pad weergegeven.")
        }
      }
      if skip { continue }
      let nx = c.field("X").map { $0 * unit }
      let ny = c.field("Y").map { $0 * unit }
      let nz = c.field("Z").map { $0 * unit }
      let q = absolute ? Point(nx ?? p.x, ny ?? p.y) : p + Point(nx ?? 0, ny ?? 0)
      let nextZ = absolute ? nz ?? z : z + (nz ?? 0)
      let circle = (mode == 2 || mode == 3) && ["I", "J", "R"].contains { c.field($0) != nil }
      let moves = nx != nil || ny != nil || circle
      if moves || nz != nil { fresh = false }
      let cutting = mode != 0 && nextZ <= 0
      if moves {
        if plunged && !cutting { hit(p) }
        plunged = false
        if q != p || cutting { hitHere = false }
      } else if nz != nil {
        if mode != 0 && nextZ <= 0 && nextZ < z {
          plunged = true
        } else if nextZ > 0 && plunged {
          hit(p)
        }
      }
      if moves {  // G2/G3 without X/Y but with I/J: full circle
        if mode == 0 || nextZ > 0 {
          flush()
        } else {
          if path.isEmpty { path = [p] }
          if mode == 2 || mode == 3 {
            guard c.field("R") == nil else {
              throw CAMError.unsupported("G-code R-bogen nog niet ondersteund; gebruik I/J.")
            }
            let center = p + Point((c.field("I") ?? 0) * unit, (c.field("J") ?? 0) * unit)
            path += try Geometry.arc(from: p, to: q, center: center, clockwise: mode == 2)
          } else {
            path.append(q)
          }
        }
      }
      p = q
      z = nextZ
    }
    if plunged { hit(p) }
    flush()
    guard !paths.isEmpty || !drills.isEmpty else {
      throw CAMError.invalid("Geen XY-snijlijnen of boorgaten gevonden (Z moet ≤ 0 zijn).")
    }
    var notes = ["Geïmporteerde G-code: geometrische XY-preview; geen machinesimulatie."]
    if assumed {
      notes.append("Boordiameter niet in de G-code vermeld; Ø0.8 mm aangenomen.")
    }
    // Only drill hits: a drill layer (usable as such); otherwise milling plus the hits.
    guard !paths.isEmpty else {
      return Layer(name: name, kind: .drill, drills: drills, notes: notes)
    }
    var layer = Layer(name: name, kind: .cnc, contours: paths, drills: drills, notes: notes)
    layer.gcode = text
    return layer
  }
}

public enum Importer {
  public static func load(_ url: URL) throws -> Layer {
    let data = try Data(contentsOf: url)
    guard data.count <= 50_000_000 else { throw CAMError.invalid("Bestand groter dan 50 MB.") }
    guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    else { throw CAMError.invalid("Geen leesbaar tekstbestand.") }
    return try parse(text, fileName: url.lastPathComponent)
  }
  /// The layer a file's text describes; the file extension picks the parser. `load` and the
  /// in-memory board import share it.
  public static func parse(_ text: String, fileName name: String) throws -> Layer {
    let ext = (name.lowercased() as NSString).pathExtension
    if ext == "svg" { return try SVGParser.parse(text, name: name) }
    if ext == "dxf" { return try DXFParser.parse(text, name: name) }
    if ["nc", "gcode", "tap", "ngc"].contains(ext) && !text.contains("M48") {
      return try GCodeParser.parse(text, name: name)
    }
    if ["drl", "xln", "exc"].contains(ext) || text.contains("M48") {
      var layer = try ExcellonParser.parse(text, name: name)
      layer.plated = PCBRole.inferredPlating(for: layer)
      return layer
    }
    return try GerberParser.parse(text, name: name)
  }
}
