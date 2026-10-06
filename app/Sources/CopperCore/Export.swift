import Foundation

public enum Export {
  public static func svg(_ layer: Layer) -> String {
    let b = layer.bounds.expanded(max(1,layer.minimumExportMargin ?? 0))
    let data = layer.displayContours.map { p in
      p.points.enumerated().map {
        "\($0.offset==0 ? "M":"L")\(number($0.element.x)) \(number(-$0.element.y))"
      }.joined(separator: " ") + (p.closed ? " Z" : "")
    }.joined(separator: " ")
    let fill = layer.kind == .copper ? "#bd783f" : "none"
    return
      "<svg xmlns=\"http://www.w3.org/2000/svg\" data-cupria-origin=\"\(number(b.minX)) \(number(b.minY))\" width=\"\(number(b.width))mm\" height=\"\(number(b.height))mm\" viewBox=\"\(number(b.minX)) \(number(-b.maxY)) \(number(b.width)) \(number(b.height))\"><path d=\"\(data)\" fill=\"\(fill)\" fill-rule=\"nonzero\" stroke=\"#bd783f\" stroke-width=\"0.05\"/></svg>"
  }
  public static func gerber(_ layer: Layer) throws -> String {
    guard !layer.contours.isEmpty, layer.contours.allSatisfy(\.closed) else {
      throw CAMError.invalid("Gerber-export vereist gesloten polygonen.")
    }
    var lines = [
      "G04 Cupria region export*", "%FSLAX46Y46*%", "%MOMM*%", "%LPD*%", "%ADD10C,0.001*%",
      "D10*", "G01*",
    ]
    // Emit largest outer regions before their holes; nested islands follow smaller holes.
    for p in layer.contours.sorted(by: { abs($0.signedArea) > abs($1.signedArea) }) {
      guard let first = p.points.first else { continue }
      lines += [p.signedArea >= 0 ? "%LPD*%" : "%LPC*%", "G36*"]
      let pts = p.points + [first]
      for (i, q) in pts.enumerated() {
        lines.append(
          "X\(Int((q.x*1e6).rounded()))Y\(Int((q.y*1e6).rounded()))D\(i==0 ? "02":"01")*")
      }
      lines.append("G37*")
    }
    lines.append("M02*")
    return lines.joined(separator: "\n")
  }
  public static func excellon(_ layer: Layer) throws -> String {
    guard layer.kind == .drill, !layer.drills.isEmpty else {
      throw CAMError.invalid("Selecteer een boorlaag.")
    }
    let diameters = Array(Set(layer.drills.map(\.diameter))).sorted()
    var lines = ["M48", ";FILE_FORMAT=3:4", "METRIC,LZ"]
    for (i, d) in diameters.enumerated() { lines.append("T\(i+1)C\(number(d))") }
    lines += ["%", "G90"]
    for (i, d) in diameters.enumerated() {
      lines.append("T\(i+1)")
      for hole in layer.drills where hole.diameter == d {
        var l = "X\(number(hole.position.x))Y\(number(hole.position.y))"
        if let end = hole.end { l += "G85X\(number(end.x))Y\(number(end.y))" }
        lines.append(l)
      }
    }
    lines.append("M30")
    return lines.joined(separator: "\n")
  }
  public static func dxf(_ layer: Layer) -> String {
    var l = [
      "0", "SECTION", "2", "HEADER", "9", "$INSUNITS", "70", "4", "0", "ENDSEC", "0", "SECTION",
      "2", "ENTITIES",
    ]
    for p in layer.displayContours {
      l += [
        "0", "LWPOLYLINE", "8", "Cupria", "90", "\(p.points.count)", "70", p.closed ? "1" : "0",
      ]
      for q in p.points { l += ["10", number(q.x), "20", number(q.y)] }
    }
    l += ["0", "ENDSEC", "0", "EOF"]
    return l.joined(separator: "\n")
  }
}
