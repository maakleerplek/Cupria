import Foundation

public enum BoardSide: String, Codable, Sendable { case top, bottom }

/// The board a set of files describes. Optional on `Project`; old projects open unchanged.
public struct BoardInfo: Codable, Equatable, Sendable {
  public var name: String
  /// "KiCad 8", "EasyEDA"; nil when unknown.
  public var producer: String?
  /// The side to machine.
  public var copperSide: BoardSide
  /// Board thickness in mm, from the `.gbrjob`.
  public var thickness: Double?
  /// Board size in mm, from the `.gbrjob` (or the outline).
  public var size: Point?
  public var layerCount: Int?
  /// Files in the set that carry no milling geometry (drill maps, `.pos`, `.rpt`, `.d356`…).
  public var ignoredFiles: [String]
  public init(
    name: String = "Board", producer: String? = nil, copperSide: BoardSide = .top,
    thickness: Double? = nil, size: Point? = nil, layerCount: Int? = nil,
    ignoredFiles: [String] = []
  ) {
    self.name = name
    self.producer = producer
    self.copperSide = copperSide
    self.thickness = thickness
    self.size = size
    self.layerCount = layerCount
    self.ignoredFiles = ignoredFiles
  }
}

public struct BoardFile: Sendable {
  public var name: String
  public var text: String
  public init(name: String, text: String) {
    self.name = name
    self.text = text
  }
}

public struct BoardClassification: Sendable {
  public var entries: [(name: String, role: PCBRole, plated: Bool?, side: BoardSide?)]
  public var board: BoardInfo
  public init(
    entries: [(name: String, role: PCBRole, plated: Bool?, side: BoardSide?)], board: BoardInfo
  ) {
    self.entries = entries
    self.board = board
  }
}

/// Recognises a KiCad (or EasyEDA/Protel) file set as one board: Gerber X2 attributes first, then the
/// `.gbrjob` file list, then file names. Files that say nothing are reported, never guessed.
public enum BoardSetClassifier {
  struct Item {
    var index: Int
    var name: String
    var role: PCBRole
    var plated: Bool?
    var side: BoardSide?
    var label: String
    var isDrill: Bool
  }
  struct Analysis {
    var items: [Item]
    var ignored: [String]
    var detectedName: String?
    var board: BoardInfo
  }
  public static func classify(_ files: [BoardFile]) -> BoardClassification {
    let a = analyse(files)
    return BoardClassification(
      entries: a.items.map { ($0.name, $0.role, $0.plated, $0.side) }, board: a.board)
  }

  private static let gerberExtensions: Set<String> = [
    "gbr", "ger", "gerber", "gtl", "gbl", "gts", "gbs", "gto", "gbo", "gtp", "gbp", "gko", "gm1",
    "gml", "gpt", "gpb", "gdl", "gd1", "gg1", "gg2", "art", "pho",
  ]
  private static let drillExtensions: Set<String> = ["drl", "xln", "exc", "drd"]

  /// Whether a file name or its beginning looks like a Gerber or Excellon file.
  static func fileKind(name: String, text: String?) -> LayerKind? {
    let ext = (name.lowercased() as NSString).pathExtension
    if drillExtensions.contains(ext) { return .drill }
    if gerberExtensions.contains(ext) { return .copper }
    if ext.captures("^g(?:l)?\\d+$").first != nil { return .copper }
    guard let text else { return nil }
    let head = String(text.prefix(4096))
    if head.contains("M48") && !head.contains("G1 X") { return .drill }
    if head.contains("%FS") || head.contains("%MO") { return .copper }
    return nil
  }

