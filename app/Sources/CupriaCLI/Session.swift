import CopperCore
import Foundation

/// The board and job of the running interface: one of each, in memory.
actor Session {
  enum PlanState {
    case idle
    case running(since: Date)
    case done(PlannedJob)
    case failed(String, [Issue])
  }
  private(set) var board: BoardImport?
  private(set) var state = PlanState.idle
  private var task: Task<Void, Never>?
  /// Tells a plan that was replaced or cancelled from the current one.
  private var generation = 0

  func open(_ set: BoardImport) {
    cancel()
    board = set
  }
  func cancel() {
    task?.cancel()
    task = nil
    generation += 1
    state = .idle
  }
  func plan(_ request: JobRequest) throws {
    guard let board else { throw CAMError.invalid("Open a board first.") }
    cancel()
    let current = generation
    state = .running(since: Date())
    task = Task.detached(priority: .userInitiated) {
      let result: PlanState
      do { result = .done(try request.plan(board)) } catch is CancellationError { return } catch {
        result = .failed(error.localizedDescription, (error as? JobRefused)?.issues ?? [])
      }
      await self.finish(result, generation: current)
    }
  }
  private func finish(_ result: PlanState, generation: Int) {
    guard generation == self.generation else { return }
    state = result
    task = nil
  }
  func job() throws -> PlannedJob {
    guard case .done(let job) = state else { throw CAMError.invalid("There is no planned job.") }
    return job
  }
}

// MARK: What the page receives

struct ArtworkView: Encodable {
  struct Hole: Encodable {
    var x, y, d: Double
    var ex, ey: Double?
  }
  var name: String
  var role: String
  /// Each contour as x, y, x, y…
  var closed: [[Double]] = []
  var open: [[Double]] = []
  var holes: [Hole] = []

  static func round(_ v: Double) -> Double { (v * 10000).rounded() / 10000 }
  static func flat(_ c: Contour, _ offset: Point) -> [Double] {
    c.points.flatMap { [round($0.x + offset.x), round($0.y + offset.y)] }
  }
  init(_ layer: Layer, offset: Point) {
    name = layer.name
    role = PCBRole.inferred(for: layer).rawValue
    if layer.kind == .drill {
      holes = layer.drills.map {
        Hole(
          x: Self.round($0.position.x + offset.x), y: Self.round($0.position.y + offset.y),
          d: $0.diameter, ex: $0.end.map { Self.round($0.x + offset.x) },
          ey: $0.end.map { Self.round($0.y + offset.y) })
      }
    } else {
      closed = layer.contours.filter(\.closed).map { Self.flat($0, offset) }
      open = layer.contours.filter { !$0.closed }.map { Self.flat($0, offset) }
    }
  }
  static func views(_ project: Project, offset: Point) -> [ArtworkView] {
    project.layers.filter {
      $0.generatedForJob != true
        && ![.auxiliary, .silkscreen].contains(PCBRole.inferred(for: $0))
    }.map { ArtworkView($0, offset: offset) }
  }
}
struct BoardView: Encodable {
  var summary: Inspect.Report
  var artwork: [ArtworkView]
  init(_ set: BoardImport) throws {
    summary = try Inspect.report(set)
    var project = Project()
    project.layers = set.layers
    let bounds = Geometry.bounds(project.machinedLayers.flatMap(\.displayContours))
    artwork = ArtworkView.views(project, offset: Point(3 - bounds.minX, 3 - bounds.minY))
  }
}
struct SetupView: Encodable {
  var setup: FabricationSetup
  var retractHeight: Double
}
struct PlanView: Encodable {
  struct Cut: Encodable {
    var diameter: Double
    var toolKind: String
  }
  var state: String
  var seconds: Double?
  var error: String?
  var issues: [Issue]?
  var report: JobReport?
  /// Per step of the report: the width of its cut.
  var cuts: [Cut]?
  /// The board as it lies on the stock: mirrored and moved like the toolpaths.
  var artwork: [ArtworkView]?
  var gaps: [[Double]]?
  var maxFeed: Double?

  init(_ value: Session.PlanState) {
    switch value {
    case .idle: state = "idle"
    case .running(let since):
      state = "running"
      seconds = Date().timeIntervalSince(since)
    case .failed(let message, let found):
      state = "failed"
      error = message
      issues = found
    case .done(let job):
      state = "done"
      report = job.report()
      cuts = job.package.summaries.map { summary in
        guard let step = job.steps.first(where: { $0.id == summary.id }),
          let tool = job.setup.tools.first(where: { $0.id == step.toolID }),
          let depth = try? step.resolvedDepth(job.setup),
          let width = try? tool.effectiveDiameter(depth: depth)
        else { return Cut(diameter: 0, toolKind: "") }
        return Cut(diameter: width, toolKind: tool.kind.rawValue)
      }
      artwork = ArtworkView.views(job.project, offset: job.setup.origin)
      gaps = job.gaps.map { ArtworkView.flat($0, job.setup.origin) }
      maxFeed = job.setup.machine.maxFeed
    }
  }
}
struct PlanBody: Decodable {
  var setup: FabricationSetup
  var retractHeight: Double
  var side: BoardSide?
  var flip: Bool
  var clearing: Bool
  var holes: HoleStrategy
  var tabs: Int
  var mask: Bool?
  func request() throws -> JobRequest {
    guard (0...100).contains(tabs) else { throw CAMError.invalid("Use 0–100 holding tabs.") }
    var request = JobRequest(source: .setup(setup), place: true, flip: flip)
    request.retractHeight = retractHeight
    request.options.copperSide = side
    request.options.clearing = clearing
    request.options.holes = holes
    request.options.tabs = tabs
    request.options.maskStage = mask
    return request
  }
}
struct UploadBody: Decodable {
  struct File: Decodable {
    var name: String
    var data: Data
  }
  var files: [File]
  /// Imports through a temporary folder, because zips are unpacked by path. Names lose any folder.
  func load() throws -> BoardImport {
    guard !files.isEmpty else { throw CAMError.invalid("No files were sent.") }
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("cupria-upload-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    var urls: [URL] = []
    for file in files {
      let name = file.name.split(whereSeparator: { "/\\".contains($0) }).last.map(String.init) ?? ""
      guard !name.isEmpty, name != ".", name != "..", !name.contains("\0") else {
        throw CAMError.invalid("A file has no usable name.")
      }
      let url = folder.appendingPathComponent(name)
      guard !urls.contains(url) else {
        throw CAMError.invalid("Two files are named \(name). Choose the output of one board.")
      }
      try file.data.write(to: url)
      urls.append(url)
    }
    return try BoardSetImporter.load(urls)
  }
}
