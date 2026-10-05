import AppKit
import CopperCore
import SwiftUI

struct InspectorView: View {
  @ObservedObject var model: Workspace
  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text("Inspector").font(.system(size: 13, weight: .semibold))
        Spacer()
        Image(systemName: "slider.horizontal.3").foregroundStyle(.secondary)
      }.padding(17)
      Picker("Inspector", selection: $model.inspectorTab) {
        Text("Prepare").tag(0)
        Text("Machine").tag(1)
        Text("Object").tag(2)
      }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 15).padding(.bottom, 12)
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          if let layer = model.layer {
            if model.inspectorTab == 0 {
              prepare(layer)
            } else if model.inspectorTab == 1 {
              machine(layer)
            } else {
              object(layer)
            }
          } else {
            ContentUnavailableView(
              "No layer selected", systemImage: "square.3.layers.3d",
              description: Text("Import artwork or choose a layer from the workspace."))
          }
        }.padding(17)
      }
      Divider()
      HStack {
        Image(systemName: "info.circle")
        Text("Geometry and input dimensions use millimetres.").lineLimit(2)
      }.font(.system(size: 9)).foregroundStyle(.tertiary).padding(12)
    }.background(.regularMaterial)
  }
  func setting(_ key: WritableKeyPath<Machining, Double>) -> Binding<Double> {
    Binding(
      get: { model.project.machining[keyPath: key] },
      set: { v in model.commitSetting { $0[keyPath: key] = v } })
  }
  @ViewBuilder func prepare(_ l: Layer) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      eyebrow("OPERATION")
      Picker("Operation", selection: $model.operation) {
        ForEach(Operation.allCases) { o in Label(o.rawValue, systemImage: o.symbol).tag(o) }
      }.labelsHidden()
      Text(model.operation.description).font(.system(size: 11)).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
    section("Source") {
      HStack {
        Image(systemName: l.kind.symbol).foregroundStyle(.orange)
        Text(l.name).lineLimit(2).font(.system(size: 12, weight: .medium))
        Spacer()
      }
      HStack {
        metric("WIDTH", number(l.bounds.width, 2) + " mm")
        Spacer()
        metric("HEIGHT", number(l.bounds.height, 2) + " mm")
      }
    }
    if [.isolation, .cutout, .pocket, .clearing, .millDrills, .fiducials].contains(model.operation)
    {
      section("Tool & passes") {
        NumericField("Tool diameter", unit: "mm", value: setting(\.diameter))
        if [.isolation, .pocket, .clearing].contains(model.operation) {
          NumericField(
            "Overlap", unit: "%",
            value: Binding(
              get: { model.project.machining.overlap * 100 },
              set: { v in model.commitSetting { $0.overlap = v / 100 } }))
        }
        if model.operation == .isolation {
          Stepper(
            "Passes: \(model.project.machining.passes)",
            value: Binding(
              get: { model.project.machining.passes },
              set: { v in model.commitSetting { $0.passes = v } }), in: 1...100
          ).font(.system(size: 12))
        }
        if [.cutout, .clearing, .fiducials].contains(model.operation) {
          NumericField("Boundary margin", unit: "mm", value: setting(\.margin))
        }
        if model.operation == .cutout {
          Toggle("Four holding tabs", isOn: $model.tabs).font(.system(size: 12))
          if model.tabs { NumericField("Tab width", unit: "mm", value: setting(\.tabWidth)) }
        }
      }
    }
    if model.operation == .panel {
      section("Array") {
        Stepper("Columns: \(model.columns)", value: $model.columns, in: 1...100)
        Stepper("Rows: \(model.rows)", value: $model.rows, in: 1...100)
        NumericField("Spacing", unit: "mm", value: $model.gap)
      }
    }
    if [.buffer, .etch].contains(model.operation) {
      section("Distance") {
        NumericField("Offset", unit: "mm", value: $model.offset)
        Text("Negative values shrink the artwork.").font(.caption).foregroundStyle(.secondary)
      }
    }
    if model.operation == .rotate {
      section("Rotation") {
        NumericField("Angle", unit: "°", value: $model.angle)
        Text("Rotates around the layer centre.").font(.caption).foregroundStyle(.secondary)
      }
    }
    if model.operation == .scale {
      section("Scale") { NumericField("Factor", unit: "×", value: $model.scaleFactor) }
    }
    if model.operation == .move {
      section("Translation") {
        NumericField("X", unit: "mm", value: $model.moveX)
        NumericField("Y", unit: "mm", value: $model.moveY)
      }
    }
    if model.operation == .simplify {
      section("Tolerance") { NumericField("Deviation", unit: "mm", value: $model.tolerance) }
    }
    if [.union, .subtract, .intersection, .punch].contains(model.operation) {
      section("Second operand") {
        Picker("Layer", selection: $model.otherLayer) {
          Text("Choose layer").tag(nil as UUID?)
          ForEach(model.project.layers.filter { $0.id != l.id }) { other in
            Text(other.name).tag(Optional(other.id))
          }
        }
      }
    }
    if model.operation == .invert {
      section("Boundary") { NumericField("Margin", unit: "mm", value: setting(\.margin)) }
    }
    Button {
      model.runOperation()
    } label: {
      HStack {
        Image(systemName: model.operation.symbol)
        Text("Create " + resultLabel).fontWeight(.semibold)
        Spacer()
        Image(systemName: "arrow.right")
      }.padding(.vertical, 7)
    }.buttonStyle(.borderedProminent).disabled(model.busy)
    Text("Creates a new layer. Originals stay editable.").font(.system(size: 10)).foregroundStyle(
      .tertiary)
  }
  var resultLabel: String {
    [.isolation, .cutout, .pocket, .clearing, .millDrills, .follow].contains(model.operation)
      ? "toolpaths" : "result"
  }
  @ViewBuilder func machine(_ l: Layer) -> some View {
    section("Machine profile") {
      Picker(
        "Postprocessor",
        selection: Binding(
          get: { model.project.machining.post },
          set: { v in
            model.checkpoint()
            model.project.machining.post = v
          })
      ) { ForEach(Postprocessor.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
      Picker(
        "Output units",
        selection: Binding(
          get: { model.project.machining.units }, set: { v in model.commitSetting { $0.units = v } }
        )
      ) {
        Text("Millimetres").tag(Units.mm)
        Text("Inches").tag(Units.inch)
      }
    }
    section("Cutting parameters") {
      NumericField("Tool diameter", unit: "mm", value: setting(\.diameter))
      NumericField("Cut depth", unit: "mm", value: setting(\.depth))
      NumericField("Safe travel Z", unit: "mm", value: setting(\.safeZ))
      NumericField("Depth per pass", unit: "mm", value: setting(\.stepDown))
    }
    section("Feeds & spindle") {
      NumericField("XY feed", unit: "mm/min", value: setting(\.feed))
      NumericField("Plunge feed", unit: "mm/min", value: setting(\.plunge))
      NumericField(
        "Spindle", unit: "rpm",
        value: Binding(
          get: { Double(model.project.machining.spindle) },
          set: { v in if v.isFinite, abs(v) < 1e8 { model.commitSetting { $0.spindle = Int(v) } } })
      )
    }
    if l.kind == .copper {
      Label("Create toolpaths from this copper layer first.", systemImage: "arrow.turn.up.left")
        .font(.caption).foregroundStyle(.orange)
    }
    Button {
      model.generateCode()
    } label: {
      Label("Generate CNC job", systemImage: "chevron.left.forwardslash.chevron.right").frame(
        maxWidth: .infinity
      ).padding(.vertical, 7)
    }.buttonStyle(.borderedProminent).disabled(model.busy || l.kind == .copper || l.kind == .cnc)
    if l.gcode != nil {
      Button("Export G-code…") { model.export("nc") }
      Toggle("Show program", isOn: $model.showCode)
    }
    Text("Z = 0 is the material surface. Review the program for your machine before machining.")
      .font(.system(size: 10)).foregroundStyle(.secondary)
  }
  @ViewBuilder func object(_ l: Layer) -> some View {
    section("Layer") {
      TextField(
        "Name",
        text: Binding(get: { model.layer?.name ?? "" }, set: { v in model.update { $0.name = v } })
      ).textFieldStyle(.roundedBorder)
      LabeledContent("Type", value: l.kind.label)
      LabeledContent("Contours", value: "\(l.contours.count)")
      LabeledContent("Drills", value: "\(l.drills.count)")
      LabeledContent("Area", value: number(l.area, 2) + " mm²")
      LabeledContent("Path length", value: number(l.pathLength, 2) + " mm")
      HStack {
        Text("Colour")
        Spacer()
        ForEach(0..<layerColors.count, id: \.self) { i in
          Button {
            model.update { $0.colorIndex = i }
          } label: {
            Circle().fill(Color(nsColor: layerColors[i])).frame(width: 16, height: 16).overlay(
              Circle().stroke(.white.opacity(l.colorIndex == i ? 0.8 : 0), lineWidth: 2))
          }.buttonStyle(.plain).accessibilityLabel("Layer colour \(i+1)")
        }
      }
    }
    section("Export") {
      HStack {
        Button("SVG") { model.export("svg") }
        Button("DXF") { model.export("dxf") }
        if l.kind == .drill {
          Button("Excellon") { model.export("drl") }
        } else if l.kind == .copper || l.kind == .geometry {
          Button("Gerber") { model.export("gbr") }
        }
      }
      if l.gcode != nil { Button("G-code…") { model.export("nc") } }
    }
    if !l.notes.isEmpty {
      section("Import notes") {
        ForEach(l.notes, id: \.self) { Text($0).font(.caption).foregroundStyle(.orange) }
      }
    }
    section("Edit") {
      Button("Duplicate layer") { model.duplicate() }
      Button(l.locked ? "Unlock layer" : "Lock layer") { model.toggleLock(l.id) }
      Button("Delete layer", role: .destructive) { model.delete() }.disabled(l.locked)
    }
  }
  func eyebrow(_ text: String) -> some View {
    Text(text).font(.system(size: 9, weight: .semibold)).tracking(1.3).foregroundStyle(.secondary)
  }
  func metric(_ title: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      eyebrow(title)
      Text(value).font(.system(size: 15, weight: .medium, design: .monospaced))
    }
  }
  func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(title).font(.system(size: 12, weight: .semibold))
      content()
    }.font(.system(size: 11)).padding(13).frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9)).overlay(
        RoundedRectangle(cornerRadius: 9).stroke(Color.primary.opacity(0.055), lineWidth: 1))
  }
}