  static func analyse(_ files: [BoardFile]) -> Analysis {
    let job = files.lazy.compactMap { f -> JobFile? in
      let ext = (f.name.lowercased() as NSString).pathExtension
      guard ext == "gbrjob" || (ext == "json" && f.text.contains("GeneralSpecs")) else { return nil }
      return JobFile(f.text)
    }.first
    var items: [Item] = []
    var ignored: [String] = []
    var producers: [String] = []
    var names: [String] = []
    var nameProducer: String?
    var used = Set<String>()
    for (index, file) in files.enumerated() {
      let ext = (file.name.lowercased() as NSString).pathExtension
      if ext == "gbrjob" || (ext == "json" && file.text.contains("GeneralSpecs")) { continue }
      guard let kind = fileKind(name: file.name, text: file.text) else {
        ignored.append(file.name)
        continue
      }
      let guess = FileNameGuess(name: file.name)
      if guess?.documentation == true {
        ignored.append(file.name)
        continue
      }
      let isDrill = kind == .drill
      let x2 = PCBRole.x2Function(in: file.text)
      let jobFunction = job?.functions[(file.name.lowercased() as NSString).lastPathComponent]
      let fields = x2 ?? jobFunction
      var role: PCBRole
      var plated: Bool?
      var side: BoardSide?
      var label: String?
      if let fields, let r = PCBRole.role(x2Function: fields) {
        role = r
        plated = PCBRole.plating(x2Function: fields) ?? guess?.plated
        side = fields.contains("top") ? .top : fields.contains("bot") ? .bottom : guess?.side
        label = x2Label(fields, side: side, plated: plated)
      } else if let guess {
        role = guess.role
        plated = guess.plated
        side = guess.side
        label = guess.label
        nameProducer = nameProducer ?? guess.producer
      } else if isDrill {
        role = .drills
      } else {
        ignored.append(file.name)
        continue
      }
      if isDrill && role != .drills { role = .drills }
      if let software = generationSoftware(in: file.text) { producers.append(software) }
      if let stem = projectStem(file.name) { names.append(stem) }
      var title = label ?? defaultLabel(role, side: side, plated: plated) ?? file.name
      // A second layer with the same label keeps its file name rather than hiding behind it.
      if !used.insert(title).inserted { title = file.name }
      items.append(
        Item(
          index: index, name: file.name, role: role, plated: isDrill ? plated : nil, side: side,
          label: title, isDrill: isDrill))
    }
    let roles = items.map(\.role)
    var board = BoardInfo()
    let detected = names.mostCommon
    let easyEDA = nameProducer == "EasyEDA"
    board.producer = producers.first ?? job?.producer ?? nameProducer
    board.name = job?.name ?? (easyEDA ? nil : detected) ?? "Board"
    board.copperSide = roles.contains(.bottomCopper) && !roles.contains(.topCopper) ? .bottom : .top
    board.thickness = job?.thickness
    board.size = job?.size
    let copper = items.filter {
      [.topCopper, .bottomCopper].contains($0.role) || $0.label.hasSuffix(".Cu")
    }.count
    board.layerCount = job?.layerCount ?? (copper > 0 ? copper : nil)
    board.ignoredFiles = ignored
    return Analysis(
      items: items, ignored: ignored,
      detectedName: job?.name ?? (easyEDA ? nil : detected), board: board)
  }

