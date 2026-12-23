import Crypto
import Foundation

public enum JobIntegrity {
  struct Inputs: Encodable {
    var project: Project
    var setup: FabricationSetup
    var steps: [JobStep]
  }
  struct Entry: Codable {
    var name: String
    var bytes: Int
    var sha256: String
  }
  /// Present only for jobs with more than one stage.
  struct StageEntry: Codable {
    var stage: String
    var title: String
    var files: [String]
    var pauseBefore: Bool
    var workBefore: String?
  }
  struct Manifest: Codable {
    var format = 1
    var generator = "Cupria"
    var sourceFingerprint: String
    var files: [Entry]
    var stages: [StageEntry]?
  }
  public static func hash(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
  public static func fingerprint(project: Project, setup: FabricationSetup, steps: [JobStep]) throws
    -> String
  {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return hash(try encoder.encode(Inputs(project: project, setup: setup, steps: steps)))
  }
  static func writeManifest(in directory: URL, source: String, stages: [StageProgram] = [])
    throws
  {
    let urls = try FileManager.default.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: nil
    ).sorted { $0.lastPathComponent < $1.lastPathComponent }
    let entries = try urls.map { url in
      let data = try Data(contentsOf: url)
      return Entry(name: url.lastPathComponent, bytes: data.count, sha256: hash(data))
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let listed =
      stages.count > 1
      ? stages.enumerated().map { i, p in
        StageEntry(
          stage: p.stage.rawValue, title: p.stage.title, files: p.fileNames,
          pauseBefore: p.startsWithPause, workBefore: i > 0 ? JobStages.betweenStages : nil)
      } : nil
    try encoder.encode(Manifest(sourceFingerprint: source, files: entries, stages: listed)).write(
      to: directory.appendingPathComponent("manifest.json"), options: .atomic)
  }
  public static func verify(_ directory: URL) throws {
    let manifest = try JSONDecoder().decode(
      Manifest.self, from: Data(contentsOf: directory.appendingPathComponent("manifest.json")))
    guard manifest.format == 1, Set(manifest.files.map(\.name)).count == manifest.files.count else {
      throw CAMError.invalid("Invalid job manifest.")
    }
    for entry in manifest.files {
      guard !entry.name.contains("/"), !entry.name.contains("..") else {
        throw CAMError.invalid("Invalid manifest filename.")
      }
      let url = directory.appendingPathComponent(entry.name)
      guard FileManager.default.fileExists(atPath: url.path) else {
        throw CAMError.invalid("Job file is missing: \(entry.name)")
      }
      let data = try Data(contentsOf: url)
      guard data.count == entry.bytes, hash(data) == entry.sha256 else {
        throw CAMError.invalid("Job file changed or is incomplete: \(entry.name)")
      }
    }
  }
}
