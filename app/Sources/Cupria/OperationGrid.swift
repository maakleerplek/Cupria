import SwiftUI

enum OperationCategory: String, CaseIterable {
  case toolpaths = "Toolpaths"
  case drills = "Drills"
  case edit = "Edit"
  case transform = "Transform"
  var symbol: String {
    switch self {
    case .toolpaths: "point.3.connected.trianglepath.dotted"
    case .drills: "circle.dotted"
    case .edit: "square.and.pencil"
    case .transform: "skew"
    }
  }
  var operations: [Operation] {
    switch self {
    case .toolpaths: [.isolation, .clearing, .pocket, .follow, .cutout]
    case .drills: [.millDrills, .splitDrills, .punch]
    case .edit: [.buffer, .etch, .invert, .union, .subtract, .intersection, .simplify, .convert, .fiducials]
    case .transform: [.move, .origin, .rotate, .mirrorX, .mirrorY, .scale, .panel]
    }
  }
}

extension Operation {
  /// Tile label; the full name (`rawValue`) is in the tooltip and the selection header.
  var shortTitle: String {
    switch self {
    case .isolation: "Isolation"
    case .clearing: "Clearing"
    case .pocket: "Pocket"
    case .follow: "Follow"
    case .cutout: "Cutout"
    case .millDrills: "Mill holes"
    case .splitDrills: "Split tools"
    case .punch: "Punch"
    case .buffer: "Offset"
    case .etch: "Etch comp."
    case .invert: "Invert"
    case .union: "Union"
    case .subtract: "Subtract"
    case .intersection: "Intersect"
    case .simplify: "Simplify"
    case .convert: "Convert"
    case .fiducials: "Fiducials"
    case .move: "Move"
    case .origin: "Origin"
    case .rotate: "Rotate"
    case .mirrorX: "Mirror H"
    case .mirrorY: "Mirror V"
    case .scale: "Scale"
    case .panel: "Panelize"
    }
  }
}

/// The Inspector's operations as a grouped grid of icon tiles.
struct OperationGrid: View {
  @Binding var selection: Operation
  private let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 5)
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      ForEach(OperationCategory.allCases, id: \.self) { category in
        VStack(alignment: .leading, spacing: 5) {
          HStack(spacing: 5) {
            Image(systemName: category.symbol).frame(width: 12)
            Text(category.rawValue.uppercased()).tracking(1.1)
          }.font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
          LazyVGrid(columns: columns, spacing: 5) {
            ForEach(category.operations) { tile($0) }
          }
        }
      }
    }
  }
  func tile(_ o: Operation) -> some View {
    let on = selection == o
    return Button {
      selection = o
    } label: {
      VStack(spacing: 3) {
        Image(systemName: o.symbol).font(.system(size: 14)).frame(height: 17)
        Text(o.shortTitle).font(.system(size: 9, weight: on ? .semibold : .regular))
          .lineLimit(1).minimumScaleFactor(0.75)
      }
      .foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary.opacity(0.75)))
      .frame(maxWidth: .infinity, minHeight: 40).contentShape(Rectangle())
      .background(
        on ? AnyShapeStyle(.tint.opacity(0.16)) : AnyShapeStyle(Color.primary.opacity(0.035)),
        in: RoundedRectangle(cornerRadius: 7)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 7).stroke(
          on ? AnyShapeStyle(.tint.opacity(0.8)) : AnyShapeStyle(Color.primary.opacity(0.06)),
          lineWidth: 1))
    }
    .buttonStyle(.plain).help(o.rawValue + " · " + o.description)
    .accessibilityLabel(o.rawValue).accessibilityHint(o.description)
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}
