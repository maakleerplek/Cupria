import AppKit
import CopperCore
import SwiftUI

struct WorkspaceView: View {
  @ObservedObject var model: Workspace
  @Environment(\.openWindow) private var openWindow
  var body: some View {
    VStack(spacing: 0) {
      HSplitView {
        LayerSidebar(model: model).frame(minWidth: 225, idealWidth: 250, maxWidth: 300)
        VStack(spacing: 0) {
          canvasHeader
          Divider()
          ZStack(alignment: .topLeading) {
            BoardCanvas(model: model)
            if model.project.layers.isEmpty { emptyState }
            if model.busy {
              ProgressView("Processing geometry…").padding(22).background(
                .regularMaterial, in: RoundedRectangle(cornerRadius: 12)
              ).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if model.tool != .select && model.tool != .pan {
              Text(toolHint).font(.system(size: 12, weight: .medium)).padding(.horizontal, 14)
                .padding(.vertical, 9).background(.ultraThinMaterial, in: Capsule()).padding(20)
                .padding(.leading, 28)
            }
          }
          if model.showCode, let code = model.layer?.gcode {
            Divider()
            VStack(alignment: .leading, spacing: 0) {
              HStack {
                Label("NC program", systemImage: "chevron.left.forwardslash.chevron.right").font(
                  .caption.bold())
                Spacer()
                Text("\(code.components(separatedBy:"\n").count) lines").font(.caption)
                  .foregroundStyle(.secondary)
                Button("Export…") { model.export("nc") }.controlSize(.small)
              }.padding(10)
              ScrollView([.vertical, .horizontal]) {
                Text(code).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                  .frame(maxWidth: .infinity, alignment: .leading).padding(12)
              }
            }.frame(height: 210).background(.background)
          }
        }.frame(minWidth: 520)
        if model.showInspector {
          InspectorView(model: model).frame(minWidth: 290, idealWidth: 310, maxWidth: 370)
        }
      }
      if model.showActivity {
        Divider()
        ScrollView {
          VStack(alignment: .leading, spacing: 5) {
            ForEach(model.activities) { item in
              HStack {
                Image(systemName: item.error ? "exclamationmark.circle" : "checkmark.circle")
                  .foregroundStyle(item.error ? .red : .green)
                Text(item.text).textSelection(.enabled)
                Spacer()
                Text(item.time, style: .time).foregroundStyle(.tertiary)
              }
            }
          }.font(.system(size: 11)).padding(12)
        }.frame(height: 100)
      }
      Divider()
      statusBar
    }
    .toolbar {
      ToolbarItem(placement: .navigation) {
        HStack(spacing: 9) {
          Image(systemName: "cpu").font(.title2).foregroundStyle(
            Color(red: 0.9, green: 0.6, blue: 0.35))
          VStack(alignment: .leading, spacing: 1) {
            Text("Cupria").font(.headline)
            Text("PCB CAM").font(.system(size: 8, weight: .semibold, design: .rounded)).tracking(2)
              .foregroundStyle(.secondary)
          }
        }
      }
      ToolbarItem(placement: .principal) {
        HStack(spacing: 7) {
          Text(model.project.title).font(.system(size: 13, weight: .medium))
          if model.dirty { Circle().fill(.orange).frame(width: 6, height: 6) }
        }
      }
      ToolbarItemGroup(placement: .automatic) {
        Button("Controller", systemImage: "cube.transparent") { openWindow(id: "controller") }
          .help("View the CNC machine, stock and controller status")
        Button("Fabrication", systemImage: "list.bullet.clipboard") { model.openFabrication() }
          .help("Guided PCB setup, tools, checks and job export (⇧⌘P)")
        Button {
          model.openPanel()
        } label: {
          Label("Import", systemImage: "square.and.arrow.down")
        }.help("Import fabrication files")
        Button {
          model.save()
        } label: {
          Label("Save", systemImage: "square.and.arrow.down.on.square")
        }.help("Save the project (⌘S)")
        Divider()
        Button {
          model.fit()
        } label: {
          Label("Fit", systemImage: "arrow.up.left.and.arrow.down.right")
        }.help("Fit all artwork (⌘0)")
        Button {
          model.showInspector.toggle()
        } label: {
          Label("Inspector", systemImage: "sidebar.right")
        }.help(model.showInspector ? "Hide the Inspector" : "Show the Inspector")
      }
    }
    .alert(
      "Unable to complete operation",
      isPresented: Binding(
        get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
    ) {
      Button("OK") { model.errorMessage = nil }
    } message: {
      Text(model.errorMessage ?? "")
    }
    .sheet(isPresented: $model.showFabrication) { FabricationView(model:model) }
    .sheet(isPresented: $model.showCatalogue) { GuideView() }
    .onDrop(of: [.fileURL], isTargeted: nil) { providers in
      Task { @MainActor in
        var urls: [URL] = []
        for provider in providers {
          let url: URL? = await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
              continuation.resume(returning: url)
            }
          }
          if let url { urls.append(url) }
        }
        model.importFiles(urls)
      }
      return true
    }
  }
  var canvasHeader: some View {
    HStack(spacing: 8) {
      ForEach(CanvasTool.allCases, id: \.self) { t in
        Button {
          model.tool = t
          model.canvas?.anchor = nil
          if let v = model.canvas { v.window?.invalidateCursorRects(for: v) }
        } label: {
          Image(systemName: t.symbol).frame(width: 24, height: 24)
        }.buttonStyle(.borderless).foregroundStyle(model.tool == t ? Color.orange : Color.secondary)
          .background(
            model.tool == t ? Color.orange.opacity(0.12) : .clear,
            in: RoundedRectangle(cornerRadius: 5)
          ).help(t.rawValue).accessibilityLabel(t.rawValue)
      }
      Spacer()
      Toggle(isOn: $model.grid) { Image(systemName: "grid") }.toggleStyle(.button).help("Grid")
      Toggle(isOn: $model.snap) { Image(systemName: "dot.scope") }.toggleStyle(.button).help(
        "Snap to grid")
      Text("\(Int(model.zoom*100))%").font(.system(size: 11, design: .monospaced)).foregroundStyle(
        .secondary
      ).frame(width: 42)
      Menu {
        Button("Millimetres") { model.commitSetting { $0.units = .mm } }
        Button("Inches") { model.commitSetting { $0.units = .inch } }
      } label: {
        Text(model.project.machining.units.rawValue).font(.caption.bold())
      }.fixedSize()
    }.padding(.horizontal, 12).padding(.vertical, 8).background(.bar)
  }
  var toolHint: String {
    switch model.tool {
    case .measure: return "Click two points to measure · Esc to cancel"
    case .rectangle: return "Click opposite corners · Grid snap \(model.snap ? "on":"off")"
    case .circle: return "Click centre, then radius · Esc to cancel"
    case .line: return "Click start, then end · Esc to cancel"
    case .drill: return "Click to place Ø\(number(model.project.machining.diameter,2)) mm holes"
    default: return ""
    }
  }
  var emptyState: some View {
    VStack(spacing: 18) {
      Image(systemName: "square.stack.3d.up").font(.system(size: 45, weight: .ultraLight))
        .foregroundStyle(.orange.opacity(0.8))
      Text("Start with your board").font(.system(size: 25, weight: .medium))
      Text("Drop artwork here, or import your fabrication files.").foregroundStyle(.secondary)
      HStack {
        Button("Import files…") { model.openPanel() }.buttonStyle(.borderedProminent)
        Button("Explore example") { model.loadDemo() }
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
  }
  var statusBar: some View {
    HStack(spacing: 12) {
      Circle().fill(model.busy ? .orange : .green).frame(width: 5, height: 5)
      Text(model.toast).lineLimit(1)
      Spacer()
      if let m = model.measurement { Text(m).foregroundStyle(.secondary) }
      Text(
        "X \(number(model.cursor.x/model.project.machining.units.factor,2))  Y \(number(model.cursor.y/model.project.machining.units.factor,2)) \(model.project.machining.units.rawValue)"
      ).monospacedDigit()
      Divider().frame(height: 12)
      Text("\(model.project.layers.count) layers")
      Button {
        model.showActivity.toggle()
      } label: {
        Image(systemName: "terminal")
      }.buttonStyle(.plain).help("Activity log")
    }.font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 16).frame(height: 30)
      .background(.bar)
  }
}

struct LayerSidebar: View {
  @ObservedObject var model: Workspace
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text("WORKSPACE").font(.system(size: 10, weight: .semibold)).tracking(1.4).foregroundStyle(
          .secondary)
        Spacer()
        Menu {
          Button("New project") { model.newProject() }
          Button("Import files…") { model.openPanel() }
          Button("Load example board") { model.loadDemo() }
        } label: {
          Image(systemName: "plus")
        }.menuStyle(.borderlessButton).frame(width: 22)
      }.padding(18)
      if model.project.board != nil && !model.boardCardDismissed {
        BoardCard(model: model, compact: true) {
          withAnimation { model.boardCardDismissed = true }
        }.padding(.horizontal, 12).padding(.bottom, 10)
      }
      ScrollViewReader { proxy in
        List(selection: $model.selected) {
          ForEach(model.project.layers) { l in
            HStack(spacing: 10) {
              RoundedRectangle(cornerRadius: 3).fill(
                Color(
                  nsColor: layerColors[
                    ((l.colorIndex % layerColors.count) + layerColors.count) % layerColors.count])
              ).frame(width: 3, height: 28)
              Image(systemName: l.displaySymbol).foregroundStyle(
                Color(
                  nsColor: layerColors[
                    ((l.colorIndex % layerColors.count) + layerColors.count) % layerColors.count])
              ).frame(width: 18)
              VStack(alignment: .leading, spacing: 4) {
                Text(l.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                HStack(spacing: 6) {
                  Text(l.displayKind.uppercased()).font(.system(size: 8, weight: .semibold))
                    .tracking(0.8).foregroundStyle(.secondary)
                  RoleTag(layer: l)
                }
              }
              Spacer(minLength: 0)
              if l.locked {
                Image(systemName: "lock.fill").font(.system(size: 9)).foregroundStyle(.tertiary)
              }
              Button {
                model.toggleVisible(l.id)
              } label: {
                Image(systemName: l.visible ? "eye" : "eye.slash").font(.system(size: 11))
                  .foregroundStyle(l.visible ? .secondary : .tertiary)
              }.buttonStyle(.plain).help(l.visible ? "Hide layer" : "Show layer")
            }.padding(.vertical, 6).tag(l.id).id(l.id).contextMenu {
              Button(l.visible ? "Hide" : "Show") { model.toggleVisible(l.id) }
              Button(l.locked ? "Unlock" : "Lock") { model.toggleLock(l.id) }
              Picker("Role", selection: roleBinding(l)) {
                Text("Automatic (\(RoleTag.automatic(l).shortTitle))")
                  .tag(nil as PCBRole?)
                Divider()
                ForEach(PCBRole.allCases, id: \.self) { r in
                  Label(r.shortTitle, systemImage: r.symbol).tag(Optional(r))
                }
              }.pickerStyle(.menu).disabled(l.locked)
              Button("Duplicate") {
                model.selected = l.id
                model.duplicate()
              }
              Button("Delete", role: .destructive) {
                model.selected = l.id
                model.delete()
              }.disabled(l.locked)
            }
          }
        }.listStyle(.sidebar)
          .onChange(of: model.selected) { _, id in if let id { proxy.scrollTo(id) } }
      }
      Divider()
      MakePCBButton(model: model).padding(14)
    }.background(.regularMaterial)
  }
  func roleBinding(_ l: Layer) -> Binding<PCBRole?> {
    Binding(
      get: { l.pcbRole },
      set: { role in
        model.selected = l.id
        model.update { $0.pcbRole = role }
      })
  }
}

