import AppKit
import CopperCore
import SwiftUI

@MainActor final class ControllerSession: ObservableObject {
  @Published var status: CarveraStatus?
  @Published var wire: CarveraWire?
  @Published var updated: Date?
  @Published var active = false
  @Published var message = "Offline preview"
  private var monitor: ControllerMonitor?
  private var token = UUID()
  func connect(_ endpoint: ControllerEndpoint) {
    disconnect()
    let current = token
    active = true
    message = "Connecting…"
    let client = ControllerMonitor { [weak self] event in
      Task { @MainActor [weak self] in
        guard let self, self.token == current else { return }
        switch event {
        case .connecting: self.message = "Detecting controller protocol…"
        case .status(let status, let wire):
          guard self.active else { return }
          self.status = status
          self.wire = wire
          self.updated = Date()
          self.message = status.state
        case .failed(let error):
          self.status = nil
          self.updated = nil
          self.active = false
          self.message = error
        case .disconnected:
          self.status = nil
          self.updated = nil
          self.active = false
        }
      }
    }
    monitor = client
    client.connect(endpoint)
  }
  func disconnect() {
    token = UUID()
    monitor?.disconnect()
    monitor = nil
    status = nil
    updated = nil
    wire = nil
    active = false
    message = "Offline preview"
  }
}

