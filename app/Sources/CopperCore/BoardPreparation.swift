import Foundation

/// The steps between importing a board and planning its job, shared by the app and `cupria-cli`.
extension Project {
  /// Records a freshly imported board. The layers are added separately. A project that still has the
  /// default title takes the board's name; an existing machine setup takes the board's thickness.
  public mutating func adopt(_ info: BoardInfo) {
    board = info
    if title == Project().title { title = info.name }
    if let thickness = info.thickness, fabrication != nil { fabrication?.thickness = thickness }
  }
  /// The project as the planner needs it: with a machine setup. A new setup takes the board's
  /// thickness; an existing one is left alone, because its thickness may have been measured.
  public func readyForPlanning() -> Project {
    var base = self
    if base.fabrication == nil {
      base.fabrication = FabricationSetup()
      if let thickness = base.board?.thickness { base.fabrication?.thickness = thickness }
    }
    return base
  }
  /// Imported layers that are cut: copper, outline and holes. Mask, silkscreen and paste artwork may
  /// reach past the board edge and must not move it.
  public var machinedLayers: [Layer] {
    layers.filter {
      $0.generatedForJob != true
        && [.topCopper, .bottomCopper, .outline, .drills].contains(PCBRole.inferred(for: $0))
    }
  }
}
extension FabricationSetup {
  /// Moves the board so the given artwork starts 3 mm from the lower-left stock corner.
  public mutating func placeArtwork(_ layers: [Layer]) {
    let bounds = Geometry.bounds(layers.flatMap(\.displayContours))
    origin = Point(3 - bounds.minX, 3 - bounds.minY)
  }
}
