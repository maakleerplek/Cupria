import ArgumentParser
import CopperCore
import Foundation
#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif
import HTTPTypes
import Hummingbird

struct Serve: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Plan, check and export a job in the browser.",
    discussion: "Runs on this computer only; stop it with Ctrl-C.")
  @Argument(help: "Board to open: a folder, a zip or Gerber/Excellon files.", completion: .file())
  var files: [String] = []
  // Copper-63, atomic number 29: easy to recognise, unassigned, and below the ports systems hand out.
  @Option(help: "Port on 127.0.0.1.") var port = 29063
  @Flag(inversion: .prefixedNo, help: "Open the browser.") var open = true

  @Flag(
    help: """
      Run as a desktop application: reuse a running Cupria, and stop when its last page in the \
      browser is closed.
      """)
  var app = false

  func validate() throws {
    guard (1...65535).contains(port) else { throw ValidationError("--port must be 1 to 65535.") }
  }
  func run() async throws {
    var port = port
    if app {
      // Settings are kept per address, so prefer the same port; step aside for another program.
      let candidates = Array(port..<min(port + 10, 65536))
      let occupants = await withTaskGroup(of: (Int, Occupant).self) { group in
        for candidate in candidates { group.addTask { (candidate, await Self.probe(candidate)) } }
        return await group.reduce(into: [Int: Occupant]()) { $0[$1.0] = $1.1 }
      }
      // It may run on a later port than the first free one, if another program has stopped since.
      if let running = candidates.first(where: { occupants[$0] == .cupria }) {
        if open { Self.openBrowser("http://127.0.0.1:\(running)/") }
        return
      }
      guard let free = candidates.first(where: { occupants[$0] == .nothing }) else { throw CAMError.invalid("Ports \(port) to \(port + 9) are all in use.") }
      port = free
    }
    let presence = app ? Presence() : nil
    let session = Session()
    if !files.isEmpty {
      await session.open(try BoardSetImporter.load(files.map { URL(fileURLWithPath: $0) }))
    }
    let address = "http://127.0.0.1:\(port)/"
    let opens = open
    var server = Application(
      router: Self.router(session, port: port, presence: presence),
      configuration: .init(address: .hostname("127.0.0.1", port: port), serverName: "Cupria"),
      onServerRunning: { _ in
        Output.message("Cupria is running at \(address) (Ctrl-C stops it)")
        if opens { Self.openBrowser(address) }
        await presence?.expectPage()
      })
    server.logger.logLevel = .error
    // An open page keeps a request running, which a graceful shutdown would wait for.
    do {
      try await app
        ? server.runService(gracefulShutdownSignals: []) : server.runService()
    } catch {
      if "\(error)".contains("in use") {
        throw CAMError.invalid("Port \(port) is in use. Is Cupria already running? Else choose another --port.")
      }
      throw error
    }
  }
  enum Occupant { case nothing, cupria, other }
  /// What answers on a port of this computer.
  static func probe(_ port: Int) async -> Occupant {
    var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/api/plan")!)
    request.timeoutInterval = 2
    do {
      let (_, response) = try await URLSession.shared.data(for: request)
      let name = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Server")
      return name == "Cupria" ? .cupria : .other
    } catch let error as URLError where error.code == .cannotConnectToHost {
      return .nothing
    } catch { return .other }
  }
  private static func openBrowser(_ address: String) {
    #if os(macOS)
      let opener = "/usr/bin/open"
    #else
      let opener = "/usr/bin/xdg-open"
    #endif
    guard FileManager.default.isExecutableFile(atPath: opener) else { return }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: opener)
    process.arguments = [address]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try? process.run()
  }

  static func router(_ session: Session, port: Int, presence: Presence?) -> Router<
    BasicRequestContext
  > {
    let router = Router()
    router.add(middleware: LocalOnly(port: port))
    func asset(_ path: RouterPath, _ bytes: [UInt8], _ type: String) {
      router.get(path) { _, _ in reply(Data(bytes), type) }
    }
    asset("/", PackageResources.index_html, "text/html; charset=utf-8")
    asset("/gcode.js", PackageResources.gcode_js, "text/javascript; charset=utf-8")
    asset("/app.js", PackageResources.app_js, "text/javascript; charset=utf-8")
    asset("/style.css", PackageResources.style_css, "text/css; charset=utf-8")

    asset("/icon.png", PackageResources.icon_png, "image/png")
    router.get("/api/alive") { _, _ in
      guard let presence else { return Response(status: .noContent) }
      return Response(
        status: .ok, headers: [.contentType: "text/plain", .cacheControl: "no-store"],
        body: .init { writer in
          await presence.enter()
          // Writing fails once the page is gone.
          do {
            while true {
              try await writer.write(ByteBuffer(string: "."))
              try await Task.sleep(for: .seconds(1))
            }
          } catch { await presence.leave() }
        })
    }

    router.get("/api/board") { _, _ in
      try await answer { try await session.board.map(BoardView.init) }
    }
    router.post("/api/board") { request, _ in
      try await answer {
        let body = try await decode(UploadBody.self, request, limit: 400_000_000)
        let set = try await Task.detached { try body.load() }.value
        let view = try BoardView(set)
        await session.open(set)
        return view
      }
    }
    router.post("/api/board/example") { _, _ in
      try await answer {
        let set = try BoardSetImporter.load(files: try ExampleBoard.files(), name: "LED badge")
        await session.open(set)
        return try BoardView(set)
      }
    }
    router.get("/api/setup") { request, _ in
      try await answer {
        guard
          let machine = MachineName(rawValue: String(request.uri.queryParameters["machine"] ?? ""))
        else { throw CAMError.invalid("Unknown machine.") }
        let board = await session.board ?? BoardImport(layers: [], board: BoardInfo())
        let project = try JobRequest(source: .profile(machine)).project(for: board)
        return SetupView(setup: project.fabrication!, retractHeight: project.machining.safeZ)
      }
    }
    router.post("/api/plan") { request, _ in
      try await answer {
        try await session.plan(try await decode(PlanBody.self, request, limit: 1_000_000).request())
        return PlanView(await session.state)
      }
    }
    router.get("/api/plan") { _, _ in try await answer { PlanView(await session.state) } }
    router.delete("/api/plan") { _, _ in
      await session.cancel()
      return try await answer { PlanView(await session.state) }
    }
    router.get("/api/job/program/:index") { _, context in
      do {
        let files = try await session.job().package.files
        guard let index = context.parameters.get("index", as: Int.self), files.indices.contains(index)
        else { throw CAMError.invalid("No such program.") }
        return reply(Data(files[index].code.utf8), "text/plain; charset=utf-8")
      } catch { return try failure(error) }
    }
    router.get("/api/job/setup-sheet") { _, _ in
      do {
        let job = try await session.job()
        let sheet = JobExport.setupSheet(
          job.package, project: job.project, setup: job.setup, steps: job.steps)
        return reply(Data(sheet.utf8), "text/plain; charset=utf-8")
      } catch { return try failure(error) }
    }
    router.get("/api/job/zip") { _, _ in
      do {
        let job = try await session.job()
        return reply(try await Task.detached { try zip(job) }.value, "application/zip")
      } catch { return try failure(error) }
    }
    return router
  }

  static func folderName(_ title: String) -> String {
    let safe = title.unicodeScalars.map { scalar -> Character in
      CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII || "-_".unicodeScalars.contains(scalar)
        ? Character(scalar) : "-"
    }
    return String(safe.prefix(60)) + "-job"
  }
  /// The same folder as `plan --out`, zipped.
  static func zip(_ job: PlannedJob) throws -> Data {
    guard let tool = ["/usr/bin/zip", "/bin/zip"].first(where: FileManager.default.isExecutableFile)
    else { throw CAMError.invalid("The zip program is not installed. Download the program file instead.") }
    let scratch = FileManager.default.temporaryDirectory
      .appendingPathComponent("cupria-zip-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: scratch) }
    let name = folderName(job.project.title)
    try job.write(to: scratch.appendingPathComponent(name))
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = ["-q", "-r", "job.zip", name]
    process.currentDirectoryURL = scratch
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw CAMError.invalid("The job could not be zipped.") }
    return try Data(contentsOf: scratch.appendingPathComponent("job.zip"))
  }

  // MARK: Requests and replies

  static func decode<T: Decodable>(_ type: T.Type, _ request: Request, limit: Int) async throws -> T {
    let buffer = try await request.body.collect(upTo: limit)
    do { return try JSONDecoder().decode(type, from: Data(buffer.readableBytesView)) } catch {
      throw CAMError.invalid("The request could not be read: \(Plan.describe(error))")
    }
  }
  static func answer<T: Encodable>(_ work: () async throws -> T) async throws -> Response {
    do { return reply(try JSONEncoder().encode(try await work()), "application/json") } catch {
      return try failure(error)
    }
  }
  static func failure(_ error: Error) throws -> Response {
    let issues = (error as? JobRefused)?.issues ?? []
    return reply(
      try JSONEncoder().encode(Failure(error: error.localizedDescription, issues: issues)),
      "application/json", status: .badRequest)
  }
  static func reply(_ data: Data, _ type: String, status: HTTPResponse.Status = .ok) -> Response {
    Response(
      status: status, headers: [.contentType: type, .cacheControl: "no-store"],
      body: .init(byteBuffer: ByteBuffer(bytes: data)))
  }
}

