import Foundation

public struct DistanceWitness: Sendable {
  public var distance: Double
  public var a: Point
  public var b: Point
}
public enum Distances {
  static func segments(_ c: Contour) -> [(Point, Point)] {
    guard c.points.count > 1 else { return [] }
    return Array(zip(c.points, c.points.dropFirst()))
      + (c.closed ? [(c.points.last!, c.points[0])] : [])
  }
  static func projected(_ p: Point, _ a: Point, _ b: Point) -> Point {
    let d = b - a
    let n = d.x * d.x + d.y * d.y
    let t = n == 0 ? 0 : max(0, min(1, ((p.x - a.x) * d.x + (p.y - a.y) * d.y) / n))
    return Point(a.x + t * d.x, a.y + t * d.y)
  }
  static func pair(_ a: Point, _ b: Point, _ c: Point, _ d: Point) -> DistanceWitness {
    let u = b - a
    let v = d - c
    let den = u.x * v.y - u.y * v.x
    if abs(den) > 1e-12 {
      let w = c - a
      let t = (w.x * v.y - w.y * v.x) / den
      let q = (w.x * u.y - w.y * u.x) / den
      if (0...1).contains(t), (0...1).contains(q) {
        let p = Point(a.x + t * u.x, a.y + t * u.y)
        return DistanceWitness(distance: 0, a: p, b: p)
      }
    }
    let pairs = [
      (a, projected(a, c, d)), (b, projected(b, c, d)), (projected(c, a, b), c),
      (projected(d, a, b), d),
    ]
    return pairs.map { DistanceWitness(distance: $0.0.distance(to: $0.1), a: $0.0, b: $0.1) }.min {
      $0.distance < $1.distance
    }!
  }
  public static func minimum(_ a: [Contour], _ b: [Contour]) throws -> DistanceWitness {
    try Geometry.validate(a + b)
    let sa = a.flatMap(segments)
    let sb = b.flatMap(segments)
    guard !sa.isEmpty, !sb.isEmpty, Double(sa.count) * Double(sb.count) <= 4_000_000 else {
      throw CAMError.invalid(
        "Distance check requires nonempty paths and at most four million segment pairs. Simplify or check smaller selections."
      )
    }
    var best = DistanceWitness(distance: .infinity, a: sa[0].0, b: sb[0].0)
    for x in sa {
      try CalculationBudget.check()
      for y in sb {
        let r = pair(x.0, x.1, y.0, y.1)
        if r.distance < best.distance { best = r }
        if best.distance == 0 { return best }
      }
    }
    return best
  }
}
public struct DFMRuleSet: Codable, Equatable, Sendable {
  public var copperClearance: Double = 0.2
  public var edgeClearance: Double = 0.3
  public var annularRing: Double = 0.15
  public var minDrill: Double = 0.3
  public init() {}
}
public struct DFMFinding: Identifiable, Sendable {
  public let id = UUID()
  public var title: String
  public var detail: String
  public var witnesses: [Point]
}
public enum ManufacturingChecks {
  public static func run(
    copper: Layer, drills: Layer? = nil, outline: Layer? = nil, rules: DFMRuleSet = DFMRuleSet()
  ) throws -> [DFMFinding] {
    guard
      [rules.copperClearance, rules.edgeClearance, rules.annularRing, rules.minDrill].allSatisfy({
        $0.isFinite && $0 >= 0
      }), copper.kind == .copper
    else { throw CAMError.invalid("Select a copper layer and valid nonnegative rules.") }
    let contours = try Geometry.boolean(copper.contours)
    guard contours.reduce(0, { $0 + $1.points.count }) <= 2500 else {
      throw CAMError.invalid("Check a smaller selection: geometry check is limited to 2,500 edges.")
    }
    let positive = contours.filter { $0.signedArea > 0 }
    let holes = contours.filter { $0.signedArea < 0 }
    guard positive.count <= 300, drills?.drills.count ?? 0 <= 10000 else {
      throw CAMError.invalid(
        "Check smaller selections: up to 300 copper islands and 10,000 holes per check.")
    }
    var components = positive.map { [$0] }
    for hole in holes {
      if let p = hole.points.first,
        let i = positive.indices.filter({ Geometry.contains(p, in: [positive[$0]]) }).min(by: {
          positive[$0].signedArea < positive[$1].signedArea
        })
      {
        components[i].append(hole)
      }
    }
    var findings: [DFMFinding] = []
    for i in components.indices {
      for j in components.indices where j > i {
        let d = try Distances.minimum(components[i], components[j])
        if d.distance < rules.copperClearance {
          findings.append(
            DFMFinding(
              title: "Copper clearance",
              detail:
                "\(number(d.distance,3)) mm; required \(number(rules.copperClearance,3)) mm between islands.",
              witnesses: [d.a, d.b]))
        }
      }
    }
    if let outline, !outline.contours.isEmpty {
      guard outline.contours.allSatisfy(\.closed) else {
        throw CAMError.invalid("Edge checking requires closed board geometry.")
      }
      let d = try Distances.minimum(contours, outline.contours)
      let outside = positive.flatMap(\.points).first {
        !Geometry.contains($0, in: outline.contours)
      }
      if d.distance < rules.edgeClearance || outside != nil {
        findings.append(
          DFMFinding(
            title: "Copper to board edge",
            detail: outside == nil
              ? "\(number(d.distance,3)) mm edge clearance."
              : "Copper extends outside the board outline.",
            witnesses: outside.map { [$0] } ?? [d.a, d.b]))
      }
    }
    for drill in drills?.drills ?? [] {
      try CalculationBudget.check()
      if drill.diameter < rules.minDrill {
        findings.append(
          DFMFinding(
            title: "Small drill",
            detail: "Ø\(number(drill.diameter,3)) mm is below the configured minimum.",
            witnesses: [drill.position]))
      }
      // Sample the required annular boundary, including both ends of a slot.
      let footprint = Layer(
        name: "check", kind: .drill,
        drills: [
          Drill(drill.position, diameter: drill.diameter + 2 * rules.annularRing, end: drill.end)
        ]
      ).displayContours
      if let p = footprint.flatMap(\.points).first(where: { !Geometry.contains($0, in: contours) })
      {
        findings.append(
          DFMFinding(
            title: "Annular ring / unplated hole",
            detail:
              "Required ring not covered by copper. Unplated mounting holes may be intentional.",
            witnesses: [drill.position, p]))
      }
    }
    return findings
  }
  public static func report(_ findings: [DFMFinding]) -> String {
    "Cupria geometry checks\nNot a full electrical/netlist DRC. Annular rings are sampled; review intentional unplated holes.\n\n"
      + (findings.isEmpty
        ? "No violations of the selected geometric rules on this selection."
        : findings.map {
          "\($0.title): \($0.detail) "
            + $0.witnesses.map { "(\(number($0.x,3)), \(number($0.y,3)))" }.joined(separator: " → ")
        }.joined(separator: "\n"))
  }
}
