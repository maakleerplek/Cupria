import CClipper
import Foundation

public enum Geometry {
  public static func validate(_ paths: [Contour]) throws {
    guard paths.reduce(0, { $0 + $1.points.count }) <= 2_000_000,
      paths.flatMap(\.points).allSatisfy({
        $0.x.isFinite && $0.y.isFinite && abs($0.x) < 1_000_000 && abs($0.y) < 1_000_000
      })
    else { throw CAMError.invalid("Geometrie bevat ongeldige coördinaten of is te groot.") }
  }
  private static func store(_ paths: [Contour]) -> CCPaths {
    let s = cc_create()!
    for p in paths where p.points.count > 1 {
      let pts = p.points.map { CCPoint(x: $0.x, y: $0.y) }
      pts.withUnsafeBufferPointer { cc_add(s, $0.baseAddress, Int32(pts.count)) }
    }
    return s
  }
  private static func result(_ s: CCPaths) throws -> [Contour] {
    defer { cc_free(s) }
    guard cc_ok(s) == 1 else { throw CAMError.invalid("De geometriebewerking is mislukt.") }
    return (0..<cc_count(s)).map { i in
      Contour(
        (0..<cc_size(s, i)).map { j in
          let p = cc_point(s, i, j)
          return Point(p.x, p.y)
        })
    }
  }
  public static func boolean(_ a: [Contour], _ b: [Contour] = [], operation: Int32 = 2) throws
    -> [Contour]
  {
    try validate(a + b)
    let sa = store(a)
    let sb = store(b)
    defer {
      cc_free(sa)
      cc_free(sb)
    }
    return try result(cc_boolean(sa, sb, operation)!)
  }
  public static func offset(_ paths: [Contour], by delta: Double, open: Bool = false) throws
    -> [Contour]
  {
    try validate(paths)
    guard delta.isFinite, abs(delta) < 10000 else { throw CAMError.invalid("Ongeldige offset.") }
    let s = store(paths)
    defer { cc_free(s) }
    return try result(cc_offset(s, delta, open ? 1 : 0)!)
  }
  public static func bounds(_ paths: [Contour]) -> Bounds {
    let p = paths.flatMap(\.points)
    guard let first = p.first else { return .zero }
    return p.reduce(Bounds(minX: first.x, minY: first.y, maxX: first.x, maxY: first.y)) { b, p in
      Bounds(
        minX: min(b.minX, p.x), minY: min(b.minY, p.y), maxX: max(b.maxX, p.x),
        maxY: max(b.maxY, p.y))
    }
  }
  public static func convexHull(_ pts: [Point]) -> Contour {
    let p = Array(Set(pts)).sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
    guard p.count > 2 else { return Contour(p) }
    func cross(_ a: Point, _ b: Point, _ c: Point) -> Double {
      (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
    }
    var low: [Point] = []
    var up: [Point] = []
    for v in p {
      while low.count > 1 && cross(low[low.count - 2], low.last!, v) <= 0 { low.removeLast() }
      low.append(v)
    }
    for v in p.reversed() {
      while up.count > 1 && cross(up[up.count - 2], up.last!, v) <= 0 { up.removeLast() }
      up.append(v)
    }
    return Contour(Array(low.dropLast()) + Array(up.dropLast()))
  }
  public static func arc(
    from start: Point, to end: Point, center: Point, clockwise: Bool, tolerance: Double = 0.005
  ) throws -> [Point] {
    let r = start.distance(to: center)
    guard r > 0, abs(end.distance(to: center) - r) < max(0.03, r * 0.001) else {
      throw CAMError.invalid("Ongeldige boog: begin en einde hebben verschillende stralen.")
    }
    let a = atan2(start.y - center.y, start.x - center.x)
    var d = atan2(end.y - center.y, end.x - center.x) - a
    if clockwise { if d >= (-1e-10) { d -= 2 * .pi } } else { if d <= 1e-10 { d += 2 * .pi } }
    let step = 2 * acos(max(-1, min(1, 1 - tolerance / r)))
    let count = max(2, Int(ceil(abs(d) / max(0.001, step))))
    guard count < 100000 else { throw CAMError.invalid("Boog bevat te veel segmenten.") }
    return (1...count).map { i in
      i == count
        ? end
        : Point(
          center.x + r * cos(a + d * Double(i) / Double(count)),
          center.y + r * sin(a + d * Double(i) / Double(count)))
    }
  }
  public static func simplified(_ path: Contour, tolerance: Double) -> Contour {
    guard tolerance > 0, path.points.count > 3 else { return path }
    func rdp(_ p: [Point]) -> [Point] {
      guard p.count > 2 else { return p }
      let a = p.first!
      let b = p.last!
      let dx = b.x - a.x
      let dy = b.y - a.y
      let den = dx * dx + dy * dy
      var best = 0.0
      var index = 0
      for i in 1..<(p.count - 1) {
        let t = den == 0 ? 0 : max(0, min(1, ((p[i].x - a.x) * dx + (p[i].y - a.y) * dy) / den))
        let d = p[i].distance(to: Point(a.x + t * dx, a.y + t * dy))
        if d > best {
          best = d
          index = i
        }
      }
      if best <= tolerance { return [a, b] }
      return Array(rdp(Array(p[...index])).dropLast()) + rdp(Array(p[index...]))
    }
    if path.closed {
      var p = path.points
      p.append(p[0])
      let out = rdp(p)
      return Contour(Array(out.dropLast()))
    }
    return Contour(rdp(path.points), closed: false)
  }
  public static func contains(_ point: Point, in contours: [Contour]) -> Bool {
    var winding = 0
    for p in contours where p.closed && p.points.count > 2 {
      for i in p.points.indices {
        let a = p.points[i]
        let b = p.points[(i + 1) % p.points.count]
        let cross = (b.x - a.x) * (point.y - a.y) - (point.x - a.x) * (b.y - a.y)
        if a.y <= point.y && b.y > point.y && cross > 0 { winding += 1 }
        if a.y > point.y && b.y <= point.y && cross < 0 { winding -= 1 }
      }
    }
    return winding != 0
  }
}
