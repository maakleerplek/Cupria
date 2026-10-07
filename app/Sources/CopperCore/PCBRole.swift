import Foundation

public enum PCBRole: String, Codable, CaseIterable, Sendable {
  case topCopper = "Top copper"
  case bottomCopper = "Bottom copper"
  case outline = "Board outline"
  case drills = "Holes and slots"
  case auxiliary = "Auxiliary / ignore"
  case topMask = "Top solder mask"
  case bottomMask = "Bottom solder mask"
  case silkscreen = "Silkscreen and paste"
  public static func inferred(for layer: Layer) -> PCBRole {
    if let role = layer.pcbRole { return role }
    if let role = detectedFromX2(layer) { return role }
    let name = layer.name.lowercased()
    if layer.kind == .drill { return .drills }
    if let guess = FileNameGuess(name: layer.name), layer.kind == .copper || guess.role == .outline {
      return guess.role
    }
    if ["edge_cuts", "edge.cuts", "outline", ".gko", ".gm1"].contains(where: name.contains) {
      return .outline
    }
    if layer.kind == .copper {
      // Check auxiliary layers first: "silkscreen_bottom.gbo" must not become bottom copper.
      let bottom = name.contains("bottom") || !name.captures("(?:^|[-_. ])b[._]").isEmpty
      if name.contains("mask") { return bottom ? .bottomMask : .topMask }
      if name.contains("silk") || name.contains("paste") { return .silkscreen }
      if ["bottom", "b_cu", "b.cu", ".gbl"].contains(where: name.contains) { return .bottomCopper }
      return .topCopper
    }
    return .auxiliary
  }
  /// Role from the Gerber X2 `.FileFunction` attribute: `%TF…*%`, KiCad's `G04 #@! TF…*` comment
  /// form or Excellon's `; #@! TF…` header. Only the header is read; attributes precede the image.
  public static func detectedFromX2(_ layer: Layer) -> PCBRole? {
    x2Function(in: layer.source).flatMap(role(x2Function:))
  }
  /// Plating of a drill layer: the stored value, else Gerber X2 (`Plated`/`NonPlated`), else a
  /// `-PTH`/`-NPTH` file name. nil when none of them says.
  public static func inferredPlating(for layer: Layer) -> Bool? {
    guard layer.kind == .drill || detectedFromX2(layer) == .drills else { return nil }
    if let plated = layer.plated { return plated }
    if let fields = x2Function(in: layer.source), let plated = plating(x2Function: fields) {
      return plated
    }
    return FileNameGuess(name: layer.name)?.plated
  }
  /// Lowercased fields of `TF.FileFunction` (e.g. `["copper", "l1", "top"]`) from a file header.
  static func x2Function(in source: String?) -> [String]? {
    guard let source else { return nil }
    let head = String(decoding: source.utf8.prefix(32768), as: UTF8.self)
    guard let key = head.range(of: "TF.FileFunction,") else { return nil }
    let fields = head[key.upperBound...].prefix { $0 != "*" && $0 != "%" && !$0.isNewline }
      .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
    return fields.first?.isEmpty == false ? fields : nil
  }
  static func role(x2Function fields: [String]) -> PCBRole? {
    let top = fields.contains("top")
    let bottom = fields.contains("bot")
    switch fields.first ?? "" {
    case "": return nil
    case "copper":
      // Inner layers cannot be machined from the outside.
      return top ? .topCopper : bottom ? .bottomCopper : .auxiliary
    case "profile": return .outline
    case "plated", "nonplated", "mixedplating": return .drills
    case "soldermask": return top ? .topMask : bottom ? .bottomMask : .auxiliary
    case "legend", "paste": return .silkscreen
    default: return .auxiliary
    }
  }
  static func plating(x2Function fields: [String]) -> Bool? {
    switch fields.first ?? "" {
    case "plated": return true
    case "nonplated": return false
    default: return nil
    }
  }
}

/// What a file name says about a board file: KiCad 5 (`-F.Cu.gtl`), KiCad 6+ (`-F_Cu.gbr`),
/// Protel extensions and EasyEDA/JLC names. nil when the name says nothing.
struct FileNameGuess {
  var role: PCBRole
  var side: BoardSide?
  var plated: Bool?
  /// Readable layer name: `F.Cu`, `Edge.Cuts`, `F.Mask`, `PTH`…
  var label: String
  /// A drill map, courtyard, fabrication or documentation layer: nothing to import.
  var documentation = false
  var producer: String?

