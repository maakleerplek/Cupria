import AppKit
import CopperCore
import SwiftUI
import UniformTypeIdentifiers

struct FabricationView: View {
  @Environment(\.openWindow) private var openWindow
  @ObservedObject var model: Workspace
  @State private var page = 0
  @State private var exportedFolder: URL?
  @State private var selectedTool: UUID?
  @State private var expandedSteps: Set<UUID> = []
  @State private var collapsedGroups: Set<String> = []
  @State private var selectedLayer: UUID?
  @State private var chosenOperation: JobOperation = .isolation
  @State private var cutDepth = -0.08
  @State private var package: JobPackage?
  @State private var findings: [DFMFinding] = []
  @State private var report =
    "Choose copper, optional drill/outline layers, then run geometric checks."
  @State private var drillLayer: UUID?
  @State private var outlineLayer: UUID?
  @State private var rules = DFMRuleSet()
  @State private var working = false
  @State private var jobTask: Task<JobPackage, Error>?
  @State private var checkTask: Task<[DFMFinding], Error>?
  @State private var workToken = UUID()
  @State private var message = ""
  @State private var columns = 2
  @State private var rows = 1
  @State private var gap = 3.0
  @State private var axis = 25.0
  @State private var sourcePoints = "0,0;10,0"
  @State private var targetPoints = "0,0;10,0"
  @State private var restDiameters = "2,0.8,0.3"
  @State private var qrText = "Cupria PCB"
  @State private var artworkWidth = 20.0
  @State private var value = 0.5
  @State private var margin = 3.0
  @State private var pitch = 1.5
  // Page indices are shared with JobPreflight findings: 0 board, 1 tools, 2 job, 3 checks,
  // 4 artwork, 5 export. The main flow skips the two extras.
  private let pages = ["Board", "Tools", "Job", "Checks", "Artwork", "Export"]
  private let icons = [
    "square.3.layers.3d", "wrench.and.screwdriver", "list.number", "checkmark.shield",
    "square.on.circle", "square.and.arrow.up",
  ]
  private let flow = [0, 1, 2, 5]
  private let extras = [3, 4]
  init(model: Workspace, initialPage: Int = 0, initialPackage: JobPackage? = nil) {
    self.model = model
    _page = State(initialValue: initialPage)
    _package = State(initialValue: initialPackage)
  }
  private var setup: FabricationSetup { model.project.fabrication ?? FabricationSetup() }
  private var steps: [JobStep] { model.project.jobSteps ?? [] }
  private var preflight: [PreflightIssue] { JobPreflight.evaluate(model.project) }
  private var selected: Layer? { model.project.layers.first { $0.id == selectedLayer } }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        Image(systemName: "cpu").font(.title2).foregroundStyle(.orange)
        Text("Make PCB").font(.title3.bold())
        Chip(text: model.project.title, symbol: "doc")
        Chip(text: setup.machine.name, symbol: "cube.transparent", tint: .orange)
        Spacer()
        Button("Done") { model.showFabrication = false }.keyboardShortcut(.cancelAction)
      }.padding(.horizontal, 20).padding(.vertical, 14)
      Divider()
      HStack(alignment: .top, spacing: 0) {
        VStack(alignment: .leading, spacing: 4) {
          ForEach(Array(flow.enumerated()), id: \.element) { n, i in stepButton(i, number: n + 1) }
          Divider().padding(.vertical, 8)
          Text("EXTRAS").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.leading, 10)
          ForEach(extras, id: \.self) { i in stepButton(i, number: nil) }
          Spacer()
          Label("Saved", systemImage: "externaldrive.badge.checkmark")
            .font(.caption).foregroundStyle(.secondary).padding(10)
            .help("Your setup, tools and job are saved with the project.")
        }.padding(12).frame(width: 178)
        Divider()
        ScrollView {
          VStack(alignment: .leading, spacing: 20) {
            let findings = preflight.filter { $0.page == page }
            if !findings.isEmpty {
              VStack(alignment: .leading, spacing: 6) {
                ForEach(findings) { finding in
                  Label(
                    finding.message,
                    systemImage: finding.blocking
                      ? StepState.blocked.symbol : StepState.warning.symbol
                  )
                  .foregroundStyle(finding.blocking ? StepState.blocked.tint : StepState.warning.tint)
                  .font(.callout).fixedSize(horizontal: false, vertical: true)
                }
              }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
            if page == 0 || page == 2 {
              DisclosureGroup("Stock and toolpath preview") {
                FabricationPreview(project: model.project, package: package)
              }
            }
            switch page {
            case 0: setupPage
            case 1: toolsPage
            case 2: jobPage
            case 3: checksPage
            case 4: artworkPage
            default: exportPage
            }
          }.padding(24).frame(maxWidth: .infinity, alignment: .leading).disabled(
            working || model.busy)
        }
      }
      Divider()
      HStack {
        if working || model.busy {
          ProgressView().controlSize(.small)
          Button("Cancel calculation") { cancelWork() }
        }
        if message.isEmpty {
          Label("Nothing is sent to the machine", systemImage: "lock.shield").font(.caption)
            .foregroundStyle(.secondary)
            .help("Nothing is sent to a machine. Review the exported job in your controller.")
        } else {
          Text(message).font(.caption).lineLimit(2).textSelection(.enabled)
        }
        Spacer()
        Button("Back") { page = previousPage }.disabled(page == 0)
        Button(page == 5 ? "Rebuild job" : "Continue") {
          if page == 5 { build() } else { page = nextPage }
        }.buttonStyle(.borderedProminent).disabled(working || model.busy)
      }.padding(15)
    }.frame(minWidth: 900, idealWidth: 1080, minHeight: 620, idealHeight: 720)
      .onDisappear { cancelWork() }
      .onAppear {
        selectedLayer = model.selected ?? model.project.layers.first?.id
        selectedTool = setup.tools.first?.id
        showRequestedPage()
      }
      .onChange(of: model.fabricationPage) { _, _ in showRequestedPage() }
      .onChange(of: chosenOperation) { _, operation in
        if !setup.tools.contains(where: {
          $0.id == selectedTool && ToolLibrary.supports($0, operation: operation)
        }) {
          selectedTool =
            setup.tools.first(where: { ToolLibrary.supports($0, operation: operation) })?.id
        }
        cutDepth =
          [.drilling, .holeMilling, .cutout].contains(operation) ? -(setup.thickness + 0.1) : -0.1
      }
      .onChange(of: selectedLayer) { _, _ in invalidateFindings() }
      .onChange(of: drillLayer) { _, _ in invalidateFindings() }
      .onChange(of: outlineLayer) { _, _ in invalidateFindings() }
      .onChange(of: rules) { _, _ in invalidateFindings() }
      .onChange(of: model.project) { _, _ in
        if model.project.fabrication == nil { model.showFabrication = false }
        package = nil
        report = "Project changed. Run checks again for the current geometry and settings."
        findings = []
      }
  }

  /// One PCB layer with its role: icon and colour, name, and a picker to override the guess.
  private func roleTile(_ layer: Layer) -> some View {
    let role = PCBRole.inferred(for: layer)
    return HStack(spacing: 10) {
      Image(systemName: role.symbol).font(.title3).foregroundStyle(role.tint).frame(width: 26)
      VStack(alignment: .leading, spacing: 2) {
        Text(layer.name).lineLimit(1).help(layer.name)
        Text("\(role.shortTitle) · \(roleSource(layer))").font(.caption).foregroundStyle(role.tint)
      }
      Spacer(minLength: 4)
      Menu {
        ForEach(PCBRole.allCases, id: \.self) { option in
          Button(option.shortTitle, systemImage: option.symbol) { setRole(option, of: layer) }
        }
        Divider()
        Button("Detect automatically", systemImage: "sparkles") { setRole(nil, of: layer) }
          .disabled(layer.pcbRole == nil)
      } label: {
        Image(systemName: "pencil")
      }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Change role")
    }
    .padding(10).background(role.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    .overlay(RoundedRectangle(cornerRadius: 10).stroke(role.tint.opacity(0.35)))
    .accessibilityElement(children: .contain).accessibilityLabel("\(layer.name), \(role.shortTitle)")
  }
  private func roleSource(_ layer: Layer) -> String {
    layer.pcbRole != nil
      ? "set manually" : PCBRole.detectedFromX2(layer) != nil ? "from Gerber X2" : "from name"
  }
  private func setRole(_ role: PCBRole?, of layer: Layer) {
    guard let i = model.project.layers.firstIndex(where: { $0.id == layer.id }) else { return }
    model.checkpoint()
    model.project.layers[i].pcbRole = role
  }
  private var nextPage: Int { flow.first { $0 > page } ?? 5 }
  private var previousPage: Int { extras.contains(page) ? 2 : flow.last { $0 < page } ?? 0 }
  /// Status of a page from the readiness findings and the work done on it.
  private func state(_ i: Int) -> StepState {
    let found = preflight.filter { $0.page == i }
    if found.contains(where: \.blocking) { return .blocked }
    if !found.isEmpty { return .warning }
    switch i {
    case 0: return model.project.fabrication == nil ? .idle : .done
    case 1: return setup.tools.isEmpty ? .idle : .done
    case 2: return steps.isEmpty ? .idle : .done
    case 5: return package == nil ? .idle : .done
    default: return .idle
    }
  }
  private func stepButton(_ i: Int, number: Int?) -> some View {
    let found = preflight.filter { $0.page == i }
    return Button {
      page = i
    } label: {
      HStack(spacing: 9) {
        Image(systemName: icons[i]).frame(width: 20)
        Text(pages[i]).fontWeight(page == i ? .semibold : .regular)
        Spacer()
        if number != nil || state(i) != .idle { StatusBadge(state: state(i)) }
      }.padding(.horizontal, 10).padding(.vertical, 8).contentShape(Rectangle())
    }.buttonStyle(.plain)
      .background(
        page == i ? Color.orange.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 8)
      )
      .help(found.isEmpty ? pages[i] : found.map(\.message).joined(separator: "\n"))
      .accessibilityLabel(number.map { "\(pages[i]), step \($0)" } ?? pages[i])
      .accessibilityValue(page == i ? "Current step" : "")
      .keyboardShortcut(KeyEquivalent(Character(String(i + 1))), modifiers: [.command, .option])
  }
  private func showRequestedPage() {
    guard let requested = model.fabricationPage else { return }
    page = requested
    model.fabricationPage = nil
  }
  private func invalidateFindings() {
    findings = []
    report = "Selection or rules changed. Run geometry checks again."
  }

  private func changeSetup(
    coalescing key: String? = nil, _ action: (inout FabricationSetup) -> Void
  ) {
    var next = setup
    action(&next)
    guard next != setup else { return }
    model.checkpoint(coalescing: key)
    model.project.fabrication = next
  }
  private func field(
    _ label: String, _ binding: Binding<Double>, unit: String = "mm", symbol: String? = nil
  ) -> some View {
    HStack {
      if let symbol { Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 18) }
      Text(label).frame(width: 130, alignment: .leading)
      TextField(label, value: binding, format: .decimal()).frame(width: 110).textFieldStyle(
        .roundedBorder)
      Text(unit).foregroundStyle(.secondary)
    }
  }
  private func setupValue(_ key: WritableKeyPath<FabricationSetup, Double>) -> Binding<Double> {
    Binding(
      get: { setup[keyPath: key] }, set: { value in changeSetup { $0[keyPath: key] = value } })
  }
  private func machineValue(_ key: WritableKeyPath<MachineProfile, Double>) -> Binding<Double> {
    Binding(
      get: { setup.machine[keyPath: key] },
      set: { value in changeSetup { $0.machine[keyPath: key] = value } })
  }
  private func layerPicker(_ title: String, _ selection: Binding<UUID?>, kinds: [LayerKind]? = nil)
    -> some View
  {
    Picker(title, selection: selection) {
      Text("Choose layer…").tag(nil as UUID?)
      ForEach(model.project.layers.filter { kinds == nil || kinds!.contains($0.kind) }) { l in
        Text(l.name).tag(Optional(l.id))
      }
    }
  }
  private func section(_ title: String, _ subtitle: String) -> some View {
    HStack(spacing: 8) {
      Text(title).font(.title2.bold())
      InfoButton(subtitle)
    }
  }
  /// A control with its explanation one click away.
  private func explained<V: View>(_ text: String, @ViewBuilder _ content: () -> V) -> some View {
    HStack(spacing: 6) {
      content()
      InfoButton(text)
    }
  }

  /// The role tiles; they stay editable under the board card.
  private var layersBlock: some View {
    VStack(alignment: .leading, spacing: 10) {
      if model.project.board == nil {
        HStack(spacing: 8) {
          Text("PCB layers").font(.headline)
          InfoButton(Self.rolesHelp)
        }
      }
      LazyVGrid(
        columns: [GridItem(.adaptive(minimum: 250), spacing: 10)], alignment: .leading,
        spacing: 10
      ) {
        ForEach(artworkLayers) { layer in roleTile(layer) }
      }
    }
  }
  static let rolesHelp =
    "Roles decide what the planner makes: isolation for copper, holes for drill layers and the cutout for the outline. Roles are detected from Gerber X2 attributes or file names; choose another role when a guess is wrong."

  private var setupPage: some View {
    VStack(alignment: .leading, spacing: 18) {
      section(
        "Board & stock",
        "Choose a machine profile, then enter measured stock dimensions. Limits remain editable for other CNCs."
      )
      if model.project.board != nil {
        BoardCard(model: model, rolesHelp: Self.rolesHelp)
        layersBlock
      }
      Button("Start with Carvera Air PCB setup", systemImage: "wand.and.stars") {
        model.checkpoint()
        model.project = AirRecipe.apply(to: model.project)
        message =
          "Air setup: 150 × 100 mm stock, 5 mm retract, controller leveling, 0.1 mm engraving. Verify stock thickness and loaded cutters."
      }.buttonStyle(.borderedProminent)
      Picker(
        "Machine profile",
        selection: Binding(
          get: { setup.machine.id },
          set: { id in
            if let p = MachineProfile.presets.first(where: { $0.id == id }) {
              changeSetup {
                $0.machine = p
                $0.controllerLeveling = false
              }
            }
          })
      ) { ForEach(MachineProfile.presets) { p in Text(p.name).tag(p.id) } }
      if model.project.board == nil { layersBlock }
      GroupBox("Stock and placement") {
        VStack(alignment: .leading) {
          field("Stock width", setupValue(\.stockWidth), symbol: "arrow.left.and.right")
          field("Stock height", setupValue(\.stockHeight), symbol: "arrow.up.and.down")
          field("Thickness", setupValue(\.thickness), symbol: "square.3.layers.3d")
          explained(
            "Retract is measured above work zero. Set it above the board, measured surface and fixtures, within your machine’s Z travel."
          ) {
            field(
              "Retract height",
              Binding(
                get: { model.project.machining.safeZ },
                set: { value in
                  model.checkpoint()
                  model.project.machining.safeZ = value
                }), symbol: "arrow.up.to.line")
          }
          field(
            "Board offset X",
            Binding(get: { setup.origin.x }, set: { v in changeSetup { $0.origin.x = v } }),
            symbol: "arrow.right.to.line")
          field(
            "Board offset Y",
            Binding(get: { setup.origin.y }, set: { v in changeSetup { $0.origin.y = v } }),
            symbol: "arrow.up.to.line.compact")
        }.padding(10)
      }
      Button("Place artwork with 3 mm edge margin", systemImage: "rectangle.inset.topleft.filled") {
        let b = Geometry.bounds(artworkLayers.flatMap(\.displayContours))
        changeSetup { $0.origin = Point(3 - b.minX, 3 - b.minY) }
      }
      DisclosureGroup("Machine limits and tool changes") {
        VStack(alignment: .leading) {
          field("Travel width", machineValue(\.width))
          field("Travel height", machineValue(\.height))
          field("Maximum feed", machineValue(\.maxFeed), unit: "mm/min")
          HStack {
            Text("Maximum spindle RPM")
            TextField(
              "RPM",
              value: Binding(
                get: { setup.machine.maxRPM }, set: { v in changeSetup { $0.machine.maxRPM = v } }),
              format: .integer
            ).frame(width: 100)
          }
          Picker(
            "Tool change",
            selection: Binding(
              get: { setup.machine.change }, set: { v in changeSetup { $0.machine.change = v } })
          ) {
            Text("Separate files / GRBL").tag(ToolChangeMode.separateFiles)
            Text("Controller M6 · manual").tag(ToolChangeMode.manualM6)
            if setup.machine.id != "carvera-air" {
              Text("Controller M6 · automatic").tag(ToolChangeMode.automaticM6)
            }
          }
          Label("Configured job limits", systemImage: "info.circle").font(.caption)
            .foregroundStyle(.secondary)
            .help(
              "These are configured job limits. Confirm them against your machine and firmware; M6 behavior belongs to the controller."
            )
        }.padding(8)
      }
      explained(
        "Air starts with the T2 engraver and T3 corn bit used in Makera’s example. Larger holes and slots can use T3; smaller holes still require a suitable cutter. Disable this preference to use matching drills first."
      ) {
        Toggle(
          "Prefer milling holes with existing end mills",
          isOn: Binding(
            get: { setup.preferHoleMilling ?? false },
            set: { value in
              changeSetup { $0.preferHoleMilling = value }
            }))
      }
      GroupBox("Surface leveling") {
        VStack(alignment: .leading, spacing: 10) {
          explained(
            "For Makera, probing and tool calibration happen in Carvera Controller. For offline compensation, import a complete x,y,z CSV grid in millimetres relative to work zero. Choose one method."
          ) {
            Toggle(
              "Use controller auto-leveling",
              isOn: Binding(
                get: { setup.controllerLeveling },
                set: { v in changeSetup { $0.controllerLeveling = v } })
            )
            .disabled(!setup.machine.controllerLeveling)
          }
          HStack {
            Button("Import height map…", systemImage: "square.and.arrow.down") { importMap() }
            Button("Remove map", systemImage: "trash") {
              model.checkpoint()
              model.project.heightMap = nil
            }.disabled(model.project.heightMap == nil)
            Text(
              model.project.heightMap.map { "\($0.xs.count) × \($0.ys.count) samples" }
                ?? "No baked map"
            ).font(.caption)
          }
        }.padding(10)
      }
      if setup.machine.id.hasPrefix("carvera") {
        HStack(spacing: 12) {
          Label(
            setup.machine.change == .separateFiles
              ? "Tools change between files"
              : setup.machine.change == .manualM6 ? "Manual tool-change prompts" : "ATC magazine",
            systemImage: "wrench.adjustable"
          ).help(
            setup.machine.change == .separateFiles
              ? "Change and calibrate tools between individual files."
              : setup.machine.change == .manualM6
                ? "Air: prepare collared tools and follow manual change prompts."
                : "Carvera: load the assigned ATC magazine slots.")
          Link(
            destination: URL(string: "https://wiki.makera.com/en/Air/Manual/Air-LED-Light")!
          ) { Label("Makera guide", systemImage: "book") }
        }.font(.callout)
      }
    }
  }

  private var toolsPage: some View {
    VStack(alignment: .leading, spacing: 15) {
      section(
        "Cutters",
        "Values are per tool and remain editable. Makera presets cite the manufacturer's starting values; verify with your material."
      )
      HStack {
        Button("Load Makera PCB tools", systemImage: "arrow.down.circle") {
          do {
            let refreshed = try ToolLibrary.applyingMakeraPCB(to: setup)
            changeSetup { $0 = refreshed }
            message = "Makera feeds refreshed. Tool IDs, assignments and custom cutters retained."
          } catch { message = error.localizedDescription }
          selectedTool = setup.tools.first?.id
        }
        Button("Add tool", systemImage: "plus") {
          let occupied = Set(setup.tools.map(\.number))
          guard let n = (1...setup.machine.slots).first(where: { !occupied.contains($0) }) else {
            message = "No free tool number in this profile."
            return
          }
          changeSetup { $0.tools.append(Cutter(name: "Custom tool", number: n, diameter: 1)) }
        }
      }
      ForEach(setup.tools) { tool in
        CutterEditor(
          tool: Binding(
            get: { setup.tools.first { $0.id == tool.id } ?? tool },
            set: { next in
              // Typing a tool name changes only the name; merge those keystrokes into one undo step.
              var renamed = setup.tools.first { $0.id == tool.id }
              let nameOnly = renamed.map { $0.name != next.name } ?? false
              renamed?.name = next.name
              changeSetup(coalescing: nameOnly && renamed == next ? "tool name \(tool.id)" : nil) { s in
                if let i = s.tools.firstIndex(where: { $0.id == tool.id }) { s.tools[i] = next }
              }
            }), depth: cutDepth
        ) {
          guard !steps.contains(where: { $0.toolID == tool.id }) else {
            message =
              "This cutter is assigned to a job step. Reassign or remove that step before deleting its tool."
            return
          }
          changeSetup { $0.tools.removeAll { $0.id == tool.id } }
        }
      }
    }
  }

  private var jobPage: some View {
    VStack(alignment: .leading, spacing: 16) {
      // The mask-boundary warning has its own hint with the fix below the first stage.
      let warnings = model.planWarnings.filter { !(pauseBlocked && $0 == JobStages.pauseConflictMessage) }
      if !warnings.isEmpty { PlanWarningLine(warnings: warnings) }
      section(
        "Machining sequence",
        "Each step stores its layer, cutter and depth, in the stage and group where it belongs. The board stays clamped within a stage; the solder mask goes on between stages. Cut the outline last in its stage. The planner splits mixed drill sizes and assigns holes/slots to matching cutters."
      )
      HStack(spacing: 10) {
        Button(steps.isEmpty ? "Plan complete PCB job" : "Update plan", systemImage: "wand.and.stars") {
          suggestJob()
        }.buttonStyle(.borderedProminent)
          .help(
            steps.isEmpty
              ? "Create isolation, holes and cutout steps from the PCB layer roles."
              : "Plan again with the current options; steps you made or edited stay (undoable)")
        Button("Restore deleted steps", systemImage: "arrow.uturn.backward.circle") {
          model.restoreDeletedSteps()
        }.disabled(model.project.jobPlan?.dismissedKeys.isEmpty ?? true)
          .help("Plan the steps again that you deleted from the plan")
        Button("Split drill layer", systemImage: "square.split.2x1") {
          if let l = selected, l.kind == .drill {
            model.add(CAM.splitDrills(l))
            message = "One layer per diameter added. Assign each its matching drill."
          }
        }.help("Add one drill layer per hole diameter of the selected source layer.")
      }
      addStepBar
      stageSection(.machining)
      if pauseBlocked { pauseHint }
      stageSection(.afterMask)
      explained(
        "Suggested sequences are editable starting points, not automatic approval to machine."
      ) {
        Button("Validate and build job", systemImage: "hammer") { build() }
          .buttonStyle(.borderedProminent).disabled(working)
      }
    }
  }
  /// The combined program would not pause at the stage boundary: same tool on both sides.
  private var pauseBlocked: Bool {
    let enabled = steps.filter(\.enabled)
    return JobStages.present(enabled).count > 1 && setup.resolvedOutput == .combined
      && setup.machine.change != .separateFiles
      && JobStages.pauseConflict(enabled, tools: setup.tools)
  }
  private var pauseHint: some View {
    HStack(spacing: 8) {
      Label("No tool change at the mask boundary: the controller will not pause", systemImage: StepState.warning.symbol)
        .foregroundStyle(StepState.warning.tint).font(.callout)
      InfoButton(JobStages.pauseConflictMessage)
      Button("One program per stage", systemImage: "square.stack") {
        changeSetup { $0.output = .perStage }
      }.controlSize(.small).help("Export one program per stage instead")
      Spacer(minLength: 0)
    }.padding(.horizontal, 10).padding(.vertical, 7)
      .background(StepState.warning.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
  }
  private var toolNames: [Int: String] {
    Dictionary(setup.tools.map { ($0.number, $0.name) }, uniquingKeysWith: { a, _ in a })
  }
  /// Adds a step of any operation to a stage.
  private func addMenu(_ stage: JobStage) -> some View {
    Menu {
      ForEach(JobOperation.allCases, id: \.self) { operation in
        Button(operation.title, systemImage: operation.symbol) { addStep(operation, stage: stage) }
      }
    } label: {
      Image(systemName: "plus")
    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
      .help("Add a step to \(stage.title)").accessibilityLabel("Add step to \(stage.title)")
  }
  /// One stage: header and a card per group; an empty stage is a slim row that offers a first step.
  @ViewBuilder private func stageSection(_ stage: JobStage) -> some View {
    let inStage = steps.filter { $0.resolvedStage == stage }
    let program = package?.stages.first { $0.stage == stage }
    let order = Dictionary(
      uniqueKeysWithValues: JobStages.ordered(steps).enumerated().map { ($1.id, $0 + 1) })
    if inStage.isEmpty {
      DashedRow(text: stage == .afterMask ? "After solder mask" : stage.title, tint: stage.tint)
        .overlay {
          // The menu covers the whole row so a tap anywhere offers the operations.
          Menu {
            ForEach(JobOperation.allCases, id: \.self) { operation in
              Button(operation.title, systemImage: operation.symbol) { addStep(operation, stage: stage) }
            }
          } label: {
            Rectangle().fill(.clear).frame(maxWidth: .infinity, maxHeight: .infinity)
              .contentShape(Rectangle())
          }.menuStyle(.borderlessButton).menuIndicator(.hidden)
            .accessibilityLabel("Add a step to \(stage.title)")
        }.help("Add a step to \(stage.title)")
    } else {
      VStack(alignment: .leading, spacing: 10) {
        StageHeader(
          stage: stage, minutes: program?.minutes,
          tools: inStage.filter(\.enabled).toolNumbers(setup.tools), names: toolNames
        ) { addMenu(stage) }
        ForEach(JobGroup.allCases, id: \.self) { group in
          let list = inStage.filter { $0.operation.group == group }
          if !list.isEmpty {
            let key = "\(stage.rawValue).\(group.rawValue)"
            let minutes = package.map { p in
              list.reduce(0) { sum, step in sum + (p.summaries.first { $0.id == step.id }?.minutes ?? 0) }
            }
            GroupCard(
              group: group, count: list.count, tools: list.filter(\.enabled).toolNumbers(setup.tools),
              names: toolNames, minutes: minutes,
              expanded: Binding(
                get: { !collapsedGroups.contains(key) },
                set: { if $0 { collapsedGroups.remove(key) } else { collapsedGroups.insert(key) } })
            ) {
              groupAddButton(group, stage: stage)
            } content: {
              ForEach(list) { step in stepRow(order[step.id] ?? 0, step) }
            }
          }
        }
      }
    }
  }
  @ViewBuilder private func groupAddButton(_ group: JobGroup, stage: JobStage) -> some View {
    let operations = JobOperation.allCases.filter { $0.group == group }
    if let first = operations.first {
      Menu {
        ForEach(operations, id: \.self) { operation in
          Button(operation.title, systemImage: operation.symbol) { addStep(operation, stage: stage) }
        }
      } label: {
        Image(systemName: "plus")
      } primaryAction: {
        addStep(first, stage: stage)
      }.menuStyle(.borderlessButton).fixedSize()
        .help("Add a \(first.title.lowercased()) step to \(group.title)")
        .accessibilityLabel("Add step to \(group.title)")
    }
  }
  private var addStepBar: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 10) {
        Image(systemName: "plus.circle").foregroundStyle(.secondary)
        layerPicker("Source", $selectedLayer).labelsHidden().frame(maxWidth: 220)
        Picker("Operation", selection: $chosenOperation) {
          ForEach(JobOperation.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) }
        }.labelsHidden().frame(maxWidth: 200)
        Picker("Tool", selection: $selectedTool) {
          Text("Choose tool…").tag(nil as UUID?)
          ForEach(setup.tools.filter { ToolLibrary.supports($0, operation: chosenOperation) }) {
            Text("T\($0.number) · \($0.name)").tag(Optional($0.id))
          }
        }.labelsHidden().frame(maxWidth: 240)
        HStack(spacing: 4) {
          Image(systemName: "arrow.down.to.line").foregroundStyle(.secondary)
          TextField("Final cut depth", value: $cutDepth, format: .decimal()).frame(width: 64)
            .textFieldStyle(.roundedBorder)
          Text("mm").foregroundStyle(.secondary)
        }.help("Final cut depth")
        Button("Add step", systemImage: "plus") { addStep() }.disabled(selectedTool == nil)
      }
      if let tool = setup.tools.first(where: { $0.id == selectedTool }),
        let width = try? tool.effectiveDiameter(depth: cutDepth)
      {
        HStack(spacing: 6) {
          Chip(text: "\(number(width,3)) mm wide", symbol: "arrow.left.and.right")
          Chip(text: "\(tool.rpm) rpm", symbol: "gauge.with.dots.needle.67percent")
          Chip(text: "XY \(number(tool.feed,0))", symbol: "arrow.right")
          Chip(text: "Z \(number(tool.plunge,0))", symbol: "arrow.down")
          Chip(text: "\(number(tool.stepDown,3)) mm/pass", symbol: "square.3.layers.3d.down.right")
        }.help("Effective cutting width at this depth, spindle speed, XY/plunge feed (mm/min) and depth per pass.")
          .padding(.leading, 28)
      }
    }.padding(12).background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
  }
  private func addStep() {
    guard let l = selected, let tool = setup.tools.first(where: { $0.id == selectedTool }) else {
      message = "Choose a layer and a tool."
      return
    }
    model.checkpoint()
    var step = JobStep(
      name: l.name, layerID: l.id, toolID: tool.id, operation: chosenOperation, depth: cutDepth)
    step.origin = .manual
    model.project.jobSteps = (model.project.jobSteps ?? []) + [step]
  }
  /// The layer a new step of this operation starts on.
  private func defaultLayer(for operation: JobOperation) -> Layer? {
    let layers = model.project.layers
    switch operation {
    case .drilling, .holeMilling: return layers.first { $0.kind == .drill }
    case .cutout: return layers.first { PCBRole.inferred(for: $0) == .outline }
    case .isolation, .clearing:
      return selected.flatMap { $0.kind == .copper ? $0 : nil } ?? layers.first { $0.kind == .copper }
    case .preparedPaths: return layers.first { $0.kind == .toolpath || $0.kind == .geometry }
    case .maskOpening:
      return layers.first { MaskOpenings.isMaskLayer($0) } ?? layers.first { $0.kind == .copper }
    }
  }
  /// A new manual step with the operation's defaults: first supporting cutter, the stage it is added to.
  private func addStep(_ operation: JobOperation, stage: JobStage) {
    guard let tool = setup.tools.first(where: { ToolLibrary.supports($0, operation: operation) })
    else {
      message = "No cutter supports \(operation.title.lowercased()). Add one on the Tools page."
      return
    }
    guard let layer = defaultLayer(for: operation) ?? model.project.layers.first else {
      message = "Import a layer for \(operation.title.lowercased()) first."
      return
    }
    let through = [.drilling, .holeMilling, .cutout].contains(operation)
    var step = JobStep(
      name: "\(operation.title): \(layer.name)", layerID: layer.id, toolID: tool.id,
      operation: operation, depth: operation.defaultDepth(thickness: setup.thickness))
    if through { step.throughAllowance = 0.1 }
    step.stage = stage
    step.origin = .manual
    model.checkpoint()
    model.project.jobSteps = (model.project.jobSteps ?? []) + [step]
    collapsedGroups.remove("\(stage.rawValue).\(operation.group.rawValue)")
    expandedSteps.insert(step.id)
  }
  /// Moving or editing a planned step makes it the user's, so planning again keeps it.
  private func markManual(_ i: Int) {
    if model.project.jobSteps?[i].origin == .planned { model.project.jobSteps?[i].origin = .manual }
  }
  private func moveStep(_ id: UUID, to stage: JobStage) {
    guard let i = steps.firstIndex(where: { $0.id == id }), steps[i].resolvedStage != stage else {
      return
    }
    model.checkpoint()
    model.project.jobSteps?[i].stage = stage
    markManual(i)
  }
  @ViewBuilder private func stageMenu(_ step: JobStep) -> some View {
    ForEach(JobStage.allCases, id: \.self) { stage in
      Button("Move to \(stage.title)", systemImage: stage.symbol) { moveStep(step.id, to: stage) }
        .disabled(step.resolvedStage == stage)
    }
  }
  /// One line per step: operation, name and chips for layer, cutter and depth; details expand.
  private func stepRow(_ n: Int, _ step: JobStep) -> some View {
    let layer = model.project.layers.first { $0.id == step.layerID }
    let tool = setup.tools.first { $0.id == step.toolID }
    // Planner-generated drill groups are marked auxiliary so they are not re-planned; show them as holes.
    let role = layer.map { $0.kind == .drill ? PCBRole.drills : PCBRole.inferred(for: $0) }
    let expanded = expandedSteps.contains(step.id)
    let depth = (try? step.resolvedDepth(setup)) ?? step.depth
    let summary = package?.summaries.first { $0.id == step.id }
    let siblings = steps.filter {
      $0.resolvedStage == step.resolvedStage && $0.operation.group == step.operation.group
    }
    let place = siblings.firstIndex { $0.id == step.id } ?? 0
    return VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        ZStack {
          Circle().fill(step.operation.tint.opacity(0.2))
          Image(systemName: step.operation.symbol).foregroundStyle(step.operation.tint)
        }.frame(width: 30, height: 30)
          .overlay(alignment: .bottomTrailing) {
            Text("\(n)").font(.system(size: 9, weight: .bold)).padding(2)
              .background(.background, in: Circle())
          }
          .help(step.operation.title)
        VStack(alignment: .leading, spacing: 4) {
          TextField("Step name", text: stepValue(step, \.name, coalescing: true))
            .textFieldStyle(.plain).font(.headline)
          HStack(spacing: 6) {
            Chip(
              text: layer?.name ?? "Missing layer", symbol: role?.symbol ?? "exclamationmark.triangle",
              tint: role?.tint ?? .red)
            Chip(
              text: tool.map { "T\($0.number) · \($0.name)" } ?? "Missing cutter",
              symbol: "wrench.and.screwdriver", tint: tool == nil ? .red : .secondary)
            Chip(
              text: step.throughAllowance != nil
                ? "Through +\(number(step.throughAllowance ?? 0,2))" : "Z \(number(depth,2))",
              symbol: "arrow.down.to.line")
            if step.operation == .isolation {
              Chip(text: "\(step.options?.passes ?? 2) passes", symbol: "square.stack")
            }
            if step.operation == .cutout {
              Chip(text: "\(step.options?.tabs ?? 4) tabs", symbol: "pause.rectangle")
            }
          }
          if let summary, summary.skipped || !summary.contextNotes.isEmpty {
            HStack(spacing: 6) {
              if summary.skipped {
                Chip(text: "Skipped", symbol: "forward.end.fill", tint: .orange)
                  .help(summary.contextNotes.joined(separator: " "))
              } else {
                ForEach(summary.contextNotes, id: \.self) {
                  Chip(text: $0, symbol: "sparkles", tint: .green).help($0)
                }
              }
            }
          }
        }
        Spacer()
        if step.origin == .manual {
          Image(systemName: "hand.draw").foregroundStyle(.secondary)
            .help("Edited or added by you — kept when you update the plan. Steps the planner made are replaced.")
            .accessibilityLabel("Added or edited by you")
        }
        Toggle(isOn: stepValue(step, \.enabled)) {
          Image(systemName: step.enabled ? "checkmark.circle.fill" : "circle")
        }.toggleStyle(.button).buttonStyle(.borderless)
          .foregroundStyle(step.enabled ? Color.green : Color.secondary)
          .help(step.enabled ? "Included in job" : "Excluded from job")
          .accessibilityLabel("Include in job")
        Button {
          if expanded { expandedSteps.remove(step.id) } else { expandedSteps.insert(step.id) }
        } label: {
          Image(systemName: expanded ? "chevron.up" : "slider.horizontal.3")
        }.buttonStyle(.borderless).help(expanded ? "Hide settings" : "Edit settings")
        Menu {
          stageMenu(step)
        } label: {
          Image(systemName: "arrow.up.arrow.down")
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
          .help("Move to the other stage (now \(step.resolvedStage.title))")
          .accessibilityLabel("Move to stage")
        Button {
          moveStep(step.id, by: -1)
        } label: {
          Image(systemName: "arrow.up")
        }.buttonStyle(.borderless).disabled(place == 0).help("Move earlier")
        Button {
          moveStep(step.id, by: 1)
        } label: {
          Image(systemName: "arrow.down")
        }.buttonStyle(.borderless).disabled(place == siblings.count - 1).help("Move later")
        Button {
          model.deleteStep(step.id)
        } label: {
          Image(systemName: "trash")
        }.buttonStyle(.borderless)
          .help(
            step.origin == .planned
              ? "Remove step; updating the plan leaves it out (Restore deleted steps brings it back)"
              : "Remove step")
      }
      if expanded { stepDetails(step).padding(.leading, 40) }
    }
    .padding(10).opacity(step.enabled ? (summary?.skipped == true ? 0.7 : 1) : 0.55)
    .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
    .overlay(alignment: .leading) {
      RoundedRectangle(cornerRadius: 2).fill(step.operation.tint).frame(width: 3).padding(.vertical, 8)
    }
    .contextMenu { stageMenu(step) }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Step \(n), \(step.name), \(step.resolvedStage.title)")
  }
  @ViewBuilder private func stepDetails(_ step: JobStep) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Picker("Layer", selection: stepValue(step, \.layerID)) {
        ForEach(model.project.layers) { Text($0.name).tag($0.id) }
      }
      Picker("Cutter", selection: stepValue(step, \.toolID)) {
        ForEach(setup.tools.filter { ToolLibrary.supports($0, operation: step.operation) }) {
          Text("T\($0.number) · \($0.name)").tag($0.id)
        }
      }
      if [.drilling, .holeMilling, .cutout].contains(step.operation) {
        Toggle(
          "Follow stock thickness",
          isOn: Binding(
            get: { step.throughAllowance != nil },
            set: { enabled in
              stepValue(step, \.throughAllowance).wrappedValue = enabled ? 0.1 : nil
            }))
      }
      if step.throughAllowance != nil {
        explained(
          "Final Z: \(number((try? step.resolvedDepth(setup)) ?? step.depth,3)) mm · follows measured stock thickness"
        ) {
          field(
            "Breakthrough",
            Binding(
              get: { step.throughAllowance ?? 0.1 },
              set: { value in stepValue(step, \.throughAllowance).wrappedValue = value }))
        }
      } else {
        field("Final cut depth", stepValue(step, \.depth))
      }
      Stepper(
        "Isolation passes: \(step.options?.passes ?? 2)", value: optionValue(step, \.passes),
        in: 1...100)
      field("Overlap (0–0.99)", optionValue(step, \.overlap), unit: "fraction")
      if step.operation == .clearing {
        layerPicker("Board boundary", optionValue(step, \.boundaryLayerID))
      }
      if step.operation == .cutout {
        field("Outline allowance", optionValue(step, \.outlineMargin))
        Stepper(
          "Holding tabs: \(step.options?.tabs ?? 4)", value: optionValue(step, \.tabs), in: 0...20)
        explained("Zero allowance cuts to the design size. Tabs are full-height bridges.") {
          field("Tab width", optionValue(step, \.tabWidth))
        }
      }
    }.frame(maxWidth: 520, alignment: .leading)
  }

  private var checksPage: some View {
    VStack(alignment: .leading, spacing: 14) {
      section(
        "Geometry checks",
        "Geometric checks are not an electrical/netlist DRC. Witness coordinates identify where a rule needs attention."
      )
      layerPicker("Copper", $selectedLayer, kinds: [.copper])
      layerPicker("Drills (optional)", $drillLayer, kinds: [.drill])
      layerPicker("Outline (optional)", $outlineLayer, kinds: [.geometry])
      field("Copper spacing", $rules.copperClearance)
      field("Edge spacing", $rules.edgeClearance)
      field("Annular ring", $rules.annularRing)
      field("Minimum drill", $rules.minDrill)
      Button("Run geometry checks") { runChecks() }.buttonStyle(.borderedProminent).disabled(
        working)
      Text(report).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
      if !findings.isEmpty {
        Button("Show witness marks on canvas") {
          let contours = findings.flatMap(\.witnesses).map {
            Contour.circle(center: $0, radius: 0.25, segments: 16)
          }
          model.add([Layer(name: "DFM witness marks", kind: .geometry, contours: contours)])
          model.showFabrication = false
        }
      }
    }
  }

  private var artworkPage: some View {
    VStack(alignment: .leading, spacing: 16) {
      section(
        "Artwork & layout",
        "Every operation creates new layers. Select a source, set dimensions, then inspect the result in the main canvas."
      )
      layerPicker("Source layer", $selectedLayer)
      GroupBox("Whole-board layout") {
        VStack(alignment: .leading, spacing: 9) {
          HStack {
            Stepper("Columns \(columns)", value: $columns, in: 1...20)
            Stepper("Rows \(rows)", value: $rows, in: 1...20)
          }
          field("Panel gap", $gap)
          field("Flip axis X", $axis)
          HStack {
            Button("Panel all artwork") { panel() }
            Button("Flip all artwork") {
              let layers = artworkLayers
              let flipAxis = axis
              model.perform { try BoardLayout.flip(layers, axisX: flipAxis) }
            }
            Button("Registration holes") {
              let x = axis
              model.perform {
                [try BoardLayout.registrationHoles(center: Point(x, 0), spacing: 20, diameter: 3)]
              }
            }
          }
          TextField("Source points: x,y;x,y", text: $sourcePoints).textFieldStyle(.roundedBorder)
          TextField("Target points: x,y;x,y", text: $targetPoints).textFieldStyle(.roundedBorder)
          Button("Align selected layer to two points") { align() }
        }.padding(10)
      }
      GroupBox("Manufacturing geometry") {
        VStack(alignment: .leading, spacing: 10) {
          field("Diameter / offset", $value)
          field("Margin", $margin)
          field("Thieving pitch", $pitch)
          HStack {
            Button("Thieving") {
              let margin = margin
              let value = value
              let pitch = pitch
              generate { l in
                [
                  try Artwork.thieving(
                    l, margin: margin, clearance: value, diameter: value, pitch: pitch)
                ]
              }
            }
            Button("Cross markers") {
              let margin = margin
              let value = value
              generate { l in
                [try Artwork.markers(bounds: l.bounds, size: 2, width: value, margin: margin)]
              }
            }
            Button("Extract drills") {
              let value = value
              generate { l in [try Artwork.extractDrills(l, diameter: value)] }
            }
            Button("Mask openings") {
              let value = value
              generate { l in [try Artwork.mask(l, expansion: value)] }
            }
          }
          HStack {
            Button("Actual-outline cutout") {
              let s = model.project.machining
              generate { l in [try BoardOutline.cutout(l, settings: s)] }
            }
            TextField("Rest cutters, mm", text: $restDiameters).textFieldStyle(.roundedBorder)
            Button("Rest pocket") { rest() }
            InfoButton(
              "Cutout/rest use the main inspector's cutter/depth settings. Tabs remain full-height bridges. Rest pocket operates on the selected closed region, not raw copper clearance."
            )
          }
        }.padding(10)
      }
      GroupBox("Artwork import and film") {
        VStack(alignment: .leading, spacing: 10) {
          TextField("QR content", text: $qrText).textFieldStyle(.roundedBorder)
          field("QR / image width", $artworkWidth)
          HStack {
            Button("Create QR") {
              let text = qrText
              let width = artworkWidth
              model.perform { [try Artwork.qr(text, width: width)] }
            }
            Button("Import image / PDF…") { importArtwork() }
            Button("Export scale PDF film…") { exportFilm() }.disabled(selected == nil)
            InfoButton(
              "Raster/PDF import is thresholded at up to 256 pixels; PDF uses page 1 at media-box scale. Fine features need inspection. Film PDF is vector output with physical dimensions."
            )
          }
        }.padding(10)
      }
    }
  }

  private var exportPage: some View {
    VStack(alignment: .leading, spacing: 18) {
      section(
        "Export",
        "Rebuild after any project or setup change. Export contains NC, the project snapshot, tools, job steps and a setup sheet."
      )
      outputPicker
      if pauseBlocked { pauseWarning }
      if let package { jobTimeline(package) }
      exportStages
      HStack(spacing: 10) {
        Button(package == nil ? "Build job" : "Rebuild job", systemImage: "hammer") { build() }
          .buttonStyle(.borderedProminent).disabled(working)
        Button("Export job folder…", systemImage: "square.and.arrow.up") { exportJob() }
          .disabled(package == nil || working)
        Button("Machine controller", systemImage: "cube.transparent") { openWindow(id: "controller") }
          .help("Open the 3D machine controller")
        if let exportedFolder {
          Button("Show in Finder", systemImage: "folder") {
            NSWorkspace.shared.activateFileViewerSelecting([exportedFolder])
          }
        }
      }
      FabricationPreview(project: model.project, package: package)
      DisclosureGroup {
        VStack(alignment: .leading, spacing: 8) {
          ForEach(
            Array(
              ControllerHandoff.instructions(setup: setup, project: model.project).enumerated()),
            id: \.offset
          ) { index, text in
            Label(text, systemImage: "\(index+1).circle").fixedSize(horizontal: false, vertical: true)
          }
          Button("Copy setup instructions", systemImage: "doc.on.clipboard") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(
              ControllerHandoff.instructions(setup: setup, project: model.project).joined(
                separator: "\n\n"), forType: .string)
            message = "Controller setup instructions copied."
          }
        }.padding(.top, 6)
      } label: {
        Label("Machine setup checklist", systemImage: "checklist")
      }
      if let package {
        DisclosureGroup {
          VStack(alignment: .leading, spacing: 6) {
            ForEach(package.files.indices, id: \.self) { i in
              DisclosureGroup(package.files[i].name) {
                ScrollView([.horizontal, .vertical]) {
                  Text(package.files[i].code).font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                }.frame(height: 180)
              }
            }
            ForEach(Array(package.instructions.enumerated()), id: \.offset) { i, text in
              Label(text, systemImage: "\(i+1).circle").font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            }
            Button("Add toolpath preview layers", systemImage: "square.3.layers.3d.down.right") {
              model.add(package.paths)
              message = "Preview layers added; rebuild to refresh export."
            }
          }.padding(.top, 6)
        } label: {
          Label("NC files (\(package.files.count))", systemImage: "doc.text")
        }
      }
    }
  }
  /// One program for the job, one per stage, or one file per step (machines without M6 only get files).
  private var outputPicker: some View {
    let hasM6 = setup.machine.change != .separateFiles
    return HStack(spacing: 10) {
      OutputSegment(
        selection: Binding(
          get: { setup.resolvedOutput }, set: { v in changeSetup { $0.output = v } }),
        isEnabled: { hasM6 || $0 == .perStep },
        reason: "This machine profile has no M6 tool changes."
      ).frame(maxWidth: 720)
      InfoButton(
        hasM6
          ? "One program: 00_complete_job.nc runs every step of every stage and you start it once. At each new tool the spindle stops, the controller asks for the tool (M6) and measures it, then cutting resumes; the pause for the solder mask is such a tool change. One program per stage: one file per stage, started again after the mask. One file per step: numbered files you load one at a time."
          : "This machine profile has no M6 tool changes, so each step is exported as its own numbered file. Change and re-zero the tool between files."
      )
    }
  }
  /// The combined program cannot pause at the mask: say so and offer the fix.
  private var pauseWarning: some View {
    HStack(spacing: 8) {
      Label(JobStages.pauseConflictMessage, systemImage: StepState.warning.symbol)
        .foregroundStyle(StepState.warning.tint).font(.callout)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 8)
      Button("Export one program per stage", systemImage: "square.stack") {
        changeSetup { $0.output = .perStage }
      }
    }.padding(10).background(StepState.warning.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
  }
  /// Stages that have steps, in order.
  private var presentStages: [JobStage] {
    JobStage.allCases.filter { stage in steps.contains { $0.resolvedStage == stage } }
  }
  /// The whole job in run order: tools per stage with the mask pause between stages, and totals.
  private func jobTimeline(_ package: JobPackage) -> some View {
    let names = Dictionary(
      package.summaries.map { ($0.toolNumber, $0.toolName) }, uniquingKeysWith: { a, _ in a })
    return HStack(spacing: 8) {
      ForEach(Array(package.stages.enumerated()), id: \.element.id) { n, program in
        if n > 0 {
          Image(systemName: "arrow.right").foregroundStyle(.secondary)
          if program.startsWithPause {
            Chip(text: "Mask", symbol: "pause.circle", tint: .orange).help(JobStages.betweenStages)
          } else {
            Chip(text: "Mask", symbol: "square.fill.on.square", tint: .secondary)
              .help(JobStages.betweenStages)
          }
          Image(systemName: "arrow.right").foregroundStyle(.secondary)
        }
        ToolChips(numbers: program.toolSequence, names: names)
      }
      Divider().frame(height: 18)
      Chip(
        text: "\(package.toolChanges) tool change\(package.toolChanges == 1 ? "" : "s")",
        symbol: "arrow.triangle.2.circlepath")
      Chip(text: "\(number(package.cuttingMinutes,1)) min", symbol: "clock")
      Chip(text: "\(package.files.count) file\(package.files.count == 1 ? "" : "s")", symbol: "doc")
      explained(
        "Cutting envelope X \(number(package.machiningBounds.minX,2))…\(number(package.machiningBounds.maxX,2)) · Y \(number(package.machiningBounds.minY,2))…\(number(package.machiningBounds.maxY,2)) mm. Use this full envelope when reviewing stock fit and controller probing coverage. The time estimate excludes travel, acceleration, probing and tool changes."
      ) {
        Chip(text: "Envelope", symbol: "viewfinder")
      }
    }.accessibilityElement(children: .contain)
  }
  /// One card per stage with its steps, time and files; the instruction card sits between them.
  private var exportStages: some View {
    VStack(alignment: .leading, spacing: 10) {
      ForEach(Array(presentStages.enumerated()), id: \.element) { n, stage in
        if n > 0 { betweenStages }
        stageCard(stage)
      }
    }
  }
  private func stageCard(_ stage: JobStage) -> some View {
    let list = steps.filter { $0.resolvedStage == stage }
    let program = package?.stages.first { $0.stage == stage }
    let names = Dictionary(setup.tools.map { ($0.number, $0.name) }, uniquingKeysWith: { a, _ in a })
    return VStack(alignment: .leading, spacing: 8) {
      StageHeader(
        stage: stage, minutes: program?.minutes,
        tools: program?.toolSequence ?? list.filter(\.enabled).toolNumbers(setup.tools), names: names
      ) {
        if let program {
          Chip(
            text: "\(program.toolChanges) tool change\(program.toolChanges == 1 ? "" : "s")",
            symbol: "arrow.triangle.2.circlepath")
          fileChips(program.fileNames)
        }
      }
      ForEach(list) { step in
        let tool = setup.tools.first { $0.id == step.toolID }
        let summary = package?.summaries.first { $0.id == step.id }
        HStack(spacing: 10) {
          Toggle(isOn: stepValue(step, \.enabled)) { EmptyView() }.toggleStyle(.checkbox)
            .labelsHidden().help(step.enabled ? "Included in export" : "Not exported")
            .accessibilityLabel("Export \(step.name)")
          Image(systemName: step.operation.symbol).foregroundStyle(step.operation.tint).frame(width: 20)
          Text(step.name).lineLimit(1)
          Spacer()
          if summary?.skipped == true { Chip(text: "Skipped", symbol: "forward.end.fill", tint: .orange) }
          if let tool { Chip(text: "T\(tool.number)", symbol: "wrench.and.screwdriver") }
          if let summary {
            Chip(text: "\(number(summary.minutes,1)) min", symbol: "clock")
              .help("Cutting time estimate: feed and plunge moves; excludes rapids, acceleration and tool changes.")
          }
        }.opacity(step.enabled ? 1 : 0.5)
          .padding(.horizontal, 10).padding(.vertical, 6)
          .background(step.operation.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
      }
    }.padding(12)
      .background(stage.tint.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
      .overlay(RoundedRectangle(cornerRadius: 12).stroke(stage.tint.opacity(0.25)))
  }
  @ViewBuilder private func fileChips(_ names: [String]) -> some View {
    if names.count <= 2 {
      ForEach(names, id: \.self) { Chip(text: $0, symbol: "doc").help($0) }
    } else {
      Chip(text: "\(names.count) files", symbol: "doc.on.doc").help(names.joined(separator: "\n"))
    }
  }
  /// What to do between two stages.
  private var betweenStages: some View {
    let output = setup.resolvedOutput
    let pause = output == .combined && setup.machine.change != .separateFiles
    let text = JobStages.runInstructions(
      output: output, stages: presentStages, separateFiles: setup.machine.change == .separateFiles
    ).joined(separator: "\n\n")
    return HStack(spacing: 10) {
      Image(systemName: pause ? "pause.circle.fill" : "hand.raised.circle.fill")
        .font(.title3).foregroundStyle(.orange)
      VStack(alignment: .leading, spacing: 2) {
        Text("BETWEEN STAGES").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
        Text(
          pause
            ? "Pause: apply and cure the mask, leave the board in place, confirm the tool change"
            : "Stop: apply and cure the mask, refit at the same zero, re-probe Z"
        ).font(.callout.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
      }
      InfoButton(text)
      Spacer(minLength: 0)
    }.padding(.horizontal, 12).padding(.vertical, 9)
      .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
      .overlay(
        RoundedRectangle(cornerRadius: 10).stroke(
          Color.orange.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
      )
      .accessibilityElement(children: .contain).accessibilityLabel("Between stages")
  }

  private var artworkLayers: [Layer] {
    model.project.layers.filter {
      [.copper, .geometry, .drill].contains($0.kind) && $0.generatedForJob != true
    }
  }
  private func generate(_ work: @escaping @Sendable (Layer) throws -> [Layer]) {
    guard let l = selected else {
      message = "Choose a source layer."
      return
    }
    model.perform { try work(l) }
  }
  /// Swaps a step with its neighbour in the same stage and group.
  private func moveStep(_ id: UUID, by d: Int) {
    guard let i = steps.firstIndex(where: { $0.id == id }) else { return }
    let same = steps.indices.filter {
      steps[$0].resolvedStage == steps[i].resolvedStage
        && steps[$0].operation.group == steps[i].operation.group
    }
    guard let p = same.firstIndex(of: i), same.indices.contains(p + d) else { return }
    model.checkpoint()
    model.project.jobSteps?.swapAt(i, same[p + d])
    markManual(same[p + d])
  }
  private func stepValue<T>(
    _ step: JobStep, _ key: WritableKeyPath<JobStep, T>, coalescing: Bool = false
  ) -> Binding<T> {
    Binding(
      get: { steps.first { $0.id == step.id }?[keyPath: key] ?? step[keyPath: key] },
      set: { value in
        guard let i = model.project.jobSteps?.firstIndex(where: { $0.id == step.id }) else {
          return
        }
        model.checkpoint(coalescing: coalescing ? "step \(step.id) \(key)" : nil)
        model.project.jobSteps?[i][keyPath: key] = value
        markManual(i)
      })
  }
  private func optionValue<T>(_ step: JobStep, _ key: WritableKeyPath<JobOptions, T>) -> Binding<T>
  {
    Binding(
      get: { (steps.first { $0.id == step.id }?.options ?? JobOptions())[keyPath: key] },
      set: { value in
        guard let i = model.project.jobSteps?.firstIndex(where: { $0.id == step.id }) else {
          return
        }
        model.checkpoint()
        var options = model.project.jobSteps?[i].options ?? JobOptions()
        options[keyPath: key] = value
        model.project.jobSteps?[i].options = options
        markManual(i)
      })
  }
  private func panel() {
    let layers = artworkLayers
    let b = Geometry.bounds(layers.flatMap(\.displayContours))
    let c = columns
    let r = rows
    let g = gap
    model.perform { try BoardLayout.panel(layers, boundary: b, columns: c, rows: r, gap: g) }
  }
  private func pointPair(_ text: String) throws -> [Point] {
    let rows = text.split(separator: ";")
    let values = rows.map {
      $0.split(separator: ",").compactMap { NumericInput.parse(String($0)) }
    }
    guard values.count == 2, values.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isFinite) })
    else { throw CAMError.invalid("Enter two points as x,y;x,y in mm.") }
    return values.map { Point($0[0], $0[1]) }
  }
  private func align() {
    do {
      let s = try pointPair(sourcePoints)
      let t = try pointPair(targetPoints)
      generate { l in
        [try BoardLayout.align(l, sourceA: s[0], sourceB: s[1], targetA: t[0], targetB: t[1])]
      }
    } catch { message = error.localizedDescription }
  }
  private func rest() {
    guard let values = NumericInput.list(restDiameters) else {
      message = "Enter cutter diameters separated by commas, or by semicolons when using decimal commas."
      return
    }
    let s = model.project.machining
    generate { l in
      let r = try RestMachining.clear(l, diameters: values, settings: s)
      return r.paths + [r.residual]
    }
  }
  private func importMap() {
    let p = NSOpenPanel()
    p.allowedContentTypes = [.commaSeparatedText, .plainText]
    guard p.runModal() == .OK, let url = p.url else { return }
    do {
      let map = try HeightMap.csv(String(contentsOf: url, encoding: .utf8))
      model.checkpoint()
      model.project.heightMap = map
      message = "Imported complete height map. Disable controller leveling before using it."
    } catch { message = error.localizedDescription }
  }
  private func importArtwork() {
    let p = NSOpenPanel()
    p.allowedContentTypes = [.image, .pdf]
    guard p.runModal() == .OK, let url = p.url else { return }
    let width = artworkWidth
    model.perform {
      let data = try Data(contentsOf: url)
      return [
        try url.pathExtension.lowercased() == "pdf"
          ? Artwork.pdf(data) : Artwork.raster(data, widthMM: width)
      ]
    }
  }
  private func exportFilm() {
    guard let l = selected else { return }
    do {
      let data = try Artwork.filmPDF(l)
      let p = NSSavePanel()
      p.allowedContentTypes = [.pdf]
      p.nameFieldStringValue = "PCB-film.pdf"
      guard p.runModal() == .OK, let url = p.url else { return }
      try data.write(to: url, options: .atomic)
      message = "Physical-size vector PDF exported. Print at 100%, without fit-to-page."
    } catch { message = error.localizedDescription }
  }
  private func suggestJob() {
    do {
      message = try model.planJob(copperID: selectedLayer)
      model.log(message)
    } catch { message = error.localizedDescription }
  }
  private func cancelWork() {
    jobTask?.cancel()
    checkTask?.cancel()
    model.cancelProcessing()
    workToken = UUID()
    working = false
    jobTask = nil
    checkTask = nil
    message = "Calculation cancelled. Previous artwork is unchanged."
  }
  private func build() {
    guard !working, !model.busy else { return }
    guard !preflight.contains(where: \.blocking) else {
      message = "Resolve the highlighted job readiness findings before building."
      return
    }
    let p = model.project
    let s = setup
    let steps = steps
    let token = UUID()
    workToken = token
    working = true
    package = nil
    let task = Task.detached { try JobBuilder.build(project: p, setup: s, steps: steps) }
    jobTask = task
    Task {
      do {
        let result = try await task.value
        guard token == workToken else { return }
        guard model.project == p, !task.isCancelled else {
          working = false
          message = "Project changed; rebuild the current job."
          return
        }
        package = result
        message = "Job built. Inspect the stock preview, toolpaths and controller handoff."
      } catch {
        guard token == workToken else { return }
        message = error is CancellationError ? "Calculation cancelled." : error.localizedDescription
      }
      guard token == workToken else { return }
      working = false
      jobTask = nil
    }
  }
  private func runChecks() {
    guard !working, !model.busy else { return }
    guard let copper = selected else {
      message = "Select a copper layer."
      return
    }
    let drill = model.project.layers.first { $0.id == drillLayer }
    let outline = model.project.layers.first { $0.id == outlineLayer }
    let r = rules
    let p = model.project
    let token = UUID()
    workToken = token
    working = true
    let task = Task.detached {
      try ManufacturingChecks.run(copper: copper, drills: drill, outline: outline, rules: r)
    }
    checkTask = task
    Task {
      do {
        let result = try await task.value
        guard token == workToken else { return }
        guard p == model.project, r == rules, selectedLayer == copper.id, drillLayer == drill?.id,
          outlineLayer == outline?.id, !task.isCancelled
        else {
          working = false
          message = "Inputs changed; run checks again."
          return
        }
        findings = result
        report = ManufacturingChecks.report(result)
      } catch {
        guard token == workToken else { return }
        report = error is CancellationError ? "Checks cancelled." : error.localizedDescription
      }
      guard token == workToken else { return }
      working = false
      checkTask = nil
    }
  }
  private func exportJob() {
    guard let package else { return }
    let p = NSSavePanel()
    p.nameFieldStringValue = "Cupria-job"
    p.message = "Choose a new folder name. Existing folders are never overwritten."
    guard p.runModal() == .OK, let url = p.url else { return }
    do {
      try JobExport.write(package, project: model.project, setup: setup, steps: steps, to: url)
      exportedFolder = url
      message =
        "Exported \(url.lastPathComponent): NC, setup sheet, project, tool library and verified manifest."
    } catch { message = error.localizedDescription }
  }
}

