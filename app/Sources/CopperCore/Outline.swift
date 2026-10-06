import Foundation

public enum BoardOutline {
  public static func stitched(_ input: [Contour], tolerance: Double = 0.01) throws -> [Contour] {
    try Geometry.validate(input)
    guard tolerance.isFinite, tolerance > 0, input.count <= 10000 else {
      throw CAMError.invalid("Invalid outline tolerance or too many fragments.")
    }
    var remaining = input.filter { $0.points.count >= 2 }
    var loops: [Contour] = []
    while !remaining.isEmpty {
      let start = remaining.removeFirst()
      if start.closed {
        loops.append(start)
        continue
      }
      var pts = start.points
      while pts.last!.distance(to: pts[0]) > tolerance {
        let matches = remaining.indices.filter {
          remaining[$0].points.first!.distance(to: pts.last!) <= tolerance
            || remaining[$0].points.last!.distance(to: pts.last!) <= tolerance
        }
        guard matches.count == 1 else {
          throw CAMError.invalid(
            "Outline is open or branches near (\(number(pts.last!.x)), \(number(pts.last!.y))). Repair/join the outline before cutting."
          )
        }
        var next = remaining.remove(at: matches[0]).points
        if next.last!.distance(to: pts.last!) <= tolerance { next.reverse() }
        pts += next.dropFirst()
      }
      pts.removeLast()
      guard pts.count >= 3 else { throw CAMError.invalid("Outline needs at least three vertices.") }
      loops.append(Contour(pts))
    }
    guard !loops.isEmpty else { throw CAMError.invalid("No board outline.") }
    // Assign even/odd containment winding to preserve internal board cutouts.
    return loops.enumerated().map { i, c in
      let nesting = loops.enumerated().filter { j, other in
        j != i && abs(other.signedArea) > abs(c.signedArea)
          && Geometry.contains(c.points[0], in: [other])
      }.count
      let positive = nesting % 2 == 0
      return (c.signedArea > 0) == positive ? c : Contour(Array(c.points.reversed()))
    }
  }
  public static func cutout(_ layer: Layer, settings: Machining, tabs: Int = 4) throws -> Layer {
    try settings.validate()
    guard tabs >= 0, tabs <= 100 else { throw CAMError.invalid("Choose 0–100 holding tabs.") }
    let source = layer.kind == .copper && !layer.follow.isEmpty ? layer.follow : layer.contours
    let boundary = try stitched(source)
    let offsets = try Geometry.offset(boundary, by: settings.diameter / 2 + settings.margin)
    var paths: [Contour] = []
    for loop in offsets.sorted(by: { abs($0.signedArea) < abs($1.signedArea) }) {
      if tabs == 0 || loop.signedArea < 0 {
        paths.append(loop)
        continue
      }
      let gap = settings.tabWidth + settings.diameter
      let length = loop.length
      guard gap > 0, Double(tabs) * gap < length * 0.75 else {
        throw CAMError.invalid("Holding tabs consume too much of the outline. Reduce width/count.")
      }
      let points = loop.points + [loop.points[0]]
      var distances = [0.0]
      for (a, b) in zip(points, points.dropFirst()) {
        distances.append(distances.last! + a.distance(to: b))
      }
      func at(_ s: Double) -> Point {
        let q = min(length, max(0, s))
        let i = min(points.count - 2, max(0, (distances.lastIndex(where: { $0 <= q }) ?? 0)))
        let len = distances[i + 1] - distances[i]
        let t = len > 0 ? (q - distances[i]) / len : 0
        return Point(
          points[i].x + (points[i + 1].x - points[i].x) * t,
          points[i].y + (points[i + 1].y - points[i].y) * t)
      }
      for k in 0..<tabs {
        let a = Double(k) * length / Double(tabs) + gap / 2
        let b = Double(k + 1) * length / Double(tabs) - gap / 2
        let middle = points.indices.filter { distances[$0] > a && distances[$0] < b }.map {
          points[$0]
        }
        paths.append(Contour([at(a)] + middle + [at(b)], closed: false))
      }
    }
    guard !paths.isEmpty else { throw CAMError.invalid("No compensated cutout paths.") }
    var out = Layer(
      name: layer.name + " · Actual outline", kind: .toolpath, contours: paths,
      notes: [
        "Actual stitched contour, radius compensation and full-height holding tabs. Verify fixture positions."
      ])
    out.toolDiameter = settings.diameter
    return out
  }
}
