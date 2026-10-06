import Foundation

public enum MachiningEnvelope {
  public static func bounds(of layer: Layer, diameter: Double) throws -> Bounds {
    guard diameter.isFinite, diameter > 0 else {
      throw CAMError.invalid("Invalid cutter envelope.")
    }
    // Drill display bounds already include the hole radius; adding it again rejects valid holes.
    return layer.kind == .drill ? layer.bounds : layer.bounds.expanded(diameter / 2)
  }
}
