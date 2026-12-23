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

  func run() throws {
    let folder = URL(fileURLWithPath: out)
    guard !FileManager.default.fileExists(atPath: folder.path) else {
      throw CAMError.invalid("\(out) already exists; existing output is never overwritten.")
    }
    if isatty(STDERR_FILENO) == 1 {
      Output.message("Planning; a large board can take a few minutes.")
    }
    let source: JobRequest.Source =
      if let setup { .setup(try Self.read(setup)) } else { .profile(machine!) }
    var request = JobRequest(source: source, place: place, flip: flip)
    request.options.copperSide = side
    request.options.clearing = clearing
    request.options.holes = holes
    request.options.tabs = tabs
    request.options.maskStage = mask
    request.stock = stock
    request.thickness = thickness
    request.output = outputMode?.engine
    let job = try request.plan(try board.load())
    try job.write(to: folder)
    let report = job.report(folder: out)
    if output.json { try Output.json(report) } else { show(report) }
    report.warnings.forEach { Output.message("Warning: \($0)") }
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
  static func describe(_ error: Error) -> String {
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

  private func show(_ r: JobReport) {
    print("Wrote \(out): \(r.files.joined(separator: ", "))")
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
