import Foundation

extension String {
  func captures(_ pattern: String) -> [[String]] {
    guard let r = try? NSRegularExpression(pattern: pattern, options: []) else { return [] }
    let ns = self as NSString
    return r.matches(in: self, range: NSRange(location: 0, length: ns.length)).map { m in
      (0..<m.numberOfRanges).map { i in
        m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i))
      }
    }
  }
  func field(_ letter: String) -> Double? {
    captures(letter + "([+-]?(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+))").last.flatMap { Double($0[1]) }
  }
}
extension Double {
  /// The value as an Int when it is a whole number in a sane range; never traps on NaN or overflow.
  var parsedInteger: Int? {
    guard isFinite, abs(self) < 1e9, rounded() == self else { return nil }
    return Int(self)
  }
}
public enum GerberParser {
  struct Aperture {
    var type: String
    var values: [Double]
    var custom: [Contour]? = nil
  }
  public static func parse(_ text: String, name: String = "Copper") throws -> Layer {
    guard text.utf8.count < 50_000_000 else {
      throw CAMError.invalid("Gerber-bestand is groter dan 50 MB.")
    }
    var macros:[String:String]=[:]
    let expression=try NSRegularExpression(pattern:"(?s)%AM([^*%]+)\\*([^%]*)%")
    let ns=text as NSString
    for match in expression.matches(in:text,range:NSRange(location:0,length:ns.length)) { macros[ns.substring(with:match.range(at:1))]=ns.substring(with:match.range(at:2)) }
    let stripped=expression.stringByReplacingMatches(in:text,range:NSRange(location:0,length:ns.length),withTemplate:"")
    let tokens=stripped.replacingOccurrences(of:"\r",with:"").replacingOccurrences(of:"\n",with:"").components(separatedBy:"*")
    var mirrorX=false,mirrorY=false,rotation=0.0,scale=1.0
    var unit = 1.0
    var decX = 4
    var decY = 4
    var intX = 2
    var intY = 2
    var trailing = false
    var absolute = true
    var aperture: [Int: Aperture] = [:]
    var selected = 0
    var position = Point(0, 0)
    var mode = 1
    var operation = 2
    var region = false
    var regionPath: [Point] = []
    var regions: [Contour] = []
    var dark = true
    var canvas: [Contour] = []
    var pending: [Contour] = []
    var follow: [Contour] = []
    var pads: [Drill] = []
    var padShapes: [Contour] = []
    var repeatX = 1
    var repeatY = 1
    var repeatI = 0.0
    var repeatJ = 0.0
    var notes: [String] = []
    var hasFormat = false
    var hasUnits = false
    var singleQuadrant = false
    func flush() throws {
      if !pending.isEmpty {
        let merged = try Geometry.boolean(pending)
        canvas = try Geometry.boolean(canvas, merged, operation: dark ? 2 : 3)
        pending = []
      }
    }
    // Region orientation carries no meaning in Gerber; fill every contour positively.
    func regionContour(_ points: [Point]) -> Contour {
      let c = Contour(points)
      return c.signedArea < 0 ? Contour(Array(points.reversed())) : c
    }
    func coord(_ c: String, axis: String) -> Double? {
      guard let s = c.captures(axis + "([+-]?[0-9.]+)").last?[1] else { return nil }
      if s.contains(".") { return Double(s).map { $0 * unit } }
      let dec = axis == "X" || axis == "I" ? decX : decY
      let ints = axis == "X" || axis == "I" ? intX : intY
      let negative = s.first == "-"
      var digits = s.trimmingCharacters(in: CharacterSet(charactersIn: "+-"))
      if trailing && digits.count < ints + dec {
        digits += String(repeating: "0", count: ints + dec - digits.count)
      }
      return Double(digits).map { $0 / pow(10, Double(dec)) * unit * (negative ? -1 : 1) }
    }
    func emit(_ shapes: [Contour]) throws {
      guard repeatX * repeatY <= 10000 else {
        throw CAMError.invalid("Step-repeat overschrijdt 10.000 exemplaren.")
      }
      for x in 0..<repeatX {
        for y in 0..<repeatY {
          pending += shapes.map {
            $0.map { Point($0.x + Double(x) * repeatI, $0.y + Double(y) * repeatJ) }
          }
        }
      }
      if pending.reduce(0, { $0 + $1.points.count }) > 1_500_000 {
        throw CAMError.invalid("Gerber-geometrie is te groot.")
      }
    }
    func plainShape(_ a: Aperture, at p: Point) throws -> [Contour] {
      if let custom=a.custom {return custom.map{$0.map{$0+p}}}
      let v = a.values
      guard let d = v.first, d > 0 else {
        throw CAMError.invalid("Aperture met ongeldige diameter.")
      }
      var out: Contour
      switch a.type {
      case "C": out = .circle(center: p, radius: d / 2)
      case "R", "O":
        guard v.count >= 2, v[1] > 0 else {
          throw CAMError.invalid("Ongeldige rechthoekige aperture.")
        }
        let h = v[1]
        if a.type == "R" {
          out =
            Bounds(minX: p.x - d / 2, minY: p.y - h / 2, maxX: p.x + d / 2, maxY: p.y + h / 2)
            .polygon
        } else {
          let r = min(d, h) / 2
          let a = Point(p.x - max(0, d - h) / 2, p.y - max(0, h - d) / 2)
          let b = Point(p.x + max(0, d - h) / 2, p.y + max(0, h - d) / 2)
          out = Geometry.convexHull(
            Contour.circle(center: a, radius: r).points
              + Contour.circle(center: b, radius: r).points)
        }
      case "P":
        guard v.count >= 2, let n = v[1].parsedInteger, n >= 3, n <= 100 else {
          throw CAMError.invalid("Ongeldige polygonale aperture.")
        }
        let angle = v.count > 2 ? v[2] * Double.pi / 180 : 0
        out = Contour(
          (0..<n).map {
            let t = angle + Double($0) * 2 * .pi / Double(n)
            return Point(p.x + d / 2 * cos(t), p.y + d / 2 * sin(t))
          })
      default: throw CAMError.unsupported("Aperture \(a.type) wordt niet ondersteund.")
      }
      let holeIndex = a.type == "C" ? 1 : a.type == "P" ? 3 : 2
      if v.count > holeIndex, v[holeIndex] > 0 {
        return try Geometry.boolean(
          [out], [.circle(center: p, radius: v[holeIndex] / 2)], operation: 3)
      }
      return [out]
    }
    func shape(_ a:Aperture,at p:Point) throws -> [Contour] {
      let angle=rotation * .pi/180
      return try plainShape(a,at:Point(0,0)).map { c in
        let transformed=c.map {q in let x=q.x*(mirrorX ? -scale:scale),y=q.y*(mirrorY ? -scale:scale);return Point(p.x+x*cos(angle)-y*sin(angle),p.y+x*sin(angle)+y*cos(angle))}
        return mirrorX != mirrorY ? Contour(Array(transformed.points.reversed())):transformed
      }
    }
    for token in tokens {
      let c = token.trimmingCharacters(
        in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "%")))
      if c.isEmpty || c.hasPrefix("G04") || c.hasPrefix("G4 ") || c.hasPrefix("TF")
        || c.hasPrefix("TA") || c.hasPrefix("TO") || c.hasPrefix("TD")
      {
        continue
      }
      if c.hasPrefix("FS") {
        guard let m = c.captures("FS([LT])([AI])X([0-9])([0-9])Y([0-9])([0-9])").first else {
          throw CAMError.unsupported("Niet-ondersteund Gerber-coördinatenformaat.")
        }
        trailing = m[1] == "T"
        absolute = m[2] == "A"
        intX = Int(m[3])!
        decX = Int(m[4])!
        intY = Int(m[5])!
        decY = Int(m[6])!
        hasFormat = true
        continue
      }
      if c == "MOMM" || c == "G71" {
        unit = 1
        hasUnits = true
        continue
      }
      if c == "MOIN" || c == "G70" {
        unit = 25.4
        hasUnits = true
        continue
      }
      if c.hasPrefix("ADD") {
        guard let m = c.captures("ADD([0-9]+)([A-Za-z_][A-Za-z_0-9]*),?(.+)?").first,
          let id = Int(m[1])
        else { throw CAMError.invalid("Ongeldige aperturedefinitie: \(c)") }
        let raw = m[3].split(separator: "X").compactMap { Double($0) }
        guard raw.count == m[3].split(separator: "X").count else {
          throw CAMError.invalid("Ongeldige apertureparameters.")
        }
        if let macro=macros[m[2]] {aperture[id]=Aperture(type:m[2],values:raw,custom:try GerberMacro.render(macro,parameters:raw,unit:unit));continue}
        var vals = raw
        for i in vals.indices {
          if m[2] == "P" && (i == 1 || i == 2) { continue }
          vals[i] *= unit
        }
        aperture[id] = Aperture(type: m[2], values: vals)
        continue
      }
      if c.hasPrefix("LM") {guard ["LMN","LMX","LMY","LMXY"].contains(c) else{throw CAMError.invalid("Invalid aperture mirror.")};mirrorX=c.contains("X");mirrorY=c.contains("Y");continue}
      if c.hasPrefix("LR") || c.hasPrefix("LS") {guard let value=Double(c.dropFirst(2)),value.isFinite,abs(value)<10000 else{throw CAMError.invalid("Invalid aperture transform.")};if c.hasPrefix("LR"){rotation=value}else{guard value>0 else{throw CAMError.invalid("Scale must be positive.")};scale=value};continue}
      if c == "LPD" || c == "LPC" {
        try flush()
        dark = c == "LPD"
        continue
      }
      if c.hasPrefix("SR") {
        try flush()
        if c == "SR" {
          repeatX = 1
          repeatY = 1
          repeatI = 0
          repeatJ = 0
        } else {
          guard let x = (c.field("X") ?? 1).parsedInteger, let y = (c.field("Y") ?? 1).parsedInteger
          else { throw CAMError.invalid("Ongeldige step-repeat.") }
          repeatX = x
          repeatY = y
          repeatI = (c.field("I") ?? 0) * unit
          repeatJ = (c.field("J") ?? 0) * unit
          guard repeatX > 0, repeatY > 0, repeatX <= 1000, repeatY <= 1000 else {
            throw CAMError.invalid("Ongeldige step-repeat.")
          }
        }
        continue
      }
      if c == "G36" {
        region = true
        regionPath = []
        regions = []
        continue
      }
      if c == "G37" {
        if regionPath.count > 2 { regions.append(regionContour(regionPath)) }
        try emit(regions)
        region = false
        regions = []
        regionPath = []
        continue
      }
      if c == "G74" {
        singleQuadrant = true
        continue
      }
      if c == "G75" {
        singleQuadrant = false
        continue
      }
      if c == "G90" {
        absolute = true
        continue
      }
      if c == "G91" {
        absolute = false
        continue
      }
      if c == "M02" || c == "M2" { break }
      if c == "IPPOS" || c.hasPrefix("LN") || c.hasPrefix("IN") { continue }
      if c.hasPrefix("IPNEG") || c.hasPrefix("LM") || c.hasPrefix("LR") || c.hasPrefix("LS")
        || c.hasPrefix("AB") || c.hasPrefix("MI") || c.hasPrefix("OF") || c.hasPrefix("SF")
        || c.hasPrefix("AS")
      {
        throw CAMError.unsupported(
          "Gerber-instructie \(c) is nog niet ondersteund. Import afgebroken om foutieve geometrie te voorkomen."
        )
      }
      for g in c.captures("G0?([123])(?=[^0-9]|$)") { mode = Int(g[1])! }
      if let raw = c.field("D") {
        guard let d = raw.parsedInteger, d >= 0 else {
          throw CAMError.invalid("Ongeldig D-nummer: \(c.prefix(80))")
        }
        if d >= 10 {
          selected = d
          if !c.contains("X") && !c.contains("Y") { continue }
        } else {
          operation = d
        }
      }
      let x = coord(c, axis: "X")
      let y = coord(c, axis: "Y")
      guard x != nil || y != nil || operation == 3 && c.hasPrefix("D03") else {
        if c.hasPrefix("G01") || c.hasPrefix("G02") || c.hasPrefix("G03") || c.hasPrefix("G54") {
          continue
        }
        throw CAMError.unsupported("Onbekende Gerber-instructie: \(c.prefix(80))")
      }
      let end =
        absolute
        ? Point(x ?? position.x, y ?? position.y)
        : Point(position.x + (x ?? 0), position.y + (y ?? 0))
      guard abs(end.x) < 1_000_000, abs(end.y) < 1_000_000 else {
        throw CAMError.invalid("Gerber-coördinaat buiten bereik.")
      }
      if operation == 2 {
        if region {
          if regionPath.count > 2 { regions.append(regionContour(regionPath)) }
          regionPath = [end]
        }
        position = end
        continue
      }
      if operation == 3 {
        guard let a = aperture[selected] else {
          throw CAMError.invalid("Aperture D\(selected) is niet gedefinieerd.")
        }
        let flash=try shape(a,at:end)
        try emit(flash)
        if dark {
          for x in 0..<repeatX {
            for y in 0..<repeatY {
              let d = Point(Double(x) * repeatI, Double(y) * repeatJ)
              padShapes += flash.map { $0.map { $0 + d } }
            }
          }
        }
        if dark,a.custom == nil {let width=min(Geometry.bounds(flash).width,Geometry.bounds(flash).height);for x in 0..<repeatX {for y in 0..<repeatY {pads.append(Drill(end+Point(Double(x)*repeatI,Double(y)*repeatJ),diameter:width))}}}
        position = end
        continue
      }
      guard operation == 1 else {
        throw CAMError.invalid("Onbekende Gerber-bewerking D\(operation).")
      }
      var line = [position]
      if mode != 1 {
        let delta=Point(coord(c,axis:"I") ?? 0,coord(c,axis:"J") ?? 0)
        var center=position+delta
        if singleQuadrant {
          let candidates=Set([-1.0,1.0].flatMap{x in [-1.0,1.0].map{y in position+Point(abs(delta.x)*x,abs(delta.y)*y)}})
          let valid=candidates.filter {q in
            let start=atan2(position.y-q.y,position.x-q.x),finish=atan2(end.y-q.y,end.x-q.x)
            var sweep=mode==2 ? start-finish:finish-start;while sweep<0{sweep+=2*Double.pi}
            return position.distance(to:q)>0 && abs(position.distance(to:q)-end.distance(to:q))<0.03 && sweep>1e-9 && sweep<=Double.pi/2+0.001
          }
          guard let candidate=valid.min(by:{abs(position.distance(to:$0)-end.distance(to:$0))<abs(position.distance(to:$1)-end.distance(to:$1))}) else{throw CAMError.invalid("Invalid G74 quadrant arc.")};center=candidate
        }
        line += try Geometry.arc(from: position, to: end, center: center, clockwise: mode == 2)
      } else {
        line.append(end)
      }
      if region {
        if regionPath.isEmpty { regionPath = [position] }
        regionPath += line.dropFirst()
      } else {
        guard let a = aperture[selected] else {
          throw CAMError.invalid("Aperture D\(selected) ontbreekt.")
        }
        guard a.custom == nil else{throw CAMError.unsupported("Macro apertures are supported for flashes, not strokes.")}
        let holeIndex = a.type == "C" ? 1 : a.type == "P" ? 3 : 2
        guard a.values.count <= holeIndex || a.values[holeIndex] == 0 else {
          throw CAMError.unsupported("Stroken met een holle aperture worden nog niet ondersteund.")
        }
        if a.type == "C" {
          // Zero-width circles draw centrelines only (typical for outlines); they add no copper.
          if a.values[0] > 0 { try emit(Geometry.offset([Contour(line, closed: false)], by: a.values[0] * scale / 2, open: true)) }
        } else {
          for (p, q) in zip(line, line.dropFirst()) {
            try emit([
              Geometry.convexHull(
                try shape(a, at: p).flatMap(\.points) + shape(a, at: q).flatMap(\.points))
            ])
          }
        }
        for ix in 0..<repeatX {
          for iy in 0..<repeatY {
            follow.append(
              Contour(
                line.map { Point($0.x + Double(ix) * repeatI, $0.y + Double(iy) * repeatJ) },
                closed: false))
          }
        }
      }
      position = end
    }
    guard !region else { throw CAMError.invalid("Gerber-region mist afsluitende G37.") }
    try flush()
    guard !canvas.isEmpty || !follow.isEmpty else {
      throw CAMError.invalid("Geen kopergeometrie gevonden in dit Gerber-bestand.")
    }
    if !hasFormat { notes.append("Geen FS-formaat: 2.4 met leading-zero suppression aangenomen.") }
    if !hasUnits {
      throw CAMError.invalid("Gerber-bestand specificeert geen eenheden (MOMM/MOIN).")
    }
    if canvas.isEmpty {
      notes.append("Alleen lijnen zonder breedte: geïmporteerd als contourgeometrie, niet als koper.")
      var lines = Layer(name: name, kind: .geometry, contours: follow, notes: notes)
      lines.source = text
      return lines
    }
    var layer = Layer(name: name, kind: .copper, contours: canvas, follow: follow, notes: notes)
    layer.pads = pads
    layer.padShapes = padShapes.isEmpty ? nil : padShapes
    layer.source = text
    return layer
  }
}
