import AppKit
import CopperCore
import SwiftUI

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
  weak var workspace: Workspace?
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    workspace?.requestDiscard() == false ? .terminateCancel : .terminateNow
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)
    if let folder = Snapshot.folder(in: CommandLine.arguments) {
      Task { @MainActor in await Snapshot.run(to: folder) }
    }
  }
}
@main struct CupriaApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
  @StateObject private var model = Workspace()
  @Environment(\.openWindow) private var openWindow
  @AppStorage("appearance") private var appearance = "Dark"
  var body: some Scene {
    Window("Cupria", id: "main") {
      WorkspaceView(model: model)
        .preferredColorScheme(appearance == "System" ? nil : appearance == "Dark" ? .dark : .light)
        .tint(Color.cupria)
        .frame(minWidth: 1130, minHeight: 720)
        .onAppear {
          delegate.workspace = model
          guard Snapshot.folder(in: CommandLine.arguments) == nil else { return }
          let paths = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }
          if !paths.isEmpty { model.importFiles(paths.map { URL(fileURLWithPath: $0) }) }
        }
        .onOpenURL { model.importFiles([$0]) }
        .background(WindowCloseGuard(model: model))
    }.defaultSize(width: 1480, height: 940).windowToolbarStyle(.unified)
      .commands {
        CommandGroup(replacing: .appInfo) {
          Button("About Cupria") {
            NSApp.orderFrontStandardAboutPanel(options: [
              .credits: NSAttributedString(string: "Native PCB CAM for macOS\nDevelopment preview\n\nInspired by FlatCAM and FlatCAM Evo.\nJuan Pablo Caram · Marius Stanciu · FlatCAM contributors\nReference source: github.com/mekatrol/flatcam\n\nGeometry: Clipper2 by Angus Johnson and contributors.\nMIT and Boost license notices are included in this app.")
            ])
          }
        }
        CommandGroup(replacing: .newItem) {
          Button("Close Window") { if model.requestDiscard() { NSApp.keyWindow?.close() } }
            .keyboardShortcut("w")
          Divider()
          Button("New Project") { model.newProject() }.keyboardShortcut("n")
          Button("Open / Import…") { model.openPanel() }.keyboardShortcut("o")
          Button("Load Example Board") { model.loadDemo() }
        }
        CommandGroup(replacing: .appTermination) {
          Button("Quit Cupria") { NSApp.terminate(nil) }.keyboardShortcut("q")
        }
        CommandGroup(replacing: .saveItem) {
          Button("Save Project") { model.save() }.keyboardShortcut("s")
          Button("Save Project As…") { model.save(as: true) }.keyboardShortcut(
            "s", modifiers: [.command, .shift])
          Divider()
          Menu("Export Selected Layer") {
            ForEach(["svg", "dxf", "gbr", "drl", "nc"], id: \.self) { f in
              Button(f.uppercased() + "…") { model.export(f) }
            }
          }.disabled(model.layer == nil)
          Button("Export Canvas as PNG…") { model.exportImage(pdf: false) }
          Button("Export Canvas as PDF…") { model.exportImage(pdf: true) }
        }
        CommandGroup(replacing: .undoRedo) {
          Button("Undo") { model.undo() }.keyboardShortcut("z").disabled(
            model.undoStack.isEmpty || model.busy)
          Button("Redo") { model.redo() }.keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(model.redoStack.isEmpty || model.busy)
        }
        CommandMenu("Board") {
          Button("Machine Controller…") { openWindow(id: "controller") }
            .keyboardShortcut("m", modifiers: [.command, .shift])
          Button("Fabrication Workspace…") {model.openFabrication()}.keyboardShortcut("p",modifiers:[.command,.shift])
          Button("Board Summary…") { model.boardCardDismissed = false }
            .disabled(model.project.board == nil)
          Button("Fit All Layers") { model.fit() }.keyboardShortcut("0")
          Toggle("Show Grid", isOn: $model.grid).keyboardShortcut("g")
          Toggle("Snap to Grid", isOn: $model.snap)
          Divider()
          Button("Duplicate Layer") { model.duplicate() }.keyboardShortcut("d")
          Button("Delete Layer") { model.delete() }.keyboardShortcut(.delete, modifiers: [.command])
          Divider()
          Button("Generate CNC Job") { model.generateCode() }.keyboardShortcut(
            "g", modifiers: [.command, .shift]
          ).disabled(model.layer == nil || model.busy)
        }
        CommandGroup(after: .toolbar) {
          Toggle("Show Inspector", isOn: $model.showInspector)
          Toggle("Show Activity", isOn: $model.showActivity)
        }
        CommandGroup(replacing: .help) {
          Button("Workflow Guide") { model.showCatalogue = true }
          Link("Cupria on GitHub", destination: URL(string: "https://github.com/Tom-Michiels/Cupria")!)
          Link("FlatCAM — inspiration & reference", destination: URL(string: "https://github.com/mekatrol/flatcam")!)
        }
      }
    Window("Cupria · Machine Controller", id: "controller") {
      ControllerView(model: model)
        .preferredColorScheme(appearance == "System" ? nil : appearance == "Dark" ? .dark : .light)
        .tint(Color.cupria)
    }.defaultSize(width: 1200, height: 820)
    Settings {
      Form {
        Picker("Appearance", selection: $appearance) {
          Text("System").tag("System")
          Text("Dark").tag("Dark")
          Text("Light").tag("Light")
        }
        Text("Cupria · Development preview").font(.headline)
        Text(
          "Native PCB manufacturing workspace. The supplied audit lists supported formats and outstanding features."
        ).foregroundStyle(.secondary)
      }.padding(24).frame(width: 430)
    }
  }
}

// Observe close requests without replacing SwiftUI's private window delegate.
struct WindowCloseGuard: NSViewRepresentable {
  let model: Workspace
  func makeNSView(context: Context) -> CloseGuardView {
    let v = CloseGuardView()
    v.model = model
    return v
  }
  func updateNSView(_ view: CloseGuardView, context: Context) {}
}
final class CloseGuardView: NSView {
  weak var model: Workspace?
  private var observer: NSObjectProtocol?
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard let window else { return }
    window.standardWindowButton(.closeButton)?.target = self
    window.standardWindowButton(.closeButton)?.action = #selector(closeRequested)
  }
  @objc func closeRequested() { if model?.requestDiscard() != false { window?.close() } }
}
