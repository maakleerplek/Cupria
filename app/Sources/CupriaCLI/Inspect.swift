import ArgumentParser
import CopperCore
import Foundation

struct BoardFiles: ParsableArguments {
  @Argument(
    help: "A fabrication-output folder, a zip, or Gerber/Excellon files.", completion: .file())
  var files: [String]
  func load() throws -> BoardImport {
    try BoardSetImporter.load(files.map { URL(fileURLWithPath: $0) })
  }
}

struct Inspect: JSONCommand {
  static let configuration = CommandConfiguration(
    abstract: "Show the layers, roles, size, thickness and holes of a board.")
  @OptionGroup var board: BoardFiles
  @OptionGroup var output: OutputOptions

  struct Report: Encodable {
    struct LayerEntry: Encodable {
      var file: String?
      var name: String
      var role: String
      var roleSource: String
    }
    struct Hole: Encodable {
      var diameter: Double
      var plated: Bool?
      var count: Int
      var slots: Int
    }
    var name: String
    var producer: String?
    var width: Double?
    var height: Double?
    var thickness: Double?
    var copperSide: String
    var layers: [LayerEntry]
    var holes: [Hole]
    var ignoredFiles: [String]
  }

  func run() throws {
    let report = try Self.report(try board.load())
    if output.json { try Output.json(report) } else { show(report) }
  }
  static func report(_ set: BoardImport) throws -> Report {
    var project = Project()
    project.layers = set.layers
    project.adopt(set.board)
    guard let summary = BoardSummary.make(project) else {
      throw CAMError.invalid("No board was recognised.")
    }
    return Report(
      name: summary.name, producer: set.board.producer, width: summary.size?.x,
      height: summary.size?.y, thickness: summary.thickness,
      copperSide: summary.copperSide.rawValue,
      layers: summary.layers.map {
        .init(file: set.fileNames[$0.id], name: $0.name, role: $0.role.rawValue, roleSource: $0.source)
      },
      holes: summary.holes.map {
        .init(diameter: $0.diameter, plated: $0.plated, count: $0.count, slots: $0.slots)
      }, ignoredFiles: summary.ignoredFiles)
  }

  private func show(_ r: Report) {
    print("Board: \(r.name)" + (r.producer.map { " (\($0))" } ?? ""))
    if let w = r.width, let h = r.height { print("Size: \(number(w, 2)) × \(number(h, 2)) mm") }
    print("Thickness: " + (r.thickness.map { "\(number($0, 2)) mm" } ?? "not in the files"))
    print("Side to machine: \(r.copperSide)")
    print("Layers:")
    let width = r.layers.map { ($0.file ?? $0.name).count }.max() ?? 0
    for l in r.layers {
      let file = l.file ?? l.name
      print("  \(file)\(String(repeating: " ", count: width - file.count))  \(l.role)")
    }
    if !r.holes.isEmpty { print("Holes:") }
    for h in r.holes {
      let plating = h.plated.map { $0 ? "plated" : "non-plated" } ?? "plating unknown"
      let parts = [
        h.count > 0 ? "\(h.count) round" : nil, h.slots > 0 ? "\(h.slots) slots" : nil,
      ].compactMap { $0 }
      print("  Ø\(number(h.diameter, 3)) mm  \(plating)  \(parts.joined(separator: ", "))")
    }
    if !r.ignoredFiles.isEmpty { print("Ignored: \(r.ignoredFiles.joined(separator: ", "))") }
  }
}