  init(role: PCBRole, side: BoardSide? = nil, plated: Bool? = nil, label: String) {
    self.role = role
    self.side = side
    self.plated = plated
    self.label = label
  }
  private static func sideLabel(_ side: BoardSide, _ name: String) -> String {
    (side == .top ? "F." : "B.") + name
  }
  init?(name: String) {
    let lower = name.lowercased()
    let ext = (lower as NSString).pathExtension
    func side(_ s: String) -> BoardSide { s.hasPrefix("f") || s.hasPrefix("t") ? .top : .bottom }
    func first(_ pattern: String) -> [String]? { lower.captures(pattern).first }
    let boundary = "(?:^|[-_. ])"
    let end = "(?:$|[-_. ])"
    if lower.contains("drl_map") || lower.contains("drl-map") || lower.contains("drillmap") {
      self.init(role: .auxiliary, label: name)
      documentation = true
      return
    }
    if let m = first(boundary + "([fb])[._]cu" + end) {
      let s = side(m[1])
      self.init(role: s == .top ? .topCopper : .bottomCopper, side: s, label: Self.sideLabel(s, "Cu"))
      producer = "KiCad"
    } else if let m = first(boundary + "in(\\d+)[._]cu" + end) {
      self.init(role: .auxiliary, label: "In\(m[1]).Cu")
      producer = "KiCad"
    } else if first("edge[._]cuts") != nil {
      self.init(role: .outline, label: "Edge.Cuts")
      producer = "KiCad"
    } else if let m = first(boundary + "([fb])[._]mask" + end) {
      let s = side(m[1])
      self.init(role: s == .top ? .topMask : .bottomMask, side: s, label: Self.sideLabel(s, "Mask"))
      producer = "KiCad"
    } else if let m = first(boundary + "([fb])[._]silk(?:s|screen)?" + end) {
      let s = side(m[1])
      self.init(role: .silkscreen, side: s, label: Self.sideLabel(s, "Silkscreen"))
      producer = "KiCad"
    } else if let m = first(boundary + "([fb])[._]paste" + end) {
      let s = side(m[1])
      self.init(role: .silkscreen, side: s, label: Self.sideLabel(s, "Paste"))
      producer = "KiCad"
    } else if first(
      boundary + "(?:[fb][._](?:fab|crtyd|adhes|courtyard)|dwgs[._]user|cmts[._]user|eco[12][._]user"
        + "|user[._](?:drawings|comments|eco[12]|[1-9])|margin)" + end) != nil
    {
      self.init(role: .auxiliary, label: name)
      documentation = true
      producer = "KiCad"
    } else if let g = Self.easyEDA(lower) {
      self = g
    } else if let g = Self.protel(ext) {
      self = g
    } else if ["drl", "xln", "exc", "drd"].contains(ext) {
      self.init(role: .drills, label: "Drill")
    } else {
      return nil
    }
    // Plating comes from the name for every producer: KiCad `-PTH`, EasyEDA `Drill_NPTH_Through`.
    if role == .drills || ["drl", "xln", "exc", "drd"].contains(ext),
      let m = first("(?:^|[^a-z])(n?)pth(?:[^a-z]|$)")
    {
      role = .drills
      plated = m[1].isEmpty
      label = plated == true ? "PTH" : "NPTH"
    }
  }
  private static func easyEDA(_ lower: String) -> FileNameGuess? {
    let compact = lower.filter { $0.isLetter || $0.isNumber }
    func make(_ g: FileNameGuess) -> FileNameGuess {
      var g = g
      g.producer = "EasyEDA"
      return g
    }
    func side(_ s: String) -> BoardSide { compact.contains("top" + s) ? .top : .bottom }
    for (key, name, role) in [
      ("soldermask", "Mask", PCBRole.topMask), ("silkscreen", "Silkscreen", .silkscreen),
      ("paste", "Paste", .silkscreen),
    ] where compact.contains("top" + key) || compact.contains("bottom" + key) {
      let s = side(key)
      return make(
        FileNameGuess(
          role: role == .topMask && s == .bottom ? .bottomMask : role, side: s,
          label: sideLabel(s, name)))
    }
    if compact.contains("toplayer") || compact.contains("bottomlayer") {
      let s = side("layer")
      return make(
        FileNameGuess(role: s == .top ? .topCopper : .bottomCopper, side: s, label: sideLabel(s, "Cu")))
    }
    if let m = compact.captures("innerlayer(\\d+)").first {
      return make(FileNameGuess(role: .auxiliary, label: "In\(m[1]).Cu"))
    }
    if compact.contains("boardoutline") { return make(FileNameGuess(role: .outline, label: "Edge.Cuts")) }
    if compact.contains("documentlayer") || compact.contains("drillmap") {
      var g = FileNameGuess(role: .auxiliary, label: lower)
      g.documentation = true
      return make(g)
    }
    if compact.hasPrefix("drill") && compact.contains("through") {
      return make(FileNameGuess(role: .drills, label: "Drill"))
    }
    return nil
  }
  private static func protel(_ ext: String) -> FileNameGuess? {
    switch ext {
    case "gtl": return FileNameGuess(role: .topCopper, side: .top, label: "F.Cu")
    case "gbl": return FileNameGuess(role: .bottomCopper, side: .bottom, label: "B.Cu")
    case "gts": return FileNameGuess(role: .topMask, side: .top, label: "F.Mask")
    case "gbs": return FileNameGuess(role: .bottomMask, side: .bottom, label: "B.Mask")
    case "gto": return FileNameGuess(role: .silkscreen, side: .top, label: "F.Silkscreen")
    case "gbo": return FileNameGuess(role: .silkscreen, side: .bottom, label: "B.Silkscreen")
    case "gtp": return FileNameGuess(role: .silkscreen, side: .top, label: "F.Paste")
    case "gbp": return FileNameGuess(role: .silkscreen, side: .bottom, label: "B.Paste")
    case "gko", "gm1", "gml": return FileNameGuess(role: .outline, label: "Edge.Cuts")
    case "gpt", "gpb": return FileNameGuess(role: .auxiliary, label: ext.uppercased())
    case "gdl", "gd1", "gg1", "gg2":
      var g = FileNameGuess(role: .auxiliary, label: ext.uppercased())
      g.documentation = true
      return g
    default:
      if let m = ext.captures("^g(?:l)?(\\d+)$").first, let n = Int(m[1]), n >= 1, n <= 30 {
        return FileNameGuess(role: .auxiliary, label: "In\(n).Cu")
      }
      return nil
    }
  }
}
