import Foundation

public enum JobOperation: String, Codable, CaseIterable, Sendable {
  case isolation, clearing, drilling, holeMilling, cutout, preparedPaths, maskOpening
}
/// A fixture setup: the board stays on the machine within a stage. The solder mask goes on between
/// stages.
public enum JobStage: String, Codable, CaseIterable, Sendable {
  case machining, afterMask
  public var title: String { self == .machining ? "Machining" : "After solder mask" }
  public var shortTitle: String { self == .machining ? "Before mask" : "After mask" }
  /// Used in per-stage file names.
  public var fileSlug: String { self == .machining ? "machining" : "after-mask" }
}
/// What a step is about, for grouping in the job view.
public enum JobGroup: String, Codable, CaseIterable, Sendable {
  case copper, holes, outline, mask, custom
  public var title: String {
    switch self {
    case .copper: "Copper"
    case .holes: "Holes"
    case .outline: "Outline"
    case .mask: "Mask"
    case .custom: "Custom"
    }
  }
}
public enum JobOrigin: String, Codable, Sendable { case planned, manual }
extension JobOperation {
  public var group: JobGroup {
    switch self {
    case .isolation, .clearing: .copper
    case .drilling, .holeMilling: .holes
    case .cutout: .outline
    case .preparedPaths: .custom
    case .maskOpening: .mask
    }
  }
  public var defaultStage: JobStage {
    switch self {
    case .isolation, .clearing, .drilling, .holeMilling, .cutout, .preparedPaths: .machining
    case .maskOpening: .afterMask
    }
  }
  /// Depth of a new step, in mm below the surface. Mask openings are shallow: only the solder mask
  /// goes, and Z is measured on the masked surface (see `JobStages.betweenStages`).
  public static let maskDepth = -0.05
  public func defaultDepth(thickness: Double) -> Double {
    switch self {
    case .drilling, .holeMilling, .cutout: -(thickness + 0.1)
    case .maskOpening: Self.maskDepth
    case .isolation, .clearing, .preparedPaths: -0.1
    }
  }
}
public struct JobStep: Codable, Equatable, Identifiable, Sendable {
  public var id = UUID()
  public var name: String
  public var layerID: UUID
  public var toolID: UUID
  public var operation: JobOperation
  public var depth: Double
  public var throughAllowance: Double?
  public func resolvedDepth(_ setup: FabricationSetup) throws -> Double {
    guard let allowance = throughAllowance else { return depth }
    guard allowance.isFinite, allowance >= 0, allowance <= 10 else {
      throw CAMError.invalid("Breakthrough allowance must be between 0 and 10 mm.")
    }
    return -(setup.thickness + allowance)
  }
  public var options: JobOptions?
  public var enabled = true
  /// nil follows `operation.defaultStage`.
  public var stage: JobStage?
  /// nil is a manual step.
  public var origin: JobOrigin?
  /// Stable identity of a planned step across re-plans, e.g. `isolation:top`, `holes:0.8:pth`,
  /// `cutout`, `mask:top` (see `PCBPlanner`). nil for steps made by hand.
  public var planKey: String?
  public var resolvedStage: JobStage { stage ?? operation.defaultStage }
  public init(name: String, layerID: UUID, toolID: UUID, operation: JobOperation, depth: Double) {
    self.name = name
    self.layerID = layerID
    self.toolID = toolID
    self.operation = operation
    self.depth = depth
  }
}
public struct NCFile: Sendable {
  public var name: String
  public var code: String
}
/// Per-step estimate for the export legend. `pathLength` is the feed-move distance in mm: lateral
/// cuts over every depth pass plus plunges.
public struct StepSummary: Sendable, Identifiable {
  public var id: UUID
  public var name: String
  public var operation: JobOperation
  public var toolNumber: Int
  public var toolName: String
  public var minutes: Double
  public var pathLength: Double
  /// What the rest of the job saved this step, e.g. "Skips 4 holes · −0.4 min" (see `ProcessContext`).
  public var contextNotes: [String]
  /// Estimated minutes the context rules saved; `minutes` is already net of them.
  public var savedMinutes: Double
  /// Nothing left to cut: the step writes no program and is not part of the tool sequence.
  public var skipped: Bool { pathLength <= 0 }
  public init(
    id: UUID, name: String, operation: JobOperation, toolNumber: Int, toolName: String,
    minutes: Double, pathLength: Double, contextNotes: [String] = [], savedMinutes: Double = 0
  ) {
    self.id = id
    self.name = name
    self.operation = operation
    self.toolNumber = toolNumber
    self.toolName = toolName
    self.minutes = minutes
    self.pathLength = pathLength
    self.contextNotes = contextNotes
    self.savedMinutes = savedMinutes
  }
}
/// One stage of the job: its steps, the file(s) that run it and its own tool timeline.
public struct StageProgram: Sendable, Identifiable {
  public var id: JobStage
  public var stage: JobStage
  /// The single combined file for every stage when the whole job is one program.
  public var fileNames: [String]
  public var summaries: [StepSummary]
  public var toolSequence: [Int]
  public var toolChanges: Int
  public var minutes: Double
  /// True when the combined program pauses here (the tool-change prompt) for the solder mask.
  public var startsWithPause: Bool
  public init(
    stage: JobStage, fileNames: [String], summaries: [StepSummary], startsWithPause: Bool = false
  ) {
    id = stage
    self.stage = stage
    self.fileNames = fileNames
    self.summaries = summaries
    toolSequence = summaries.filter { !$0.skipped }.map(\.toolNumber).reduce(into: []) {
      if $0.last != $1 { $0.append($1) }
    }
    toolChanges = max(0, toolSequence.count - 1)
    minutes = summaries.reduce(0) { $0 + $1.minutes }
    self.startsWithPause = startsWithPause
  }
}
public struct JobPackage: Sendable {
  public var machiningBounds: Bounds
  public var sourceFingerprint: String
  public var files: [NCFile]
  public var paths: [Layer]
  public var instructions: [String]
  public var cuttingMinutes: Double
  public var summaries: [StepSummary]
  /// Only stages with enabled steps, in stage order.
  public var stages: [StageProgram] = []
  /// Tool numbers in run order, consecutive repeats collapsed.
  public var toolSequence: [Int] {
    summaries.filter { !$0.skipped }.map(\.toolNumber).reduce(into: []) {
      if $0.last != $1 { $0.append($1) }
    }
  }
  /// Tool swaps after the first tool is fitted.
  public var toolChanges: Int { max(0, toolSequence.count - 1) }
}
public enum JobBuilder {
  public static func build(project: Project, setup: FabricationSetup, steps: [JobStep]) throws
    -> JobPackage
  {
    let carvera = setup.machine.id.hasPrefix("carvera")
    let used = Set(steps.filter(\.enabled).map(\.toolID))
    for t in setup.tools where used.contains(t.id) {
      if carvera && t.number == 0 {
        throw CAMError.invalid(
          "T0 is the Carvera wireless probe. Give \(t.name) a tool number from 1 to \(setup.machine.slots).")
      }
      if let other = setup.tools.first(where: { $0.id != t.id && $0.number == t.number }) {
        throw CAMError.invalid(
          "\(t.name) and \(other.name) both use T\(t.number). Give each physical cutter its own tool number.")
      }
    }
    try setup.validate()
    let safeZ = project.machining.safeZ
    guard safeZ.isFinite, safeZ > 0, safeZ <= 100 else {
      throw CAMError.invalid("Set a retract height above the stock and fixtures (maximum 100 mm).")
    }
    guard !(setup.controllerLeveling && project.heightMap != nil) else {
      throw CAMError.invalid("Choose controller leveling OR a baked height map, never both.")
    }
    let active = JobStages.ordered(steps.filter(\.enabled))
    guard !active.isEmpty, active.count <= 100 else {
      throw CAMError.invalid("Add between 1 and 100 enabled job steps.")
    }
    let stages = JobStages.present(active)
    for stage in stages {
      let own = active.filter { $0.resolvedStage == stage }
      if let cut = own.firstIndex(where: { $0.operation == .cutout }), cut != own.count - 1 {
        throw CAMError.invalid("Move board cutout to the final step so the board stays held.")
      }
    }
    guard !setup.controllerLeveling || setup.machine.controllerLeveling else {
      throw CAMError.invalid("This profile does not declare controller leveling support.")
    }
    let output = setup.resolvedOutput
    guard output == .perStep || setup.machine.change != .separateFiles else {
      throw CAMError.invalid("This machine has no M6 tool changes; export one file per step.")
    }
    let multi = stages.count > 1
    if multi && output == .combined && setup.machine.change != .separateFiles
      && JobStages.pauseConflict(active, tools: setup.tools)
    {
      throw CAMError.invalid(JobStages.pauseConflictMessage)
    }
    var files: [NCFile] = []
    var paths: [Layer] = []
    var summaries: [StepSummary] = []
    let preamble = [
      "(Cupria ordered PCB job)", "G21", "G90", "G17", "G94", "G54", "G0 Z\(number(safeZ))", "M5",
    ]
    // Per stage: G-code body (GRBL/LinuxCNC), Carvera segments, per-step files and summaries.
    var bodies = [[String]](repeating: [], count: stages.count)
    var stageSegments = [[CarveraSegment]](repeating: [], count: stages.count)
    var stageSummaries = [[StepSummary]](repeating: [], count: stages.count)
    var stageStepFiles = [[String]](repeating: [], count: stages.count)
    var footprint: [Contour] = []
    var lastTool: Int?
    var lineCount = preamble.count
    func stepFileName(_ stage: Int, _ index: Int, _ tool: Int) -> String {
      stepFileNameFormat(multi: multi, stage: stage, index: index, tool: tool)
    }
    var instructions = [
      "Check stock thickness, fixture clearance, tool assignments and work origin in the controller."
    ]
    if carvera {
      instructions += [
        "Secure PCB and wasteboard at the chosen anchor. Set XY origin in Carvera Controller; Cupria does not assume an anchor offset.",
        "Fit the appropriate wired/wireless probe and complete Z setup before cutting.",
        setup.controllerLeveling
          ? "Enable controller auto-leveling over the entire job area. Cupria has not baked a height map into these paths."
          : "Controller auto-leveling is not selected in this job.",
        setup.machine.change == .separateFiles
          ? "Change and calibrate the assigned cutter between numbered files."
          : setup.machine.change == .manualM6
            ? "Air: follow each controller tool-change prompt, fit the named tool/collar and let the controller calibrate it before resuming."
            : "Carvera: load each assigned magazine slot and verify tool calibration before the ATC job."
          ,
      ]
    }
    for (index, step) in active.enumerated() {
      let stageIndex = stages.firstIndex(of: step.resolvedStage)!
      if index == 0 || active[index - 1].resolvedStage != step.resolvedStage { lastTool = nil }
      try CalculationBudget.check(estimatedLines: Double(lineCount))
      guard let layer = project.layers.first(where: { $0.id == step.layerID }),
        let tool = setup.tools.first(where: { $0.id == step.toolID })
      else {
        throw CAMError.invalid("A job references a missing layer or tool. Reassign it in Job.")
      }
      switch step.operation {
      case .drilling:
        guard layer.kind == .drill, tool.kind == .drill else {
          throw CAMError.invalid("Drilling requires a drill layer and a matching drill tool.")
        }
      case .cutout, .holeMilling:
        guard tool.kind == .endMill else {
          throw CAMError.invalid("Board cutouts and milled holes/slots require an end mill.")
        }
      case .isolation, .clearing:
        guard tool.kind == .endMill || tool.kind == .vBit else {
          throw CAMError.invalid("Copper routing requires an end mill or engraving V-bit.")
        }
      case .preparedPaths:
        guard tool.kind != .drill else {
          throw CAMError.invalid(
            "A drill cannot follow lateral milling paths. Choose a milling cutter.")
        }
      case .maskOpening:
        guard ToolLibrary.supports(tool, operation: .maskOpening) else {
          throw CAMError.invalid(
            "Mask openings need a mask remover or a flat end mill. Assign one to \(step.name).")
        }
      }
      var s = try tool.settings(depth: try step.resolvedDepth(setup), safeZ: safeZ)
      s.post = setup.machine.id == "linuxcnc" ? .linuxCNC : .grbl
      let options = step.options ?? JobOptions()
      try options.apply(to: &s)
      guard tool.rpm <= setup.machine.maxRPM, tool.feed <= setup.machine.maxFeed,
        tool.plunge <= setup.machine.maxFeed
      else { throw CAMError.invalid("\(tool.name) exceeds configured spindle/feed limits.") }
      var path: Layer
      var contextNotes: [String] = []
      var savedMinutes = 0.0
      // Mirrors CAM.gcode G1 moves: each pass plunges from safe Z at plunge feed (once per hole or path).
      func estimate(_ path: Layer) -> (minutes: Double, length: Double) {
        let plunges = CAM.passDepths(s).reduce(0.0) { $0 + s.safeZ - $1 }
        let passes = Double(passCount(depth: s.depth, stepDown: s.stepDown))
        let starts = Double(
          path.kind == .drill ? path.drills.count : path.contours.filter { !$0.points.isEmpty }.count)
        let lateral = path.pathLength * passes
        return (lateral / s.feed + starts * plunges / s.plunge, lateral + starts * plunges)
      }
      // Rule 2 (ProcessContext): hits inside a larger milled hole are cut by that hole already.
      var source = layer
      if [.drilling, .holeMilling].contains(step.operation) && options.skipsThroughCuts {
        let covered = ProcessContext.coveredHits(
          in: layer, step: step, project: project, steps: active, setup: setup)
        if !covered.isEmpty {
          source.drills = layer.drills.enumerated().filter { !covered.contains($0.offset) }.map(\.element)
          var skippedLayer = layer
          skippedLayer.drills = covered.map { layer.drills[$0] }
          let saved = step.operation == .drilling
            ? skippedLayer : try CAM.millDrills(skippedLayer, settings: s)
          savedMinutes = estimate(saved).minutes
          contextNotes.append(
            "Skips \(ProcessContext.plural(covered.count, "hole")) inside larger milled holes · −\(number(savedMinutes, 1)) min"
          )
        }
      }
      switch step.operation {
      case .isolation: path = try CAM.isolation(layer, settings: s)
      case .clearing:
        let outlines = project.layers.filter { PCBRole.inferred(for: $0) == .outline }
        guard
          let outline = project.layers.first(where: { $0.id == options.boundaryLayerID })
            ?? (outlines.count == 1 ? outlines.first : nil)
        else {
          throw CAMError.invalid(
            "Copper clearing needs one Board outline role or an explicit boundary in the step settings."
          )
        }
        var exclude: [Contour] = []
        var features: [ProcessContext.Feature] = []
        if options.skipsThroughCuts {
          features = ProcessContext.throughCutFeatures(project: project, steps: active, setup: setup)
          exclude = ProcessContext.union(features)
        }
        path = try CopperClearing.paths(
          copper: layer, outline: outline, settings: s, exclude: exclude)
        if !exclude.isEmpty {
          let exposed = try CopperClearing.region(copper: layer, outline: outline)
          let savings = try ProcessContext.savings(region: exposed, features: features)
          if !savings.isEmpty {
            let before = try CopperClearing.paths(copper: layer, outline: outline, settings: s)
            savedMinutes = max(0, estimate(before).minutes - estimate(path).minutes)
            contextNotes.append(savings.note(minutes: savedMinutes))
          }
          if path.contours.isEmpty { contextNotes += path.notes }
        }
      case .drilling:
        guard tool.kind == .drill else {
          throw CAMError.invalid("Assign a drill to drilling operations.")
        }
        path = source
      case .holeMilling: path = try CAM.millDrills(source, settings: s)
      case .cutout: path = try BoardOutline.cutout(layer, settings: s, tabs: options.tabs)
      case .preparedPaths:
        guard layer.kind == .toolpath || layer.kind == .geometry else {
          throw CAMError.invalid("Prepared paths requires a toolpath/geometry layer.")
        }
        path = layer
      case .maskOpening:
        let openings = try MaskOpenings.cuttable(layer, options: options, diameter: s.diameter)
        contextNotes += openings.notes
        path = try openings.region.isEmpty
          ? Layer(name: layer.name + " · Mask openings", kind: .toolpath)
          : CAM.pocket(
            Layer(name: layer.name, kind: .geometry, contours: openings.region), settings: s,
            clearCopper: false)
      }
      if path.kind == .drill ? path.drills.isEmpty : path.contours.isEmpty {
        let note = "Skipped: nothing left to cut" + (contextNotes.isEmpty ? "" : ". ")
        let summary = StepSummary(
          id: step.id, name: step.name, operation: step.operation, toolNumber: tool.number,
          toolName: tool.name, minutes: 0, pathLength: 0,
          contextNotes: [note + contextNotes.joined(separator: " ")], savedMinutes: savedMinutes)
        summaries.append(summary)
        stageSummaries[stageIndex].append(summary)
        continue
      }
      path = path.transformed { $0 + setup.origin }
      let b = try MachiningEnvelope.bounds(of: path, diameter: s.diameter)
      footprint.append(b.polygon)
      guard b.minX >= 0, b.minY >= 0, b.maxX <= min(setup.stockWidth, setup.machine.width),
        b.maxY <= min(setup.stockHeight, setup.machine.height)
      else {
        throw CAMError.invalid(
          "\(step.name) crosses the stock/machine boundary. Move the board or increase verified stock size."
        )
      }
      let nc = try CAM.gcode(
        path, settings: s, heightMap: project.heightMap, preserveOrder: step.operation == .cutout,
        motionOnly: carvera)
      if carvera {
        let segment = CarveraSegment(
          header: [
            "(Step \(index+1): \(safeComment(step.name)))", "(T\(tool.number): \(safeComment(tool.name)))",
          ], tool: tool, diameter: s.diameter, rpm: s.spindle,
          motion: nc.gcode!.components(separatedBy: "\n").filter { !$0.isEmpty })
        stageSegments[stageIndex].append(segment)
        let name = stepFileName(stageIndex, stageStepFiles[stageIndex].count, tool.number)
        stageStepFiles[stageIndex].append(name)
        files.append(
          NCFile(
            name: name,
            code: carveraProgram(
              setup.machine, safeZ: safeZ, [segment],
              toolChanges: setup.machine.change != .separateFiles)))
        lineCount += segment.motion.count
        try CalculationBudget.check(estimatedLines: Double(lineCount))
      } else {
        let header =
          "(Step \(index+1): \(safeComment(step.name)))\n(T\(tool.number): \(safeComment(tool.name)))\n"
        // Stock LinuxCNC applies the tool length offset only with G43.
        let offset = setup.machine.id == "linuxcnc" ? "\nG43 H\(tool.number)" : ""
        let singleChange =
          setup.machine.change == .separateFiles
          ? ""
          : "G21\nG90\nG17\nG94\nG54\nG0 Z\(number(s.safeZ))\nM5\nM6 T\(tool.number)\(offset)\n"
        let name = stepFileName(stageIndex, stageStepFiles[stageIndex].count, tool.number)
        stageStepFiles[stageIndex].append(name)
        files.append(NCFile(name: name, code: header + singleChange + nc.gcode!))
        var body = [header]
        if lastTool != tool.number {
          body += ["G0 Z\(number(s.safeZ))", "M5", "M6 T\(tool.number)"]
          if setup.machine.id == "linuxcnc" { body.append("G43 H\(tool.number)") }
          lastTool = tool.number
        }
        body += nc.gcode!.components(separatedBy: "\n").filter { $0 != "M2" && !$0.isEmpty }
        bodies[stageIndex] += body
        lineCount += body.count
        try CalculationBudget.check(estimatedLines: Double(lineCount))
      }
      paths.append(path)
      let (minutes, length) = estimate(path)
      let summary = StepSummary(
        id: step.id, name: step.name, operation: step.operation, toolNumber: tool.number,
        toolName: tool.name, minutes: minutes, pathLength: length, contextNotes: contextNotes,
        savedMinutes: savedMinutes)
      summaries.append(summary)
      stageSummaries[stageIndex].append(summary)
    }
    // Every step program already ends with M5.
    func boundary(_ i: Int) -> [String] {
      guard multi else { return [] }
      let title = "(==== STAGE \(i + 1): \(stages[i].title) ====)"
      return i == 0 ? [title] : [title, "G0 Z\(number(safeZ))", "M5", JobStages.pauseComment]
    }
    let oneProgram = multi ? output == .combined : output != .perStep
    if oneProgram {
      files = [
        NCFile(
          name: JobStages.combinedName,
          code: carvera
            ? carveraProgram(
              setup.machine, safeZ: safeZ,
              stageSegments.enumerated().flatMap { i, list in
                list.enumerated().map { j, segment in
                  var segment = segment
                  if j == 0 { segment.banner = boundary(i) }
                  return segment
                }
              }, toolChanges: true)
            : (preamble + bodies.enumerated().flatMap { boundary($0) + $1 } + ["M2"])
              .joined(separator: "\n") + "\n")
      ]
    } else if multi && output == .perStage {
      files = stages.indices.map { i in
        NCFile(
          name: JobStages.stageFileName(i, stages[i]),
          code: carvera
            ? carveraProgram(
              setup.machine, safeZ: safeZ, stageSegments[i], toolChanges: true)
            : (preamble + bodies[i] + ["M2"]).joined(separator: "\n") + "\n")
      }
    } else {
      instructions.append(
        setup.machine.change == .separateFiles
          ? "Run the numbered files in order. Change and re-zero/calibrate the tool between files; GRBL receives no unsupported M6 commands."
          : "Run the numbered files in order. Each file starts with its own M6 tool change."
      )
    }
    if multi {
      instructions += JobStages.runInstructions(
        output: output, stages: stages, separateFiles: setup.machine.change == .separateFiles)
    }
    let programs = stages.indices.map { i in
      StageProgram(
        stage: stages[i],
        fileNames: oneProgram
          ? [JobStages.combinedName]
          : output == .perStage && multi ? [JobStages.stageFileName(i, stages[i])] : stageStepFiles[i],
        summaries: stageSummaries[i], startsWithPause: multi && oneProgram && i > 0)
    }
    return JobPackage(
      machiningBounds: Geometry.bounds(footprint),
      sourceFingerprint: try JobIntegrity.fingerprint(project: project, setup: setup, steps: steps),
      files: files, paths: paths, instructions: instructions,
      cuttingMinutes: summaries.reduce(0) { $0 + $1.minutes }, summaries: summaries,
      stages: programs)
  }
  /// Step files: `NN_Tn.nc`, prefixed with the stage number (`S2_01_T5.nc`) when there are several
  /// stages; the numbering restarts per stage.
  static func stepFileNameFormat(multi: Bool, stage: Int, index: Int, tool: Int) -> String {
    multi
      ? String(format: "S%d_%02d_T%d.nc", stage + 1, index + 1, tool)
      : String(format: "%02d_T%d.nc", index + 1, tool)
  }
  struct CarveraSegment {
    var header: [String]
    var tool: Cutter
    var diameter: Double
    var rpm: Int
    var motion: [String]
    /// Stage banner and pause comment, written before the step header in the combined program.
    var banner: [String] = []
  }
  /// Carvera firmware refuses M6 while the spindle runs, ignores M6 for the active tool and probes
  /// the new tool's length after the operator confirms. `G4 S` is seconds in Smoothieware whatever
  /// `grbl_mode` says (`G4 P` is not).
  static func carveraProgram(
    _ machine: MachineProfile, safeZ: Double, _ segments: [CarveraSegment], toolChanges: Bool
  ) -> String {
    let retract = "G0 Z\(number(safeZ))"
    var out = ["(Cupria - \(safeComment(machine.name)))", "G21", "G90", "G17", "G94", "G54", retract]
    var tool: Int?
    var rpm: Int?
    for segment in segments {
      out += segment.banner
      out += segment.header
      let t = segment.tool
      if toolChanges && t.number != tool {
        out += [
          retract, "M5",
          "(TOOL CHANGE: T\(t.number) \(safeComment(t.name)) - fit tool, confirm, controller measures length)",
          "M6 T\(t.number)",
        ]
        tool = t.number
        rpm = nil
      }
      // After the change: G-code import reads this diameter for the tool that follows.
      out.append("(Tool diameter \(number(segment.diameter)) mm)")
      if segment.rpm != rpm {
        out += ["M3 S\(segment.rpm)", "G4 S2"]
        rpm = segment.rpm
      }
      out += segment.motion
    }
    out += [retract, "M5", "M30"]
    return out.joined(separator: "\n") + "\n"
  }
  static func safeComment(_ text: String) -> String {
    String(
      text.unicodeScalars.filter {
        $0.value >= 32 && $0.value < 127 && !"();".unicodeScalars.contains($0)
      }
    ).prefix(120).description
  }
}

