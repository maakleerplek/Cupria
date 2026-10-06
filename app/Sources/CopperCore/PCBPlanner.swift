import Foundation

public enum PCBPlanner {
  /// Replaces the generated job, while preserving the imported artwork and custom layers.
  public static func plan(_ project: Project, copperID: UUID? = nil) throws -> Project {
    var p = project
    guard let setup = p.fabrication else { throw CAMError.invalid("Choose a machine setup first.") }
    try setup.validate()
    p.layers.removeAll { $0.generatedForJob == true }
    let copper = p.layers.filter {
      [.topCopper, .bottomCopper].contains(PCBRole.inferred(for: $0))
    }
    guard
      let layer = copper.first(where: { $0.id == copperID })
        ?? (copper.count == 1 ? copper.first : nil)
    else {
      throw CAMError.invalid(
        "Select the copper side to machine; multiple sides are never cut together automatically.")
    }
    guard
      let engraver = setup.tools.first(where: { $0.kind == .vBit })
        ?? setup.tools.first(where: { $0.kind == .endMill })
    else {
      throw CAMError.invalid("Add an engraving cutter in Tools.")
    }
    let outlines = p.layers.filter { PCBRole.inferred(for: $0) == .outline }
    guard outlines.count == 1 else {
      throw CAMError.invalid("Assign exactly one Board outline role in Setup.")
    }
    guard
      let cutter = setup.tools.filter({ $0.kind == .endMill }).max(by: { $0.diameter < $1.diameter }
      )
    else {
      throw CAMError.invalid("Add an end mill for the outline in Tools.")
    }
    var steps = [
      JobStep(
        name: "Isolate \(layer.name)", layerID: layer.id, toolID: engraver.id,
        operation: .isolation, depth: -0.1)
    ]
    var clearing = JobStep(
      name: "Clear copper inside board", layerID: layer.id, toolID: cutter.id, operation: .clearing,
      depth: -0.1)
    var options = JobOptions()
    options.boundaryLayerID = outlines[0].id
    clearing.options = options
    steps.append(clearing)
    let (drillSources, dropped) = uniqueHoles(p)
    var noted = false
    for source in drillSources {
      for group in CAM.splitDrills(source) {
        let diameter = group.drills[0].diameter
        let hasSlots = group.drills.contains { $0.end != nil }
        let drill =
          !hasSlots
          ? setup.tools.first { $0.kind == .drill && abs($0.diameter - diameter) < 0.0001 } : nil
        let mill = setup.tools.filter { $0.kind == .endMill && $0.diameter <= diameter + 0.000001 }
          .max { $0.diameter < $1.diameter }
        let selectedDrill = setup.preferHoleMilling == true && mill != nil ? nil : drill
        guard let tool = selectedDrill ?? mill else {
          throw CAMError.invalid(
            "\(source.name): add a Ø\(number(diameter,3)) drill, or a smaller end mill for holes/slots. No holes were silently skipped."
          )
        }
        var derived = group
        if dropped > 0 && !noted {
          noted = true
          derived.notes.append(
            "Skipped \(dropped) duplicate hole(s) that appeared in more than one drill layer.")
        }
        derived.generatedForJob = true
        derived.pcbRole = .auxiliary
        p.layers.append(derived)
        steps.append(
          JobStep(
            name: "\(selectedDrill == nil ? "Mill" : "Drill") Ø\(number(diameter,3)) mm",
            layerID: derived.id, toolID: tool.id,
            operation: selectedDrill == nil ? .holeMilling : .drilling,
            depth: -(setup.thickness + 0.1)))
      }
    }
    steps.append(
      JobStep(
        name: "Cut board outline", layerID: outlines[0].id, toolID: cutter.id, operation: .cutout,
        depth: -(setup.thickness + 0.1)))
    p.jobSteps = steps.map { step in
      var linked = step
      if [.drilling, .holeMilling, .cutout].contains(step.operation) {
        linked.throughAllowance = 0.1
      }
      return linked
    }
    return p
  }
  /// Number of holes that appear in more than one drill layer (e.g. a layer plus its split layers).
  public static func duplicateHoleCount(_ project: Project) -> Int { uniqueHoles(project).dropped }
  /// Drill-role layers reduced to unique holes: a physical hole (position, diameter, slot end) is kept
  /// only in the first layer that has it.
  static func uniqueHoles(_ project: Project) -> (layers: [Layer], dropped: Int) {
    let eps = 1e-6
    var seen: [[Int]: [Drill]] = [:]
    var dropped = 0
    func cell(_ p: Point) -> [Int] { [Int((p.x / 1e-5).rounded()), Int((p.y / 1e-5).rounded())] }
    func same(_ a: Point, _ b: Point) -> Bool { abs(a.x - b.x) <= eps && abs(a.y - b.y) <= eps }
    func equal(_ a: Drill, _ b: Drill) -> Bool {
      guard abs(a.diameter - b.diameter) <= eps else { return false }
      switch (a.end, b.end) {
      case (nil, nil): return same(a.position, b.position)
      case let (e1?, e2?):
        return (same(a.position, b.position) && same(e1, e2))
          || (same(a.position, e2) && same(e1, b.position))
      default: return false
      }
    }
    var out: [Layer] = []
    for var layer in project.layers where PCBRole.inferred(for: layer) == .drills {
      layer.drills = layer.drills.filter { d in
        let c = cell(d.position)
        for dx in -1...1 {
          for dy in -1...1 where seen[[c[0] + dx, c[1] + dy]]?.contains(where: { equal($0, d) }) == true {
            dropped += 1
            return false
          }
        }
        seen[c, default: []].append(d)
        return true
      }
      out.append(layer)
    }
    return (out, dropped)
  }
}
