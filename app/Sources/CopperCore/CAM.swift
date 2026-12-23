import Foundation

public enum CAM {
  private static func toolpath(_ layer: Layer, diameter: Double) -> Layer {
    var l = layer
    l.toolDiameter = diameter
    return l
  }
  public static func isolation(_ layer: Layer, settings: Machining) throws -> Layer {
    try settings.validate()
    guard layer.kind == .copper, !layer.contours.isEmpty else {
      throw CAMError.invalid("Selecteer een koperlaag voor isolatiefrezen.")
    }
    var paths: [Contour] = []
    let copper = try Geometry.boolean(layer.contours)
    for pass in 0..<settings.passes {
      try CalculationBudget.check()
      paths += try Geometry.offset(
        copper,
        by: settings.diameter / 2 + Double(pass) * settings.diameter * (1 - settings.overlap))
    }
    return toolpath(
      Layer(name: layer.name + " · Isolation", kind: .toolpath, contours: paths),
      diameter: settings.diameter)
  }
  /// How many copper islands isolation cannot separate from a neighbour because the gap between them
  /// is narrower than the cutter: no path fits, so they stay connected. 0 means all come apart.
  public static func unseparatedIslands(_ layer: Layer, diameter: Double) throws -> Int {
    guard layer.kind == .copper, diameter.isFinite, diameter > 0 else {
      throw CAMError.invalid("Select a copper layer and a valid cutter diameter.")
    }
    func islands(_ contours: [Contour]) -> Int { contours.filter { $0.signedArea > 0 }.count }
    let copper = try Geometry.boolean(layer.contours)
    // 1 µm less, so that a gap of exactly the cutter width counts as cut.
    let grown = try Geometry.offset(copper, by: max(diameter / 2 - 0.0005, 0.0001))
    return max(0, islands(copper) - islands(try Geometry.boolean(grown)))
  }
  /// Where the cutter does not fit between two copper islands: the shapes that fill those gaps. Tight
  /// corners within one island are left out. At most `limit` shapes.
  public static func narrowGaps(_ layer: Layer, diameter: Double, limit: Int = 1000) throws
    -> [Contour]
  {
    guard layer.kind == .copper, diameter.isFinite, diameter > 0 else {
      throw CAMError.invalid("Select a copper layer and a valid cutter diameter.")
    }
    let copper = try Geometry.boolean(layer.contours)
    let radius = max(diameter / 2 - 0.0005, 0.0001)
    // Closing: what growing and shrinking adds is where the cutter cannot go.
    let closed = try Geometry.offset(try Geometry.offset(copper, by: radius), by: -radius)
    let filled = try Geometry.boolean(closed, copper, operation: 3)
    let boxes = copper.map { Geometry.bounds([$0]) }
    var gaps: [Contour] = []
    for piece in filled where piece.signedArea > 1e-6 {
      try CalculationBudget.check()
      // Grown a little so that it overlaps the copper it touches; then it joins islands or not.
      let probe = try Geometry.offset([piece], by: 0.002)
      let box = Geometry.bounds(probe)
      let near = copper.indices.filter {
        boxes[$0].minX <= box.maxX && boxes[$0].maxX >= box.minX && boxes[$0].minY <= box.maxY
          && boxes[$0].maxY >= box.minY
      }.map { copper[$0] }
      let islands = near.filter { $0.signedArea > 0 }.count
      guard islands > 1 else { continue }
      let joined = try Geometry.boolean(near + probe).filter { $0.signedArea > 0 }.count
      if joined < islands { gaps.append(piece) }
      if gaps.count >= limit { break }
    }
    return gaps
  }
  public static func cutout(_ layer: Layer, settings: Machining, tabs: Bool) throws -> Layer {
    try settings.validate()
    let b = layer.bounds.expanded(settings.margin + settings.diameter / 2)
    guard b.width > 0, b.height > 0 else {
      throw CAMError.invalid("De laag heeft geen afmetingen.")
    }
    if !tabs {
      return toolpath(
        Layer(name: layer.name + " · Cutout", kind: .toolpath, contours: [b.polygon]),
        diameter: settings.diameter)
    }
    guard settings.tabWidth > 0, settings.tabWidth + settings.diameter < min(b.width, b.height)
    else { throw CAMError.invalid("Tabs moeten smaller zijn dan de omtrek.") }
    let gap = (settings.tabWidth + settings.diameter) / 2
    let c = b.center
    let paths = [
      Contour(
        [Point(c.x + gap, b.minY), Point(b.maxX, b.minY), Point(b.maxX, c.y - gap)], closed: false),
      Contour(
        [Point(b.maxX, c.y + gap), Point(b.maxX, b.maxY), Point(c.x + gap, b.maxY)], closed: false),
      Contour(
        [Point(c.x - gap, b.maxY), Point(b.minX, b.maxY), Point(b.minX, c.y + gap)], closed: false),
      Contour(
        [Point(b.minX, c.y - gap), Point(b.minX, b.minY), Point(c.x - gap, b.minY)], closed: false),
    ]
    return toolpath(
      Layer(
        name: layer.name + " · Tabbed cutout", kind: .toolpath, contours: paths,
        notes: [
          "Rechthoekige omtrek met vier onbewerkte tabs; tabbreedte is inclusief gereedschapscompensatie berekend."
        ]), diameter: settings.diameter)
  }
  public static func pocket(_ layer: Layer, settings: Machining, clearCopper: Bool) throws -> Layer
  {
    try settings.validate()
    guard layer.contours.allSatisfy(\.closed), !layer.contours.isEmpty else {
      throw CAMError.invalid("Pocketing vereist gesloten polygonen.")
    }
    let base =
      clearCopper
      ? try Geometry.boolean(
        [layer.bounds.expanded(settings.margin).polygon], layer.contours, operation: 3)
      : try Geometry.boolean(layer.contours)
    var inset = settings.diameter / 2
    var rings: [[Contour]] = []
    let step = settings.diameter * (1 - settings.overlap)
    for _ in 0..<2000 {
      try CalculationBudget.check()
      let next = try Geometry.offset(base, by: -inset)
      if next.isEmpty {
        let paths =
          try rings.flatMap { $0 } + gapRings(rings, step: step, diameter: settings.diameter)
        return toolpath(
          Layer(
            name: layer.name + (clearCopper ? " · Copper clearing" : " · Pocket"), kind: .toolpath,
            contours: paths,
            notes: [
              "Concentrische banen. Smalle restgebieden kleiner dan de frees kunnen achterblijven."
            ]), diameter: settings.diameter)
      }
      rings.append(next)
      inset += step
    }
    throw CAMError.invalid(
      "Meer dan 2.000 pocketgangen. Kies een grotere diameter of minder overlap.")
  }
  /// Rings miss material deeper than inset + D/2 where the next ring no longer reaches (narrow ends,
  /// arms, the last strip). Each ring region eroded by half a step covers it (step/2 + D/2 ≥ step);
  /// only the part near material the cutter can reach but missed is added. Erosions of ring regions
  /// stay inside the region inset by D/2, so these passes cannot gouge.
  private static func gapRings(_ rings: [[Contour]], step: Double, diameter d: Double) throws
    -> [Contour]
  {
    guard let first = rings.first else { return [] }
    let tol = min(0.01, d / 20)
    let reach = try Geometry.offset(first, by: d / 2)
    let swept = try RestMachining.swept(rings.flatMap { $0 }, diameter: d)
    let missed = try Geometry.offset(
      Geometry.offset(Geometry.boolean(reach, swept, operation: 3), by: -tol), by: tol)
    if missed.isEmpty { return [] }
    let near = try Geometry.offset(missed, by: d / 2 + step / 2 + tol)
    var out: [Contour] = []
    for r in rings {
      try CalculationBudget.check()
      out += try Geometry.offset(Geometry.boolean(r, near, operation: 1), by: -step / 2)
    }
    return out
  }
  /// Panelises one layer. Pass the shared board `boundary` so separately panelised layers use the
  /// same pitch and stay in register; without it the layer's own bounds set the pitch.
  public static func panel(
    _ layer: Layer, columns: Int, rows: Int, gap: Double, boundary: Bounds? = nil
  ) throws -> Layer {
    guard columns > 0, rows > 0, columns <= 100, rows <= 100, columns * rows <= 1000, gap.isFinite,
      gap >= 0
    else { throw CAMError.invalid("Paneel: 1–1.000 exemplaren en een positieve tussenruimte.") }
    var out = Layer(
      name: layer.name + " · \(columns)×\(rows)", kind: layer.editedKind)
    out.toolDiameter = out.kind == .drill ? nil : layer.toolDiameter
    let b = boundary ?? layer.bounds
    guard b.width.isFinite, b.height.isFinite, b.width >= 0, b.height >= 0 else {
      throw CAMError.invalid("Ongeldige paneelgrens.")
    }
    for y in 0..<rows {
      for x in 0..<columns {
        let copy = layer.transformed {
          Point($0.x + Double(x) * (b.width + gap), $0.y + Double(y) * (b.height + gap))
        }
        out.contours += copy.contours
        out.follow += copy.follow
        out.drills += copy.drills
      }
    }
    try Geometry.validate(out.contours)
    return out
  }
  public static func drillGeometry(_ layer: Layer) throws -> Layer {
    guard layer.kind == .drill else { throw CAMError.invalid("Selecteer een boorlaag.") }
    var p: [Contour] = []
    for d in layer.drills {
      if let e = d.end {
        p += try Geometry.offset(
          [Contour([d.position, e], closed: false)], by: d.diameter / 2, open: true)
      } else {
        p.append(.circle(center: d.position, radius: d.diameter / 2))
      }
    }
    return Layer(name: layer.name + " · Geometry", kind: .geometry, contours: p)
  }
  public static func millDrills(_ layer: Layer, settings: Machining) throws -> Layer {
    try settings.validate()
    guard layer.kind == .drill else { throw CAMError.invalid("Selecteer een boorlaag.") }
    var p: [Contour] = []
    for d in layer.drills {
      let outer = (d.diameter - settings.diameter) / 2
      guard outer >= -0.000001 else {
        throw CAMError.invalid("De frees mag niet groter zijn dan een boorgat of slot.")
      }
      if abs(outer) < 0.000001 {
        p.append(Contour(d.end.map { [d.position, $0] } ?? [d.position], closed: false))
        continue
      }
      let step = settings.diameter * (1 - settings.overlap)
      let count = Int(ceil(outer / step))
      guard count <= 2000 else { throw CAMError.invalid("Te veel gangen voor dit boorgat.") }
      // Clear from the centre outward, leaving no uncut central island.
      if let e = d.end {
        p.append(Contour([d.position, e], closed: false))
      } else {
        p.append(
          Contour(
            [d.position, Point(d.position.x + min(outer, step), d.position.y)], closed: false))
      }
      for i in 1...max(1, count) {
        let r = min(outer, Double(i) * step)
        if let e = d.end {
          p += try Geometry.offset([Contour([d.position, e], closed: false)], by: r, open: true)
        } else {
          p.append(.circle(center: d.position, radius: r))
        }
      }
    }
    return toolpath(
      Layer(name: layer.name + " · Hole milling", kind: .toolpath, contours: p),
      diameter: settings.diameter)
  }
  /// Cumulative cut depth of each step-down pass; shared by `gcode` and the job time estimate.
  public static func passDepths(_ s: Machining) -> [Double] {
    let count = passCount(depth: s.depth, stepDown: s.stepDown)
    return (1...count).map { $0 == count ? s.depth : max(s.depth, -Double($0) * s.stepDown) }
  }
  public static func optimized(_ paths: [Contour]) -> [Contour] { PathOrdering.optimized(paths) }
  /// `motionOnly` omits the preamble and spindle/program end so a job can wrap several steps in
  /// one controller-specific program.
  public static func gcode(
    _ layer: Layer, settings s: Machining, heightMap: HeightMap? = nil, preserveOrder: Bool = false,
    motionOnly: Bool = false
  ) throws -> Layer {
    try heightMap?.validate()
    if let map = heightMap {
      guard s.safeZ > (map.offsets.max() ?? 0) else {
        throw CAMError.invalid("Safe Z must be above the highest mapped surface.")
      }
    }
    try s.validate()
    if let diameter = layer.toolDiameter, abs(diameter - s.diameter) > 0.0001 {
      throw CAMError.invalid(
        "Deze banen zijn berekend voor Ø\(number(diameter)) mm. Kies dezelfde frees of bereken de banen opnieuw."
      )
    }
    try Geometry.validate(layer.contours)
    guard [.toolpath, .geometry, .drill].contains(layer.kind) else {
      throw CAMError.invalid(
        "Maak eerst gereedschapsbanen; ruwe koperpolygonen zijn geen freesbanen.")
    }
    guard layer.kind != .drill || !layer.drills.isEmpty else {
      throw CAMError.invalid("Geen boorgaten.")
    }
    if layer.kind == .drill {
      let dias = Set(layer.drills.map { number($0.diameter) })
      guard dias.count == 1 else {
        throw CAMError.invalid(
          "Deze boorlaag heeft meerdere diameters. Splits deze eerst per boor; één bestand gebruikt één gereedschap."
        )
      }
      guard layer.drills.allSatisfy({ $0.end == nil }) else {
        throw CAMError.invalid("Slots moeten met Hole milling worden gefreesd.")
      }
      guard abs(layer.drills[0].diameter - s.diameter) < 0.0001 else {
        throw CAMError.invalid(
          "Gereedschapsdiameter moet overeenkomen met de boorgaten (\(number(layer.drills[0].diameter)) mm)."
        )
      }
    }
    let f = s.units.factor
    func n(_ v: Double) -> String { number(v / f) }
    let paths = preserveOrder ? layer.contours : optimized(layer.contours)
    guard layer.kind == .drill || !paths.isEmpty else {
      throw CAMError.invalid("Geen gereedschapsbanen om te exporteren.")
    }
    var code = motionOnly ? [] : [
      "(Cupria - \(s.post.rawValue))", "(Tool diameter \(number(s.diameter)) mm)",
      s.units == .mm ? "G21" : "G20", "G90", "G17", "G94", "G54", "G0 Z\(n(s.safeZ))",
      "M3 S\(s.spindle)",
    ]
    let count = passCount(depth: s.depth, stepDown: s.stepDown)
    let estimatedLines =
      layer.kind == .drill
      ? Double(layer.drills.count) * (2 + 2 * Double(count))
      : paths.reduce(0.0) { $0 + Double($1.points.count + 5) * Double(count) }
    try CalculationBudget.check(estimatedLines: estimatedLines)
    let depths = passDepths(s)
    var preview: [Contour] = []
    if layer.kind == .drill {
      for drill in PathOrdering.drills(layer.drills) {
        try CalculationBudget.check(estimatedLines: Double(code.count))
        code += ["G0 Z\(n(s.safeZ))", "G0 X\(n(drill.position.x)) Y\(n(drill.position.y))"]
        for depth in depths {
          code += [
            "G1 Z\(n(depth + (try heightMap?.height(at: drill.position) ?? 0))) F\(n(s.plunge))",
            "G0 Z\(n(s.safeZ))",
          ]
        }
        preview.append(.circle(center: drill.position, radius: drill.diameter / 2))
      }
    } else {
      for p in paths {
        guard let first = p.points.first else { continue }
        for depth in depths {
          try CalculationBudget.check(estimatedLines: Double(code.count))
          code += [
            "G0 Z\(n(s.safeZ))", "G0 X\(n(first.x)) Y\(n(first.y))",
            "G1 Z\(n(depth + (try heightMap?.height(at: first) ?? 0))) F\(n(s.plunge))",
          ]
          let cuttingPoints = Array(p.points.dropFirst()) + (p.closed ? [first] : [])
          var previous = first
          for point in cuttingPoints {
            try CalculationBudget.check()
            let subdivisions =
              heightMap.map { max(1, Int(ceil(previous.distance(to: point) / $0.segmentLength))) }
              ?? 1
            guard subdivisions <= 10000, code.count + subdivisions < 2_000_000 else {
              throw CAMError.invalid("Compensated NC exceeds the output limit.")
            }
            for i in 1...subdivisions {
              let t = Double(i) / Double(subdivisions)
              let q = Point(
                previous.x + (point.x - previous.x) * t, previous.y + (point.y - previous.y) * t)
              let z = try heightMap.map { " Z" + n(depth + (try $0.height(at: q))) } ?? ""
              code.append("G1 X\(n(q.x)) Y\(n(q.y))\(z) F\(n(s.feed))")
            }
            previous = point
          }
          code.append("G0 Z\(n(s.safeZ))")
        }
        preview.append(p)
      }
    }
    if !motionOnly { code += ["G0 Z\(n(s.safeZ))", "M5", "M2"] }
    var result = Layer(name: layer.name + " · CNC", kind: .cnc, contours: preview)
    if layer.kind == .drill { result.drills = layer.drills }
    result.toolDiameter = s.diameter
    result.gcode = code.joined(separator: "\n") + "\n"
    return result
  }
  public static func splitDrills(_ layer: Layer) -> [Layer] {
    let groups = Dictionary(grouping: layer.drills) { number($0.diameter) }
    return groups.keys.sorted().map {
      Layer(name: layer.name + " · Ø" + $0, kind: .drill, drills: groups[$0]!)
    }
  }
  public static func fiducials(_ layer: Layer, diameter: Double, margin: Double) throws -> Layer {
    guard diameter > 0, margin >= 0, diameter.isFinite, margin.isFinite else {
      throw CAMError.invalid("Ongeldige fiducial-afmetingen.")
    }
    let b = layer.bounds.expanded(margin)
    return Layer(
      name: "Fiducials", kind: .copper,
      contours: [Point(b.minX, b.minY), Point(b.maxX, b.minY), Point(b.minX, b.maxY)].map {
        .circle(center: $0, radius: diameter / 2)
      })
  }
}