struct NumericField: View {
  let title: String
  let unit: String
  @Binding var value: Double
  init(_ title: String, unit: String, value: Binding<Double>) {
    self.title = title
    self.unit = unit
    self._value = value
  }
  var body: some View {
    HStack {
      Text(title).font(.system(size: 11))
      Spacer(minLength: 5)
      TextField(title, value: $value, format: .number.precision(.fractionLength(0...4)))
        .labelsHidden().multilineTextAlignment(.trailing).font(
          .system(size: 11, design: .monospaced)
        ).textFieldStyle(.roundedBorder).frame(width: 75)
      Text(unit).font(.system(size: 9)).foregroundStyle(.secondary).frame(
        width: 38, alignment: .leading)
    }
  }
}
struct GuideView: View {
  @Environment(\.dismiss) var dismiss
  let steps = [
    (
      "1. Import",
      "Drag fabrication files into the canvas, or use ⌘O. Use one layer per artwork or drill file."
    ),
    (
      "2. Prepare",
      "Select a layer, choose an operation and review physical dimensions. Create toolpaths; original layers are preserved."
    ),
    (
      "3. Inspect",
      "Use the wheel or trackpad to zoom, Pan to move, and Measure for dimensions. Fit all with ⌘0. Undo with ⌘Z."
    ),
    (
      "4. Generate",
      "Open the Machine inspector. Set cutter, depth, safe Z and feeds. Generate a CNC job, inspect its text and export."
    ),
    (
      "5. Save",
      "Save the complete editable project with ⌘S. SVG, DXF, Gerber and Excellon exports are available in Object."
    ),
  ]
  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      HStack {
        Image(systemName: "cpu").font(.largeTitle).foregroundStyle(.orange)
        VStack(alignment: .leading) {
          Text("From artwork to toolpaths").font(.title2.bold())
          Text("Cupria · Workflow guide").foregroundStyle(.secondary)
        }
      }
      Divider()
      ForEach(steps.indices, id: \.self) { i in
        VStack(alignment: .leading, spacing: 5) {
          Text(steps[i].0).font(.headline)
          Text(steps[i].1).font(.callout).foregroundStyle(.secondary)
        }
      }
      Divider()
      Text(
        "This development version covers core PCB workflows. Advanced FlatCAM features and some file-format constructs remain incomplete; the supplied audit lists them explicitly."
      ).font(.caption).foregroundStyle(.secondary)
      HStack {
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
      }
    }.padding(30).frame(width: 530)
  }
}
