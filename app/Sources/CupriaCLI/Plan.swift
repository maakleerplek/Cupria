import ArgumentParser
import CopperCore
import Foundation

enum MachineName: String, CaseIterable, ExpressibleByArgument {
  case air = "carvera-air"
  case carvera, generic, linuxcnc
}
enum OutputMode: String, CaseIterable, ExpressibleByArgument {
  case combined
  case perStage = "per-stage"
  case perStep = "per-step"
  var engine: NCOutputMode {
    switch self {
    case .combined: .combined
    case .perStage: .perStage
    case .perStep: .perStep
    }
  }
}
extension BoardSide: ExpressibleByArgument {}
extension HoleStrategy: ExpressibleByArgument {}
/// "150x100", in millimetres.
struct StockSize: ExpressibleByArgument {
  var width: Double
  var height: Double
  init?(argument: String) {
    let parts = argument.lowercased().split(separator: "x", omittingEmptySubsequences: false)
    guard parts.count == 2, let w = Double(parts[0]), let h = Double(parts[1]), w.isFinite,
      h.isFinite, w > 0, h > 0
    else { return nil }
    width = w
    height = h
  }
}

struct Plan: JSONCommand {
  static let configuration = CommandConfiguration(
    abstract: "Plan the complete job for a board and write it to a new folder.",
    discussion: """
      Machine and tools come from a built-in profile (--machine) or from the machine-and-tools.json \
      of an earlier job (--setup). Review SETUP.txt and the toolpaths before running anything.
      """)
  @OptionGroup var board: BoardFiles
  @Option(help: "Built-in machine profile and its starting recipe.") var machine: MachineName?
  @Option(help: "Use the machine and tools of this machine-and-tools.json.", completion: .file())
  var setup: String?
  @Option(name: [.short, .long], help: "New job folder; an existing one is never overwritten.")
  var out: String

  @Option(help: "Copper side to machine (default: the board's own).") var side: BoardSide?
  @Flag(
    help: """
      Mirror the board for machining its bottom side. Gerber files show the bottom as seen through \
      the board from above.
      """)
  var flip = false
  @Flag(inversion: .prefixedNo, help: "Clear the copper that is left between the tracks.")
  var clearing = true
  @Option(help: "How to make holes; auto follows the machine setup.") var holes: HoleStrategy = .auto
  @Option(help: "Holding tabs in the board outline.") var tabs = PlanOptions().tabs
  @Flag(
    inversion: .prefixedNo,
    help: "Open the solder mask in a second stage (default: when the board has a mask layer).")
  var mask: Bool?
  @Option(help: "One program, one per stage or one per step (default: what the machine supports).")
  var outputMode: OutputMode?
  @Option(help: "Stock size in mm, such as 150x100.") var stock: StockSize?
  @Option(help: "Measured stock thickness in mm (default: the board's, or the setup file's).")
  var thickness: Double?
  @Flag(help: "With --setup: place the board 3 mm from the stock corner, not at the file's offset.")
  var place = false
  @OptionGroup var output: OutputOptions

  func validate() throws {
    guard (machine == nil) != (setup == nil) else {
      throw ValidationError("Give either --machine or --setup.")
    }
    if let thickness, !(thickness.isFinite && thickness > 0 && thickness <= 100) {
      throw ValidationError("--thickness must be between 0 and 100 mm.")
    }
    guard (0...100).contains(tabs) else { throw ValidationError("--tabs must be 0 to 100.") }
  }

  struct Report: Encodable {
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
    var folder: String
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

