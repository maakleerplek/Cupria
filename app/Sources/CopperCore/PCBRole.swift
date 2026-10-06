import Foundation

public enum PCBRole: String, Codable, CaseIterable, Sendable {
  case topCopper = "Top copper"
  case bottomCopper = "Bottom copper"
  case outline = "Board outline"
  case drills = "Holes and slots"
  case auxiliary = "Auxiliary / ignore"
  public static func inferred(for layer: Layer) -> PCBRole {
    if let role = layer.pcbRole { return role }
    if let role = detectedFromX2(layer) { return role }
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
  /// Role from the Gerber X2 `.FileFunction` attribute: `%TF…*%`, KiCad's `G04 #@! TF…*` comment
  /// form or Excellon's `; #@! TF…` header. Only the header is read; attributes precede the image.
  public static func detectedFromX2(_ layer: Layer) -> PCBRole? {
    guard let source = layer.source else { return nil }
    let head = String(decoding: source.utf8.prefix(32768), as: UTF8.self)
    guard let key = head.range(of: "TF.FileFunction,") else { return nil }
    let fields = head[key.upperBound...].prefix { $0 != "*" && $0 != "%" && !$0.isNewline }
      .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
    switch fields.first ?? "" {
    case "": return nil
    case "copper":
      // Inner layers cannot be machined from the outside.
      return fields.contains("top") ? .topCopper : fields.contains("bot") ? .bottomCopper : .auxiliary
    case "profile": return .outline
    case "plated", "nonplated", "mixedplating": return .drills
    default: return .auxiliary
    }
  }
}