  /// Layer name for a role when the file name offers none.
  private static func defaultLabel(_ role: PCBRole, side: BoardSide?, plated: Bool?) -> String? {
    switch role {
    case .topCopper: "F.Cu"
    case .bottomCopper: "B.Cu"
    case .outline: "Edge.Cuts"
    case .drills: plated == true ? "PTH" : plated == false ? "NPTH" : "Drill"
    case .topMask: "F.Mask"
    case .bottomMask: "B.Mask"
    case .silkscreen: side == .bottom ? "B.Silkscreen" : "F.Silkscreen"
    case .auxiliary: nil
    }
  }
  private static func x2Label(_ fields: [String], side: BoardSide?, plated: Bool?) -> String? {
    let s = side == .bottom ? "B." : "F."
    switch fields.first ?? "" {
    case "copper":
      if side != nil { return s + "Cu" }
      // Copper,L2,Inr is the second layer overall, In1 for KiCad.
      if let l = fields.dropFirst().first, l.hasPrefix("l"), let n = Int(l.dropFirst()), n > 1 {
        return "In\(n - 1).Cu"
      }
      return nil
    case "profile": return "Edge.Cuts"
    case "plated": return "PTH"
    case "nonplated": return "NPTH"
    case "soldermask": return side == nil ? nil : s + "Mask"
    case "legend": return side == nil ? nil : s + "Silkscreen"
    case "paste": return side == nil ? nil : s + "Paste"
    default: return nil
    }
  }
  /// `TF.GenerationSoftware,KiCad,Pcbnew,8.0.4` → "KiCad 8".
  static func generationSoftware(in text: String) -> String? {
    let head = String(text.prefix(4096))
    guard let m = head.captures("TF\\.GenerationSoftware,([^*%\\n]*)").first else { return nil }
    let f = m[1].split(separator: ",", omittingEmptySubsequences: false).map {
      $0.trimmingCharacters(in: .whitespaces)
    }
    guard let vendor = f.first, !vendor.isEmpty else { return nil }
    let major = f.last.flatMap { $0.captures("^\\D*(\\d+)").first?[1] }
    if vendor.lowercased() == "kicad" { return major.map { "KiCad \($0)" } ?? "KiCad" }
    let app = f.count > 1 && !f[1].isEmpty ? f[1] : vendor
    return f.count > 2 ? "\(app) \(f[2])" : app
  }
  /// The project name in a file name: everything before the layer suffix (`sensor-F_Cu.gbr` → `sensor`).
  static func projectStem(_ name: String) -> String? {
    let layer =
      "(?:[fb][._](?:cu|mask|silk(?:s|screen)?|paste|fab|crtyd|adhes)|in\\d+[._]cu|edge[._]cuts"
      + "|n?pth|job)"
    let patterns = [
      "[-_. ]*" + layer + "(?:[-_. ]drl_map)?(?:\\.[a-z0-9]{1,6})?$",
      "\\.(?:g[a-z]{2}|g\\d+|drl|xln|exc|drd)$",
    ]
    for pattern in patterns {
      guard let r = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
        continue
      }
      let ns = name as NSString
      guard let m = r.firstMatch(in: name, range: NSRange(location: 0, length: ns.length)),
        m.range.location > 0
      else { continue }
      let stem = ns.substring(to: m.range.location).trimmingCharacters(in: CharacterSet(charactersIn: "-_. "))
      let lower = stem.lowercased()
      return stem.isEmpty || lower.hasPrefix("gerber_") || lower.hasPrefix("drill_") ? nil : stem
    }
    return nil
  }

  /// The parts of a KiCad `.gbrjob` that matter here.
  struct JobFile {
    var name: String?
    var producer: String?
    var thickness: Double?
    var size: Point?
    var layerCount: Int?
    /// Lowercased file name → lowercased `FileFunction` fields.
    var functions: [String: [String]] = [:]
    init?(_ text: String) {
      guard let data = text.data(using: .utf8),
        let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      else { return nil }
      let specs = root["GeneralSpecs"] as? [String: Any] ?? [:]
      func number(_ v: Any?) -> Double? {
        (v as? NSNumber)?.doubleValue ?? (v as? String).flatMap(Double.init)
      }
      if let t = number(specs["BoardThickness"]), t.isFinite, t > 0, t <= 100 { thickness = t }
      if let s = specs["Size"] as? [String: Any], let x = number(s["X"]), let y = number(s["Y"]),
        x.isFinite, y.isFinite, x > 0, y > 0
      {
        size = Point(x, y)
      }
      if let n = number(specs["LayerNumber"]), n >= 1, n <= 64 { layerCount = Int(n) }
      if let id = specs["ProjectId"] as? [String: Any], let n = id["Name"] as? String {
        let decoded = (n.removingPercentEncoding ?? n).trimmingCharacters(in: .whitespaces)
        if !decoded.isEmpty { name = decoded }
      }
      if let sw = (root["Header"] as? [String: Any])?["GenerationSoftware"] as? [String: Any],
        let vendor = sw["Vendor"] as? String
      {
        let version = (sw["Version"] as? String)?.captures("^\\D*(\\d+)").first?[1]
        producer = vendor.lowercased() == "kicad" ? "KiCad" + (version.map { " \($0)" } ?? "") : vendor
      }
      for entry in root["FilesAttributes"] as? [[String: Any]] ?? [] {
        guard let path = entry["Path"] as? String, let function = entry["FileFunction"] as? String
        else { continue }
        let file = (path.lowercased() as NSString).lastPathComponent
        functions[file] = function.split(separator: ",").map {
          $0.trimmingCharacters(in: .whitespaces).lowercased()
        }
      }
    }
  }
}

