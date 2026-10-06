import Foundation

public enum PCBRole: String, Codable, CaseIterable, Sendable {
  case topCopper = "Top copper"
  case bottomCopper = "Bottom copper"
  case outline = "Board outline"
  case drills = "Holes and slots"
  case auxiliary = "Auxiliary / ignore"
  public static func inferred(for layer: Layer) -> PCBRole {
    if let role = layer.pcbRole { return role }
    let name = layer.name.lowercased()
    if layer.kind == .drill { return .drills }
    if ["edge_cuts", "edge.cuts", "outline", ".gko", ".gm1"].contains(where: name.contains) {
      return .outline
    }
    if layer.kind == .copper {
      // Check auxiliary layers first: "silkscreen_bottom.gbo" must not become bottom copper.
      if ["mask", "silk", "paste", ".gts", ".gbs", ".gto", ".gbo", ".gtp", ".gbp"].contains(
        where: name.contains)
      {
        return .auxiliary
      }
      if ["bottom", "b_cu", "b.cu", ".gbl"].contains(where: name.contains) { return .bottomCopper }
      return .topCopper
    }
    return .auxiliary
  }
}
