import Foundation

public struct JobOptions: Codable, Equatable, Sendable {
  public var passes = 2
  public var overlap = 0.4
  public var outlineMargin = 0.0
  public var tabs = 4
  public var tabWidth = 2.0
  public var boundaryLayerID: UUID?
  /// Leave out work that a through-cut hole, slot or cut-out of the job makes pointless: clearing
  /// skips their area, drilling skips hits inside larger milled holes. nil means true.
  public var skipThroughCuts: Bool?
  public var skipsThroughCuts: Bool { skipThroughCuts ?? true }
  /// Mask openings: grow (or shrink, negative) every opening by this much. nil means 0.
  public var maskExpansion: Double?
  /// Mask openings: true takes the openings from the copper (pads) of the step's layer instead of
  /// a solder-mask layer. nil follows the layer: a mask-role layer is used as is.
  public var maskFromPads: Bool?
  public init() {}
  public func apply(to settings: inout Machining) throws {
    guard tabs >= 0, tabs <= 100 else { throw CAMError.invalid("Use 0–100 holding tabs.") }
    settings.passes = passes
    settings.overlap = overlap
    settings.margin = outlineMargin
    settings.tabWidth = tabWidth
    try settings.validate()
  }
}
