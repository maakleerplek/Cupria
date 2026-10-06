import Foundation

public enum BoardOutline {
  /// Board boundary of an outline layer: Gerber centrelines when present, stitched, winding by nesting.
  public static func boundary(of layer: Layer) throws -> [Contour] {
    try stitched(layer.kind == .copper && !layer.follow.isEmpty ? layer.follow : layer.contours)
  }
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
  /// Arc-length positions for evenly spaced tabs, moved onto straight edges where a whole tab fits.
  /// Offset loops start at an arbitrary vertex, often inside a rounded corner; a tab there would
  /// leave only a short L-shaped bridge on the board edge.
  static func tabCentres(count: Int, gap: Double, distances: [Double]) -> [Double] {
    let length = distances.last ?? 0
    let pitch = length / Double(count)
    let fits = zip(distances, distances.dropFirst()).filter { $1 - $0 >= gap }
      .map { ($0 + gap / 2, $1 - gap / 2) }
    func snapped(_ c: Double) -> Double {
      var best = c
      var bestDistance = Double.infinity
      for (lo, hi) in fits {
        for lap in [-length, 0, length] {
          let q = min(hi + lap, max(lo + lap, c))
          if abs(q - c) < bestDistance { (best, bestDistance) = (q, abs(q - c)) }
        }
      }
      return (best.truncatingRemainder(dividingBy: length) + length)
        .truncatingRemainder(dividingBy: length)
    }
    let anchors = fits.sorted { $0.1 - $0.0 > $1.1 - $1.0 }.prefix(200).map { ($0.0 + $0.1) / 2 }
    var best: (cost: Double, centres: [Double])?
    for anchor in anchors {
      let ideal = (0..<count).map { anchor + Double($0) * pitch }
      let centres = ideal.map(snapped)
      let sorted = centres.sorted()
      // Every cut between two tabs must keep a positive length.
      let spaced = zip(sorted, sorted.dropFirst() + [sorted[0] + length]).allSatisfy {
        $1 - $0 > gap * 1.01
      }
      guard spaced else { continue }
      let cost = zip(ideal, centres).reduce(0.0) { total, pair in
        let d = abs(pair.0.truncatingRemainder(dividingBy: length) - pair.1)
        return total + min(d, length - d)
      }
      if best == nil || cost < best!.cost - 1e-9 { best = (cost, sorted) }
    }
    return best?.centres ?? (0..<count).map { (Double($0) + 0.5) * pitch }
  }
  public static func cutout(_ layer: Layer, settings: Machining, tabs: Int = 4) throws -> Layer {
    try settings.validate()
    guard tabs >= 0, tabs <= 100 else { throw CAMError.invalid("Choose 0–100 holding tabs.") }
    let boundary = try boundary(of: layer)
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
      let centres = tabCentres(count: tabs, gap: gap, distances: distances)
      for k in 0..<tabs {
        // Cut from the end of tab k to the start of the next tab, wrapping past the loop start.
        let a = centres[k] + gap / 2
        let b = centres[(k + 1) % tabs] - gap / 2 + (k + 1 == tabs ? length : 0)
        var cut = [at(a.truncatingRemainder(dividingBy: length))]
        for lap in [0.0, length] {
          cut += points.indices.dropLast().filter {
            distances[$0] + lap > a && distances[$0] + lap < b
          }.map { points[$0] }
        }
        cut.append(at(b.truncatingRemainder(dividingBy: length)))
        paths.append(Contour(cut, closed: false))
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
