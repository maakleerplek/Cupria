import Foundation

public enum JobOperation: String, Codable, CaseIterable, Sendable {
  case isolation, clearing, drilling, holeMilling, cutout, preparedPaths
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
  public init(
    id: UUID, name: String, operation: JobOperation, toolNumber: Int, toolName: String,
    minutes: Double, pathLength: Double
  ) {
    self.id = id
    self.name = name
    self.operation = operation
    self.toolNumber = toolNumber
    self.toolName = toolName
    self.minutes = minutes
    self.pathLength = pathLength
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
  /// Tool numbers in run order, consecutive repeats collapsed.
  public var toolSequence: [Int] {
    summaries.map(\.toolNumber).reduce(into: []) { if $0.last != $1 { $0.append($1) } }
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
    let active = steps.filter(\.enabled)
    guard !active.isEmpty, active.count <= 100 else {
      throw CAMError.invalid("Add between 1 and 100 enabled job steps.")
    }
    if let cut = active.firstIndex(where: { $0.operation == .cutout }), cut != active.count - 1 {
      throw CAMError.invalid("Move board cutout to the final step so the board stays held.")
    }
    guard !setup.controllerLeveling || setup.machine.controllerLeveling else {
      throw CAMError.invalid("This profile does not declare controller leveling support.")
    }
    let output = setup.resolvedOutput
    guard output == .perStep || setup.machine.change != .separateFiles else {
      throw CAMError.invalid("This machine has no M6 tool changes; export one file per step.")
    }
    var files: [NCFile] = []
    var paths: [Layer] = []
    var summaries: [StepSummary] = []
    var combined = [
      "(Cupria ordered PCB job)", "G21", "G90", "G17", "G94", "G54", "G0 Z\(number(safeZ))", "M5",
    ]
    var footprint: [Contour] = []
    var lastTool: Int?
    var segments: [CarveraSegment] = []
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
      try CalculationBudget.check(estimatedLines: Double(combined.count))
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
      }
      var s = try tool.settings(depth: try step.resolvedDepth(setup), safeZ: safeZ)
      s.post = setup.machine.id == "linuxcnc" ? .linuxCNC : .grbl
      let options = step.options ?? JobOptions()
      try options.apply(to: &s)
      guard tool.rpm <= setup.machine.maxRPM, tool.feed <= setup.machine.maxFeed,
        tool.plunge <= setup.machine.maxFeed
      else { throw CAMError.invalid("\(tool.name) exceeds configured spindle/feed limits.") }
      var path: Layer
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
        path = try CopperClearing.paths(copper: layer, outline: outline, settings: s)
      case .drilling:
        guard tool.kind == .drill else {
          throw CAMError.invalid("Assign a drill to drilling operations.")
        }
        path = layer
      case .holeMilling: path = try CAM.millDrills(layer, settings: s)
      case .cutout: path = try BoardOutline.cutout(layer, settings: s, tabs: options.tabs)
      case .preparedPaths:
        guard layer.kind == .toolpath || layer.kind == .geometry else {
          throw CAMError.invalid("Prepared paths requires a toolpath/geometry layer.")
        }
        path = layer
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
        segments.append(segment)
        files.append(
          NCFile(
            name: String(format: "%02d_T%d.nc", index + 1, tool.number),
            code: carveraProgram(
              setup.machine, safeZ: safeZ, [segment],
              toolChanges: setup.machine.change != .separateFiles)))
        try CalculationBudget.check(
          estimatedLines: Double(segments.reduce(0) { $0 + $1.motion.count }))
      } else {
        let header =
          "(Step \(index+1): \(safeComment(step.name)))\n(T\(tool.number): \(safeComment(tool.name)))\n"
        // Stock LinuxCNC applies the tool length offset only with G43.
        let offset = setup.machine.id == "linuxcnc" ? "\nG43 H\(tool.number)" : ""
        let singleChange =
          setup.machine.change == .separateFiles
          ? ""
          : "G21\nG90\nG17\nG94\nG54\nG0 Z\(number(s.safeZ))\nM5\nM6 T\(tool.number)\(offset)\n"
        files.append(
          NCFile(
            name: String(format: "%02d_T%d.nc", index + 1, tool.number),
            code: header + singleChange + nc.gcode!))
        combined.append(header)
        if lastTool != tool.number {
          combined += ["G0 Z\(number(s.safeZ))", "M5", "M6 T\(tool.number)"]
          if setup.machine.id == "linuxcnc" { combined.append("G43 H\(tool.number)") }
          lastTool = tool.number
        }
        combined += nc.gcode!.components(separatedBy: "\n").filter { $0 != "M2" && !$0.isEmpty }
        try CalculationBudget.check(estimatedLines: Double(combined.count))
      }
      paths.append(path)
      // Mirrors CAM.gcode G1 moves: each pass plunges from safe Z at plunge feed (once per hole or path).
      let plunges = CAM.passDepths(s).reduce(0.0) { $0 + s.safeZ - $1 }
      let passes = Double(passCount(depth: s.depth, stepDown: s.stepDown))
      let starts = Double(path.kind == .drill ? path.drills.count : path.contours.filter { !$0.points.isEmpty }.count)
      let lateral = path.pathLength * passes
      summaries.append(
        StepSummary(
          id: step.id, name: step.name, operation: step.operation, toolNumber: tool.number,
          toolName: tool.name, minutes: lateral / s.feed + starts * plunges / s.plunge,
          pathLength: lateral + starts * plunges))
    }
    // Every step program already ends with M5.
    combined.append("M2")
    if output == .combined {
      files = [
        NCFile(
          name: "00_complete_job.nc",
          code: carvera
            ? carveraProgram(setup.machine, safeZ: safeZ, segments, toolChanges: true)
            : combined.joined(separator: "\n") + "\n")
      ]
    } else {
      instructions.append(
        setup.machine.change == .separateFiles
          ? "Run the numbered files in order. Change and re-zero/calibrate the tool between files; GRBL receives no unsupported M6 commands."
          : "Run the numbered files in order. Each file starts with its own M6 tool change."
      )
    }
    return JobPackage(
      machiningBounds: Geometry.bounds(footprint),
      sourceFingerprint: try JobIntegrity.fingerprint(project: project, setup: setup, steps: steps),
      files: files, paths: paths, instructions: instructions,
      cuttingMinutes: summaries.reduce(0) { $0 + $1.minutes }, summaries: summaries)
  }
  struct CarveraSegment {
    var header: [String]
    var tool: Cutter
    var diameter: Double
    var rpm: Int
    var motion: [String]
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
