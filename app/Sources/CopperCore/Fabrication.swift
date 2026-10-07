import Foundation

public enum ToolChangeMode: String, Codable, CaseIterable, Sendable {
  case separateFiles, manualM6, automaticM6
}
/// What an export writes: one program for the whole job (all stages, M6 tool changes), one program
/// per stage, or one numbered file per step.
public enum NCOutputMode: String, Codable, CaseIterable, Sendable {
  case combined, perStage, perStep
}
public struct MachineProfile: Codable, Equatable, Sendable, Identifiable {
  public var id: String
  public var name: String
  public var width: Double
  public var height: Double
  public var maxRPM: Int
  public var maxFeed: Double
  public var change: ToolChangeMode
  public var slots: Int
  public var controllerLeveling: Bool
  public var source: String
  public static let generic = MachineProfile(
    id: "generic", name: "Generic CNC / GRBL", width: 300, height: 200, maxRPM: 12000,
    maxFeed: 2000, change: .separateFiles, slots: 99, controllerLeveling: false,
    source: "Editable job limits — confirm against your CNC")
  public static let air = MachineProfile(
    id: "carvera-air", name: "Makera Carvera Air", width: 300, height: 200, maxRPM: 12000,
    maxFeed: 2000, change: .manualM6, slots: 6, controllerLeveling: true,
    source: "https://wiki.makera.com/en/Air/Manual/Air-LED-Light")
  public static let carvera = MachineProfile(
    id: "carvera", name: "Makera Carvera", width: 360, height: 240, maxRPM: 12000, maxFeed: 2000,
    change: .automaticM6, slots: 6, controllerLeveling: true,
    source: "https://wiki.makera.com/en/carvera/manual/software")
  public static let linuxCNC = MachineProfile(
    id: "linuxcnc", name: "LinuxCNC / configured M6", width: 300, height: 200, maxRPM: 12000,
    maxFeed: 2000, change: .manualM6, slots: 99, controllerLeveling: false,
    source: "M6 must be configured on the target machine")
  public static var presets: [MachineProfile] { [.generic, .air, .carvera, .linuxCNC] }
  public func validate() throws {
    guard id != "carvera-air" || change != .automaticM6 else {
      throw CAMError.invalid(
        "Carvera Air uses manual tool changes; choose manual M6 or separate files.")
    }
    guard width.isFinite, height.isFinite, maxFeed.isFinite, width > 0, height > 0, maxFeed > 0,
      maxRPM > 0, slots > 0, slots <= 999
    else { throw CAMError.invalid("Invalid machine limits.") }
  }
}
public enum CutterKind: String, Codable, CaseIterable, Sendable {
  case endMill, vBit, drill, maskRemover
}
public struct Cutter: Codable, Equatable, Sendable, Identifiable {
  public var id = UUID()
  public var name: String
  public var number: Int
  public var kind: CutterKind
  public var diameter: Double
  public var angle: Double
  public var feed: Double
  public var plunge: Double
  public var rpm: Int
  public var stepDown: Double
  public var source: String
  public init(
    name: String, number: Int, kind: CutterKind = .endMill, diameter: Double, angle: Double = 30,
    feed: Double = 180, plunge: Double = 60, rpm: Int = 12000, stepDown: Double = 0.3,
    source: String = "User settings — verify on your material"
  ) {
    self.name = name
    self.number = number
    self.kind = kind
    self.diameter = diameter
    self.angle = angle
    self.feed = feed
    self.plunge = plunge
    self.rpm = rpm
    self.stepDown = stepDown
    self.source = source
  }
  public func effectiveDiameter(depth: Double) throws -> Double {
    guard depth.isFinite, diameter.isFinite, diameter > 0, diameter <= 100, angle.isFinite,
      angle > 0, angle < 180
    else { throw CAMError.invalid("Invalid cutter diameter or included angle.") }
    return kind == .vBit ? diameter + 2 * abs(depth) * tan(angle * .pi / 360) : diameter
  }
  public func settings(depth: Double, safeZ: Double = 2) throws -> Machining {
    var s = Machining()
    s.diameter = try effectiveDiameter(depth: depth)
    s.depth = depth
    s.safeZ = safeZ
    s.feed = feed
    s.plunge = plunge
    s.spindle = rpm
    s.stepDown = stepDown
    try s.validate()
    return s
  }
  public static var makeraPCB: [Cutter] {
    let ref = "https://wiki.makera.com/en/speeds-and-feeds"
    return [
      Cutter(
        name: "30° V-bit · 0.2 mm tip", number: 2, kind: .vBit, diameter: 0.2, feed: 500,
        plunge: 200, stepDown: 0.1, source: ref),
      Cutter(
        name: "0.8 mm corn bit", number: 3, diameter: 0.8, feed: 500, plunge: 300, source: ref),
      Cutter(
        name: "0.8 mm drill", number: 4, kind: .drill, diameter: 0.8, feed: 1000, plunge: 200,
        rpm: 10000, stepDown: 0.5, source: ref),
      Cutter(
        name: "0.3 mm mask remover", number: 5, kind: .maskRemover, diameter: 0.3, feed: 400,
        plunge: 200, rpm: 6000, stepDown: 0.2, source: ref),
    ]
  }
}
public struct FabricationSetup: Codable, Equatable, Sendable {
  public var machine: MachineProfile = .generic
  public var tools: [Cutter] = Cutter.makeraPCB
  public var stockWidth: Double = 100
  public var stockHeight: Double = 150
  public var thickness: Double = 1.6
  public var origin = Point(0, 0)
  public var preferHoleMilling: Bool?
  public var machineScene: MachineSceneSetup?
  public var controllerLeveling = false
  public var notes = ""
  /// nil follows the machine: combined with M6, otherwise one file per step.
  public var output: NCOutputMode?
  public var resolvedOutput: NCOutputMode {
    output ?? (machine.change == .separateFiles ? .perStep : .combined)
  }
  public init() {}
  public func validate() throws {
    try machine.validate()
    try machineScene?.validate()
    guard [stockWidth, stockHeight, thickness, origin.x, origin.y].allSatisfy(\.isFinite),
      stockWidth > 0, stockHeight > 0, thickness > 0, thickness <= 100, tools.count <= 100,
      Set(tools.map(\.id)).count == tools.count, Set(tools.map(\.number)).count == tools.count
    else { throw CAMError.invalid("Invalid stock or duplicate tool IDs/numbers.") }
    for t in tools {
      guard t.number > 0, t.number <= machine.slots else {
        throw CAMError.invalid("Tool number exceeds machine slots.")
      }
      _ = try t.settings(depth: -0.08)
    }
  }
}