/// Counts the open pages of the desktop application and ends it after the last one.
actor Presence {
  private var pages = 0
  private var generation = 0
  func enter() {
    pages += 1
    generation += 1
  }
  func leave() {
    pages -= 1
    // A reload comes back within this time.
    if pages == 0 { stop(after: .seconds(4)) }
  }
  /// No page came at all, for example because the browser could not start.
  func expectPage() { if pages == 0 { stop(after: .seconds(120)) } }
  private func stop(after delay: Duration) {
    generation += 1
    let waiting = generation
    Task {
      try? await Task.sleep(for: delay)
      if waiting == generation { exit(0) }
    }
  }
}

/// Keeps other websites out. Their pages can send requests to this address, but not under its host
/// name once DNS is rebound, and not with a custom header without a CORS permission we never give.
struct LocalOnly<Context: RequestContext>: RouterMiddleware {
  var port: Int
  static var header: HTTPField.Name { HTTPField.Name("X-Cupria")! }
  func handle(
    _ request: Request, context: Context, next: (Request, Context) async throws -> Response
  ) async throws -> Response {
    let own = ["127.0.0.1:\(port)", "localhost:\(port)"]
    guard own.contains(request.head.authority ?? ""),
      request.method == .get || request.headers[Self.header] == "1"
    else { return Response(status: .forbidden) }
    var response = try await next(request, context)
    response.headers[.contentSecurityPolicy] = "default-src 'self'; img-src 'self' data:; frame-ancestors 'none'"
    response.headers[.xContentTypeOptions] = "nosniff"
    return response
  }
}
