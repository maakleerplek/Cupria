import Foundation

/// The built-in example: a 50 × 40 mm LED badge, generated procedurally. An SOIC-8 in the centre
/// fans out at 45° to a ring of eight 0805 LEDs whose cathodes join a ground pour; a 1×6 header
/// feeds four vias and a slotted battery tab. Spacing stays ≥ 0.4 mm for the 0.2 mm V-bit.
///
/// The board is written as a KiCad 8 file set (`files()`) and comes in through the same import as a
/// user's board (`BoardSetImporter.load(files:name:)`), so the example exercises recognition,
/// layer naming and planning exactly like a real export. `examples/kicad-led-badge/` holds a copy.
public enum ExampleBoard {
  static let width = 50.0, height = 40.0
  static let ring = Point(18.5, 20)
  static let lanyard = Point(18.5, 35.5)
  static let mounts = [Point(4.5, 4.5), Point(45.5, 4.5), Point(4.5, 35.5), Point(45.5, 35.5)]
  static let clearance = 0.5

  /// File-name prefix, as KiCad derives it from the project name.
  static let stem = "led-badge"
  static let creator = "KiCad,Pcbnew,8.0.4"
  /// The mask opens each pad this much beyond its copper.
  static let maskExpansion = 0.05

  /// The built-in example as the project a KiCad import produces: F.Cu, Edge.Cuts, PTH, NPTH, F.Mask
  /// and the recognised board.
  public static func project() throws -> Project {
    let imported = try BoardSetImporter.load(files: try files(), name: "LED badge")
    var p = Project()
    p.title = "LED badge · Example"
    p.layers = imported.layers
    p.board = imported.board
    if let i = p.layers.firstIndex(where: { PCBRole.inferred(for: $0) == .outline }) {
      p.layers[i].colorIndex = 3
    }
    p.notes =
      "Built-in demonstration artwork: LED badge, 50 × 40 mm with a Ø4 mm lanyard cut-out, as a "
      + "KiCad 8 file set. SOIC-8, eight 0805 LEDs, 1×6 header (Ø1.0), eight Ø0.8 vias, four Ø3.2 "
      + "mounting holes, one Ø1.0 slot, a ground pour and mask openings on the pads. "
      + "Traces ≥ 0.4 mm, clearances ≥ 0.4 mm."
    return p
  }