private struct CutterEditor: View {
  @Binding var tool: Cutter
  let depth: Double
  let remove: () -> Void
  var body: some View {
    HStack(alignment: .top, spacing: 16) {
      VStack(spacing: 6) {
        CutterProfile(kind: tool.kind, angle: tool.angle).frame(width: 46, height: 92)
        Text("T\(tool.number)").font(.system(size: 12, weight: .bold, design: .rounded))
          .padding(.horizontal, 8).padding(.vertical, 2)
          .background(Color.orange.opacity(0.2), in: Capsule()).foregroundStyle(.orange)
      }
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          TextField("Tool name", text: $tool.name).textFieldStyle(.plain).font(.headline)
          Spacer()
          Picker("Type", selection: $tool.kind) {
            ForEach(CutterKind.allCases, id: \.self) { Text($0.title).tag($0) }
          }.labelsHidden().frame(width: 130)
          Button(role: .destructive, action: remove) { Image(systemName: "trash") }
            .buttonStyle(.borderless).help("Remove tool")
        }
        HStack(spacing: 18) {
          value("Tool number", "number", integer: $tool.number, unit: "", width: 40)
          value(tool.kind == .vBit ? "Tip diameter" : "Diameter", "circle.dashed", $tool.diameter, unit: "mm")
          if tool.kind == .vBit {
            value("Included angle", "angle", $tool.angle, unit: "°")
            Chip(
              text: (try? tool.effectiveDiameter(depth: depth)).map { "\(number($0,3)) mm at Z \(number(depth,2))" }
                ?? "invalid width",
              symbol: "arrow.left.and.right", tint: .orange
            ).help("Cutting width of this V-bit at the selected depth.")
          }
        }
        HStack(spacing: 18) {
          value("XY feed", "arrow.right", $tool.feed, unit: "mm/min")
          value("Plunge feed", "arrow.down", $tool.plunge, unit: "mm/min")
          value("Spindle speed", "gauge.with.dots.needle.67percent", integer: $tool.rpm, unit: "rpm", width: 64)
          value("Depth per pass", "square.3.layers.3d.down.right", $tool.stepDown, unit: "mm")
        }
        if let url = URL(string: tool.source), url.scheme == "https" {
          Link(destination: url) { Label("Preset source", systemImage: "link") }.font(.caption)
            .help("Manufacturer starting values. Verify them for your material and setup.")
        } else if !tool.source.isEmpty {
          Label(tool.source, systemImage: "text.quote").font(.caption).foregroundStyle(.secondary)
        }
      }.textFieldStyle(.roundedBorder)
    }
    .padding(14).background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 12))
  }
  private func value(
    _ title: String, _ symbol: String, _ binding: Binding<Double>, unit: String, width: CGFloat = 64
  ) -> some View {
    HStack(spacing: 5) {
      Image(systemName: symbol).foregroundStyle(.secondary)
      TextField(title, value: binding, format: .decimal()).frame(width: width)
      Text(unit).font(.caption).foregroundStyle(.secondary)
    }.help(title).accessibilityElement(children: .combine).accessibilityLabel(title)
  }
  private func value(
    _ title: String, _ symbol: String, integer binding: Binding<Int>, unit: String, width: CGFloat
  ) -> some View {
    HStack(spacing: 5) {
      Image(systemName: symbol).foregroundStyle(.secondary)
      TextField(title, value: binding, format: .integer).frame(width: width)
      if !unit.isEmpty { Text(unit).font(.caption).foregroundStyle(.secondary) }
    }.help(title).accessibilityElement(children: .combine).accessibilityLabel(title)
  }
}

