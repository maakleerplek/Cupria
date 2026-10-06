import CopperCore
import SwiftUI

struct FabricationPreview: View {
  let project: Project
  let package: JobPackage?
  @State private var selected = -1
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Label("Stock and toolpath preview", systemImage: "viewfinder").font(.headline)
        Spacer()
        if let package {
          Picker("Show operation", selection: $selected) {
            Text("All operations").tag(-1)
            ForEach(package.paths.indices, id: \.self) {
              Text("\($0+1) · \(package.paths[$0].name)").tag($0)
            }
          }.frame(maxWidth: 280)
        }
      }
      Canvas { context, size in
        guard let setup = project.fabrication, setup.stockWidth.isFinite,
          setup.stockHeight.isFinite,
          setup.stockWidth > 0, setup.stockHeight > 0, setup.origin.x.isFinite,
          setup.origin.y.isFinite
        else { return }
        let stock = Bounds(minX: 0, minY: 0, maxX: setup.stockWidth, maxY: setup.stockHeight)
        let artwork = project.layers.filter {
          [.topCopper, .bottomCopper, .outline, .drills].contains(PCBRole.inferred(for: $0))
            && $0.generatedForJob != true
        }
        let extent = Geometry.bounds(
          [stock.polygon]
            + artwork.flatMap { $0.displayContours.map { c in c.map { $0 + setup.origin } } })
        let scale = min(
          (size.width - 32) / max(1, extent.width), (size.height - 32) / max(1, extent.height))
        func point(_ p: Point) -> CGPoint {
          CGPoint(
            x: 16 + (p.x - extent.minX) * scale, y: size.height - 16 - (p.y - extent.minY) * scale)
        }
        func path(_ contours: [Contour], offset: Point) -> Path {
          var p = Path()
          for c in contours where !c.points.isEmpty {
            p.move(to: point(c.points[0] + offset))
            for q in c.points.dropFirst() { p.addLine(to: point(q + offset)) }
            if c.closed { p.closeSubpath() }
          }
          return p
        }
        let board = path([stock.polygon], offset: Point(0, 0))
        context.fill(board, with: .color(.secondary.opacity(0.08)))
        context.stroke(
          board, with: .color(.secondary), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        for layer in artwork {
          let p = path(layer.displayContours, offset: setup.origin)
          if layer.kind == .copper && PCBRole.inferred(for: layer) != .outline {
            context.fill(p, with: .color(.orange.opacity(0.5)), style: FillStyle(eoFill: true))
          } else {
            context.stroke(p, with: .color(.secondary), lineWidth: 1)
          }
        }
        if let package {
          let colors: [Color] = [.blue, .green, .purple, .cyan, .pink]
          for (i, layer) in package.paths.enumerated() where selected == -1 || selected == i {
            for contour in layer.contours where contour.points.count == 1 {
              let center = point(contour.points[0])
              let radius = max(1, (layer.toolDiameter ?? 0.2) * scale / 2)
              context.fill(
                Path(
                  ellipseIn: CGRect(
                    x: center.x - radius, y: center.y - radius, width: radius * 2,
                    height: radius * 2)), with: .color(colors[i % colors.count]))
            }
            context.stroke(
              path(layer.displayContours, offset: Point(0, 0)),
              with: .color(colors[i % colors.count]),
              lineWidth: max(0.6, min(4, (layer.toolDiameter ?? 0.2) * scale)))
          }
        }
        let origin = point(Point(0, 0))
        var axes = Path()
        axes.move(to: CGPoint(x: origin.x - 6, y: origin.y))
        axes.addLine(to: CGPoint(x: origin.x + 6, y: origin.y))
        axes.move(to: CGPoint(x: origin.x, y: origin.y - 6))
        axes.addLine(to: CGPoint(x: origin.x, y: origin.y + 6))
        context.stroke(axes, with: .color(.red), lineWidth: 2)
      }.frame(height: 260).background(.background, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityLabel(
          "PCB artwork on stock. Red cross marks work XY zero. Colored lines show generated operations."
        )
      Text(
        "Dashed: stock · orange: copper · red cross: work XY zero. 2D preview does not model clamps or machine motion."
      )
      .font(.caption).foregroundStyle(.secondary)
    }.onChange(of: package?.paths.count) { _, _ in selected = -1 }
  }
}
