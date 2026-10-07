import Foundation

public struct Point: Codable, Hashable, Sendable {
  public var x: Double
  public var y: Double
  public init(_ x: Double, _ y: Double) {
    self.x = x
    self.y = y
  }
  public func distance(to p: Point) -> Double { hypot(x - p.x, y - p.y) }
  public static func + (l: Point, r: Point) -> Point { Point(l.x + r.x, l.y + r.y) }
  public static func - (l: Point, r: Point) -> Point { Point(l.x - r.x, l.y - r.y) }
}
public struct Bounds: Codable, Equatable, Sendable {
  public var minX: Double
  public var minY: Double
  public var maxX: Double
  public var maxY: Double
  public init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
    self.minX = minX
    self.minY = minY
    self.maxX = maxX
    self.maxY = maxY
  }
  public var width: Double { maxX - minX }
  public var height: Double { maxY - minY }
  public var center: Point { Point((minX + maxX) / 2, (minY + maxY) / 2) }
  public func expanded(_ v: Double) -> Bounds {
    Bounds(minX: minX - v, minY: minY - v, maxX: maxX + v, maxY: maxY + v)
  }
  public var polygon: Contour {
    Contour([Point(minX, minY), Point(maxX, minY), Point(maxX, maxY), Point(minX, maxY)])
  }
  public static let zero = Bounds(minX: 0, minY: 0, maxX: 0, maxY: 0)
}
public struct Contour: Codable, Equatable, Sendable {
  public var points: [Point]
  public var closed: Bool
  public init(_ points: [Point], closed: Bool = true) {
    self.points = points
    self.closed = closed
  }
  public var signedArea: Double {
    guard closed, points.count > 2 else { return 0 }
    return points.indices.reduce(0) { a, i in
      let j = (i + 1) % points.count
      return a + (points[i].x * points[j].y - points[j].x * points[i].y) / 2
    }
  }
  public var length: Double {
    guard points.count > 1 else { return 0 }
    return zip(points, points.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
      + (closed ? points.last!.distance(to: points.first!) : 0)
  }
  public func map(_ f: (Point) -> Point) -> Contour { Contour(points.map(f), closed: closed) }
  public static func circle(center: Point, radius: Double, segments: Int = 96) -> Contour {
    Contour(
      (0..<segments).map {
        let a = Double($0) * 2 * Double.pi / Double(segments)
        return Point(center.x + cos(a) * radius, center.y + sin(a) * radius)
      })
  }
}
public enum LayerKind: String, Codable, CaseIterable, Sendable {
  case copper, drill, geometry, toolpath, cnc
}
public struct Drill: Codable, Equatable, Sendable {
  public var position: Point
  public var diameter: Double
  public var end: Point?
  public init(_ position: Point, diameter: Double, end: Point? = nil) {
    self.position = position
    self.diameter = diameter
    self.end = end
  }
}
public struct Layer: Identifiable, Codable, Equatable, Sendable {
  public var id: UUID
  public var name: String
  public var kind: LayerKind
  public var contours: [Contour]
  public var follow: [Contour]
  public var drills: [Drill]
  public var visible: Bool
  public var locked: Bool
  public var colorIndex: Int
  public var toolDiameter: Double?
  public var pads: [Drill]?
  /// The shapes of the flashed pads (standard and macro apertures), for solder-mask openings.
  public var padShapes: [Contour]?
  public var generatedForJob: Bool?
  public var pcbRole: PCBRole?
  /// Drill layers: true = plated (PTH), false = non-plated (NPTH), nil = unknown.
  public var plated: Bool?
  public var minimumExportMargin: Double?
  public var source: String?
  public var notes: [String]
  public var gcode: String?
  public init(
    name: String, kind: LayerKind, contours: [Contour] = [], follow: [Contour] = [],
    drills: [Drill] = [], notes: [String] = []
  ) {
    id = UUID()
    self.name = name
    self.kind = kind
    self.contours = contours
    self.follow = follow
    self.drills = drills
    visible = true
    locked = false
    colorIndex = kind == .copper ? 0 : kind == .drill ? 2 : 1
    self.notes = notes
  }
  public var displayContours: [Contour] {
    kind == .drill
      ? drills.map { d in
        if let e = d.end {
          return Geometry.convexHull(
            Contour.circle(center: d.position, radius: d.diameter / 2).points
              + Contour.circle(center: e, radius: d.diameter / 2).points)
        }
        return .circle(center: d.position, radius: d.diameter / 2)
      } : contours
  }
  public var bounds: Bounds { Geometry.bounds(displayContours) }
  public var pathLength: Double { contours.reduce(0) { $0 + $1.length } }
  public var area: Double { abs(contours.reduce(0) { $0 + $1.signedArea }) }
  /// Drill hits behind a drilling NC layer. Its contours are hole-sized previews, not tool-centre
  /// paths, so an edited drilling NC layer must become a drill layer again rather than a toolpath.
  /// Older projects did not store the hits; they are recovered from the previews when the program
  /// has no lateral cutting moves.
  public var ncDrills: [Drill] {
    guard kind == .cnc else { return [] }
    // Milling with extra drill hits (imported G-code) stays a toolpath when edited.
    if !drills.isEmpty { return gcode?.contains("G1 X") == true ? [] : drills }
    guard let gcode, !contours.isEmpty, !gcode.contains("G1 X") else { return [] }
    return contours.map {
      let b = Geometry.bounds([$0])
      return Drill(Point((b.minX + b.maxX) / 2, (b.minY + b.maxY) / 2), diameter: b.width)
    }
  }
  /// The kind a layer has once an edit invalidates its NC program.
  public var editedKind: LayerKind {
    kind == .cnc ? (ncDrills.isEmpty ? .toolpath : .drill) : kind
  }
  public func transformed(_ f: (Point) -> Point, scaleDiameter: Double = 1) -> Layer {
    var copy = self
    let hits = ncDrills
    copy.contours = contours.map { $0.map(f) }
    copy.follow = follow.map { $0.map(f) }
    copy.drills = drills.map {
      Drill(f($0.position), diameter: $0.diameter * abs(scaleDiameter), end: $0.end.map(f))
    }
    copy.minimumExportMargin = minimumExportMargin.map { $0 * abs(scaleDiameter) }
    copy.pads = pads?.map { Drill(f($0.position), diameter: $0.diameter * abs(scaleDiameter)) }
    copy.padShapes = padShapes?.map { $0.map(f) }
    copy.gcode = nil
    copy.toolDiameter = toolDiameter.map { $0 * abs(scaleDiameter) }
    if copy.kind == .cnc && !hits.isEmpty {
      copy.drills = hits.map {
        Drill(f($0.position), diameter: $0.diameter * abs(scaleDiameter), end: $0.end.map(f))
      }
      copy.contours = []
      copy.toolDiameter = nil
    }
    copy.kind = editedKind
    return copy
  }
}
public enum Units: String, Codable, CaseIterable, Sendable {
  case mm, inch
  public var factor: Double { self == .inch ? 25.4 : 1 }
}
public enum Postprocessor: String, Codable, CaseIterable, Sendable {
  case grbl = "GRBL"
  case linuxCNC = "LinuxCNC"
}
/// Number of step-down passes; the epsilon stops 2.1/0.3 = 7.000000000000001 from adding an eighth pass.
public func passCount(depth: Double, stepDown: Double) -> Int {
  let n = ceil(abs(depth) / stepDown - 1e-9)
  return n.isFinite ? Int(max(1, min(n, 1_000_000))) : 1_000_000
}
public struct Machining: Codable, Equatable, Sendable {
  public var diameter: Double = 0.2
  public var depth: Double = -0.08
  public var safeZ: Double = 2
  public var feed: Double = 180
  public var plunge: Double = 60
  public var spindle: Int = 12000
  public var stepDown: Double = 0.4
  public var passes: Int = 1
  public var overlap: Double = 0.3
  public var margin: Double = 1
  public var tabWidth: Double = 2
  public var units: Units = .mm
  public var post: Postprocessor = .grbl
  public init() {}
  public func validate() throws {
    guard
      [diameter, depth, safeZ, feed, plunge, stepDown, overlap, margin, tabWidth].allSatisfy(
        \.isFinite)
    else { throw CAMError.invalid("Alle parameters moeten eindige getallen zijn.") }
    guard diameter > 0, diameter <= 100, depth < 0, depth >= -100, safeZ > 0, safeZ <= 200,
      feed > 0, plunge > 0, spindle > 0, stepDown > 0, passes > 0, passes <= 100, overlap >= 0,
      overlap < 1, margin >= 0, tabWidth >= 0
    else {
      throw CAMError.invalid(
        "Controleer diameter, negatieve snijdiepte, veilige Z, voeding, overlap (0–99%) en aantal gangen."
      )
    }
    guard passCount(depth: depth, stepDown: stepDown) <= 1000 else {
      throw CAMError.invalid("Meer dan 1.000 dieptegangen. Vergroot de stapdiepte.")
    }
  }
}
public struct Project: Codable, Equatable, Sendable {
  public var schema: Int = 1
  public var title: String = "Untitled board"
  public var layers: [Layer] = []
  public var machining = Machining()
  public var notes: String = ""
  public var fabrication: FabricationSetup?
  public var jobSteps: [JobStep]?
  public var heightMap: HeightMap?
  /// The recognised board when a whole file set was imported; nil for loose layers.
  public var board: BoardInfo?
  /// How the job was planned and what the user took out of it; nil for jobs never planned by
  /// `PCBPlanner.plan(_:options:)`.
  public var jobPlan: JobPlanState?
  public init() {}
  public func encoded() throws -> Data {
    let e = JSONEncoder()
    e.outputFormatting = [.prettyPrinted, .sortedKeys]
    return try e.encode(self)
  }
  public static func decode(_ data: Data) throws -> Project {
    let p = try JSONDecoder().decode(Project.self, from: data)
    guard p.schema == 1 else {
      throw CAMError.invalid("Dit project gebruikt een niet-ondersteunde bestandsversie.")
    }
    guard Set(p.layers.map(\.id)).count == p.layers.count else {
      throw CAMError.invalid("Dubbele laag-ID in project.")
    }
    guard p.layers.count <= 5000 else { throw CAMError.invalid("Te veel lagen in dit project.") }
    for l in p.layers {
      try Geometry.validate(l.contours + l.follow)
      if let margin = l.minimumExportMargin {
        guard margin.isFinite, margin >= 0, margin < 10000 else {
          throw CAMError.invalid("Invalid export margin.")
        }
      }
      if let d = l.toolDiameter {
        guard d.isFinite, d > 0, d <= 100 else {
          throw CAMError.invalid("Ongeldige gereedschapsdiameter in project.")
        }
      }
      guard
        (l.drills + (l.pads ?? [])).allSatisfy({
          $0.position.x.isFinite && $0.position.y.isFinite && abs($0.position.x) < 1_000_000
            && abs($0.position.y) < 1_000_000 && $0.diameter.isFinite && $0.diameter > 0
            && ($0.end == nil
              || ($0.end!.x.isFinite && $0.end!.y.isFinite && abs($0.end!.x) < 1_000_000
                && abs($0.end!.y) < 1_000_000))
        })
      else { throw CAMError.invalid("Ongeldige boorgegevens.") }
    }
    try p.machining.validate()
    try p.fabrication?.validate()
    try p.heightMap?.validate()
    return p
  }
}
public enum CAMError: LocalizedError {
  case invalid(String)
  case unsupported(String)
  public var errorDescription: String? {
    switch self {
    case .invalid(let s), .unsupported(let s): return s
    }
  }
}
public func number(_ v: Double, _ digits: Int = 4) -> String {
  String(
    format: "%.*f", locale: Locale(identifier: "en_US_POSIX"), digits,
    abs(v) < pow(10, -Double(digits)) / 2 ? 0 : v)
}

extension Project {
  /// Bounds of the board artwork (copper, geometry and drill layers, excluding generated job
  /// layers). Every layer of a board shares this panel pitch.
  public var artworkBounds: Bounds? {
    let contours = layers.filter {
      [.copper, .geometry, .drill].contains($0.kind) && $0.generatedForJob != true
    }.flatMap(\.displayContours)
    guard !contours.isEmpty else { return nil }
    let b = Geometry.bounds(contours)
    return b.width > 0 && b.height > 0 ? b : nil
  }
}
