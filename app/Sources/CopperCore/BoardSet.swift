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

public struct BoardImport: Sendable {
  public var layers: [Layer]
  public var board: BoardInfo
  /// The file each layer came from, by layer ID; layers are named after their role ("F.Cu").
  public var fileNames: [UUID: String]
  public init(layers: [Layer], board: BoardInfo, fileNames: [UUID: String] = [:]) {
    self.layers = layers
    self.board = board
    self.fileNames = fileNames
  }
}

/// Imports a whole board: a folder, a fab-output `.zip` or several files, classified with
/// `BoardSetClassifier`. Nothing in a zip is ever executed; it is unpacked with `unzip` into a
/// temporary folder that is removed afterwards.
public enum BoardSetImporter {
  static let maxFiles = 500
  static let maxFileBytes = 50_000_000
  static let maxZipBytes = 300_000_000
  static let maxUnpackedBytes = 500_000_000
  private static let binaryExtensions: Set<String> = [
    "zip", "pdf", "png", "jpg", "jpeg", "gif", "bmp", "tif", "tiff", "step", "stp", "wrl", "kicad_pcb",
    "kicad_sch", "kicad_pro", "kicad_prl", "kicad_sym", "kicad_mod", "bak", "ds_store", "dxf", "svg",
  ]

  /// Whether the selection should import as one board: any folder or zip, or several files that
  /// look like Gerber/Excellon/`.gbrjob` and name at least two board layers.
  public static func isBoardSet(_ urls: [URL]) -> Bool {
    var recognised = 0
    for url in urls {
      var isDirectory: ObjCBool = false
      if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
        return true
      }
      let ext = url.pathExtension.lowercased()
      if ext == "zip" { return true }
      if ext == "gbrjob" { continue }
      guard BoardSetClassifier.fileKind(name: url.lastPathComponent, text: nil) != nil else { return false }
      if let guess = FileNameGuess(name: url.lastPathComponent), !guess.documentation { recognised += 1 }
    }
    return recognised >= 2
  }

  public static func load(_ urls: [URL]) throws -> BoardImport {
    let fm = FileManager.default
    var temporary: [URL] = []
    defer { temporary.forEach { try? fm.removeItem(at: $0) } }
    var sources: [URL] = []
    var sourceName: String?
    for url in urls {
      var isDirectory: ObjCBool = false
      guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
        throw CAMError.invalid("\(url.lastPathComponent) was not found.")
      }
      if isDirectory.boolValue {
        sourceName = urls.count == 1 ? url.lastPathComponent : nil
        sources += try files(in: url.resolvingSymlinksInPath(), limit: maxFiles - sources.count)
      } else if url.pathExtension.lowercased() == "zip" {
        let folder = try unpack(url)
        temporary.append(folder)
        sourceName = urls.count == 1 ? url.deletingPathExtension().lastPathComponent : nil
        sources += try files(in: folder.resolvingSymlinksInPath(), limit: maxFiles - sources.count)
      } else {
        sources.append(url)
      }
      guard sources.count <= maxFiles else { throw CAMError.invalid("More than \(maxFiles) files.") }
    }
    var files: [BoardFile] = []
    var skipped: [String] = []
    for url in sources {
      let name = url.lastPathComponent
      let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
      guard !binaryExtensions.contains(url.pathExtension.lowercased()), size <= maxFileBytes,
        let data = try? Data(contentsOf: url),
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
      else {
        skipped.append(name)
        continue
      }
      files.append(BoardFile(name: name, text: text))
    }
    return try build(files, skipped: skipped, sourceName: sourceName)
  }

  /// Imports a board from files already in memory (the built-in example, tests): the same
  /// classification, layer names and roles as a folder. `name` is used when the files do not name
  /// the board themselves.
  public static func load(files: [BoardFile], name: String?) throws -> BoardImport {
    try build(files, skipped: [], sourceName: name)
  }

  private static func build(_ files: [BoardFile], skipped: [String], sourceName: String?) throws
    -> BoardImport
  {
    let analysis = BoardSetClassifier.analyse(files)
    var ignored = analysis.ignored + skipped
    var results: [(rank: Int, layer: Layer)] = []
    var fileNames: [UUID: String] = [:]
    for item in analysis.items {
      // KiCad writes a B.Cu for a single-sided board and an NPTH file without holes.
      guard !isEmpty(files[item.index].text, drill: item.isDrill) else {
        ignored.append("\(item.name) (empty)")
        continue
      }
      do {
        var layer = try Importer.parse(files[item.index].text, fileName: files[item.index].name)
        layer.name = item.label
        if item.isDrill { layer.plated = item.plated ?? layer.plated }
        if PCBRole.inferred(for: layer) != item.role { layer.pcbRole = item.role }
        fileNames[layer.id] = files[item.index].name
        results.append((rank(item.role, plated: item.plated, index: item.index), layer))
      } catch {
        // Copper, outline and drills are what gets machined: a failure there stops the import.
        guard ![.topCopper, .bottomCopper, .outline, .drills].contains(item.role) else {
          throw CAMError.invalid("\(item.name): \(error.localizedDescription)")
        }
        ignored.append("\(item.name) (not imported: \(error.localizedDescription))")
      }
    }
    guard !results.isEmpty else {
      throw CAMError.invalid(
        ignored.contains { $0.hasSuffix("(empty)") }
          ? "The board files hold no artwork; every Gerber and drill file is empty."
          : "No Gerber or Excellon files found in the selection.")
    }
    let layers = results.sorted { $0.rank < $1.rank }.map(\.layer)
    var board = analysis.board
    board.ignoredFiles = ignored
    // The side was read from the file list; an empty copper file does not count.
    let copper = Set(layers.map { PCBRole.inferred(for: $0) }).intersection([.topCopper, .bottomCopper])
    if copper.count == 1 { board.copperSide = copper.first == .topCopper ? .top : .bottom }
    if analysis.detectedName == nil { board.name = sourceName ?? board.name }
    if board.size == nil,
      let outline = layers.first(where: { PCBRole.inferred(for: $0) == .outline })?.bounds,
      outline.width > 0, outline.height > 0
    {
      board.size = Point((outline.width * 100).rounded() / 100, (outline.height * 100).rounded() / 100)
    }
    return BoardImport(layers: layers, board: board, fileNames: fileNames)
  }

  /// Whether a Gerber or Excellon file is complete but holds no coordinates at all. A truncated file,
  /// or one with coordinates that cannot be read, is not empty: that must stop the import.
  static func isEmpty(_ text: String, drill: Bool) -> Bool {
    if drill {
      let lines = text.split(whereSeparator: \.isNewline)
        .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.hasPrefix(";") }
      return lines.last == "M30" && !lines.contains { $0.contains("X") || $0.contains("Y") }
    }
    // Parameters sit between percent signs; every command ends with "*".
    let parts = text.split(separator: "%", omittingEmptySubsequences: false)
    guard parts.count % 2 == 1 else { return false }
    let commands = stride(from: 0, to: parts.count, by: 2).flatMap { parts[$0].split(separator: "*") }
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty && !$0.hasPrefix("G04") }
    return ["M02", "M2", "M00"].contains(commands.last)
      && !commands.contains { $0.contains("X") || $0.contains("Y") }
  }

  /// Sort key: copper, outline, holes, then mask and silkscreen; stable within a role.
  private static func rank(_ role: PCBRole, plated: Bool?, index: Int) -> Int {
    let group: Int
    switch role {
    case .topCopper: group = 0
    case .bottomCopper: group = 1
    case .auxiliary: group = 8
    case .outline: group = 3
    case .drills: group = plated == false ? 5 : 4
    case .topMask: group = 6
    case .bottomMask: group = 7
    case .silkscreen: group = 7
    }
    return group * 1000 + index
  }

  /// Regular files below a folder: no symbolic links, hidden files or `__MACOSX` resource forks.
  private static func files(in folder: URL, limit: Int) throws -> [URL] {
    let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
    guard
      let walker = FileManager.default.enumerator(
        at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
    else { return [] }
    var found: [URL] = []
    for case let url as URL in walker {
      if url.lastPathComponent == "__MACOSX" || walker.level > 4 {
        walker.skipDescendants()
        continue
      }
      let values = try? url.resourceValues(forKeys: Set(keys))
      guard values?.isSymbolicLink != true, values?.isRegularFile == true else { continue }
      found.append(url)
      guard found.count <= max(limit, 0) else { throw CAMError.invalid("More than \(maxFiles) files.") }
    }
    return found.sorted { $0.path < $1.path }
  }

  /// Info-ZIP `unzip` is in /usr/bin on macOS and most Linux systems, in /bin on some others.
  private static let unzip = ["/usr/bin/unzip", "/bin/unzip"].first {
    FileManager.default.isExecutableFile(atPath: $0)
  } ?? "/usr/bin/unzip"

  private static func run(_ tool: String, _ arguments: [String]) throws -> String {
    guard FileManager.default.isExecutableFile(atPath: tool) else {
      throw CAMError.invalid("\(tool) is not available.")
    }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    let output = Pipe()
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    try process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      throw CAMError.invalid("The zip file could not be read.")
    }
    return String(decoding: data, as: UTF8.self)
  }

  /// Unpacks a zip into a fresh temporary folder (the caller removes it). The entry list and the
  /// unpacked size are checked first; afterwards nothing may point outside the folder.
  private static func unpack(_ zip: URL) throws -> URL {
    let fm = FileManager.default
    let size = (try? zip.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    guard size <= maxZipBytes else { throw CAMError.invalid("\(zip.lastPathComponent) is larger than 300 MB.") }
    let entries = try run(unzip, ["-Z1", zip.path]).split(separator: "\n").map(String.init)
    guard entries.count <= 5000 else { throw CAMError.invalid("\(zip.lastPathComponent) holds too many files.") }
    for entry in entries
    where entry.hasPrefix("/") || entry.hasPrefix("~") || entry.split(separator: "/").contains("..")
      || entry.contains("\0")
    {
      throw CAMError.invalid("\(zip.lastPathComponent) holds a file outside its folder: \(entry)")
    }
    let summary = try run(unzip, ["-Z", "-t", zip.path])
    if let total = summary.captures("([0-9]+) bytes uncompressed").first.flatMap({ Double($0[1]) }),
      total > Double(maxUnpackedBytes)
    {
      throw CAMError.invalid("\(zip.lastPathComponent) unpacks to more than 500 MB.")
    }
    let folder = fm.temporaryDirectory.appendingPathComponent("cupria-board-\(UUID().uuidString)")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    do {
      // -o: never prompt; macOS resource-fork entries under __MACOSX are left out.
      _ = try run(unzip, ["-q", "-o", zip.path, "-x", "__MACOSX/*", "-d", folder.path])
      let root = folder.resolvingSymlinksInPath().path
      if let walker = fm.enumerator(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey]) {
        for case let url as URL in walker {
          if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
            try? fm.removeItem(at: url)
          } else if !url.resolvingSymlinksInPath().path.hasPrefix(root + "/") {
            throw CAMError.invalid("\(zip.lastPathComponent) holds a file outside its folder.")
          }
        }
      }
    } catch {
      try? fm.removeItem(at: folder)
      throw error
    }
    return folder
  }
}
