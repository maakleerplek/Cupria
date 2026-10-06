import Foundation

/// The built-in example: a 50 × 40 mm LED badge, generated procedurally. An SOIC-8 in the centre
/// fans out at 45° to a ring of eight 0805 LEDs whose cathodes join a ground pour; a 1×6 header
/// feeds four vias and a slotted battery tab. Spacing stays ≥ 0.4 mm for the 0.2 mm V-bit.
public enum ExampleBoard {
  static let width = 50.0, height = 40.0
  static let ring = Point(18.5, 20)
  static let lanyard = Point(18.5, 35.5)
  static let mounts = [Point(4.5, 4.5), Point(45.5, 4.5), Point(4.5, 35.5), Point(45.5, 35.5)]
  static let clearance = 0.5

  public static func project() throws -> Project {
    var signal: [Contour] = []  // isolated copper
    var joined: [Contour] = []  // copper that belongs to the ground pour
    var cut: [Contour] = []  // pads that keep a clearance ring even when joined
    var follow: [Contour] = []
    var drills: [Drill] = []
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
    }
    // J1: 1×6 header. Pin 1 is ground with thermal spokes, pins 2–5 run to vias on an arc around
    // the ring, pin 6 runs at 45° to the plated battery-tab slot.
    let header = (0..<6).map { Point(44.5, ring.y + (2.5 - Double($0)) * 2.54) }
    for (i, q) in header.enumerated() {
      drills.append(Drill(q, diameter: 1.0))
      let pad = Contour.circle(center: q, radius: 0.85, segments: 40)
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
        try trace([q, v])
      } else {
        signal.append(pad)
        let tab = Drill(Point(33, 6), diameter: 1.0, end: Point(36, 6))
        drills.append(tab)
        let axis = Contour([tab.position, tab.end!], closed: false)
        signal += try Geometry.offset([axis], by: 1, open: true)
        try trace([q, Point(36 + q.y - 6, q.y), tab.end!])
      }
    }
    // Ground stitching vias.
    for v in [Point(11.5, 3.7), Point(25.5, 3.7), Point(11.5, 36.3), Point(25.5, 36.3)] {
      drills.append(Drill(v, diameter: 0.8))
      joined.append(.circle(center: v, radius: 0.65, segments: 32))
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
    var p = Project()
    p.title = "LED badge · Example"
    p.layers = [
      Layer(name: "Top copper", kind: .copper, contours: copper, follow: follow),
      Layer(name: "Through holes", kind: .drill, drills: drills),
      Layer(
        name: "Board outline", kind: .geometry,
        contours: [outline, Contour(cutout.points.reversed())]),
    ]
    p.layers[2].colorIndex = 3
    p.notes =
      "Built-in demonstration artwork: LED badge, 50 × 40 mm with a Ø4 mm lanyard cut-out. "
      + "SOIC-8, eight 0805 LEDs, 1×6 header (Ø1.0), eight Ø0.8 vias, four Ø3.2 mounting "
      + "holes, one Ø1.0 slot and a ground pour. Traces ≥ 0.4 mm, clearances ≥ 0.4 mm."
    return p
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
