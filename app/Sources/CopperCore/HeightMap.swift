import Foundation

/// Rectangular grid of surface Z offsets in mm, relative to the same work zero as the job.
public struct HeightMap: Codable, Equatable, Sendable {
  public private(set) var xs: [Double]
  public private(set) var ys: [Double]
  public private(set) var offsets: [Double]  // row major, bottom to top
  public init(xs: [Double], ys: [Double], offsets: [Double]) throws {
    self.xs = xs
    self.ys = ys
    self.offsets = offsets
    try validate()
  }
  private enum CodingKeys: String, CodingKey { case xs, ys, offsets }
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    try self.init(
      xs: c.decode([Double].self, forKey: .xs), ys: c.decode([Double].self, forKey: .ys),
      offsets: c.decode([Double].self, forKey: .offsets))
  }
  public func validate() throws {
    guard xs.count >= 2, ys.count >= 2, xs.count <= 200, ys.count <= 200,
      offsets.count == xs.count * ys.count,
      (xs + ys + offsets).allSatisfy({ $0.isFinite && abs($0) < 10000 }),
      zip(xs, xs.dropFirst()).allSatisfy({ $1 > $0 }),
      zip(ys, ys.dropFirst()).allSatisfy({ $1 > $0 })
    else {
      throw CAMError.invalid(
        "Height map must be a complete, increasing rectangular grid (2–200 points per axis).")
    }
  }
  public func height(at p: Point) throws -> Double {
    guard p.x.isFinite, p.y.isFinite, p.x >= xs[0] - 1e-8, p.x <= xs.last! + 1e-8,
      p.y >= ys[0] - 1e-8, p.y <= ys.last! + 1e-8
    else { throw CAMError.invalid("Height map does not cover the full cutting path.") }
    let i = min(xs.count - 2, max(0, (xs.lastIndex(where: { $0 <= p.x }) ?? 0)))
    let j = min(ys.count - 2, max(0, (ys.lastIndex(where: { $0 <= p.y }) ?? 0)))
    let u = max(0, min(1, (p.x - xs[i]) / (xs[i + 1] - xs[i])))
    let v = max(0, min(1, (p.y - ys[j]) / (ys[j + 1] - ys[j])))
    func z(_ x: Int, _ y: Int) -> Double { offsets[y * xs.count + x] }
    return (1 - u) * (1 - v) * z(i, j) + u * (1 - v) * z(i + 1, j) + (1 - u) * v * z(i, j + 1) + u
      * v * z(i + 1, j + 1)
  }
  public var segmentLength: Double {
    min(
      zip(xs, xs.dropFirst()).map { $1 - $0 }.min()!, zip(ys, ys.dropFirst()).map { $1 - $0 }.min()!
    ) / 4
  }
  public static func csv(_ text: String) throws -> HeightMap {
    var samples: [Point: Double] = [:]
    for (i, line) in text.components(separatedBy: .newlines).enumerated() {
      let s = line.trimmingCharacters(in: .whitespaces)
      if s.isEmpty || s.hasPrefix("#")
        || s.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(
          of: ";", with: ",") == "x,y,z"
      {
        continue
      }
      let separator: Character = s.contains(";") ? ";" : ","
      let parts = s.split(separator: separator, omittingEmptySubsequences: false).map {
        Double(
          $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(
            of: separator == ";" ? "," : "\u{0000}", with: "."))
      }
      guard parts.count == 3, parts.allSatisfy({ $0 != nil && $0!.isFinite }) else {
        throw CAMError.invalid("Height-map CSV line \(i+1): expected x,y,z in mm.")
      }
      let p = Point(parts[0]!, parts[1]!)
      guard samples[p] == nil else { throw CAMError.invalid("Duplicate height-map coordinate.") }
      samples[p] = parts[2]!
      guard samples.count <= 40000 else {
        throw CAMError.invalid("Height map exceeds 40,000 samples.")
      }
    }
    let xs = Set(samples.keys.map(\.x)).sorted()
    let ys = Set(samples.keys.map(\.y)).sorted()
    guard !samples.isEmpty, samples.count == xs.count * ys.count else {
      throw CAMError.invalid("Height map contains missing grid samples.")
    }
    return try HeightMap(
      xs: xs, ys: ys, offsets: ys.flatMap { y in xs.map { x in samples[Point(x, y)]! } })
  }
}
