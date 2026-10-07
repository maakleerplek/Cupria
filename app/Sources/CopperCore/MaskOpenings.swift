import Foundation

/// The regions a `JobOperation.maskOpening` step uncovers after the solder mask is on. KiCad's
/// F_Mask / B_Mask Gerbers draw the openings as dark features, so a mask layer's contours are the
/// openings themselves; without one, the flashed pads of the step's copper layer stand in for them
/// (never the traces or pours, which would uncover far more than the pads).
public enum MaskOpenings {
  public static func isMaskLayer(_ layer: Layer) -> Bool {
    [.topMask, .bottomMask].contains(PCBRole.inferred(for: layer))
  }
  /// Whether the layer carries flashed pad shapes to open the mask with.
  public static func hasPads(_ layer: Layer) -> Bool { !(layer.padShapes ?? []).isEmpty }
  /// Whether the step takes its openings from pads: `maskFromPads`, else whenever the layer is no
  /// mask layer.
  public static func fromPads(_ layer: Layer, options: JobOptions) -> Bool {
    options.maskFromPads ?? !isMaskLayer(layer)
  }
  /// All openings as one region, grown by `maskExpansion`.
  public static func region(_ layer: Layer, options: JobOptions) throws -> [Contour] {
    let expansion = options.maskExpansion ?? 0
    guard !layer.contours.isEmpty else {
      throw CAMError.invalid("\(layer.name) has no geometry to open the solder mask with.")
    }
    if fromPads(layer, options: options) {
      guard hasPads(layer) else {
        throw CAMError.invalid(
          "\(layer.name) has no flashed pads to open the solder mask with. Import the solder-mask layer (F.Mask) instead.")
      }
      guard expansion.isFinite, abs(expansion) <= 10 else {
        throw CAMError.invalid("Invalid mask expansion.")
      }
      let union = try Geometry.boolean(layer.padShapes ?? [])
      return expansion == 0 ? union : try Geometry.offset(union, by: expansion)
    }
    guard expansion.isFinite, abs(expansion) <= 10 else {
      throw CAMError.invalid("Invalid mask expansion.")
    }
    let union = try Geometry.boolean(layer.contours)
    return expansion == 0 ? union : try Geometry.offset(union, by: expansion)
  }
  /// The openings a cutter of `diameter` can cut, and a note for everything else. Openings narrower
  /// than the cutter are left out, never an error for the whole step.
  public static func cuttable(_ layer: Layer, options: JobOptions, diameter: Double) throws
    -> (region: [Contour], notes: [String])
  {
    var notes: [String] = []
    if fromPads(layer, options: options) && !isMaskLayer(layer) {
      notes.append("No solder-mask layer: the openings follow the flashed pads of \(layer.name).")
    }
    let all = try region(layer, options: options)
    let holes = all.filter { $0.signedArea < 0 }
    var keep: [Contour] = []
    var skipped = 0
    for outer in all where outer.signedArea > 0 {
      // A hole belongs to the smallest outer contour around it.
      let own = holes.filter { hole in
        hole.points.first.map {
          Geometry.contains($0, in: [outer])
            && !all.contains { $0.signedArea > 0 && $0.signedArea < outer.signedArea
              && Geometry.contains(hole.points[0], in: [$0]) }
        } ?? false
      }
      let shape = [outer] + own
      if try Geometry.offset(shape, by: -diameter / 2).isEmpty {
        skipped += 1
      } else {
        keep += shape
      }
    }
    if skipped > 0 {
      notes.append(
        "\(ProcessContext.plural(skipped, "opening")) narrower than the tool skipped")
    }
    return (keep, notes)
  }
}
