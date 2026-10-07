import Foundation

public enum PCBPlanner {
  /// Replaces the generated job, while preserving the imported artwork and custom layers. A project
  /// with a board model gets the board-aware plan with default `PlanOptions`; one without keeps the
  /// flat plan below.
  public static func plan(_ project: Project, copperID: UUID? = nil) throws -> Project {
    if project.board != nil {
      return try plan(project, options: project.jobPlan?.options ?? PlanOptions(), copperID: copperID).project
    }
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
  /// The board-aware plan: two stages, grouped steps, every step `planned` with a `planKey`. Planning
  /// again keeps the steps the user made or edited (see `JobPlanState`).
  ///
  /// Stage 1 `machining`: isolation of the chosen copper side, clearing inside the outline, one step
  /// per hole group (diameter × plating; drilled when an exact drill exists, else milled; slots
  /// milled) and the cut-out with tabs, always last in its stage. Stage 2 `afterMask`: mask openings
  /// (and the cut-out when `options.cutoutStage` says so). Replaces the generated job; imported
  /// artwork stays.
  public static func plan(_ project: Project, options: PlanOptions, copperID: UUID? = nil) throws
    -> (project: Project, report: PlanReport)
  {
    let result = try replan(project, options: options, copperID: copperID)
    return (result.project, result.report)
  }
  /// What planning with `options` would add, remove, keep and change, without applying it.
  public static func preview(_ project: Project, options: PlanOptions, copperID: UUID? = nil) throws
    -> PlanChange
  {
    try replan(project, options: options, copperID: copperID).change
  }
  /// The standard plan for `options`, as a fresh job; `replan` merges it with the user's steps.
  static func build(_ project: Project, options: PlanOptions, copperID: UUID?) throws
    -> (project: Project, report: PlanReport)
  {
    var p = project
    var report = PlanReport()
    guard let setup = p.fabrication else { throw CAMError.invalid("Choose a machine setup first.") }
    try setup.validate()
    // A re-plan gives the same hole group the same layer, so steps that point at it stay valid.
    let previous = Dictionary(
      p.layers.filter { $0.generatedForJob == true }.map { ($0.name, $0.id) }, uniquingKeysWith: { a, _ in a })
    p.layers.removeAll { $0.generatedForJob == true }
    let copperLayers = p.layers.filter {
      [.topCopper, .bottomCopper].contains(PCBRole.inferred(for: $0))
    }
    func side(_ layer: Layer) -> BoardSide {
      PCBRole.inferred(for: layer) == .bottomCopper ? .bottom : .top
    }
    var copper: Layer?
    if let copperID {
      copper = copperLayers.first { $0.id == copperID }
    } else if let wanted = options.copperSide ?? p.board?.copperSide {
      let matching = copperLayers.filter { side($0) == wanted }
      if matching.count > 1 {
        throw CAMError.invalid(
          "Several layers have the \(wanted == .top ? "Top" : "Bottom") copper role; keep one in Setup.")
      }
      // The board model names a default side; a lone copper layer on the other side still wins over it.
      copper = matching.first ?? (options.copperSide == nil && copperLayers.count == 1 ? copperLayers.first : nil)
      if copper == nil {
        throw CAMError.invalid(
          "There is no \(wanted == .top ? "top" : "bottom") copper layer to machine. Choose the other side or import it.")
      }
    } else if copperLayers.count == 1 {
      copper = copperLayers.first
    }
    guard let layer = copper else {
      throw CAMError.invalid(
        "Select the copper side to machine; multiple sides are never cut together automatically.")
    }
    let copperSide = side(layer)
    let sideName = copperSide == .top ? "top" : "bottom"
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
      let cutter = setup.tools.filter({ $0.kind == .endMill }).max(by: { $0.diameter < $1.diameter })
    else {
      throw CAMError.invalid("Add an end mill for the outline in Tools.")
    }
    var steps: [JobStep] = []
    func add(
      _ name: String, _ key: String, layer: Layer, tool: Cutter, _ operation: JobOperation,
      depth: Double, stage: JobStage? = nil, options: JobOptions? = nil
    ) {
      var step = JobStep(
        name: name, layerID: layer.id, toolID: tool.id, operation: operation, depth: depth)
      step.stage = stage ?? operation.defaultStage
      step.origin = .planned
      step.planKey = key
      step.options = options
      if [.drilling, .holeMilling, .cutout].contains(operation) { step.throughAllowance = 0.1 }
      steps.append(step)
    }
    report.notes.append("Machining \(layer.name) (\(sideName) copper).")
    add("Isolate \(layer.name)", "isolation:\(sideName)", layer: layer, tool: engraver, .isolation, depth: -0.1)
    if options.clearing {
      var clearing = JobOptions()
      clearing.boundaryLayerID = outlines[0].id
      add(
        "Clear copper inside board", "clearing:\(sideName)", layer: layer, tool: cutter, .clearing,
        depth: -0.1, options: clearing)
    }
    // Holes: one step per diameter and plating, over every drill layer, each physical hole once.
    let (drillSources, dropped) = uniqueHoles(p)
    if dropped > 0 {
      report.notes.append(
        "Skipped \(dropped) duplicate hole(s) that appeared in more than one drill layer.")
    }
    struct HoleGroup {
      var diameter: Double
      var plated: Bool?
      var drills: [Drill]
    }
    var groups: [HoleGroup] = []
    for source in drillSources {
      let plated = PCBRole.inferredPlating(for: source)
      for drill in source.drills {
        let diameter = (drill.diameter * 1000).rounded() / 1000
        if let i = groups.firstIndex(where: { $0.diameter == diameter && $0.plated == plated }) {
          groups[i].drills.append(drill)
        } else {
          groups.append(HoleGroup(diameter: diameter, plated: plated, drills: [drill]))
        }
      }
    }
    func rank(_ plated: Bool?) -> Int { plated == true ? 0 : plated == false ? 1 : 2 }
    groups.sort { ($0.diameter, rank($0.plated)) < ($1.diameter, rank($1.plated)) }
    for group in groups {
      let diameter = group.diameter
      let label = size(diameter)
      let suffix = group.plated.map { $0 ? "PTH" : "NPTH" }
      let hasSlots = group.drills.contains { $0.end != nil }
      let drill =
        !hasSlots
        ? setup.tools.first { $0.kind == .drill && abs($0.diameter - diameter) < 0.0001 } : nil
      let mill = setup.tools.filter { $0.kind == .endMill && $0.diameter <= diameter + 0.000001 }
        .max { $0.diameter < $1.diameter }
      let milling =
        options.holes == .mill || (options.holes == .auto && setup.preferHoleMilling == true)
      let chosen = milling ? (mill ?? drill) : (drill ?? mill)
      guard let tool = chosen else {
        throw CAMError.invalid(
          "\(group.plated == true ? "PTH" : group.plated == false ? "NPTH" : "Holes"): add a Ø\(label) drill, or a smaller end mill for holes/slots. No holes were silently skipped."
        )
      }
      if hasSlots && options.holes == .drill {
        report.warnings.append("Ø\(label) mm has slots; they are milled, not drilled.")
      } else if options.holes == .drill && tool.kind != .drill {
        report.warnings.append(
          "No Ø\(label) mm drill in Tools; the holes are milled with \(tool.name). Add the drill to drill them.")
      } else if options.holes == .mill && tool.kind == .drill {
        report.warnings.append(
          "No end mill of Ø\(label) mm or smaller in Tools; the holes are drilled. Add a small end mill to mill them.")
      }
      var derived = Layer(
        name: "\(suffix ?? "Holes") · Ø\(label)", kind: .drill, drills: group.drills)
      derived.generatedForJob = true
      derived.pcbRole = .auxiliary
      derived.plated = group.plated
      if let id = previous[derived.name] { derived.id = id }
      p.layers.append(derived)
      let drilled = tool.kind == .drill
      add(
        "\(drilled ? "Drill" : "Mill") Ø\(label) mm" + (suffix.map { " · " + $0 } ?? ""),
        "holes:\(label)" + (suffix.map { ":" + $0.lowercased() } ?? ""), layer: derived, tool: tool,
        drilled ? .drilling : .holeMilling, depth: -(setup.thickness + 0.1))
    }
    let late = options.cutoutStage
    if late == .machining {
      add(
        "Cut board outline", "cutout", layer: outlines[0], tool: cutter, .cutout,
        depth: -(setup.thickness + 0.1), stage: .machining,
        options: tabbed(options.tabs))
    }
    // The mask: a layer for the chosen side, else (when asked for) the pads of the copper.
    let maskRole: PCBRole = copperSide == .top ? .topMask : .bottomMask
    let maskLayer = p.layers.first { $0.generatedForJob != true && PCBRole.inferred(for: $0) == maskRole }
    var maskStep: (layer: Layer, tool: Cutter)?
    if options.maskStage == true && maskLayer == nil && !MaskOpenings.hasPads(layer) {
      // Without a mask layer or flashed pads the openings would have to be guessed from all copper.
      report.warnings.append(
        "Mask openings need the solder-mask layer (\(sideName == "top" ? "F" : "B").Mask): there is none, and \(layer.name) has no flashed pads. The mask stage was left out.")
    } else if options.maskStage ?? (maskLayer != nil) {
      let lastTool = steps.last { $0.stage == .machining }
        .flatMap { last in setup.tools.first { $0.id == last.toolID } }
      let candidates =
        setup.tools.filter { $0.kind == .maskRemover }.sorted { $0.diameter < $1.diameter }
        + setup.tools.filter { $0.kind == .endMill }.sorted { $0.diameter < $1.diameter }
      // A different cutter than stage 1 ends with, or the combined program would not pause.
      if let tool = candidates.first(where: { $0.number != lastTool?.number }) ?? candidates.first {
        maskStep = (maskLayer ?? layer, tool)
        if tool.kind != .maskRemover {
          report.warnings.append(
            "No mask remover in Tools; the mask openings use \(tool.name). Add a mask remover for a shallow, clean cut.")
        }
        report.notes.append(
          maskLayer.map { "Mask openings follow \($0.name)." }
            ?? "No solder-mask layer: the mask openings follow the flashed pads of \(layer.name).")
      }
    }
    if let (source, tool) = maskStep {
      add(
        "Mask openings", "mask:\(sideName)", layer: source, tool: tool, .maskOpening,
        depth: JobOperation.maskDepth)
    }
    if late == .afterMask {
      add(
        "Cut board outline", "cutout", layer: outlines[0], tool: cutter, .cutout,
        depth: -(setup.thickness + 0.1), stage: .afterMask, options: tabbed(options.tabs))
    }
    if let thickness = p.board?.thickness, abs(thickness - setup.thickness) > 0.05 {
      report.warnings.append(
        "The board is \(number(thickness, 2)) mm thick but the stock is set to \(number(setup.thickness, 2)) mm. Measure the stock and correct it in Setup.")
    }
    p.jobSteps = steps
    return (p, report)
  }
  /// Build the standard plan and merge it with the steps already in the job.
  ///
  /// Steps the user made or edited (`origin == .manual`) stay where they are, in their stage; a
  /// planned step with the same `planKey` as one of them is not added again; keys the user deleted
  /// (`JobPlanState.dismissedKeys`) stay deleted. Planned steps are replaced, keeping their id. A job
  /// that was never planned by this planner (`jobPlan == nil`) treats steps without an origin as the
  /// flat planner's output and replaces them.
  static func replan(_ project: Project, options: PlanOptions, copperID: UUID?) throws
    -> (project: Project, report: PlanReport, change: PlanChange)
  {
    var (p, report) = try build(project, options: options, copperID: copperID)
    guard let setup = p.fabrication else { throw CAMError.invalid("Choose a machine setup first.") }
    let state = project.jobPlan
    let dismissed = state?.dismissedKeys ?? []
    func isManual(_ step: JobStep) -> Bool {
      step.origin == .manual || (step.origin == nil && state != nil)
    }
    let old = project.jobSteps ?? []
    let manual = old.filter(isManual)
    let manualKeys = Set(manual.compactMap(\.planKey))
    let planned = old.filter { !isManual($0) }
    var change = PlanChange()
    var steps: [JobStep] = []
    for var step in p.jobSteps ?? [] {
      guard let key = step.planKey, !dismissed.contains(key), !manualKeys.contains(key) else { continue }
      if let before = planned.first(where: { $0.planKey == key }) {
        step.id = before.id
        var same = before
        same.origin = step.origin
        if same != step { change.changed.append(step.name) }
      } else {
        change.added.append(step.name)
      }
      steps.append(step)
    }
    change.removed = planned.filter { old in
      !steps.contains { old.planKey != nil && $0.planKey == old.planKey }
    }.map(\.name)
    // Each kept step goes after the nearest step before it that is still in the job.
    for step in manual {
      var index = 0
      if let position = old.firstIndex(where: { $0.id == step.id }) {
        for earlier in old[..<position].reversed() {
          if let i = steps.firstIndex(where: { $0.id == earlier.id }) {
            index = i + 1
            break
          }
        }
      }
      steps.insert(step, at: index)
    }
    change.kept = manual.map(\.name)
    steps = cutoutsLast(JobStages.ordered(steps))
    // Hole layers of an earlier plan that a kept step still points at stay.
    for step in manual where !p.layers.contains(where: { $0.id == step.layerID }) {
      if let layer = project.layers.first(where: { $0.id == step.layerID && $0.generatedForJob == true }) {
        p.layers.append(layer)
      }
    }
    if !manual.isEmpty {
      report.notes.append("Kept \(manual.count) step\(manual.count == 1 ? "" : "s") you made or changed.")
    }
    let stayed = Set(dismissed).intersection((p.jobSteps ?? []).compactMap(\.planKey)).count
    if stayed > 0 {
      report.notes.append("\(stayed) planned step\(stayed == 1 ? "" : "s") you deleted stay\(stayed == 1 ? "s" : "") deleted.")
    }
    if JobStages.present(steps).count > 1 && setup.resolvedOutput == .combined
      && setup.machine.change != .separateFiles
      && JobStages.pauseConflict(steps, tools: setup.tools)
    {
      report.warnings.append(JobStages.pauseConflictMessage)
    }
    p.jobSteps = steps
    p.jobPlan = JobPlanState(options: options, dismissedKeys: dismissed)
    return (p, report, change)
  }
  /// The cut-out ends its stage, as the builder requires.
  static func cutoutsLast(_ steps: [JobStep]) -> [JobStep] {
    JobStage.allCases.flatMap { stage -> [JobStep] in
      let own = steps.filter { $0.resolvedStage == stage }
      return own.filter { $0.operation != .cutout } + own.filter { $0.operation == .cutout }
    }
  }
  /// The user deleted this planned step: remove it and do not plan it again.
  public static func dismiss(stepID: UUID, in project: Project) -> Project {
    var p = project
    guard let step = p.jobSteps?.first(where: { $0.id == stepID }) else { return p }
    p.jobSteps?.removeAll { $0.id == stepID }
    if let key = step.planKey {
      var state = p.jobPlan ?? JobPlanState()
      if !state.dismissedKeys.contains(key) { state.dismissedKeys.append(key) }
      p.jobPlan = state
    }
    return p
  }
  /// Plan the steps again that were deleted earlier.
  public static func restoreDismissed(in project: Project) -> Project {
    var p = project
    p.jobPlan?.dismissedKeys = []
    return p
  }
  static func tabbed(_ tabs: Int) -> JobOptions {
    var options = JobOptions()
    options.tabs = tabs
    return options
  }
  /// 0.8, 3.2, 1.0: the shortest form of a hole size.
  static func size(_ value: Double) -> String {
    var text = number((value * 1000).rounded() / 1000, 3)
    while text.hasSuffix("0") && !text.hasSuffix(".0") { text.removeLast() }
    return text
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