extension Array where Element: Hashable {
  /// The element that occurs most often; the first one wins a tie.
  fileprivate var mostCommon: Element? {
    var counts: [Element: Int] = [:]
    for e in self { counts[e, default: 0] += 1 }
    return counts.max { a, b in
      a.value != b.value ? a.value < b.value : (firstIndex(of: a.key) ?? 0) > (firstIndex(of: b.key) ?? 0)
    }?.key
  }
}

/// What the GUI shows after a board import: size, layers with their role chips and holes by size.
public struct BoardSummary: Sendable {
  public struct LayerChip: Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var role: PCBRole
    /// "Gerber X2", "file name" or "set manually".
    public var source: String
    public init(id: UUID, name: String, role: PCBRole, source: String) {
      self.id = id
      self.name = name
      self.role = role
      self.source = source
    }
  }
  public struct HoleGroup: Sendable, Identifiable {
    public var id: String
    public var diameter: Double
    public var plated: Bool?
    /// Round holes; slots are counted separately.
    public var count: Int
    public var slots: Int
    public init(id: String, diameter: Double, plated: Bool?, count: Int, slots: Int) {
      self.id = id
      self.diameter = diameter
      self.plated = plated
      self.count = count
      self.slots = slots
    }
  }
  public var name: String
  public var size: Point?
  public var thickness: Double?
  public var copperSide: BoardSide
  public var layers: [LayerChip]
  /// Grouped by diameter and plating, ascending diameter.
  public var holes: [HoleGroup]
  public var hasMask: Bool
  public var ignoredFiles: [String]
  public init(
    name: String, size: Point?, thickness: Double?, copperSide: BoardSide, layers: [LayerChip],
    holes: [HoleGroup], hasMask: Bool, ignoredFiles: [String]
  ) {
    self.name = name
    self.size = size
    self.thickness = thickness
    self.copperSide = copperSide
    self.layers = layers
    self.holes = holes
    self.hasMask = hasMask
    self.ignoredFiles = ignoredFiles
  }

  public static func make(_ project: Project) -> BoardSummary? {
    guard let board = project.board else { return nil }
    let layers = project.layers.filter {
      $0.generatedForJob != true && [.copper, .drill, .geometry].contains($0.kind)
    }
    let chips = layers.map { l -> LayerChip in
      LayerChip(
        id: l.id, name: l.name, role: PCBRole.inferred(for: l),
        source: l.pcbRole != nil
          ? "set manually" : PCBRole.detectedFromX2(l) != nil ? "Gerber X2" : "file name")
    }
    var groups: [String: HoleGroup] = [:]
    for l in layers where PCBRole.inferred(for: l) == .drills {
      let plated = PCBRole.inferredPlating(for: l)
      for d in l.drills {
        let diameter = (d.diameter * 1000).rounded() / 1000
        let key = "\(number(diameter, 3))-\(plated.map { $0 ? "pth" : "npth" } ?? "unknown")"
        var g = groups[key] ?? HoleGroup(id: key, diameter: diameter, plated: plated, count: 0, slots: 0)
        if d.end == nil { g.count += 1 } else { g.slots += 1 }
        groups[key] = g
      }
    }
    let outline = layers.first { PCBRole.inferred(for: $0) == .outline }
    let outlineBounds = outline.flatMap { l -> Point? in
      let b = l.bounds
      return b.width > 0 && b.height > 0 ? Point(b.width, b.height) : nil
    }
    return BoardSummary(
      name: board.name, size: board.size ?? outlineBounds, thickness: board.thickness,
      copperSide: board.copperSide, layers: chips,
      holes: groups.values.sorted {
        $0.diameter != $1.diameter
          ? $0.diameter < $1.diameter : ($0.plated == true ? 0 : $0.plated == false ? 1 : 2) < ($1.plated == true ? 0 : $1.plated == false ? 1 : 2)
      },
      hasMask: chips.contains { $0.role == .topMask || $0.role == .bottomMask },
      ignoredFiles: board.ignoredFiles)
  }
}
