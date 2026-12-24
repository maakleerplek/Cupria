import CopperCore
import Foundation

/// Everything that turns a board into a job. `plan` fills it from flags, `serve` from the page, so
/// both write the same program for the same settings.
struct JobRequest: Sendable {
  enum Source: Sendable {
    case profile(MachineName)
    case setup(FabricationSetup)
  }
  var source: Source
  /// With a setup: place the board 3 mm from the stock corner instead of at the setup's offset. A
  /// profile always does.
  var place = false
  /// Mirror the board, for its bottom side.
  var flip = false
  var options = PlanOptions()
  var stock: StockSize?
  var thickness: Double?
  var output: NCOutputMode?
  var retractHeight: Double?

  /// The imported board with its machine setup, as the app has it when "Plan all toolpaths" runs.
  func project(for set: BoardImport) throws -> Project {
    var project = Project()
    project.layers = set.layers
    project.adopt(set.board)
    if flip {
      let bounds = Geometry.bounds(project.machinedLayers.flatMap(\.displayContours))
      project.layers = try BoardLayout.flip(project.layers, axisX: (bounds.minX + bounds.maxX) / 2)
    }
    project = project.readyForPlanning()
    var chosen: FabricationSetup
    switch source {
    case .setup(let setup):
      chosen = setup
      // The retract height and engraving defaults live in the project, not in the setup file.
      if chosen.machine.id == MachineProfile.air.id { project = AirRecipe.apply(to: project) }
      if place { chosen.placeArtwork(project.machinedLayers) }
    case .profile(let machine):
      switch machine {
      case .air: project = AirRecipe.apply(to: project)
      case .carvera: project.fabrication?.machine = .carvera
      case .generic: project.fabrication?.machine = .generic
      case .linuxcnc: project.fabrication?.machine = .linuxCNC
      }
      chosen = project.fabrication!
      if machine == .air || machine == .carvera {
        chosen = try ToolLibrary.applyingMakeraPCB(to: chosen)
      }
      chosen.placeArtwork(project.machinedLayers)
    }
    if let stock {
      chosen.stockWidth = stock.width
      chosen.stockHeight = stock.height
    }
    if let thickness { chosen.thickness = thickness }
    if let output { chosen.output = output }
    if let retractHeight { project.machining.safeZ = retractHeight }
    project.fabrication = chosen
    return project
  }

  /// Plans, checks and builds the job without writing anything.
  func plan(_ set: BoardImport) throws -> PlannedJob {
    var (project, plan) = try PCBPlanner.plan(try project(for: set), options: options)
    if let side = options.copperSide { project.board?.copperSide = side }
    guard let setup = project.fabrication, let steps = project.jobSteps else {
      throw CAMError.invalid("The planner returned no job.")
    }
    let bottom = steps.contains { $0.planKey == "isolation:bottom" }
    if flip && !bottom {
      throw CAMError.invalid("--flip is for the bottom side, but this job machines the top copper.")
    }
    if bottom && !flip {
      plan.warnings.append(
        "Bottom copper without --flip: the board comes out MIRRORED unless the files were already mirrored.")
    }
    var gaps: [Contour] = []
    for step in steps where step.operation == .isolation {
      guard let layer = project.layers.first(where: { $0.id == step.layerID }),
        let tool = setup.tools.first(where: { $0.id == step.toolID })
      else { continue }
      let width = try tool.effectiveDiameter(depth: try step.resolvedDepth(setup))
      let joined = try CAM.unseparatedIslands(layer, diameter: width)
      if joined > 0 {
        gaps += try CAM.narrowGaps(layer, diameter: width)
        plan.warnings.append(
          "\(joined) copper island\(joined == 1 ? "" : "s") stay\(joined == 1 ? "s" : "") CONNECTED to a neighbour: the gap is narrower than the \(number(width, 2)) mm cut of \(tool.name). Widen the clearance in the design or use a finer cutter.")
      }
    }
    let issues = JobPreflight.evaluate(project).map { Issue(message: $0.message, blocking: $0.blocking) }
    guard !issues.contains(where: \.blocking) else { throw JobRefused(issues: issues) }
    let package = try JobBuilder.build(project: project, setup: setup, steps: steps)
    return PlannedJob(
      project: project, setup: setup, steps: steps, package: package, bottom: bottom, gaps: gaps,
      warnings: plan.warnings + issues.map(\.message), notes: plan.notes)
  }
}

struct PlannedJob: Sendable {
  var project: Project
  var setup: FabricationSetup
  var steps: [JobStep]
  var package: JobPackage
  var bottom: Bool
  /// Where the gap between two islands is narrower than the isolation cut, in board coordinates.
  var gaps: [Contour]
  var warnings: [String]
  var notes: [String]

  /// Writes the job folder; refuses an existing one.
  func write(to folder: URL) throws {
    try JobExport.write(package, project: project, setup: setup, steps: steps, to: folder)
  }
  func report(folder: String? = nil) -> JobReport {
    let b = package.machiningBounds
    return JobReport(
      folder: folder, machine: setup.machine.name, side: bottom ? "bottom" : "top",
      files: package.files.map(\.name),
      steps: package.summaries.map {
        .init(
          name: $0.name, operation: $0.operation.rawValue, toolNumber: $0.toolNumber,
          tool: $0.toolName, minutes: $0.minutes, skipped: $0.skipped, notes: $0.contextNotes)
      },
      toolSequence: package.toolSequence, cuttingMinutes: package.cuttingMinutes,
      cuttingBounds: .init(minX: b.minX, minY: b.minY, maxX: b.maxX, maxY: b.maxY),
      stockWidth: setup.stockWidth, stockHeight: setup.stockHeight, thickness: setup.thickness,
      retractHeight: project.machining.safeZ, warnings: warnings, notes: notes)
  }
}

struct JobReport: Encodable {
  struct Step: Encodable {
    var name: String
    var operation: String
    var toolNumber: Int
    var tool: String
    var minutes: Double
    var skipped: Bool
    var notes: [String]
  }
  struct Box: Encodable { var minX, minY, maxX, maxY: Double }
  var folder: String?
  var machine: String
  var side: String
  var files: [String]
  var steps: [Step]
  var toolSequence: [Int]
  var cuttingMinutes: Double
  var cuttingBounds: Box
  var stockWidth: Double
  var stockHeight: Double
  var thickness: Double
  var retractHeight: Double
  var warnings: [String]
  var notes: [String]
}