  /// The example as KiCad 8 writes a board: Gerber X2 headers, `-PTH`/`-NPTH` drill files and a
  /// `.gbrjob`. The geometry goes through `Export.gerber` and `Export.excellon`; the F.Mask layer
  /// holds the pad openings only (not the ground pour or the traces).
  public static func files() throws -> [BoardFile] {
    let parts = try geometry()
    let date = "2026-10-01T12:00:00+02:00"
    /// KiCad draws Edge.Cuts as a 0.1 mm stroked line, not as a filled region.
    func stroked(_ contours: [Contour]) -> String {
      var lines = [
        "G04 Cupria outline export*", "%FSLAX46Y46*%", "%MOMM*%", "%LPD*%", "%ADD10C,0.100*%",
        "D10*", "G01*",
      ]
      for c in contours {
        guard let first = c.points.first else { continue }
        for (i, q) in (c.points + [first]).enumerated() {
          lines.append(
            "X\(Int((q.x * 1e6).rounded()))Y\(Int((q.y * 1e6).rounded()))D\(i == 0 ? "02" : "01")*")
        }
      }
      lines.append("M02*")
      return lines.joined(separator: "\n")
    }
    func gerber(
      _ suffix: String, _ contours: [Contour], function: String, polarity: String,
      stroke: Bool = false
    ) throws -> BoardFile {
      let body =
        stroke ? stroked(contours) : try Export.gerber(Layer(name: suffix, kind: .copper, contours: contours))
      let header = [
        "G04 Created by KiCad (PCBNEW 8.0.4) date \(date)*",
        "%TF.GenerationSoftware,\(creator)*%", "%TF.CreationDate,\(date)*%",
        "%TF.ProjectId,LED%20badge,6c65642d-6261-6467-6521-000000000150,rev?*%",
        "%TF.SameCoordinates,Original*%", "%TF.FileFunction,\(function)*%",
        "%TF.FilePolarity,\(polarity)*%",
      ]
      return BoardFile(name: "\(stem)-\(suffix).gbr", text: (header + [body]).joined(separator: "\n") + "\n")
    }
    func drill(_ suffix: String, _ drills: [Drill], function: String) throws -> BoardFile {
      let body = try Export.excellon(Layer(name: suffix, kind: .drill, drills: drills))
      var lines = body.components(separatedBy: "\n")
      let header = [
        "; DRILL file {KiCad 8.0.4} date \(date)",
        "; #@! TF.CreationDate,\(date)", "; #@! TF.GenerationSoftware,\(creator)",
        "; #@! TF.FileFunction,\(function)",
      ]
      lines.insert(contentsOf: header, at: 1)
      return BoardFile(name: "\(stem)-\(suffix).drl", text: lines.joined(separator: "\n") + "\n")
    }
    let copper = try gerber("F_Cu", parts.copper, function: "Copper,L1,Top", polarity: "Positive")
    let edge = try gerber(
      "Edge_Cuts", parts.outline, function: "Profile,NP", polarity: "Positive", stroke: true)
    let mask = try gerber(
      "F_Mask", parts.openings, function: "Soldermask,Top", polarity: "Negative")
    let pth = try drill(
      "PTH", parts.drills.filter { $0.diameter < 3 }, function: "Plated,1,2,PTH")
    let npth = try drill(
      "NPTH", parts.drills.filter { $0.diameter >= 3 }, function: "NonPlated,1,2,NPTH")
    func entry(_ file: BoardFile, _ function: String, _ polarity: String) -> String {
      "    {\n      \"Path\": \"\(file.name)\",\n      \"FileFunction\": \"\(function)\",\n"
        + "      \"FilePolarity\": \"\(polarity)\"\n    }"
    }
    let attributes = [
      entry(copper, "Copper,L1,Top", "Positive"), entry(edge, "Profile,NP", "Positive"),
      entry(mask, "Soldermask,Top", "Negative"), entry(pth, "Plated,1,2,PTH,Drill", "Positive"),
      entry(npth, "NonPlated,1,2,NPTH,Drill", "Positive"),
    ].joined(separator: ",\n")
    let json = BoardFile(
      name: "\(stem)-job.gbrjob",
      text: """
        {
          "Header": {
            "GenerationSoftware": {
              "Vendor": "KiCad",
              "Application": "Pcbnew",
              "Version": "8.0.4"
            },
            "CreationDate": "\(date)"
          },
          "GeneralSpecs": {
            "ProjectId": {
              "Name": "LED%20badge",
              "GUID": "6c65642d-6261-6467-6521-000000000150",
              "Revision": "rev?"
            },
            "Size": {
              "X": \(number(width, 2)),
              "Y": \(number(height, 2))
            },
            "LayerNumber": 2,
            "BoardThickness": 1.6,
            "Finish": "None"
          },
          "FilesAttributes": [
        \(attributes)
          ]
        }

        """)
    return [copper, edge, mask, pth, npth, json]
  }

  /// The example's geometry before it is written to files.
  struct Parts {
    var copper: [Contour]
    /// The board outline and the lanyard cut-out (reversed, so a hole).
    var outline: [Contour]
    /// Mask openings: the pads, each grown by `maskExpansion`.
    var openings: [Contour]
    var drills: [Drill]
  }

