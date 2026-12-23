import Foundation

/// A CAM starting recipe, not a claim about loaded tools or measured machine state.
public enum AirRecipe {
  public static func apply(to project: Project) -> Project {
    var p = project
    var setup = p.fabrication ?? FabricationSetup()
    setup.machine = .air
    setup.preferHoleMilling = true
    setup.stockWidth = 150
    setup.stockHeight = 100
    setup.controllerLeveling = p.heightMap == nil
    setup.placeArtwork(p.machinedLayers)
    p.fabrication = setup
    p.machining.safeZ = 5
    p.machining.depth = -0.1
    p.machining.margin = 0
    p.machining.passes = 2
    return p
  }
}
