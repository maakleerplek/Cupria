import Foundation

public enum ExcellonParser {
  public static func parse(_ text: String, name: String = "Drill") throws -> Layer {
    var unit = 1.0
    var dec = 3
    var total = 6
    // LZ keeps leading zeros and omits trailing ones, so short coordinates are padded right.
    var leadingZeros = false
    var unitsKnown = false
    var formatKnown = false
    var absolute = true
    var tool = 0
    var tools: [Int: Double] = [:]
    var p = Point(0, 0)
    var drills: [Drill] = []
    var routing = false
    var routeMode = 0
    func coordinate(_ s: String, _ letter: String) -> Double? {
      guard let v = s.captures(letter + "([+-]?[0-9.]+)").last?[1] else { return nil }
      if v.contains(".") { return Double(v).map { $0 * unit } }
      var digits = v.trimmingCharacters(in: CharacterSet(charactersIn: "+-"))
      if leadingZeros && digits.count < total {
        digits += String(repeating: "0", count: total - digits.count)
      }
      return Double(digits).map { $0 / pow(10, Double(dec)) * unit * (v.first == "-" ? -1 : 1) }
    }
    for raw in text.components(separatedBy: .newlines) {
      let c = raw.trimmingCharacters(in: .whitespaces).uppercased()
      if c.isEmpty { continue }
      if let f = c.captures("FILE_FORMAT=([0-9]):([0-9])").first {
        total = Int(f[1])! + Int(f[2])!
        dec = Int(f[2])!
        formatKnown = true
        continue
      }
      if c.hasPrefix(";") { continue }
      if c.hasPrefix("METRIC") || c.hasPrefix("INCH") {
        unit = c.hasPrefix("INCH") ? 25.4 : 1
        if !formatKnown {
          dec = unit == 1 ? 3 : 4
          total = 6
        }
        leadingZeros = c.contains("LZ")
        unitsKnown = true
        if let f = c.captures("(0+)\\.(0+)").first {
          total = f[1].count + f[2].count
          dec = f[2].count
          formatKnown = true
        }
        continue
      }
      if c == "M71" {
        unit = 1
        unitsKnown = true
        continue
      }
      if c == "M72" {
        unit = 25.4
        if !formatKnown { dec = 4 }
        unitsKnown = true
        continue
      }
      if let m = c.captures("^T([0-9]+)(?:[A-BD-Z][+-]?[0-9.]*)*C([0-9.]+)").first {
        guard let d = Double(m[2]), d > 0 else { throw CAMError.invalid("Ongeldige boordiameter.") }
        guard let id = Int(m[1]), id < 1_000_000 else {
          throw CAMError.invalid("Ongeldig boornummer.")
        }
        tools[id] = d * unit
        continue
      }
      if c.hasPrefix("T"), let t = c.field("T") {
        guard let id = t.parsedInteger, id >= 0 else { throw CAMError.invalid("Ongeldig boornummer.") }
        tool = id
        continue
      }
      if c == "M30" || c == "M00" { break }
      if ["M48", "%", "M95", "G05", "G5", "G90", "G91", "M15", "M16", "M17"].contains(c) {
        if c == "G90" { absolute = true }
        if c == "G91" { absolute = false }
        if c == "M15" { routing = true }
        if c == "M16" || c == "M17" { routing = false }
        if c == "G05" || c == "G5" { routeMode = 0 }
        continue
      }
      if c.hasPrefix("G02") || c.hasPrefix("G03") || c.hasPrefix("R") {
        throw CAMError.unsupported(
          "Excellon-bogen en herhaalboorcommando's zijn nog niet ondersteund.")
      }
      if c.hasPrefix("G00") { routeMode = 1 }
      if c.hasPrefix("G01") { routeMode = 2 }
      if c.contains("X") || c.contains("Y") {
        guard unitsKnown else { throw CAMError.invalid("Excellon-eenheden ontbreken.") }
        guard let dia = tools[tool] else {
          throw CAMError.invalid("Boor T\(tool) is niet gedefinieerd.")
        }
        if c.contains("G85") {
          let parts = c.components(separatedBy: "G85")
          let start = Point(coordinate(parts[0], "X") ?? p.x, coordinate(parts[0], "Y") ?? p.y)
          let end = Point(
            coordinate(parts[1], "X") ?? start.x, coordinate(parts[1], "Y") ?? start.y)
          guard absolute else {
            throw CAMError.unsupported("Incrementele G85-slots nog niet ondersteund.")
          }
          drills.append(Drill(start, diameter: dia, end: end))
          p = end
          continue
        }
        let x = coordinate(c, "X")
        let y = coordinate(c, "Y")
        let q = absolute ? Point(x ?? p.x, y ?? p.y) : p + Point(x ?? 0, y ?? 0)
        if routeMode == 0 {
          drills.append(Drill(q, diameter: dia))
        } else if routing && routeMode == 2 {
          drills.append(Drill(p, diameter: dia, end: q))
        }
        p = q
      } else if !c.hasPrefix("FMAT") && !c.hasPrefix("VER") {
        throw CAMError.unsupported("Onbekende Excellon-instructie: \(c)")
      }
    }
    guard !drills.isEmpty else { throw CAMError.invalid("Geen boorgaten gevonden.") }
    var layer = Layer(name: name, kind: .drill, drills: drills)
    if !formatKnown && !text.contains(".") {
      layer.notes.append("Geen expliciet coördinatenformaat: metric 3.3 / inch 2.4 aangenomen.")
    }
    layer.source = text
    return layer
  }
}