/// Stage ordering and the texts that explain the work between stages.
public enum JobStages {
  public static let combinedName = "00_complete_job.nc"
  public static let betweenStages =
    "Apply and cure the solder mask, refit the board with the same work zero, re-probe Z on the masked surface."
  static let pauseComment =
    "(PAUSE FOR SOLDER MASK: apply and cure the mask, leave the board where it is, then confirm the tool change)"
  public static let pauseConflictMessage =
    "Stage 2 starts with the same tool stage 1 ends with, so the controller would not pause for the solder mask. Use a different cutter for stage 2 or export one program per stage."
  /// Stage first, then the position in the list.
  public static func ordered(_ steps: [JobStep]) -> [JobStep] {
    let rank = { (s: JobStep) in JobStage.allCases.firstIndex(of: s.resolvedStage)! }
    return steps.enumerated().sorted {
      (rank($0.element), $0.offset) < (rank($1.element), $1.offset)
    }.map(\.element)
  }
  /// Stages that have at least one of these steps, in stage order.
  public static func present(_ steps: [JobStep]) -> [JobStage] {
    JobStage.allCases.filter { stage in steps.contains { $0.resolvedStage == stage } }
  }
  public static func stageFileName(_ index: Int, _ stage: JobStage) -> String {
    String(format: "%02d_%@.nc", index + 1, stage.fileSlug)
  }
  /// True when one program would run into the next stage without a tool change, so the controller
  /// would not pause. `steps` are the enabled steps.
  public static func pauseConflict(_ steps: [JobStep], tools: [Cutter]) -> Bool {
    let ordered = ordered(steps)
    func number(_ step: JobStep) -> Int? { tools.first { $0.id == step.toolID }?.number }
    for (a, b) in zip(ordered, ordered.dropFirst()) where a.resolvedStage != b.resolvedStage {
      if let x = number(a), x == number(b) { return true }
    }
    return false
  }
  /// How to run the files of a multi-stage job.
  public static func runInstructions(output: NCOutputMode, stages: [JobStage], separateFiles: Bool)
    -> [String]
  {
    guard stages.count > 1 else { return [] }
    switch output {
    case .combined:
      return [
        "Load \(combinedName) and start it once. At the stage boundary the controller asks for the next tool: apply and cure the solder mask now, leave the board where it is (same work zero), then fit the tool and confirm. Z is re-measured on the masked surface when the controller measures the tool."
      ]
    case .perStage:
      let names = stages.enumerated().map { stageFileName($0.offset, $0.element) }
      return ["Run \(names.joined(separator: ", then ")). Between stages: \(betweenStages)"]
    case .perStep:
      return [
        "Run the numbered files by stage: \(stages.enumerated().map { "S\($0.offset + 1) \($0.element.title)" }.joined(separator: ", then ")). Between stages: \(betweenStages)"
      ]
    }
  }
}
