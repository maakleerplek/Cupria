import CopperCore
import SwiftUI

// Shared visual vocabulary: one icon, colour and name per concept, used by the workspace,
// Fabrication and controller so the same thing always looks the same.

extension Color {
  /// The app accent; `Color.accentColor` follows the system accent instead.
  static let cupria = Color(red: 0.83, green: 0.55, blue: 0.32)
}

extension JobOperation {
  var title: String {
    switch self {
    case .isolation: "Isolation routing"
    case .clearing: "Copper clearing"
    case .drilling: "Drilling"
    case .holeMilling: "Hole milling"
    case .cutout: "Board cutout"
    case .preparedPaths: "Prepared toolpaths"
    case .maskOpening: "Mask openings"
    }
  }
  var symbol: String {
    switch self {
    case .isolation: "circle.hexagongrid"
    case .clearing: "square.stack.3d.up"
    case .drilling: "smallcircle.filled.circle"
    case .holeMilling: "scope"
    case .cutout: "scissors"
    case .preparedPaths: "point.topleft.down.to.point.bottomright.curvepath"
    case .maskOpening: "circle.dashed.inset.filled"
    }
  }
  /// Legend colour; also used for the step's paths in previews.
  var tint: Color {
    switch self {
    case .isolation: Color(red: 0.95, green: 0.62, blue: 0.30)
    case .clearing: Color(red: 0.30, green: 0.78, blue: 0.70)
    case .drilling: Color(red: 0.40, green: 0.66, blue: 1.00)
    case .holeMilling: Color(red: 0.62, green: 0.55, blue: 0.98)
    case .cutout: Color(red: 0.96, green: 0.45, blue: 0.62)
    case .preparedPaths: Color(red: 0.70, green: 0.72, blue: 0.76)
    case .maskOpening: Color(red: 0.42, green: 0.80, blue: 0.40)
    }
  }
}

extension JobStage {
  /// Circled stage number, e.g. `1.circle.fill`.
  var symbol: String { "\((JobStage.allCases.firstIndex(of: self) ?? 0) + 1).circle.fill" }
  var tint: Color { self == .machining ? .cupria : PCBRole.topMask.tint }
}

extension JobGroup {
  var symbol: String {
    switch self {
    case .copper: "circle.hexagongrid"
    case .holes: "circle.dotted"
    case .outline: "square.dashed"
    case .mask: "square.fill.on.square"
    case .custom: "point.topleft.down.to.point.bottomright.curvepath"
    }
  }
  var tint: Color {
    switch self {
    case .copper: PCBRole.topCopper.tint
    case .holes: PCBRole.drills.tint
    case .outline: PCBRole.outline.tint
    case .mask: PCBRole.topMask.tint
    case .custom: JobOperation.preparedPaths.tint
    }
  }
  /// The operation a "+" in the group header adds; nil while the group has no operation.
  var defaultOperation: JobOperation? { JobOperation.allCases.first { $0.group == self } }
}

extension NCOutputMode {
  var title: String {
    switch self {
    case .combined: "One program with tool changes"
    case .perStage: "One program per stage"
    case .perStep: "One file per step"
    }
  }
  var symbol: String {
    switch self {
    case .combined: "doc.text"
    case .perStage: "square.stack"
    case .perStep: "doc.on.doc"
    }
  }
}

extension PCBRole {
  var shortTitle: String {
    switch self {
    case .topCopper: "Top copper"
    case .bottomCopper: "Bottom copper"
    case .outline: "Outline"
    case .drills: "Holes"
    case .auxiliary: "Ignored"
    case .topMask: "Top mask"
    case .bottomMask: "Bottom mask"
    case .silkscreen: "Silkscreen"
    }
  }
  var symbol: String {
    switch self {
    case .topCopper: "square.3.layers.3d.top.filled"
    case .bottomCopper: "square.3.layers.3d.bottom.filled"
    case .outline: "square.dashed"
    case .drills: "circle.dotted"
    case .auxiliary: "eye.slash"
    case .topMask, .bottomMask: "square.fill.on.square"
    case .silkscreen: "textformat"
    }
  }
  var tint: Color {
    switch self {
    case .topCopper: Color(red: 0.92, green: 0.60, blue: 0.32)
    case .bottomCopper: Color(red: 0.93, green: 0.80, blue: 0.36)
    case .outline: Color(red: 0.70, green: 0.62, blue: 0.95)
    case .drills: Color(red: 0.42, green: 0.70, blue: 1.00)
    case .auxiliary: .secondary
    case .topMask, .bottomMask: Color(red: 0.30, green: 0.75, blue: 0.45)
    case .silkscreen: Color(red: 0.88, green: 0.88, blue: 0.92)
    }
  }
}

extension CutterKind {
  var title: String {
    switch self {
    case .endMill: "End mill"
    case .vBit: "V-bit"
    case .drill: "Drill"
    case .maskRemover: "Mask remover"
    }
  }
}

/// A compact capsule showing one value with an optional icon, e.g. a layer, cutter or depth.
struct Chip: View {
  let text: String
  var symbol: String? = nil
  var tint: Color = .secondary
  var body: some View {
    HStack(spacing: 4) {
      if let symbol { Image(systemName: symbol).imageScale(.small) }
      Text(text).lineLimit(1)
    }
    .font(.system(size: 11, weight: .medium)).foregroundStyle(tint)
    .padding(.horizontal, 7).padding(.vertical, 3)
    .background(tint.opacity(0.14), in: Capsule())
  }
}

/// An ⓘ button that keeps explanations one click away instead of on screen.
struct InfoButton: View {
  let text: String
  @State private var shown = false
  init(_ text: String) { self.text = text }
  var body: some View {
    Button {
      shown.toggle()
    } label: {
      Image(systemName: "info.circle").foregroundStyle(.secondary)
    }
    .buttonStyle(.plain).help(text).accessibilityLabel("More information")
    .popover(isPresented: $shown, arrowEdge: .bottom) {
      Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        .frame(width: 300, alignment: .leading).padding(14)
    }
  }
}

enum StepState {
  case idle, done, warning, blocked
  var symbol: String {
    switch self {
    case .idle: "circle"
    case .done: "checkmark.circle.fill"
    case .warning: "exclamationmark.triangle.fill"
    case .blocked: "xmark.octagon.fill"
    }
  }
  var tint: Color {
    switch self {
    case .idle: .secondary
    case .done: .green
    case .warning: .orange
    case .blocked: .red
    }
  }
}

struct StatusBadge: View {
  let state: StepState
  var body: some View {
    Image(systemName: state.symbol).foregroundStyle(state.tint).imageScale(.small)
      .accessibilityLabel(
        state == .done
          ? "Ready" : state == .warning ? "Warning" : state == .blocked ? "Blocked" : "Not started")
  }
}
