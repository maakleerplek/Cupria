import Foundation

public enum PCBRole: String, Codable, CaseIterable, Sendable {
  case topCopper = "Top copper", bottomCopper = "Bottom copper", outline = "Board outline"
  case drills = "Holes and slots", auxiliary = "Auxiliary / ignore"
  public static func inferred(for layer: Layer) -> PCBRole {
    if let role = layer.pcbRole { return role }
    let name = layer.name.lowercased()
    if layer.kind == .drill { return .drills }
    if ["edge_cuts", "edge.cuts", "outline", ".gko", ".gm1"].contains(where: name.contains) { return .outline }
    if layer.kind == .copper {
      if ["bottom", "b_cu", "b.cu", ".gbl"].contains(where:name.contains) { return .bottomCopper }
      if ["mask", "silk", "paste"].contains(where:name.contains) { return .auxiliary }
      return .topCopper
    }
    return .auxiliary
  }
}