  func run() throws {
    let folder = URL(fileURLWithPath: out)
    guard !FileManager.default.fileExists(atPath: folder.path) else {
      throw CAMError.invalid("\(out) already exists; existing output is never overwritten.")
    }
    if isatty(STDERR_FILENO) == 1 {
      Output.message("Planning; a large board can take a few minutes.")
    }
    var options = PlanOptions()
    options.copperSide = side
    options.clearing = clearing
    options.holes = holes
    options.tabs = tabs
    options.maskStage = mask
    var (project, plan) = try PCBPlanner.plan(try prepared(), options: options)
    if let side { project.board?.copperSide = side }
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
    for step in steps where step.operation == .isolation {
      guard let layer = project.layers.first(where: { $0.id == step.layerID }),
        let tool = setup.tools.first(where: { $0.id == step.toolID })
      else { continue }
      let width = try tool.effectiveDiameter(depth: try step.resolvedDepth(setup))
      let joined = try CAM.unseparatedIslands(layer, diameter: width)
      if joined > 0 {
        plan.warnings.append(
          "\(joined) copper island\(joined == 1 ? "" : "s") stay\(joined == 1 ? "s" : "") CONNECTED to a neighbour: the gap is narrower than the \(number(width, 2)) mm cut of \(tool.name). Widen the clearance in the design or use a finer cutter.")
      }
    }
    let issues = JobPreflight.evaluate(project).map { Issue(message: $0.message, blocking: $0.blocking) }
    guard !issues.contains(where: \.blocking) else { throw JobRefused(issues: issues) }
    let package = try JobBuilder.build(project: project, setup: setup, steps: steps)
    try JobExport.write(package, project: project, setup: setup, steps: steps, to: folder)
    let b = package.machiningBounds
    let report = Report(
      folder: out, machine: setup.machine.name, side: bottom ? "bottom" : "top",
      files: package.files.map(\.name),
      steps: package.summaries.map {
        .init(
          name: $0.name, operation: $0.operation.rawValue, toolNumber: $0.toolNumber,
          tool: $0.toolName, minutes: $0.minutes, skipped: $0.skipped, notes: $0.contextNotes)
      },
      toolSequence: package.toolSequence, cuttingMinutes: package.cuttingMinutes,
      cuttingBounds: .init(minX: b.minX, minY: b.minY, maxX: b.maxX, maxY: b.maxY),
      stockWidth: setup.stockWidth, stockHeight: setup.stockHeight, thickness: setup.thickness,
      retractHeight: project.machining.safeZ, warnings: plan.warnings + issues.map(\.message),
      notes: plan.notes)
    if output.json { try Output.json(report) } else { show(report) }
    report.warnings.forEach { Output.message("Warning: \($0)") }
  }

  /// The imported board with its machine setup, as the app has it when "Plan all toolpaths" runs.
  private func prepared() throws -> Project {
    let set = try board.load()
    var project = Project()
    project.layers = set.layers
    project.adopt(set.board)
    if flip {
      let outline = Geometry.bounds(project.machinedLayers.flatMap(\.displayContours))
      project.layers = try BoardLayout.flip(
        project.layers, axisX: (outline.minX + outline.maxX) / 2)
    }
    project = project.readyForPlanning()
    var chosen: FabricationSetup
    if let setup {
      chosen = try Self.read(setup)
      // The retract height and engraving defaults live in the project, not in the setup file.
      if chosen.machine.id == MachineProfile.air.id { project = AirRecipe.apply(to: project) }
      if place { chosen.placeArtwork(project.machinedLayers) }
    } else {
      switch machine! {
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
    if let outputMode { chosen.output = outputMode.engine }
    project.fabrication = chosen
    return project
  }

  private static func read(_ path: String) throws -> FabricationSetup {
    let data: Data
    do { data = try Data(contentsOf: URL(fileURLWithPath: path)) } catch {
      throw CAMError.invalid("Cannot read the setup file \(path).")
    }
    do { return try JSONDecoder().decode(FabricationSetup.self, from: data) } catch {
      throw CAMError.invalid("\(path) is not a machine-and-tools.json: \(describe(error))")
    }
  }
  /// Names the field, so that a hand-edited file can be fixed.
  private static func describe(_ error: Error) -> String {
    func place(_ path: [CodingKey]) -> String {
      path.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
    }
    switch error as? DecodingError {
    case .keyNotFound(let key, let context): return "\(place(context.codingPath + [key])) is missing."
    case .typeMismatch(_, let context), .valueNotFound(_, let context):
      return "\(place(context.codingPath)) has the wrong type."
    case .dataCorrupted(let context):
      return context.codingPath.isEmpty
        ? "it is not valid JSON." : "\(place(context.codingPath)) has an invalid value."
    default: return error.localizedDescription
    }
  }

  private func show(_ r: Report) {
    print("Wrote \(r.folder): \(r.files.joined(separator: ", "))")
    print("Machine: \(r.machine) · \(r.side) copper")
    print(
      "Stock: \(number(r.stockWidth, 2)) × \(number(r.stockHeight, 2)) × \(number(r.thickness, 2)) mm · retract \(number(r.retractHeight, 2)) mm")
    print(
      "Cuts within: X\(number(r.cuttingBounds.minX, 2))…\(number(r.cuttingBounds.maxX, 2)) Y\(number(r.cuttingBounds.minY, 2))…\(number(r.cuttingBounds.maxY, 2)) mm")
    print("Steps:")
    for (i, s) in r.steps.enumerated() {
      print(
        "  \(i + 1). \(s.name) · T\(s.toolNumber) \(s.tool) · "
          + (s.skipped ? "skipped" : "\(number(s.minutes, 1)) min"))
      s.notes.forEach { print("     \($0)") }
    }
    print("Cutting time: about \(number(r.cuttingMinutes, 0)) min, without travel, probing and tool changes")
    r.notes.forEach { print("Note: \($0)") }
  }
}
