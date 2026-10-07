import Foundation

public enum CopperClearing {
  /// Bare board area inside the outline: the outline minus the copper.
  public static func region(copper: Layer, outline: Layer) throws -> [Contour] {
    guard copper.kind == .copper else {
      throw CAMError.invalid("Copper clearing needs a copper source.")
    }
    let boundary = try BoardOutline.boundary(of: outline)
    let region = try Geometry.boolean(boundary, copper.contours, operation: 3)
    guard !region.isEmpty else {
      throw CAMError.invalid("No exposed region remains inside the board outline.")
    }
    return region
  }
  /// `exclude` (see `ProcessContext.throughCuts`) is left alone: another step cuts it away. When
  /// nothing is left to clear, the layer has no contours and the job skips the step with a note.
  public static func paths(
    copper: Layer, outline: Layer, settings: Machining, exclude: [Contour] = []
  ) throws -> Layer {
    var region = try region(copper: copper, outline: outline)
    if !exclude.isEmpty {
      region = try Geometry.boolean(region, exclude, operation: 3)
      guard !region.isEmpty else {
        return Layer(
          name: copper.name + " · Board-limited clearing", kind: .toolpath, contours: [],
          notes: ["Nothing left to clear: the holes, slots and cut-outs remove the whole area."])
      }
    }
    var result = try CAM.pocket(
      Layer(name: copper.name, kind: .geometry, contours: region), settings: settings,
      clearCopper: false)
    result.name = copper.name + " · Board-limited clearing"
    return result
  }
}
