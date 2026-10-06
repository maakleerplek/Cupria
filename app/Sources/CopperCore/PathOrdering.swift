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
  /// Bounded deterministic nearest-entry search. Never returns worse travel than the input.
  public static func optimized(_ input: [Contour], budget: Int = 2_000_000) -> [Contour] {
    let original = input.filter { !$0.points.isEmpty }
    var remaining = original
    var result: [Contour] = []
    var cursor = Point(0, 0)
    var work = 0
    while !remaining.isEmpty {
      if Task.isCancelled { return original }
      var best = Double.infinity
      var selected = 0
      var vertex = 0
      var exhausted = false
      for i in remaining.indices {
        let p = remaining[i]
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
            selected = i
            vertex = j
          }
        }
        if exhausted { break }
      }
      if exhausted {
        result += remaining
        break
      }
      var p = remaining.remove(at: selected)
      if p.closed {
        p.points = Array(p.points[vertex...]) + Array(p.points[..<vertex])
      } else if vertex != 0 {
        p.points.reverse()
      }
      cursor = p.closed ? p.points[0] : p.points.last!
      result.append(p)
    }
    return travel(result) <= travel(original) + 1e-9 ? result : original
  }
}
