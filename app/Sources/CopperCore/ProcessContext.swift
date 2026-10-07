import Foundation

/// Rules that let a step know what the rest of the job does, so it skips work another step makes
/// pointless. Every rule is a pure function of the project, the setup and the job steps, and each
/// documents what it removes and how the builder reports it. To add a rule: write the function here,
/// call it from `JobBuilder` where the step's path is made, and add its note to `StepSummary`.
///
/// 1. Through-cuts. A hole, slot or inner board cut-out that is milled or drilled through the whole
///    stock removes everything inside its footprint, so copper clearing leaves that area alone
///    (`throughCuts`, `JobOptions.skipThroughCuts`).
/// 2. Hits inside a larger milled hole. A drill hit or small milled hole that lies completely
///    inside a larger milled hole or slot of the job is skipped (`coveredHits`).
public enum ProcessContext {
  public struct Feature: Sendable {
    public enum Kind: Sendable { case hole, slot, innerCutout }
    public var kind: Kind
    public var stepID: UUID
    /// Closed, positively wound contours of the removed area, in board coordinates.
    public var footprint: [Contour]
  }
  /// What the through-cuts take out of a clearing region.
  public struct Savings: Sendable {
    public var area = 0.0
    public var holes = 0
    public var slots = 0
    public var cutouts = 0
    public var isEmpty: Bool { holes + slots + cutouts == 0 }
    /// "Skips 4 holes · −0.4 min"
    public func note(minutes: Double) -> String {
      var parts: [String] = []
      if holes > 0 { parts.append(plural(holes, "hole")) }
      if slots > 0 { parts.append(plural(slots, "slot")) }
      if cutouts > 0 { parts.append(plural(cutouts, "inner cut-out")) }
      return "Skips " + parts.joined(separator: ", ") + " · −\(number(minutes, 1)) min"
    }
  }
  static func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }

  /// A drilled or milled hole is a disc, a slot a stroked capsule.
  public static func footprint(of drill: Drill) throws -> [Contour] {
    guard drill.diameter > 0, drill.diameter.isFinite else { return [] }
    guard let end = drill.end else {
      return [.circle(center: drill.position, radius: drill.diameter / 2, segments: 128)]
    }
    return try Geometry.offset([Contour([drill.position, end], closed: false)],
      by: drill.diameter / 2, open: true)
  }
  /// Enabled hole, slot and cut-out steps that reach through the whole stock, one feature each.
  public static func throughCutFeatures(
    project: Project, steps: [JobStep], setup: FabricationSetup
  ) -> [Feature] {
    var features: [Feature] = []
    for step in steps where step.enabled {
      guard [.drilling, .holeMilling, .cutout].contains(step.operation),
        let depth = try? step.resolvedDepth(setup), abs(depth) >= setup.thickness - 1e-6,
        let layer = project.layers.first(where: { $0.id == step.layerID })
      else { continue }
      if step.operation == .cutout {
        guard let loops = try? BoardOutline.boundary(of: layer) else { continue }
        for loop in loops where loop.signedArea < 0 {
          features.append(
            Feature(
              kind: .innerCutout, stepID: step.id,
              footprint: [Contour(Array(loop.points.reversed()))]))
        }
      } else {
        for drill in layer.drills {
          guard let shape = try? footprint(of: drill), !shape.isEmpty else { continue }
          features.append(
            Feature(
              kind: drill.end == nil ? .hole : .slot, stepID: step.id, footprint: shape))
        }
      }
    }
    return features
  }
  /// Rule 1: the union of everything the enabled steps cut through. The GUI shows this area.
  public static func throughCuts(project: Project, steps: [JobStep], setup: FabricationSetup)
    -> [Contour]
  {
    union(throughCutFeatures(project: project, steps: steps, setup: setup))
  }
  static func union(_ features: [Feature]) -> [Contour] {
    let all = features.flatMap(\.footprint)
    return (try? Geometry.boolean(all)) ?? all
  }
  /// How much of `region` the features take out: area and number of features that touch it.
  public static func savings(region: [Contour], features: [Feature]) throws -> Savings {
    var result = Savings()
    for feature in features {
      let hit = try Geometry.boolean(region, feature.footprint, operation: 1)
      let area = abs(hit.reduce(0) { $0 + $1.signedArea })
      guard area > 1e-4 else { continue }
      switch feature.kind {
      case .hole: result.holes += 1
      case .slot: result.slots += 1
      case .innerCutout: result.cutouts += 1
      }
    }
    let all = try Geometry.boolean(region, union(features), operation: 1)
    result.area = abs(all.reduce(0) { $0 + $1.signedArea })
    return result
  }
  /// Rule 2: indices into `layer.drills` of the hits that lie completely inside a strictly larger
  /// hole or slot milled by another enabled step that cuts at least as deep. Skipping them removes
  /// no material twice.
  public static func coveredHits(
    in layer: Layer, step: JobStep, project: Project, steps: [JobStep], setup: FabricationSetup
  ) -> [Int] {
    let eps = 1e-6
    let depth = abs((try? step.resolvedDepth(setup)) ?? step.depth)
    var larger: [Drill] = []
    for other in steps where other.enabled && other.id != step.id && other.operation == .holeMilling {
      guard let source = project.layers.first(where: { $0.id == other.layerID }),
        abs((try? other.resolvedDepth(setup)) ?? other.depth) >= depth - eps
      else { continue }
      larger += source.drills
    }
    func distance(_ p: Point, _ a: Point, _ b: Point?) -> Double {
      guard let b else { return p.distance(to: a) }
      let dx = b.x - a.x, dy = b.y - a.y
      let length2 = dx * dx + dy * dy
      let t = length2 > 0 ? max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / length2)) : 0
      return p.distance(to: Point(a.x + t * dx, a.y + t * dy))
    }
    return layer.drills.indices.filter { i in
      let hit = layer.drills[i]
      return larger.contains { big in
        guard big.diameter > hit.diameter + eps else { return false }
        // Both ends of a slot: the distance to the big shape is convex, so the ends are the worst.
        return ([hit.position] + (hit.end.map { [$0] } ?? [])).allSatisfy {
          distance($0, big.position, big.end) + hit.diameter / 2 <= big.diameter / 2 + eps
        }
      }
    }
  }
}
