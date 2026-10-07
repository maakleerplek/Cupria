import AppKit
import CopperCore
import SwiftUI

/// Off-screen renders of the main screens for visual review: `Cupria --snapshot <folder>`.
/// Uses the example board with the Carvera Air recipe and a planned job. Not a GUI test.
@MainActor enum Snapshot {
  static func folder(in arguments: [String]) -> URL? {
    guard let i = arguments.firstIndex(of: "--snapshot"), i + 1 < arguments.count else { return nil }
    return URL(fileURLWithPath: arguments[i + 1], isDirectory: true)
  }
  static func run(to folder: URL) async {
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let model = Workspace()
      model.project = try PCBPlanner.plan(AirRecipe.apply(to: model.project))
      // Planned steps keep their origin; the second stage gets a placeholder so it renders.
      // Switch it to the real mask-opening operation (stage .afterMask) once #144 lands.
      if var steps = model.project.jobSteps, let isolation = steps.first(where: { $0.operation == .isolation }) {
        for i in steps.indices { steps[i].origin = .planned }
        var mask = isolation  // T2 after the T3 steps of stage 1, so the combined program pauses
        mask.id = UUID()
        mask.name = "Mask (placeholder)"
        mask.stage = .afterMask
        mask.origin = .manual
        steps.append(mask)
        model.project.jobSteps = steps
      }
      let setup = model.project.fabrication ?? FabricationSetup()
      let package = try JobBuilder.build(
        project: model.project, setup: setup, steps: model.project.jobSteps ?? [])
      try await render(WorkspaceView(model: model), CGSize(width: 1480, height: 940), folder, "workspace")
      for page in 0..<6 {
        try await render(
          FabricationView(model: model, initialPage: page, initialPackage: package),
          // Job and Export are long: render them tall enough to show both stages.
          CGSize(width: 1100, height: page == 2 ? 1200 : page == 5 ? 1250 : 820), folder, String(format: "fabrication-%d", page + 1))
      }
      try await render(ControllerView(model: model), CGSize(width: 1200, height: 820), folder, "controller")
      print("Snapshots written to \(folder.path)")
      exit(0)
    } catch {
      FileHandle.standardError.write(Data("Snapshot failed: \(error.localizedDescription)\n".utf8))
      exit(1)
    }
  }
  private static func render<V: View>(_ view: V, _ size: CGSize, _ folder: URL, _ name: String)
    async throws
  {
    let host = NSHostingView(
      rootView: view.preferredColorScheme(.dark).tint(Color.cupria)
        .frame(width: size.width, height: size.height)
        .background(Color(nsColor: .windowBackgroundColor)))
    let window = NSWindow(
      contentRect: CGRect(origin: CGPoint(x: 40, y: 40), size: size),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = host
    window.alphaValue = 0.0  // composited for capture but invisible to the user
    window.orderFrontRegardless()
    try await Task.sleep(for: .milliseconds(1200))  // let SwiftUI lay out and draw
    window.alphaValue = 1.0
    try await Task.sleep(for: .milliseconds(150))
    // Draw the view hierarchy directly; this also works while the screen is locked, when the
    // window server returns blank captures. CUPRIA_SNAPSHOT_MODE=window captures the composited
    // window instead (needs an unlocked session).
    let rep: NSBitmapImageRep
    if ProcessInfo.processInfo.environment["CUPRIA_SNAPSHOT_MODE"] == "window",
      let image = CGWindowListCreateImage(
        .null, .optionIncludingWindow, CGWindowID(window.windowNumber),
        [.boundsIgnoreFraming, .bestResolution])
    {
      rep = NSBitmapImageRep(cgImage: image)
    } else {
      guard let cached = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
        throw CAMError.invalid("Cannot allocate snapshot bitmap.")
      }
      host.cacheDisplay(in: host.bounds, to: cached)
      rep = cached
    }
    guard let png = rep.representation(using: .png, properties: [:]) else {
      throw CAMError.invalid("Cannot encode snapshot.")
    }
    try png.write(to: folder.appendingPathComponent(name + ".png"))
    window.orderOut(nil)
  }
}
