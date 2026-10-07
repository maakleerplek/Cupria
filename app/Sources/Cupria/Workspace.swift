import AppKit
import CopperCore
import SwiftUI
import UniformTypeIdentifiers

enum CanvasTool: String, CaseIterable {
  case select = "Select"
  case pan = "Pan"
  case measure = "Measure"
  case rectangle = "Rectangle"
  case circle = "Circle"
  case line = "Line"
  case drill = "Drill"
  var symbol: String {
    switch self {
    case .select: return "cursorarrow"
    case .pan: return "hand.draw"
    case .measure: return "ruler"
    case .rectangle: return "rectangle"
    case .circle: return "circle"
    case .line: return "line.diagonal"
    case .drill: return "scope"
    }
  }
}
/// Raw values are the visible names; toolpath operations use the same names as Job steps
/// (`JobOperation.title`), so one operation has one name everywhere.
enum Operation: String, CaseIterable, Identifiable {
  case isolation = "Isolation routing"
  case cutout = "Board cutout"
  case pocket = "Pocket fill"
  case clearing = "Copper clearing"
  case millDrills = "Hole milling"
  case follow = "Follow traces"
  case panel = "Panelize"
  case buffer = "Offset contours"
  case invert = "Invert copper"
  case etch = "Etch compensation"
  case fiducials = "Fiducials"
  case union = "Union"
  case subtract = "Subtract"
  case intersection = "Intersect"
  case punch = "Punch drill holes"
  case rotate = "Rotate"
  case mirrorX = "Mirror horizontally"
  case mirrorY = "Mirror vertically"
  case scale = "Scale"
  case move = "Move"
  case origin = "Set origin"
  case simplify = "Simplify"
  case splitDrills = "Split drill tools"
  case convert = "Convert to geometry"
  var id: String { rawValue }
  /// The Job operation this toolpath operation corresponds to, if any.
  var job: JobOperation? {
    switch self {
    case .isolation: .isolation
    case .clearing: .clearing
    case .millDrills: .holeMilling
    case .cutout: .cutout
    default: nil
    }
  }
  var symbol: String {
    if let job { return job.symbol }
    switch self {
    case .pocket: return "square.dashed.inset.filled"
    case .follow: return "point.topleft.down.to.point.bottomright.curvepath"
    case .splitDrills: return "circle.grid.2x2"
    case .punch: return "circle.dashed.inset.filled"
    case .buffer: return "square.on.square.dashed"
    case .etch: return "drop"
    case .invert: return "circle.lefthalf.filled"
    case .fiducials: return "viewfinder"
    case .union: return "plus.square.on.square"
    case .subtract: return "minus.square"
    case .intersection: return "square.on.square.intersection.dashed"
    case .simplify: return "scribble"
    case .convert: return "arrow.triangle.2.circlepath"
    case .move: return "arrow.up.and.down.and.arrow.left.and.right"
    case .origin: return "arrow.down.left.square"
    case .rotate: return "rotate.right"
    case .mirrorX: return "arrow.left.and.right.righttriangle.left.righttriangle.right"
    case .mirrorY: return "arrow.up.and.down.righttriangle.up.righttriangle.down"
    case .scale: return "arrow.up.left.and.arrow.down.right"
    default: return "square.grid.2x2"
    }
  }
  var description: String {
    switch self {
    case .isolation:
      return
        "Offset copper edges by half the cutter diameter. Every pass becomes a visible toolpath."
    case .cutout:
      return
        "Create a rectangular outline with cutter compensation and optional full-height holding tabs."
    case .pocket:
      return "Clear closed shapes with concentric passes. Small inaccessible regions may remain."
    case .clearing:
      return "Remove copper around the selected artwork inside an expanded rectangular boundary."
    case .millDrills:
      return "Mill circular holes and slots using a cutter smaller than the hole diameter."
    case .follow: return "Use the original Gerber stroke centerlines, without cutter compensation."
    case .panel: return "Repeat a layer in a precise grid. Gap is measured edge to edge."
    case .buffer, .etch:
      return "Grow or shrink closed contours by a physical distance in millimetres."
    case .invert: return "Subtract artwork from its expanded rectangular boundary."
    case .fiducials: return "Add three round registration marks around the selected layer."
    case .union, .subtract, .intersection, .punch:
      return "Combine the selected layer with another layer. The input layers are preserved."
    case .splitDrills: return "Create one drill layer per diameter, ready for individual tool jobs."
    case .convert: return "Convert selected artwork or drill footprints to editable geometry."
    default:
      return
        "Create a transformed copy. The original is preserved and every operation can be undone."
    }
  }
}
struct Activity: Identifiable {
  let id = UUID()
  let text: String
  let time = Date()
  let error: Bool
}

