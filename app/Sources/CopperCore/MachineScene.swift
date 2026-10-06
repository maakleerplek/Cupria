import Foundation

public struct Position3: Codable, Equatable, Sendable {
  public var x: Double
  public var y: Double
  public var z: Double
  public init(_ x: Double, _ y: Double, _ z: Double) {
    self.x = x
    self.y = y
    self.z = z
  }
  public var isFinite: Bool { [x, y, z].allSatisfy { $0.isFinite && abs($0) < 1_000_000 } }
  public static func - (a: Self, b: Self) -> Self { Self(a.x - b.x, a.y - b.y, a.z - b.z) }
}

/// Display registration, separate from the artwork offset used to generate NC.
public struct MachineSceneSetup: Codable, Equatable, Sendable {
  public var stockX = 20.0
  public var stockY = 20.0
  public var stockBaseZ = 10.0
  public var travelZ = 130.0
  public var bedOrigin = Position3(0, 0, 0)
  public var registeredMachineID: String?
  public init() {}
  public static func preset(for machine: MachineProfile) -> Self {
    var s = Self()
    s.travelZ = machine.id == "carvera" ? 140 : machine.id == "carvera-air" ? 130 : 150
    return s
  }
  public func validate() throws {
    guard [stockX, stockY, stockBaseZ, travelZ].allSatisfy(\.isFinite),
      abs(stockX) < 10000, abs(stockY) < 10000, stockBaseZ >= 0, stockBaseZ <= 1000,
      travelZ > 0, travelZ <= 2000, bedOrigin.isFinite
    else {
      throw CAMError.invalid("Enter finite machine placement dimensions and a positive Z travel.")
    }
  }
  public func bedPosition(machinePosition: Position3) -> Position3 { machinePosition - bedOrigin }
  public func alignedToWorkZero(_ status: CarveraStatus, thickness: Double) throws -> Self {
    guard status.unitsKnown, let work = status.work, abs(status.rotation) < 0.0001,
      thickness.isFinite, thickness > 0
    else {
      throw CAMError.invalid(
        "Alignment requires reported units, work position and an unrotated work coordinate system.")
    }
    let offset = bedPosition(machinePosition: status.machine - work)
    var result = self
    result.stockX = offset.x
    result.stockY = offset.y
    result.stockBaseZ = offset.z - thickness
    try result.validate()
    return result
  }
  public func fitsStock(_ setup: FabricationSetup) -> Bool {
    stockX >= 0 && stockY >= 0 && stockX + setup.stockWidth <= setup.machine.width
      && stockY + setup.stockHeight <= setup.machine.height
      && stockBaseZ + setup.thickness <= travelZ
  }
  public func contains(_ point: Position3, machine: MachineProfile) -> Bool {
    point.isFinite && point.x >= 0 && point.x <= machine.width && point.y >= 0
      && point.y <= machine.height && point.z >= 0 && point.z <= travelZ
  }
  /// Work coordinates in exported NC already contain the artwork offset.
  public func workToBed(_ point: Point, z: Double, thickness: Double) -> Position3 {
    Position3(stockX + point.x, stockY + point.y, stockBaseZ + thickness + z)
  }
}

extension Project {
  /// The project without its 3D machine placement, which only positions the preview and never
  /// changes generated toolpaths. Equal values mean a built job overlay is still current.
  public var toolpathInput: Project {
    var p = self
    p.fabrication?.machineScene = nil
    return p
  }
}
