import Foundation

public enum CopperClearing {
  public static func paths(copper: Layer, outline: Layer, settings: Machining) throws -> Layer {
    guard copper.kind == .copper else {
      throw CAMError.invalid("Copper clearing needs a copper source.")
    }
    let source =
      outline.kind == .copper && !outline.follow.isEmpty ? outline.follow : outline.contours
    let boundary = try BoardOutline.stitched(source)
    let region = try Geometry.boolean(boundary, copper.contours, operation: 3)
    guard !region.isEmpty else {
      throw CAMError.invalid("No exposed region remains inside the board outline.")
    }
    var result = try CAM.pocket(
      Layer(name: copper.name, kind: .geometry, contours: region), settings: settings,
      clearCopper: false)
    result.name = copper.name + " · Board-limited clearing"
    return result
  }
}
