import Foundation

public enum PathOrdering {
  public static func drills(_ drills: [Drill]) -> [Drill] {
    var buckets = Dictionary(grouping: drills, by: \.position)
    return optimized(drills.map { Contour([$0.position], closed: false) }).map { path in
      buckets[path.points[0]]!.removeLast()
    }
  }
  public static func travel(_ paths: [Contour], from start: Point = Point(0, 0)) -> Double {
    var cursor = start
    var distance = 0.0
    for p in paths where !p.points.isEmpty {
      distance += cursor.distance(to: p.points[0])
      cursor = p.closed ? p.points[0] : p.points.last!
    }
    return distance
  }
  /// For every closed path, the paths lying inside it. A path must not be cut before the paths it
  /// encloses: cutting an outer ring first frees the material inside it (e.g. a loose slug in a
  /// milled through-hole). Strictly smaller area keeps the relation acyclic.
  static func enclosed(_ paths: [Contour], work: inout Int, budget: Int) -> [[Int]]? {
    let bounds = paths.map { Geometry.bounds([$0]) }
    let areas = paths.map { abs($0.signedArea) }
    var inside = [[Int]](repeating: [], count: paths.count)
    // Only paths starting within an enclosure's x-range can lie inside it.
    let byMinX = paths.indices.sorted { bounds[$0].minX < bounds[$1].minX }
    for i in paths.indices where paths[i].closed && areas[i] > 0 {
      let b = bounds[i]
      var lo = 0
      var hi = byMinX.count
      while lo < hi {
        let mid = (lo + hi) / 2
        if bounds[byMinX[mid]].minX < b.minX { lo = mid + 1 } else { hi = mid }
      }
      for j in byMinX[lo...] {
        let c = bounds[j]
        if c.minX > b.maxX { break }
        guard j != i, areas[j] < areas[i], c.minY >= b.minY, c.maxX <= b.maxX, c.maxY <= b.maxY
        else { continue }
        work += paths[i].points.count
        if work > budget { return nil }
        if Geometry.contains(paths[j].points[0], in: [paths[i]]) { inside[i].append(j) }
      }
    }
    return inside
  }
  /// Bounded deterministic nearest-entry search that cuts enclosed paths before their enclosures.
  /// Never returns worse travel than the input unless the input violates that order.
  public static func optimized(_ input: [Contour], budget: Int = 2_000_000) -> [Contour] {
    let original = input.filter { !$0.points.isEmpty }
    var work = 0
    guard let inside = enclosed(original, work: &work, budget: budget) else { return original }
    var done = [Bool](repeating: false, count: original.count)
    var remaining = Array(original.indices)
    var result: [Contour] = []
    var cursor = Point(0, 0)
    while !remaining.isEmpty {
      if Task.isCancelled { return original }
      var best = Double.infinity
      var selected = 0
      var vertex = 0
      var exhausted = false
      let ready = remaining.indices.filter { inside[remaining[$0]].allSatisfy { done[$0] } }
      for r in ready.isEmpty ? Array(remaining.indices) : ready {
        let p = original[remaining[r]]
        let entries =
          p.closed ? Array(p.points.indices) : (p.points.count > 1 ? [0, p.points.count - 1] : [0])
        for j in entries {
          work += 1
          if work > budget {
            exhausted = true
            break
          }
          let d = cursor.distance(to: p.points[j])
          if d < best {
            best = d
            selected = r
            vertex = j
          }
        }
        if exhausted { break }
      }
      if exhausted {
        result += remaining.map { original[$0] }
        break
      }
      let index = remaining.remove(at: selected)
      done[index] = true
      var p = original[index]
      if p.closed {
        p.points = Array(p.points[vertex...]) + Array(p.points[..<vertex])
      } else if vertex != 0 {
        p.points.reverse()
      }
      cursor = p.closed ? p.points[0] : p.points.last!
      result.append(p)
    }
    var cut = [Bool](repeating: false, count: original.count)
    let originalSafe = original.indices.allSatisfy { i in
      defer { cut[i] = true }
      return inside[i].allSatisfy { cut[$0] }
    }
    return originalSafe && travel(original) < travel(result) - 1e-9 ? original : result
  }
}