struct ControllerView: View {
  @ObservedObject var model: Workspace
  @StateObject private var session = ControllerSession()
  @Environment(\.openWindow) private var openWindow
  @AppStorage("controller.host") private var host = ""
  @AppStorage("controller.port") private var port = "2222"
  @AppStorage("controller.transport") private var transport = "Network"
  @State private var usb = ""
  @State private var devices: [String] = []
  @State private var placement = MachineSceneSetup()
  @State private var camera = MachineCamera.perspective
  @State private var enclosure = true
  @State private var toolVisible = true
  @State private var showPaths = true
  @State private var resetCamera = 0
  @State private var package: JobPackage?
  @State private var packageInput: Project?
  @State private var samples: [Point] = []
  @State private var sample = 0.0
  @State private var task: Task<JobPackage, Error>?
  @State private var buildToken = UUID()
  @State private var error = ""
  private var setup: FabricationSetup { model.project.fabrication ?? FabricationSetup() }
  private var makera: Bool { setup.machine.id.hasPrefix("carvera") }
  var body: some View {
    VStack(spacing: 0) {
      header
      Divider()
      HSplitView {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
          preview(now: timeline.date)
        }.frame(minWidth: 510)
        ScrollView {
          VStack(alignment: .leading, spacing: 20) {
            connectionPanel
            Divider()
            placementPanel
            Divider()
            GroupBox("Controller handoff") {
              VStack(alignment: .leading, spacing: 10) {
                Text(
                  "Connect here to inspect status and position. Upload, probing, tool changes and running jobs stay in Carvera Controller."
                )
                Button("Open Community Controller…") { launchCommunityController() }
                Link(
                  "Download & documentation",
                  destination: URL(
                    string: "https://carvera-community.gitbook.io/docs/controller/where-to-get")!)
                Button("Fabrication & export…") {
                  model.openFabrication()
                  openWindow(id: "main")
                }
              }.font(.caption).padding(6)
            }
          }.padding(18)
        }.frame(minWidth: 295, idealWidth: 325, maxWidth: 370).background(.regularMaterial)
      }
    }.frame(minWidth: 900, minHeight: 640)
      .onAppear {
        placement = setup.machineScene ?? .preset(for: setup.machine)
        refreshUSB()
      }
      .onDisappear {
        session.disconnect()
        cancelBuild()
      }
      .onChange(of: model.geometryRevision) { _, _ in
        placement = setup.machineScene ?? .preset(for: setup.machine)
        // Saving placement or registration changes the project but not its toolpaths.
        guard model.project.toolpathInput != packageInput else { return }
        cancelBuild()
        package = nil
        packageInput = nil
        samples = []
        sample = 0
      }
      .onChange(of: setup.machine.id) { _, _ in
        session.disconnect()
        resetCamera += 1
      }
  }
  private var header: some View {
    HStack(spacing: 14) {
      Image(systemName: "cube.transparent").font(.title).foregroundStyle(.orange)
      VStack(alignment: .leading, spacing: 3) {
        Text("Machine controller").font(.title2.bold())
        Text(setup.machine.name).foregroundStyle(.secondary)
      }
      Spacer()
      Picker(
        "Machine profile",
        selection: Binding(
          get: { setup.machine.id },
          set: { id in
            guard let machine = MachineProfile.presets.first(where: { $0.id == id }) else { return }
            var s = setup
            s.machine = machine
            s.machineScene = .preset(for: machine)
            s.controllerLeveling = s.controllerLeveling && machine.controllerLeveling
            model.checkpoint()
            model.project.fabrication = s
          })
      ) {
        ForEach(MachineProfile.presets) { Text($0.name).tag($0.id) }
      }.frame(width: 260).disabled(session.active)
    }.padding(20).background(.bar)
  }
  private func preview(now: Date) -> some View {
    let fresh = session.updated.map { now.timeIntervalSince($0) < 2.5 } ?? false
    let registered = placement.registeredMachineID == setup.machine.id
    let livePosition: Position3? =
      fresh && registered && session.status?.unitsKnown == true
      ? session.status.map { placement.bedPosition(machinePosition: $0.machine) } : nil
    let p = samples.isEmpty ? Point(0, 0) : samples[min(Int(sample), samples.count - 1)]
    let offline = placement.workToBed(
      p, z: samples.isEmpty ? model.project.machining.safeZ : 0.4, thickness: setup.thickness)
    let position = session.active ? livePosition : offline
    return VStack(spacing: 0) {
      HStack {
        Label(
          session.active ? (fresh ? "LIVE STATUS" : "WAITING FOR STATUS") : "OFFLINE PREVIEW",
          systemImage: session.active ? "antenna.radiowaves.left.and.right" : "cube"
        )
        .font(.caption.bold()).foregroundStyle(session.active && fresh ? .green : .secondary)
        Spacer()
        Picker("View", selection: $camera) {
          ForEach(MachineCamera.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented).frame(maxWidth: 300)
        Button {
          resetCamera += 1
        } label: {
          Image(systemName: "arrow.counterclockwise")
        }
        .help("Reset camera").accessibilityLabel("Reset camera")
      }.padding(12)
      ZStack(alignment: .bottomLeading) {
        MachineSceneView(
          project: model.project, paths: package?.paths ?? [], revision: model.geometryRevision,
          placement: placement, position: position, enclosure: enclosure, toolVisible: toolVisible,
          showPaths: showPaths, camera: camera, reset: resetCamera)
        VStack(alignment: .leading, spacing: 6) {
          Text(
            "\(number(setup.machine.width,0)) × \(number(setup.machine.height,0)) × \(number(placement.travelZ,0)) mm travel"
          )
          Text("X red · Y green · Z blue").foregroundStyle(.secondary)
        }.font(.caption.monospacedDigit()).padding(12).background(
          .ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10)
        ).padding(16)
      }
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Toggle("Enclosure", isOn: $enclosure)
          Toggle("Spindle", isOn: $toolVisible)
          Toggle("Toolpaths", isOn: $showPaths)
          Spacer()
          if task != nil {
            ProgressView().controlSize(.small)
            Button("Cancel") { cancelBuild() }
          } else {
            Button("Build toolpath overlay") { build() }.disabled(
              (model.project.jobSteps ?? []).isEmpty)
          }
        }.toggleStyle(.checkbox)
        if !samples.isEmpty && !session.active {
          HStack {
            Text("Inspect path").font(.caption)
            Slider(value: $sample, in: 0...Double(max(1, samples.count - 1)), step: 1)
              .accessibilityLabel("Inspect toolpath position")
            Text("\(Int(sample)+1)/\(samples.count)").font(.caption.monospacedDigit()).frame(
              width: 85)
          }
        }
        if !placement.fitsStock(setup) {
          Label(
            "Stock extends beyond the configured travel envelope.",
            systemImage: "exclamationmark.triangle"
          ).foregroundStyle(.orange)
        }
        if let livePosition, !placement.contains(livePosition, machine: setup.machine) {
          Label(
            "Reported position is outside this envelope. Check bed registration and travel limits.",
            systemImage: "exclamationmark.triangle"
          ).foregroundStyle(.orange)
        }
        if session.active && livePosition == nil {
          Text(
            "Live spindle hidden until status is fresh, units are reported and bed registration is confirmed."
          ).foregroundStyle(.orange)
        }
        if let status = session.status, abs(status.rotation) > 0.0001 {
          Text(
            "Controller work frame is rotated \(number(status.rotation,2))°. Stock/path placement in this view is unrotated."
          ).foregroundStyle(.orange)
        }
        if !error.isEmpty { Text(error).foregroundStyle(.orange) }
        if samples.count == 50_000 {
          Text(
            "Large job: inspection uses the first 50,000 points; the overlay is limited to 100,000 segments."
          ).font(.caption).foregroundStyle(.secondary)
        }
        Text(
          "Drag to orbit · scroll to zoom. Schematic machine; toolpaths are shown at the PCB surface. This view does not simulate cutting depths, rapid moves or collisions."
        )
        .font(.caption).foregroundStyle(.secondary)
      }.font(.callout).padding(14).background(.bar)
    }
  }
  private var connectionPanel: some View {
    VStack(alignment: .leading, spacing: 12) {
      Label("Connection", systemImage: "cable.connector").font(.headline)
      Picker("Transport", selection: $transport) {
        Text("Network").tag("Network")
        Text("USB").tag("USB")
      }.pickerStyle(.segmented).disabled(session.active)
      if transport == "Network" {
        TextField("Machine IP or hostname", text: $host).textFieldStyle(.roundedBorder).disabled(
          session.active)
        HStack {
          Text("TCP port")
          TextField("2222", text: $port).frame(width: 75).disabled(session.active)
        }
        Text(
          "Same network as the Air, or connected to its Wi-Fi access point. Enter its address from Carvera Controller."
        ).font(.caption).foregroundStyle(.secondary)
      } else {
        Picker("USB device", selection: $usb) {
          Text("Choose device…").tag("")
          ForEach(devices, id: \.self) { Text(URL(fileURLWithPath: $0).lastPathComponent).tag($0) }
        }.disabled(session.active)
        Button("Refresh USB devices") { refreshUSB() }.disabled(session.active)
        Text("115200 baud · 8 data bits · no parity · 1 stop bit").font(.caption).foregroundStyle(
          .secondary)
      }
      HStack {
        if session.active {
          Button("Disconnect") { session.disconnect() }
        } else {
          Button("Connect for status") { connect() }.buttonStyle(.borderedProminent).disabled(
            !makera)
        }
      }
      Text(session.message).font(.callout).textSelection(.enabled)
      if !makera {
        Text(
          "Native telemetry currently supports Carvera / Carvera Air. The machine preview works for all profiles."
        ).font(.caption).foregroundStyle(.secondary)
      }
      if let status = session.status {
        VStack(alignment: .leading, spacing: 6) {
          Text(session.wire?.rawValue ?? "").font(.caption).foregroundStyle(.secondary)
          Text(status.unitsKnown ? "Position · mm" : "Position · units not reported").font(
            .caption.bold())
          coordinates("Machine", status.machine)
          if let work = status.work { coordinates("Work", work) }
          HStack {
            Text("Tool \(status.tool.map { "T\($0)" } ?? "—")")
            Spacer()
            Text("\(status.spindleRPM.map { number($0,0) } ?? "—") RPM")
          }.font(.caption.monospacedDigit())
        }.padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
      }
      Text("Disconnect other controller apps before connecting. Cupria sends status queries only.")
        .font(.caption).foregroundStyle(.secondary)
    }
  }
  private func coordinates(_ label: String, _ p: Position3) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(label).font(.caption).foregroundStyle(.secondary)
      Text("X \(number(p.x,3))   Y \(number(p.y,3))   Z \(number(p.z,3))").font(
        .system(size: 11, design: .monospaced)
      ).textSelection(.enabled)
    }
  }
  private var placementPanel: some View {
    VStack(alignment: .leading, spacing: 10) {
      Label("Place stock on the bed", systemImage: "move.3d").font(.headline)
      field("Stock X · mm", $placement.stockX)
      field("Stock Y · mm", $placement.stockY)
      field("Wasteboard height · mm", $placement.stockBaseZ)
      field("Z travel · mm", $placement.travelZ)
      Text(
        "Stock XY is measured from the bed’s front-left corner. These settings affect the preview only; exported artwork offsets stay in Fabrication."
      ).font(.caption).foregroundStyle(.secondary)
      Button("Save placement") { savePlacement() }
      if placement.registeredMachineID == setup.machine.id, let status = session.status {
        Button("Align stock to reported work zero") {
          do {
            guard let updated = session.updated, Date().timeIntervalSince(updated) < 2.5 else {
              throw CAMError.invalid(
                "Wait for fresh controller status before aligning the preview.")
            }
            placement = try placement.alignedToWorkZero(status, thickness: setup.thickness)
            savePlacement()
          } catch { self.error = error.localizedDescription }
        }.disabled(!status.unitsKnown || status.work == nil || abs(status.rotation) > 0.0001)
      }
      DisclosureGroup("Register live machine coordinates") {
        VStack(alignment: .leading, spacing: 10) {
          Text(
            "Enter the machine coordinates of the bed’s front-left top surface. Use your measured setup; machine zero is not work zero."
          ).font(.caption)
          field("Bed origin X · mm", $placement.bedOrigin.x, clearsRegistration: true)
          field("Bed origin Y · mm", $placement.bedOrigin.y, clearsRegistration: true)
          field("Bed origin Z · mm", $placement.bedOrigin.z, clearsRegistration: true)
          Button("Confirm bed registration") {
            placement.registeredMachineID = setup.machine.id
            savePlacement()
          }
          if placement.registeredMachineID == setup.machine.id {
            Label("Registered for this profile", systemImage: "checkmark.circle").font(.caption)
          }
        }.padding(.top, 8)
      }
    }
  }
  /// Stock and travel are bed coordinates; only editing the bed origin invalidates registration.
  private func field(_ title: String, _ binding: Binding<Double>, clearsRegistration: Bool = false)
    -> some View
  {
    HStack {
      Text(title).font(.caption)
      Spacer()
      TextField(
        title,
        value: Binding(
          get: { binding.wrappedValue },
          set: { value in
            binding.wrappedValue = value
            if clearsRegistration { placement.registeredMachineID = nil }
          }), format: .decimal(3)
      )
      .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 90).accessibilityLabel(title)
    }
  }
  private func savePlacement() {
    do {
      try placement.validate()
      var s = setup
      s.machineScene = placement
      model.checkpoint()
      model.project.fabrication = s
      error = ""
    } catch { self.error = error.localizedDescription }
  }
  private func refreshUSB() {
    devices = ((try? FileManager.default.contentsOfDirectory(atPath: "/dev")) ?? [])
      .filter { $0.hasPrefix("cu.") && !$0.localizedCaseInsensitiveContains("Bluetooth") }
      .sorted().map { "/dev/" + $0 }
    if !devices.contains(usb) { usb = devices.first ?? "" }
  }
  private func connect() {
    do {
      let endpoint: ControllerEndpoint
      if transport == "USB" {
        endpoint = .usb(path: usb)
      } else {
        guard let p = UInt16(port), p > 0 else {
          throw CAMError.invalid("Enter a TCP port between 1 and 65535.")
        }
        endpoint = .network(host: host.trimmingCharacters(in: .whitespacesAndNewlines), port: p)
      }
      try endpoint.validate()
      error = ""
      session.connect(endpoint)
    } catch { self.error = error.localizedDescription }
  }
  private func cancelBuild() {
    task?.cancel()
    task = nil
    buildToken = UUID()
  }
  private func build() {
    cancelBuild()
    error = ""
    let token = buildToken
    let snapshot = model.project
    let input = snapshot.toolpathInput
    packageInput = input
    let s = setup
    let worker = Task.detached(priority: .userInitiated) {
      try JobBuilder.build(project: snapshot, setup: s, steps: snapshot.jobSteps ?? [])
    }
    task = worker
    Task { @MainActor in
      do {
        let result = try await worker.value
        guard token == buildToken, input == model.project.toolpathInput else { return }
        package = result
        samples = Array(
          result.paths.lazy.flatMap { $0.contours }.flatMap { $0.points }.prefix(50_000))
        sample = 0
        task = nil
      } catch {
        guard token == buildToken else { return }
        self.error = error.localizedDescription
        task = nil
      }
    }
  }
  private func launchCommunityController() {
    session.disconnect()
    let panel = NSOpenPanel()
    panel.title = "Choose Carvera Community Controller"
    panel.allowedContentTypes = [.application]
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    guard panel.runModal() == .OK, let app = panel.url else { return }
    NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration()) {
      _, error in
      if let error { Task { @MainActor in self.error = error.localizedDescription } }
    }
  }
}
