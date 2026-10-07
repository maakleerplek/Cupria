import CopperCore
import SwiftUI

// The plan options form, the preview of what planning again changes, and the warning chips.
// Stateless: the board card and the Job page own the state and pass what to show.

extension HoleStrategy {
  var title: String {
    switch self {
    case .auto: "Auto"
    case .drill: "Drill"
    case .mill: "Mill"
    }
  }
}

/// A warning as a short amber chip; click for the full text.
struct WarningChip: View {
  let text: String
  var label: String?
  @State private var shown = false
  var body: some View {
    Button {
      shown.toggle()
    } label: {
      Chip(text: label ?? Self.short(text), symbol: "exclamationmark.triangle.fill", tint: .orange)
    }.buttonStyle(.plain).help(text).accessibilityLabel("Warning: \(text)")
      .popover(isPresented: $shown, arrowEdge: .bottom) {
        Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
          .frame(width: 300, alignment: .leading).padding(14)
      }
  }
  /// The first clause, cut at 34 characters.
  static func short(_ text: String) -> String {
    var head = text
    for cut in [". ", "; "] { if let r = head.range(of: cut) { head = String(head[..<r.lowerBound]) } }
    return head.count > 34 ? String(head.prefix(33)) + "…" : head
  }
}

/// Warnings of the last plan on the board card: one chip each, or a count when `compact`.
struct PlanWarningChips: View {
  let warnings: [String]
  var compact = false
  var body: some View {
    if compact, warnings.count > 1 {
      WarningChip(
        text: warnings.map { "• " + $0 }.joined(separator: "\n"), label: "\(warnings.count) warnings")
    } else {
      ForEach(warnings, id: \.self) { WarningChip(text: $0) }
    }
  }
}

/// One amber line at the top of the Job page: the first warning, a count and the rest in ⓘ.
struct PlanWarningLine: View {
  let warnings: [String]
  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
      Text(warnings[0]).font(.callout).lineLimit(1).truncationMode(.tail).help(warnings[0])
      if warnings.count > 1 { Chip(text: "+\(warnings.count - 1)", tint: .orange) }
      InfoButton(warnings.joined(separator: "\n\n"))
      Spacer(minLength: 0)
    }.padding(.horizontal, 10).padding(.vertical, 7)
      .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
      .accessibilityElement(children: .contain).accessibilityLabel("Plan warnings")
  }
}

/// Added, removed, changed and kept steps of planning again, as compact lists.
struct PlanChangeList: View {
  let change: PlanChange
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      group("Will add", "plus.circle.fill", .green, change.added)
      group("Will remove", "minus.circle.fill", .red, change.removed)
      group("Will change", "arrow.triangle.2.circlepath.circle.fill", .orange, change.changed)
      group("Keeps your edits", "hand.draw", .secondary, change.kept)
    }
  }
  @ViewBuilder private func group(_ title: String, _ symbol: String, _ tint: Color, _ names: [String])
    -> some View
  {
    if !names.isEmpty {
      VStack(alignment: .leading, spacing: 2) {
        Label(title, systemImage: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(tint)
        ForEach(Array(names.enumerated()), id: \.offset) { _, name in
          Text(name).font(.callout).lineLimit(1).padding(.leading, 22)
        }
      }.accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(names.joined(separator: ", "))")
    }
  }
}