  static func geometry() throws -> Parts {
    var signal: [Contour] = []  // isolated copper
    var joined: [Contour] = []  // copper that belongs to the ground pour
    var cut: [Contour] = []  // pads that keep a clearance ring even when joined
    var follow: [Contour] = []
    var drills: [Drill] = []
    var pads: [Contour] = []  // every pad, for the solder-mask openings
    func trace(_ points: [Point], width: Double = 0.4, ground: Bool = false) throws {
      let line = Contour(points, closed: false)
      follow.append(line)
      let copper = try Geometry.offset([line], by: width / 2, open: true)
      if ground { joined += copper } else { signal += copper }
    }
    func polar(_ r: Double, _ degrees: Double) -> Point {
      let a = degrees * .pi / 180
      return Point(ring.x + r * cos(a), ring.y + r * sin(a))
    }
    // U1: SOIC-8, 1.27 mm pitch, pads 1.5 × 0.6 mm. Each pin fans out at 45° to one LED anode.
    let rows = [1.905, 0.635, -0.635, -1.905]
    for side in [-1.0, 1.0] {
      for (i, y) in rows.enumerated() {
        let c = Point(ring.x + side * 2.7, ring.y + y)
        signal.append(rect(c, 1.5, 0.6))
        pads.append(rect(c, 1.5, 0.6))
        let angle = side < 0 ? [112.5, 157.5, 202.5, 247.5][i] : [67.5, 22.5, 337.5, 292.5][i]
        let t = polar(9.05, angle)
        let up = y > 0 ? 1.0 : -1.0
        let x = ring.x + side * 4.45
        if abs(y) > 1 {
          let bend = t.y - up * abs(t.x - x)
          try trace([c, Point(ring.x + side * 3.45, c.y), Point(x, c.y + up), Point(x, bend), t])
        } else {
          try trace([c, Point(t.x - side * abs(t.y - c.y), c.y), t])
        }
      }
    }
    // D1–D8: 0805 LEDs on a 10 mm radius, pointing at the centre; the cathodes reach into the
    // edge of the ground pour, which leaves the inside of the ring bare.
    for k in 0..<8 {
      let a = 22.5 + Double(k) * 45
      signal.append(rect(polar(9.05, a), 1.3, 1.0, a))
      joined.append(rect(polar(10.95, a), 1.3, 1.0, a))
      pads += [rect(polar(9.05, a), 1.3, 1.0, a), rect(polar(10.95, a), 1.3, 1.0, a)]
    }
    // J1: 1×6 header. Pin 1 is ground with thermal spokes, pins 2–5 run to vias on an arc around
    // the ring, pin 6 runs at 45° to the plated battery-tab slot.
    let header = (0..<6).map { Point(44.5, ring.y + (2.5 - Double($0)) * 2.54) }
    for (i, q) in header.enumerated() {
      drills.append(Drill(q, diameter: 1.0))
      let pad = Contour.circle(center: q, radius: 0.85, segments: 40)
      pads.append(pad)
      if i == 0 {
        cut.append(pad)
        joined.append(pad)
        for d in [Point(0, 1.9), Point(-1.9, 0), Point(1.9, 0)] {
          try trace([q, q + d], width: 0.5, ground: true)
        }
      } else if i < 5 {
        signal.append(pad)
        let v = Point(ring.x + (14.5 * 14.5 - pow(q.y - ring.y, 2)).squareRoot(), q.y)
        drills.append(Drill(v, diameter: 0.8))
        signal.append(.circle(center: v, radius: 0.65, segments: 32))
        pads.append(.circle(center: v, radius: 0.65, segments: 32))
        try trace([q, v])
      } else {
        signal.append(pad)
        let tab = Drill(Point(33, 6), diameter: 1.0, end: Point(36, 6))
        drills.append(tab)
        let axis = Contour([tab.position, tab.end!], closed: false)
        let slotPad = try Geometry.offset([axis], by: 1, open: true)
        signal += slotPad
        pads += slotPad
        try trace([q, Point(36 + q.y - 6, q.y), tab.end!])
      }
    }
    // Ground stitching vias.
    for v in [Point(11.5, 3.7), Point(25.5, 3.7), Point(11.5, 36.3), Point(25.5, 36.3)] {
      drills.append(Drill(v, diameter: 0.8))
      joined.append(.circle(center: v, radius: 0.65, segments: 32))
      pads.append(.circle(center: v, radius: 0.65, segments: 32))
    }
    // Logo: "CUPRIA" in 0.45 mm strokes.
    var logo: [Contour] = []
    var x = 26.6
    for glyph in "CUPRIA" {
      var right = 0.0
      for s in glyphs[glyph]! {
        let points = stride(from: 0, to: s.count, by: 2).map { Point(x + s[$0], 31 + s[$0 + 1]) }
        let line = Contour(points, closed: false)
        follow.append(line)
        logo += try Geometry.offset([line], by: 0.225, open: true)
        right = max(right, points.map(\.x).max()!)
      }
      x = right + 0.95
    }
    for m in mounts { drills.append(Drill(m, diameter: 3.2)) }
    // Ground pour: 1 mm from the edge, 3 mm around mounting holes, 0.5 mm around other copper and
    // open inside the LED ring. Slivers under 0.5 mm go before the joined copper is added back.
    let outline = roundedRect(width, height, radius: 4)
    let cutout = Contour.circle(center: lanyard, radius: 2, segments: 64)
    var keepout = try Geometry.offset(signal + cut, by: clearance)
    keepout += try Geometry.offset(logo, by: 0.6)
    keepout += try Geometry.offset([cutout], by: 1)
    keepout.append(.circle(center: ring, radius: 11.2, segments: 128))
    keepout += mounts.map { Contour.circle(center: $0, radius: 3, segments: 64) }
    var pour = try Geometry.boolean(Geometry.offset([outline], by: -1), keepout, operation: 3)
    pour = try Geometry.offset(Geometry.offset(pour, by: -0.25), by: 0.25)
    let copper = try Geometry.boolean(signal + logo + joined + pour).map {
      Geometry.simplified($0, tolerance: 0.01)
    }
    let openings = try Geometry.boolean(Geometry.offset(pads, by: maskExpansion))
    return Parts(
      copper: copper, outline: [outline, Contour(cutout.points.reversed())], openings: openings,
      drills: drills)
  }
  /// Rectangle of size w × h centred on c; w runs along `degrees + 90°`, h along `degrees`.
  static func rect(_ c: Point, _ w: Double, _ h: Double, _ degrees: Double = 90) -> Contour {
    let a = degrees * .pi / 180
    let u = Point(cos(a) * h / 2, sin(a) * h / 2)
    let v = Point(-sin(a) * w / 2, cos(a) * w / 2)
    return Contour([c - u - v, c + u - v, c + u + v, c - u + v])
  }
  static func roundedRect(_ w: Double, _ h: Double, radius r: Double) -> Contour {
    let corners = [Point(w - r, r), Point(w - r, h - r), Point(r, h - r), Point(r, r)]
    var points: [Point] = []
    for (i, c) in corners.enumerated() {
      for j in 0...12 {
        let a = (Double(i) * 90 - 90 + Double(j) * 7.5) * .pi / 180
        points.append(Point(c.x + r * cos(a), c.y + r * sin(a)))
      }
    }
    return Contour(points)
  }
  /// Geometric 1.8 × 3 mm glyphs as stroke centrelines, flat x, y lists.
  static let glyphs: [Character: [[Double]]] = [
    "C": [[1.8, 3, 0.6, 3, 0, 2.4, 0, 0.6, 0.6, 0, 1.8, 0]],
    "U": [[0, 3, 0, 0.6, 0.6, 0, 1.2, 0, 1.8, 0.6, 1.8, 3]],
    "P": [[0, 0, 0, 3, 1.2, 3, 1.8, 2.4, 1.8, 2, 1.2, 1.4, 0, 1.4]],
    "R": [[0, 0, 0, 3, 1.2, 3, 1.8, 2.4, 1.8, 2, 1.2, 1.4, 0, 1.4], [0.8, 1.4, 1.8, 0]],
    "I": [[0, 0, 1, 0], [0.5, 0, 0.5, 3], [0, 3, 1, 3]],
    "A": [[0, 0, 0, 2.1, 0.9, 3, 1.8, 2.1, 1.8, 0], [0, 1.3, 1.8, 1.3]],
  ]
}