/// A side view of the cutter: shank on top, cutting geometry at the bottom.
struct CutterProfile: View {
  let kind: CutterKind
  let angle: Double
  var body: some View {
    Canvas { context, size in
      let w = size.width
      let h = size.height
      let shank = Path(CGRect(x: w * 0.3, y: 0, width: w * 0.4, height: h * 0.45))
      context.fill(shank, with: .color(.gray.opacity(0.55)))
      let body = CGRect(x: w * 0.3, y: h * 0.45, width: w * 0.4, height: h * 0.55)
      let metal = GraphicsContext.Shading.color(Color(red: 0.86, green: 0.74, blue: 0.52))
      switch kind {
      case .vBit:
        // Cone from the shank width down to a small tip; steeper for smaller angles.
        let half = CGFloat(max(5.0, min(80.0, angle / 2)) * Double.pi / 180)
        let cone: CGFloat = min(body.height, (body.width / 2) / tan(half))
        var p = Path()
        p.move(to: CGPoint(x: body.minX, y: body.minY))
        p.addLine(to: CGPoint(x: body.maxX, y: body.minY))
        p.addLine(to: CGPoint(x: w / 2 + 1, y: body.minY + cone))
        p.addLine(to: CGPoint(x: w / 2 - 1, y: body.minY + cone))
        p.closeSubpath()
        context.fill(p, with: metal)
      case .drill:
        var p = Path()
        p.addRect(CGRect(x: body.minX, y: body.minY, width: body.width, height: body.height * 0.8))
        p.move(to: CGPoint(x: body.minX, y: body.minY + body.height * 0.8))
        p.addLine(to: CGPoint(x: w / 2, y: body.maxY))
        p.addLine(to: CGPoint(x: body.maxX, y: body.minY + body.height * 0.8))
        context.fill(p, with: metal)
        drawFlutes(context, CGRect(x: body.minX, y: body.minY, width: body.width, height: body.height * 0.8))
      case .endMill:
        context.fill(Path(body), with: metal)
        drawFlutes(context, body)
      case .maskRemover:
        let flat = CGRect(x: w * 0.15, y: body.maxY - 8, width: w * 0.7, height: 8)
        context.fill(Path(body.insetBy(dx: 0, dy: 0)), with: metal)
        context.fill(Path(roundedRect: flat, cornerRadius: 2), with: metal)
      }
    }.accessibilityHidden(true)
  }
  private func drawFlutes(_ context: GraphicsContext, _ r: CGRect) {
    var flutes = Path()
    var y = r.minY + 4
    while y < r.maxY {
      flutes.move(to: CGPoint(x: r.minX, y: min(r.maxY, y + 6)))
      flutes.addLine(to: CGPoint(x: r.maxX, y: y))
      y += 9
    }
    context.stroke(flutes, with: .color(.black.opacity(0.35)), lineWidth: 1.2)
  }
}
