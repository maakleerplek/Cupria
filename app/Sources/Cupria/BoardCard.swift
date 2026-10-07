import CopperCore
import SwiftUI

/// What Cupria understood of an imported board, with the one-click plan. `compact` is the sidebar
/// version (name and a few chips); the full one lives on the Fabrication Board page.
struct BoardCard: View {
  @ObservedObject var model: Workspace
  var compact = false
  var onDismiss: (() -> Void)?
  var rolesHelp: String?
  var showActions = true
  @State private var showDetails = false
  @State private var showOptions = false
  @State private var showIgnored = false

  init(
    model: Workspace, compact: Bool = false, rolesHelp: String? = nil, showActions: Bool = true,
    onDismiss: (() -> Void)? = nil
  ) {
    self.model = model
    self.compact = compact
    self.rolesHelp = rolesHelp
    self.showActions = showActions
    self.onDismiss = onDismiss
  }

  var body: some View {
    if let summary = BoardSummary.make(model.project) {
      card(summary)
    }
  }

  private func card(_ s: BoardSummary) -> some View {
    VStack(alignment: .leading, spacing: compact ? 8 : 12) {
      header(s)
      if compact { compactChips(s) } else { fullChips(s) }
      if showActions { actions }
    }
    .padding(compact ? 10 : 14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Color.cupria.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.cupria.opacity(0.35)))
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Board \(s.name)")
  }

  private func header(_ s: BoardSummary) -> some View {
    HStack(spacing: 8) {
      Image(systemName: "checkmark.seal.fill").foregroundStyle(Color.cupria)
        .help("Board recognised").accessibilityLabel("Board recognised")
      Text(s.name).font(compact ? .headline : .title3.bold()).lineLimit(1).help(s.name)
      if !compact, let producer = model.project.board?.producer {
        chip(producer, "shippingbox", .secondary, tip: "Made by \(producer)")
      }
      Spacer(minLength: 4)
      if !compact, !s.ignoredFiles.isEmpty { ignoredButton(s.ignoredFiles) }
      if !compact, let rolesHelp { InfoButton(rolesHelp) }
      if compact {
        Button {
          showDetails.toggle()
        } label: {
          Image(systemName: "info.circle").foregroundStyle(.secondary)
        }.buttonStyle(.plain).help("All details: layers, holes and ignored files")
          .accessibilityLabel("Board details")
          .popover(isPresented: $showDetails, arrowEdge: .trailing) {
            BoardCard(model: model, showActions: false).frame(width: 440).padding(4)
          }
      }
      if let onDismiss {
        Button(action: onDismiss) {
          Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
        }.buttonStyle(.plain).help("Hide this card (Board → Board Summary… shows it again)")
          .accessibilityLabel("Hide board card")
      }
    }
  }

  // MARK: chips

  private func compactChips(_ s: BoardSummary) -> some View {
    ChipFlow {
      sizeChip(s, joined: true)
      sideChip(s)
      if let holes = holesTotal(s) { holes }
      maskChip(s, short: true)
    }
  }

  private func fullChips(_ s: BoardSummary) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      ChipFlow {
        sizeChip(s, joined: false)
        if let t = s.thickness {
          chip(
            "\(mm(t)) mm", "arrow.up.and.down.square", .secondary, tip: "Board thickness \(mm(t)) mm")
        }
        sideChip(s)
        maskChip(s, short: false)
      }
      ChipFlow { ForEach(s.layers) { layerChip($0) } }
      if !s.holes.isEmpty { ChipFlow { ForEach(s.holes) { holeChip($0) } } }
    }
  }

  @ViewBuilder private func sizeChip(_ s: BoardSummary, joined: Bool) -> some View {
    if let size = s.size {
      let text =
        "\(mm(size.x)) × \(mm(size.y))" + (joined ? (s.thickness.map { " × \(mm($0))" } ?? "") : "")
        + " mm"
      chip(
        text, "ruler", .secondary,
        tip: "Board size \(mm(size.x)) × \(mm(size.y)) mm"
          + (s.thickness.map { ", \(mm($0)) mm thick" } ?? ""))
    } else if joined, let t = s.thickness {
      chip("\(mm(t)) mm", "arrow.up.and.down.square", .secondary, tip: "Board thickness \(mm(t)) mm")
    }
  }

  private func sideChip(_ s: BoardSummary) -> some View {
    let role: PCBRole = s.copperSide == .top ? .topCopper : .bottomCopper
    let side = s.copperSide == .top ? "Top" : "Bottom"
    return chip(side, role.symbol, role.tint, tip: "Copper side to machine: \(side.lowercased())")
  }

  private func maskChip(_ s: BoardSummary, short: Bool) -> some View {
    s.hasMask
      ? chip(
        short ? "Mask" : "Mask openings available", PCBRole.topMask.symbol, .green,
        tip: "A solder mask layer is present, so mask openings can be machined")
      : chip(
        short ? "No mask" : "No mask layer", "circle.slash", .secondary,
        tip: "No solder mask layer in this board")
  }

  private func layerChip(_ l: BoardSummary.LayerChip) -> some View {
    let layer = model.project.layers.first { $0.id == l.id }
    var text = l.role.shortTitle
    if l.role == .drills, let layer, let plated = PCBRole.inferredPlating(for: layer) {
      text += plated ? " · PTH" : " · NPTH"
    }
    return chip(
      text, l.role.symbol, l.role.tint, tip: "\(l.name) · \(l.role.shortTitle) · \(l.source)")
  }

  private func holeChip(_ g: BoardSummary.HoleGroup) -> some View {
    let plating = g.plated.map { $0 ? "PTH" : "NPTH" }
    var parts: [String] = []
    if g.count > 0 { parts.append("\(g.count)") }
    if g.slots > 0 { parts.append("\(g.slots) slot\(g.slots == 1 ? "" : "s")") }
    var text = "Ø\(mm(g.diameter)) · " + parts.joined(separator: " + ")
    if let plating { text += " " + plating }
    let platedText =
      g.plated.map { $0 ? "plated (PTH)" : "non-plated (NPTH)" } ?? "plating unknown"
    return chip(
      text, g.plated == true ? "circle.circle" : g.plated == false ? "circle.dashed" : "circle.dotted",
      g.plated == false ? .secondary : PCBRole.drills.tint,
      tip: "Ø\(mm(g.diameter)) mm, \(parts.joined(separator: " and ")), \(platedText)")
  }

  private func holesTotal(_ s: BoardSummary) -> AnyView? {
    let round = s.holes.reduce(0) { $0 + $1.count }
    let slots = s.holes.reduce(0) { $0 + $1.slots }
    guard round + slots > 0 else { return nil }
    let pth = s.holes.filter { $0.plated == true }.reduce(0) { $0 + $1.count + $1.slots }
    let npth = s.holes.filter { $0.plated == false }.reduce(0) { $0 + $1.count + $1.slots }
    let n = round + slots
    return AnyView(
      chip(
        "\(n) hole\(n == 1 ? "" : "s")", "circle.dotted", PCBRole.drills.tint,
        tip: "\(round) round hole\(round == 1 ? "" : "s"), \(slots) slot\(slots == 1 ? "" : "s")"
          + (pth + npth > 0 ? " · \(pth) PTH, \(npth) NPTH" : "")))
  }

  private func ignoredButton(_ files: [String]) -> some View {
    Button {
      showIgnored.toggle()
    } label: {
      Chip(text: "\(files.count) ignored", symbol: "info.circle")
    }.buttonStyle(.plain)
      .help("\(files.count) files carry no milling geometry and are ignored")
      .accessibilityLabel("\(files.count) ignored files")
      .popover(isPresented: $showIgnored, arrowEdge: .bottom) {
        VStack(alignment: .leading, spacing: 4) {
          Label("Ignored files", systemImage: "eye.slash").font(.headline)
          ForEach(files, id: \.self) { Text($0).font(.callout).textSelection(.enabled) }
        }.frame(maxWidth: 360, alignment: .leading).padding(14)
      }
  }

  // MARK: actions

  private var actions: some View {
    HStack(spacing: 8) {
      Button {
        model.planBoard()
      } label: {
        Label("Plan all toolpaths", systemImage: "wand.and.stars").frame(maxWidth: .infinity)
      }.buttonStyle(.borderedProminent).controlSize(compact ? .regular : .large)
        .disabled(model.busy)
        .help("Create isolation, clearing, holes and cutout from the board's layers (undoable)")
        .accessibilityLabel("Plan all toolpaths")
      Button {
        showOptions.toggle()
      } label: {
        Image(systemName: "slider.horizontal.3")
      }.controlSize(compact ? .regular : .large).help("Plan options").accessibilityLabel("Plan options")
        .popover(isPresented: $showOptions, arrowEdge: .bottom) { optionsPopover }
    }
  }

  private var optionsPopover: some View {
    VStack(alignment: .leading, spacing: 10) {
      Label("Copper side", systemImage: "square.3.layers.3d").font(.headline)
      Picker(
        "Copper side",
        selection: Binding(
          get: { model.project.board?.copperSide ?? .top }, set: { model.setCopperSide($0) })
      ) {
        Text("Top").tag(BoardSide.top)
        Text("Bottom").tag(BoardSide.bottom)
      }.pickerStyle(.segmented).labelsHidden().help("Which copper side to machine")
        .accessibilityLabel("Copper side")
    }.frame(width: 200).padding(14)
  }

  // MARK: helpers

  private func chip(_ text: String, _ symbol: String?, _ tint: Color, tip: String) -> some View {
    Chip(text: text, symbol: symbol, tint: tint).help(tip)
      .accessibilityElement(children: .ignore).accessibilityLabel(tip)
  }
  /// 50, 1.6, 0.25: at most two decimals, no trailing zeros.
  private func mm(_ v: Double) -> String {
    var s = String(format: "%.2f", v)
    while s.hasSuffix("0") { s.removeLast() }
    if s.hasSuffix(".") { s.removeLast() }
    return s
  }
}

/// Chips that wrap onto further lines instead of being squeezed.
struct ChipFlow: Layout {
  var spacing: CGFloat = 6
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    arrange(proposal.width ?? .infinity, subviews).size
  }
  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    let result = arrange(bounds.width, subviews)
    for (i, frame) in result.frames.enumerated() {
      subviews[i].place(
        at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
        proposal: ProposedViewSize(frame.size))
    }
  }
  private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (frames: [CGRect], size: CGSize) {
    var frames: [CGRect] = []
    var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
    for view in subviews {
      var size = view.sizeThatFits(.unspecified)
      if size.width > width { size.width = width }
      if x > 0 && x + size.width > width {
        x = 0
        y += rowHeight + spacing
        rowHeight = 0
      }
      frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
      x += size.width + spacing
      rowHeight = max(rowHeight, size.height)
      maxX = max(maxX, x - spacing)
    }
    return (frames, CGSize(width: maxX, height: y + rowHeight))
  }
}
