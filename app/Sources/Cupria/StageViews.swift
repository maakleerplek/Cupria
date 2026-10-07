import CopperCore
import SwiftUI

// Stateless building blocks of the Job and Export pages: stage headers, group cards and the output
// switch. The pages own the state and pass what to show.

/// Tool chips in run order, `T2 → T3`; hover for the cutter name.
struct ToolChips: View {
  let numbers: [Int]
  var names: [Int: String] = [:]
  var body: some View {
    HStack(spacing: 4) {
      ForEach(Array(numbers.enumerated()), id: \.offset) { i, number in
        if i > 0 { Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary) }
        Chip(text: "T\(number)", symbol: "wrench.and.screwdriver", tint: .orange)
          .help(names[number] ?? "T\(number)")
      }
    }.accessibilityElement(children: .ignore)
      .accessibilityLabel("Tools " + numbers.map { "T\($0)" }.joined(separator: ", then "))
  }
}

extension [JobStep] {
  /// Tool numbers in run order, consecutive repeats collapsed.
  func toolNumbers(_ tools: [Cutter]) -> [Int] {
    compactMap { step in tools.first { $0.id == step.toolID }?.number }.reduce(into: []) {
      if $0.last != $1 { $0.append($1) }
    }
  }
}

/// Header of a stage: circled number, title, a one-line chip, minutes and tools once known.
struct StageHeader<Trailing: View>: View {
  let stage: JobStage
  var minutes: Double?
  var tools: [Int] = []
  var names: [Int: String] = [:]
  @ViewBuilder var trailing: Trailing
  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: stage.symbol).font(.title2).foregroundStyle(stage.tint)
      Text(stage.title).font(.title3.bold())
      Chip(text: stage.shortTitle, tint: stage.tint)
      if let minutes {
        Chip(text: "\(number(minutes, 1)) min", symbol: "clock")
          .help("Cutting time estimate of this stage; excludes rapids, acceleration and tool changes.")
      }
      if !tools.isEmpty { ToolChips(numbers: tools, names: names) }
      Spacer(minLength: 8)
      trailing
    }.accessibilityElement(children: .contain).accessibilityLabel("\(stage.title), \(stage.shortTitle)")
  }
}

/// A collapsible card for one operation group of a stage.
struct GroupCard<Actions: View, Content: View>: View {
  let group: JobGroup
  let count: Int
  var tools: [Int] = []
  var names: [Int: String] = [:]
  var minutes: Double?
  @Binding var expanded: Bool
  @ViewBuilder var actions: Actions
  @ViewBuilder var content: Content
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Button {
          withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
        } label: {
          HStack(spacing: 8) {
            Image(systemName: "chevron.right").font(.caption.weight(.bold))
              .rotationEffect(.degrees(expanded ? 90 : 0)).frame(width: 12)
              .foregroundStyle(.secondary)
            Image(systemName: group.symbol).foregroundStyle(group.tint).frame(width: 20)
            Text(group.title).font(.headline)
            Chip(text: "\(count)", tint: group.tint)
          }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("\(group.title), \(count) steps")
          .accessibilityValue(expanded ? "Expanded" : "Collapsed")
          .accessibilityHint("Shows or hides the steps")
        if !tools.isEmpty { ToolChips(numbers: tools, names: names) }
        if let minutes { Chip(text: "\(number(minutes, 1)) min", symbol: "clock") }
        Spacer(minLength: 8)
        actions
      }
      if expanded { VStack(spacing: 8) { content } }
    }.padding(10)
      .background(group.tint.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
      .overlay(RoundedRectangle(cornerRadius: 12).stroke(group.tint.opacity(0.25)))
  }
}

/// A slim dashed row; wrap it in a `Menu` or `Button`.
struct DashedRow: View {
  let text: String
  var tint: Color = .secondary
  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: "plus")
      Text(text)
      Spacer(minLength: 0)
    }.font(.callout).foregroundStyle(tint)
      .padding(.horizontal, 12).padding(.vertical, 9).contentShape(Rectangle())
      .overlay(
        RoundedRectangle(cornerRadius: 10).stroke(tint.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
  }
}

/// Three-way output switch with icons; options the machine cannot do are disabled with a reason.
struct OutputSegment: View {
  @Binding var selection: NCOutputMode
  let isEnabled: (NCOutputMode) -> Bool
  let reason: String
  var body: some View {
    HStack(spacing: 2) {
      ForEach(NCOutputMode.allCases, id: \.self) { mode in
        let on = selection == mode
        Button {
          selection = mode
        } label: {
          Label(mode.title, systemImage: mode.symbol).lineLimit(1)
            .padding(.horizontal, 12).padding(.vertical, 6).frame(maxWidth: .infinity)
            .background(on ? Color.cupria.opacity(0.28) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!isEnabled(mode))
          .opacity(isEnabled(mode) ? 1 : 0.4)
          .help(isEnabled(mode) ? mode.title : reason)
          .accessibilityLabel(mode.title)
          .accessibilityAddTraits(on ? .isSelected : [])
      }
    }.padding(3).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
      .accessibilityElement(children: .contain).accessibilityLabel("Output")
  }
}