/// The layer's PCB role (set or inferred) as a small coloured tag.
struct RoleTag: View {
  let layer: Layer
  static func automatic(_ l: Layer) -> PCBRole {
    var l = l
    l.pcbRole = nil
    return PCBRole.inferred(for: l)
  }
  var body: some View {
    let role = PCBRole.inferred(for: layer)
    HStack(spacing: 3) {
      Image(systemName: role.symbol)
      Text(role.shortTitle).lineLimit(1)
    }
    .font(.system(size: 8.5, weight: .medium)).foregroundStyle(role.tint)
    .padding(.horizontal, 5).padding(.vertical, 1.5)
    .background(role.tint.opacity(0.14), in: Capsule())
    .help("PCB role: \(role.rawValue) · \(layer.pcbRole == nil ? "detected" : "set manually"). Right-click to change.")
    .accessibilityLabel("PCB role \(role.rawValue)")
  }
}

/// The single entry point into the Fabrication flow, with the job's readiness.
struct MakePCBButton: View {
  @ObservedObject var model: Workspace
  var body: some View {
    let issues = JobPreflight.evaluate(model.project)
    let state: StepState =
      model.project.fabrication == nil
      ? .idle
      : issues.contains(where: \.blocking)
        ? .blocked
        : !issues.isEmpty ? .warning : model.project.jobSteps?.isEmpty == false ? .done : .idle
    Button {
      model.openFabrication()
    } label: {
      HStack(spacing: 8) {
        Image(systemName: "list.bullet.clipboard")
        Text("Make PCB").fontWeight(.semibold)
        Spacer(minLength: 0)
        StatusBadge(state: state).padding(3).background(.background.opacity(0.85), in: Circle())
      }.padding(.vertical, 6).padding(.horizontal, 4)
    }.buttonStyle(.borderedProminent).controlSize(.large).disabled(model.busy)
      .help(
        "Set up the machine, tools and job, then export G-code (⇧⌘P)"
          + (issues.isEmpty ? "" : "\n" + issues.map { "• " + $0.message }.joined(separator: "\n")))
  }
}
extension Layer {
  /// Gerber layers are all `.copper` internally; show what the file actually is.
  var displayKind: String {
    guard kind == .copper else { return kind.label }
    switch PCBRole.inferred(for: self) {
    case .outline: return "Outline"
    case .topMask, .bottomMask: return "Solder mask"
    case .silkscreen: return "Silkscreen"
    case .auxiliary: return "Other"
    default: return kind.label
    }
  }
  var displaySymbol: String {
    guard kind == .copper else { return kind.symbol }
    let role = PCBRole.inferred(for: self)
    return [.topCopper, .bottomCopper, .drills].contains(role) ? kind.symbol : role.symbol
  }
}
extension LayerKind {
  var symbol: String {
    switch self {
    case .copper: return "square.3.layers.3d.top.filled"
    case .drill: return "circle.dotted"
    case .geometry: return "square.on.circle"
    case .toolpath: return "point.topleft.down.to.point.bottomright.curvepath"
    case .cnc: return "chevron.left.forwardslash.chevron.right"
    }
  }
  var label: String {
    switch self {
    case .copper: return "Copper"
    case .drill: return "Drill"
    case .geometry: return "Geometry"
    case .toolpath: return "Toolpath"
    case .cnc: return "CNC program"
    }
  }
}