@MainActor final class Workspace: ObservableObject {
  var geometryRevision = 0
  @Published var project = Project() { didSet { geometryRevision += 1 } }
  @Published var selected: UUID?
  @Published var operation: Operation = .isolation
  @Published var tool: CanvasTool = .select
  @Published var grid = true
  @Published var snap = true
  @Published var gridStep = 1.0
  @Published var inspectorTab = 0
  @Published var showInspector = true
  @Published var showCode = false
  @Published var showActivity = false
  @Published var showCatalogue = false
  @Published var showFabrication = false
  /// Page the Fabrication flow should jump to (0 Board … 2 Job); consumed by `FabricationView`.
  @Published var fabricationPage: Int?
  /// Hides the "board recognised" card in the sidebar; reset on every board import.
  @Published var boardCardDismissed = false
  func openFabrication(page: Int? = nil) {
    if project.fabrication == nil {
      checkpoint()
      project.fabrication = FabricationSetup()
    }
    if let page { fabricationPage = page }
    showFabrication = true
  }
  /// Warnings and notes of the last plan (`PlanReport`); cleared by a new import or plan.
  @Published var planWarnings: [String] = []
  @Published var planNotes: [String] = []
  /// The project as the planner needs it: a machine setup, with the board's thickness.
  private func planningBase() -> Project {
    var base = project
    if base.fabrication == nil {
      base.fabrication = FabricationSetup()
      if let thickness = base.board?.thickness { base.fabrication?.thickness = thickness }
    }
    return base
  }
  /// The options a plan uses now, with the copper side filled in from the board.
  var planOptions: PlanOptions {
    var options = project.jobPlan?.options ?? PlanOptions()
    options.copperSide = options.copperSide ?? project.board?.copperSide
    return options
  }
  var hasPlan: Bool { !(project.jobSteps ?? []).isEmpty }
  /// What planning with `options` would change, or why it cannot.
  func planPreview(_ options: PlanOptions) -> Result<PlanChange, Error> {
    Result { try PCBPlanner.preview(planningBase(), options: options) }
  }
  /// Plans the complete job with the remembered options (or `options`), undoable, and returns the
  /// line to log. A board takes its copper side from the options; a loose project from `copperID`.
  @discardableResult func planJob(
    copperID: UUID?, options: PlanOptions? = nil, restoring: Bool = false
  ) throws -> String {
    var base = planningBase()
    if restoring { base = PCBPlanner.restoreDismissed(in: base) }
    let chosen = options ?? base.jobPlan?.options ?? PlanOptions()
    let copper =
      base.board == nil
      ? base.layers.first {
        $0.id == copperID && [.topCopper, .bottomCopper].contains(PCBRole.inferred(for: $0))
      }?.id : nil
    let (planned, report) = try PCBPlanner.plan(base, options: chosen, copperID: copper)
    checkpoint()
    project = planned
    if let side = chosen.copperSide, project.board != nil { project.board?.copperSide = side }
    planWarnings = report.warnings
    planNotes = report.notes
    let steps = planned.jobSteps ?? []
    let counts = JobStage.allCases.compactMap { stage -> String? in
      let n = steps.filter { $0.origin == .planned && $0.resolvedStage == stage }.count
      return n > 0 ? "\(stage.shortTitle) \(n)" : nil
    }
    let kept = steps.filter { $0.origin == .manual }.count
    let total = steps.count - kept
    return "Planned \(total) step\(total == 1 ? "" : "s")"
      + (counts.isEmpty ? "" : " (" + counts.joined(separator: ", ") + ")")
      + (kept > 0 ? ", kept \(kept) of yours" : "")
  }
  /// One click from a recognised board to a planned job, then the Job step. `options` replaces the
  /// remembered ones (the options popover).
  func planBoard(options: PlanOptions? = nil) {
    guard !busy, project.board != nil else { return }
    do {
      log(try planJob(copperID: nil, options: options))
      openFabrication(page: 2)
    } catch { fail(error) }
  }
  /// Plan the steps again that were deleted from the plan.
  func restoreDeletedSteps() {
    guard !busy, !(project.jobPlan?.dismissedKeys ?? []).isEmpty else { return }
    do {
      let before = project.jobSteps?.count ?? 0
      try planJob(copperID: nil, restoring: true)
      let n = (project.jobSteps?.count ?? 0) - before
      log("Restored \(n) deleted step\(n == 1 ? "" : "s")")
    } catch { fail(error) }
  }
  /// Delete a step. A planned one is remembered as deleted so planning again leaves it out.
  func deleteStep(_ id: UUID) {
    guard let step = project.jobSteps?.first(where: { $0.id == id }) else { return }
    checkpoint()
    if step.origin == .planned {
      project = PCBPlanner.dismiss(stepID: id, in: project)
    } else {
      project.jobSteps?.removeAll { $0.id == id }
    }
  }
  @Published var busy = false
  private var geometryTask: Task<[Layer], Error>?
  private var processingToken = UUID()
  func cancelProcessing() {
    guard geometryTask != nil else { return }
    geometryTask?.cancel()
    geometryTask = nil
    processingToken = UUID()
    busy = false
    log("Calculation cancelled")
  }
  @Published var errorMessage: String?
  @Published var toast = "Ready"
  @Published var dirty = false
  @Published var zoom = 1.0
  @Published var pan = CGPoint.zero
  @Published var cursor = Point(0, 0)
  @Published var measurement: String?
  @Published var fitToken = 0
  @Published var activities: [Activity] = []
  @Published var undoStack: [Project] = []
  @Published var redoStack: [Project] = []
  private var coalescing = UndoCoalescing()
  @Published var angle = 90.0
  @Published var scaleFactor = 1.0
  @Published var moveX = 0.0
  @Published var moveY = 0.0
  @Published var offset = 0.1
  @Published var columns = 2
  @Published var rows = 2
  @Published var gap = 3.0
  @Published var tolerance = 0.02
  @Published var tabs = true
  @Published var otherLayer: UUID?
  var saveURL: URL?
  var canvas: BoardView?
  var layer: Layer? { project.layers.first { $0.id == selected } }
  var selectedIndex: Int? { project.layers.firstIndex { $0.id == selected } }
  var visibleLayers: [Layer] { project.layers.filter(\.visible) }
  init() { loadDemo(initial: true) }
  func log(_ text: String, error: Bool = false) {
    toast = text
    activities.insert(Activity(text: text, error: error), at: 0)
    if activities.count > 100 { activities.removeLast() }
  }
  func fail(_ e: Error) {
    errorMessage = e.localizedDescription
    log(e.localizedDescription, error: true)
  }
  /// Records an undo step. Pass a key for per-keystroke edits so one field edit is one step.
  func checkpoint(coalescing key: String? = nil) {
    guard coalescing.needsCheckpoint(for: key, hasHistory: !undoStack.isEmpty) else {
      dirty = true
      return
    }
    undoStack.append(project)
    if undoStack.count > 40 { undoStack.removeFirst() }
    redoStack = []
    dirty = true
  }
  func undo() {
    guard let p = undoStack.popLast() else { return }
    coalescing.reset()
    redoStack.append(project)
    project = p
    selected = project.layers.last?.id
    dirty = true
    log("Undid last change")
  }
  func redo() {
    guard let p = redoStack.popLast() else { return }
    coalescing.reset()
    undoStack.append(project)
    project = p
    selected = project.layers.last?.id
    dirty = true
    log("Redid last change")
  }
  func add(_ layers: [Layer]) {
    guard !layers.isEmpty else { return }
    checkpoint()
    project.layers += layers
    selected = layers.last?.id
    showCode = layers.last?.kind == .cnc
    log("Added \(layers.count) layer\(layers.count==1 ? "":"s")")
    fit()
  }
  func fit() {
    zoom = 1
    pan = .zero
    fitToken += 1
    canvas?.needsDisplay = true
  }
  func update(coalescing key: String? = nil, _ action: (inout Layer) -> Void) {
    guard let i = selectedIndex, !project.layers[i].locked else { return }
    checkpoint(coalescing: key.map { "\($0) \(project.layers[i].id)" })
    action(&project.layers[i])
  }
  func delete() {
    guard let i = selectedIndex, !project.layers[i].locked else { return }
    checkpoint()
    let name = project.layers[i].name
    project.layers.remove(at: i)
    selected = project.layers.last?.id
    log("Removed \(name)")
  }
  func duplicate() {
    guard var l = layer else { return }
    l.id = UUID()
    l.name += " copy"
    add([l])
  }
  func toggleVisible(_ id: UUID) {
    guard let i = project.layers.firstIndex(where: { $0.id == id }) else { return }
    checkpoint()
    project.layers[i].visible.toggle()
  }
  func toggleLock(_ id: UUID) {
    guard let i = project.layers.firstIndex(where: { $0.id == id }) else { return }
    checkpoint()
    project.layers[i].locked.toggle()
  }
  func commitSetting(_ action: (inout Machining) -> Void) {
    var next = project.machining
    action(&next)
    guard next != project.machining else { return }
    checkpoint()
    project.machining = next
  }
  func requestDiscard() -> Bool {
    guard !busy else {
      log("Wait until processing finishes before closing", error: true)
      return false
    }
    guard dirty else { return true }
    let alert = NSAlert()
    alert.messageText = "Save changes to \(project.title)?"
    alert.informativeText = "Your current workspace has unsaved changes."
    alert.addButton(withTitle: "Save")
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: "Discard")
    let choice = alert.runModal()
    if choice == .alertFirstButtonReturn { return save() }
    return choice == .alertThirdButtonReturn
  }
  func resetDocumentView() {
    measurement = nil
    boardCardDismissed = false
    planWarnings = []
    planNotes = []
    cursor = Point(0, 0)
    tool = .select
    showCode = false
    inspectorTab = 0
    canvas?.anchor = nil
    fit()
  }
  func newProject() {
    guard requestDiscard() else { return }
    project = Project()
    selected = nil
    saveURL = nil
    dirty = false
    undoStack = []
    redoStack = []
    coalescing.reset()
    resetDocumentView()
    log("New project")
  }
  @discardableResult func save(as: Bool = false) -> Bool {
    do {
      try project.machining.validate()
      var url = saveURL
      if url == nil || `as` {
        let p = NSSavePanel()
        p.directoryURL =
          saveURL?.deletingLastPathComponent()
          ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        p.title = "Save Cupria project"
        p.allowedContentTypes = [UTType(filenameExtension: "cupria") ?? .json]
        p.nameFieldStringValue = project.title + ".cupria"
        guard p.runModal() == .OK, let u = p.url else { return false }
        url = u
      }
      guard let url else { return false }
      try project.encoded().write(to: url, options: .atomic)
      saveURL = url
      dirty = false
      log("Saved \(url.lastPathComponent)")
      return true
    } catch {
      fail(error)
      return false
    }
  }
  func openPanel() {
    let p = NSOpenPanel()
    p.title = "Import artwork or open a project"
    p.message = "Gerber · Excellon · SVG · DXF · G-code · Cupria · KiCad folder or zip"
    p.allowsMultipleSelection = true
    p.canChooseFiles = true
    p.canChooseDirectories = true  // a KiCad fab folder; .zip files are allowed as any file is
    guard p.runModal() == .OK else { return }
    importFiles(p.urls)
  }
  func importFiles(_ urls: [URL]) {
    guard !urls.isEmpty, !busy else { return }
    if urls.contains(where: { ["cupria", "coppercam"].contains($0.pathExtension.lowercased()) }) {
      guard urls.count == 1 else {
        fail(CAMError.invalid("Open one project at a time."))
        return
      }
      guard requestDiscard() else { return }
      do {
        project = try Project.decode(Data(contentsOf: urls[0]))
        saveURL = urls[0]
        selected = project.layers.first?.id
        dirty = false
        undoStack = []
        redoStack = []
        coalescing.reset()
        resetDocumentView()
        log("Opened \(project.title)")
      } catch { fail(error) }
      return
    }
    if BoardSetImporter.isBoardSet(urls) {
      busy = true
      Task {
        do {
          let set = try await Task.detached(priority: .userInitiated) {
            try BoardSetImporter.load(urls)
          }.value
          add(set.layers)
          project.board = set.board
          boardCardDismissed = false
          planWarnings = []
          planNotes = []
          if project.title == Project().title { project.title = set.board.name }
          if let thickness = set.board.thickness, project.fabrication != nil {
            project.fabrication?.thickness = thickness
          }
          log("Imported board \(set.board.name) · \(set.layers.count) layers")
          if !set.board.ignoredFiles.isEmpty {
            log("Ignored: \(set.board.ignoredFiles.joined(separator: ", "))")
          }
        } catch { fail(error) }
        busy = false
      }
      return
    }
    busy = true
    Task {
      do {
        let layers = try await Task.detached(priority: .userInitiated) {
          try urls.map { try Importer.load($0) }
        }.value
        add(layers)
        planWarnings = []
        planNotes = []
        log("Imported \(layers.count) file\(layers.count==1 ? "":"s")")
      } catch { fail(error) }
      busy = false
    }
  }
  func export(_ format: String) {
    guard let l = layer else { return }
    do {
      let text: String
      switch format {
      case "svg": text = Export.svg(l)
      case "dxf": text = Export.dxf(l)
      case "gbr": text = try Export.gerber(l)
      case "drl": text = try Export.excellon(l)
      default:
        guard let code = l.gcode else { throw CAMError.invalid("Generate a CNC job first.") }
        text = code
      }
      let p = NSSavePanel()
      p.directoryURL =
        saveURL?.deletingLastPathComponent()
        ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
      p.allowsOtherFileTypes = true
      p.allowedContentTypes = [UTType(filenameExtension: format) ?? .data]
      p.nameFieldStringValue = l.name + "." + format
      guard p.runModal() == .OK, let url = p.url else { return }
      try text.write(to: url, atomically: true, encoding: .utf8)
      log("Exported \(url.lastPathComponent)")
    } catch { fail(error) }
  }
  func exportImage(pdf: Bool) {
    guard let canvas else { return }
    let p = NSSavePanel()
    p.directoryURL =
      saveURL?.deletingLastPathComponent()
      ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
    p.allowedContentTypes = [pdf ? .pdf : .png]
    p.nameFieldStringValue = project.title + (pdf ? ".pdf" : ".png")
    guard p.runModal() == .OK, let url = p.url else { return }
    do {
      let data: Data
      if pdf {
        data = canvas.dataWithPDF(inside: canvas.bounds)
      } else {
        guard let rep = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds) else { return }
        canvas.cacheDisplay(in: canvas.bounds, to: rep)
        guard let d = rep.representation(using: .png, properties: [:]) else { return }
        data = d
      }
      try data.write(to: url)
      log("Exported canvas \(pdf ? "PDF":"PNG")")
    } catch { fail(error) }
  }
  func generateCode() {
    guard let l = layer else { return }
    let settings = project.machining
    perform { [try CAM.gcode(l, settings: settings)] }
  }
  func perform(_ work: @escaping @Sendable () throws -> [Layer]) {
    guard !busy else { return }
    let snapshot = project
    let token = UUID()
    processingToken = token
    busy = true
    let task = Task.detached(priority: .userInitiated) { try work() }
    geometryTask = task
    Task {
      do {
        let result = try await task.value
        guard token == processingToken else { return }
        guard project == snapshot, !task.isCancelled else {
          throw CAMError.invalid("Project changed during calculation. Run the operation again.")
        }
        guard !result.isEmpty else {
          throw CAMError.invalid("This operation produced no geometry.")
        }
        add(result)
      } catch {
        guard token == processingToken else { return }
        if !(error is CancellationError) { fail(error) }
      }
      guard token == processingToken else { return }
      busy = false
      geometryTask = nil
    }
  }
  func runOperation() {
    guard let l = layer else { return }
    let op = operation
    let s = project.machining
    let cols = columns
    let rows = rows
    let gap = gap
    let offset = offset
    let angle = angle
    let factor = scaleFactor
    let dx = moveX
    let dy = moveY
    let tol = tolerance
    let tabs = tabs
    let other = project.layers.first { $0.id == otherLayer }
    let board = project.artworkBounds
    perform {
      switch op {
      case .isolation: return [try CAM.isolation(l, settings: s)]
      case .cutout: return [try CAM.cutout(l, settings: s, tabs: tabs)]
      case .pocket: return [try CAM.pocket(l, settings: s, clearCopper: false)]
      case .clearing: return [try CAM.pocket(l, settings: s, clearCopper: true)]
      case .millDrills: return [try CAM.millDrills(l, settings: s)]
      case .panel:
        return [try CAM.panel(l, columns: cols, rows: rows, gap: gap, boundary: board)]
      case .fiducials: return [try CAM.fiducials(l, diameter: s.diameter, margin: s.margin)]
      case .splitDrills:
        guard l.kind == .drill else { throw CAMError.invalid("Select a drill layer.") }
        return CAM.splitDrills(l)
      case .convert:
        if l.kind == .drill { return [try CAM.drillGeometry(l)] }
        return [Layer(name: l.name + " · Geometry", kind: .geometry, contours: l.contours)]
      case .follow:
        guard !l.follow.isEmpty else {
          throw CAMError.invalid("This layer has no original Gerber stroke centrelines.")
        }
        return [Layer(name: l.name + " · Follow", kind: .toolpath, contours: l.follow)]
      case .buffer, .etch:
        guard l.contours.allSatisfy(\.closed) else {
          throw CAMError.invalid("Offsetting needs closed contours.")
        }
        return [
          Layer(
            name: l.name + " · Offset", kind: l.kind,
            contours: try Geometry.offset(l.contours, by: offset))
        ]
      case .invert:
        return [
          Layer(
            name: l.name + " · Inverted", kind: .copper,
            contours: try Geometry.boolean(
              [l.bounds.expanded(s.margin).polygon], l.contours, operation: 3))
        ]
      case .union, .subtract, .intersection, .punch:
        guard let other, other.id != l.id else {
          throw CAMError.invalid("Select a second layer.")
        }
        let b = other.kind == .drill ? try CAM.drillGeometry(other).contours : other.contours
        guard l.contours.allSatisfy(\.closed), b.allSatisfy(\.closed) else {
          throw CAMError.invalid("Boolean operations need closed contours.")
        }
        return [
          Layer(
            name: l.name + " · " + op.rawValue, kind: l.kind == .copper ? .copper : .geometry,
            contours: try Geometry.boolean(
              l.contours, b, operation: op == .union ? 2 : op == .intersection ? 1 : 3))
        ]
      case .simplify:
        guard tol.isFinite, tol > 0 else {
          throw CAMError.invalid("Tolerance must be positive.")
        }
        return [
          Layer(
            name: l.name + " · Simplified", kind: l.kind,
            contours: l.contours.map { Geometry.simplified($0, tolerance: tol) })
        ]
      default:
        // Bounds walk every point; compute them once, not per transformed point.
        let b = l.bounds
        let c = b.center
        guard [angle, factor, dx, dy].allSatisfy(\.isFinite), factor > 0 else {
          throw CAMError.invalid("Invalid transform parameters.")
        }
        var out = l.transformed(
          { p in
            switch op {
            case .rotate:
              let a = angle * Double.pi / 180
              let x = p.x - c.x
              let y = p.y - c.y
              return Point(c.x + x * cos(a) - y * sin(a), c.y + x * sin(a) + y * cos(a))
            case .mirrorX: return Point(2 * c.x - p.x, p.y)
            case .mirrorY: return Point(p.x, 2 * c.y - p.y)
            case .scale: return Point(c.x + (p.x - c.x) * factor, c.y + (p.y - c.y) * factor)
            case .origin: return Point(p.x - b.minX, p.y - b.minY)
            default: return Point(p.x + dx, p.y + dy)
            }
          }, scaleDiameter: op == .scale ? factor : 1)
        // Reflections reverse winding; preserve hole semantics for subsequent boolean operations.
        if op == .mirrorX || op == .mirrorY {
          out.contours = out.contours.map {
            Contour(Array($0.points.reversed()), closed: $0.closed)
          }
        }
        out.id = UUID()
        out.name += " · " + op.rawValue
        return [out]
      }
    }
  }
  func appendShape(_ contour: Contour) {
    if let i = selectedIndex, project.layers[i].kind == .geometry, !project.layers[i].locked {
      checkpoint()
      project.layers[i].contours.append(contour)
      log("Added shape")
    } else {
      add([Layer(name: "Drawn geometry", kind: .geometry, contours: [contour])])
    }
  }
  func appendDrill(_ p: Point) {
    let d = project.machining.diameter
    guard d > 0 else { return }
    if let i = selectedIndex, project.layers[i].kind == .drill, !project.layers[i].locked {
      checkpoint()
      project.layers[i].drills.append(Drill(p, diameter: d))
    } else {
      add([Layer(name: "Drill pattern", kind: .drill, drills: [Drill(p, diameter: d)])])
    }
    log("Added Ø\(number(d,2)) mm drill")
  }
  func loadDemo(initial: Bool = false) {
    if !initial && !requestDiscard() { return }
    do {
      project = try Demo.project()
      selected = project.layers.first?.id
      saveURL = nil
      dirty = false
      undoStack = []
      redoStack = []
      coalescing.reset()
      resetDocumentView()
      log("Loaded example · LED badge")
    } catch { fail(error) }
  }
}

enum Demo {
  static func project() throws -> Project { try ExampleBoard.project() }
}