/// All plan options with a primary button. Edits go to the draft binding; nothing is planned until
/// `apply`. `change` is the preview when a plan exists, `problem` why planning is not possible.
struct PlanOptionsForm: View {
  @Binding var options: PlanOptions
  var hasPlan: Bool
  var change: PlanChange?
  var problem: String?
  var upToDate: Bool
  var apply: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Label("Plan options", systemImage: "slider.horizontal.3").font(.headline)
      row(
        "Copper side", "square.3.layers.3d",
        "Which copper side to machine. A board has one side per plan."
      ) {
        Picker("Copper side", selection: Binding(get: { options.copperSide ?? .top }, set: { options.copperSide = $0 })) {
          Text("Top").tag(BoardSide.top)
          Text("Bottom").tag(BoardSide.bottom)
        }.pickerStyle(.segmented).labelsHidden()
      }
      row(
        "Clear copper", "square.stack.3d.up",
        "Mill away the bare copper inside the outline, not only around the traces. Areas the holes remove anyway are skipped."
      ) {
        Toggle("Clear copper", isOn: $options.clearing).toggleStyle(.switch).labelsHidden()
      }
      row(
        "Holes", "circle.dotted",
        "Auto follows the machine setup. Drill uses an exact drill bit when there is one; Mill cuts every hole with an end mill. Slots are always milled."
      ) {
        Picker("Holes", selection: $options.holes) {
          ForEach([HoleStrategy.auto, .drill, .mill], id: \.self) { Text($0.title).tag($0) }
        }.pickerStyle(.segmented).labelsHidden()
      }
      row(
        "Tabs", "pause.rectangle",
        "Bridges that hold the board in the stock while it is cut out. 0 cuts it completely free."
      ) {
        HStack(spacing: 6) {
          Text("\(options.tabs)").monospacedDigit().frame(minWidth: 18, alignment: .trailing)
          Stepper("Tabs", value: $options.tabs, in: 0...20).labelsHidden()
        }
      }
      row(
        "Cutout in", "scissors",
        "Cut the board out before the solder mask goes on (it stays in the stock on tabs) or as the last step after it."
      ) {
        Picker("Cutout in", selection: $options.cutoutStage) {
          ForEach(JobStage.allCases, id: \.self) { Text($0.shortTitle).tag($0) }
        }.pickerStyle(.segmented).labelsHidden()
      }
      row(
        "Mask openings", JobOperation.maskOpening.symbol,
        "Machine the openings in the solder mask after it is applied. Auto does it only when the board has a mask layer; On follows the pads of the copper when there is none."
      ) {
        Picker("Mask openings", selection: $options.maskStage) {
          Text("Auto").tag(Bool?.none)
          Text("On").tag(Bool?.some(true))
          Text("Off").tag(Bool?.some(false))
        }.pickerStyle(.segmented).labelsHidden()
      }
      if let problem {
        Label(problem, systemImage: "exclamationmark.triangle.fill").font(.callout)
          .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
      } else if hasPlan {
        Divider()
        if let change, !change.isEmpty || !change.kept.isEmpty {
          PlanChangeList(change: change)
        }
        if upToDate {
          Label("The plan is up to date", systemImage: "checkmark.circle").font(.callout)
            .foregroundStyle(.secondary)
        }
      }
      Button(action: apply) {
        Label(hasPlan ? "Update plan" : "Plan all toolpaths", systemImage: "wand.and.stars")
          .frame(maxWidth: .infinity)
      }.buttonStyle(.borderedProminent).controlSize(.large).disabled(problem != nil || upToDate)
        .help(hasPlan ? "Plan again with these options; your own steps stay (undoable)" : "Create the whole job (undoable)")
    }.frame(width: 360).padding(14)
  }

  private func row<C: View>(
    _ title: String, _ symbol: String, _ help: String, @ViewBuilder _ control: () -> C
  ) -> some View {
    HStack(spacing: 8) {
      Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 18)
      Text(title).lineLimit(1)
      InfoButton(help)
      Spacer(minLength: 4)
      control().frame(maxWidth: 170, alignment: .trailing)
    }.accessibilityElement(children: .contain)
  }
}

/// The options popover of the board card: edits a draft, previews, applies on Update plan.
struct PlanOptionsPopover: View {
  @ObservedObject var model: Workspace
  var done: () -> Void
  @State private var draft: PlanOptions
  init(model: Workspace, done: @escaping () -> Void) {
    self.model = model
    self.done = done
    _draft = State(initialValue: model.planOptions)
  }
  var body: some View {
    let preview = model.planPreview(draft)
    let change: PlanChange? = { if case .success(let c) = preview { return c } else { return nil } }()
    let problem: String? = { if case .failure(let e) = preview { return e.localizedDescription } else { return nil } }()
    PlanOptionsForm(
      options: $draft, hasPlan: model.hasPlan, change: model.hasPlan ? change : nil, problem: problem,
      upToDate: model.hasPlan && draft == model.planOptions && (change?.isEmpty ?? false)
    ) {
      model.planBoard(options: draft)
      done()
    }
  }
}
