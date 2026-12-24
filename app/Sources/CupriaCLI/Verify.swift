import ArgumentParser
import CopperCore
import Foundation

struct Verify: JSONCommand {
  static let configuration = CommandConfiguration(
    abstract: "Check the files of a job folder against its manifest.")
  @Argument(help: "A job folder written by Cupria.", completion: .directory)
  var folder: String
  @OptionGroup var output: OutputOptions

  struct Report: Encodable {
    var folder: String
    var valid: Bool
  }
  func run() throws {
    let url = URL(fileURLWithPath: folder)
    guard FileManager.default.fileExists(atPath: url.appendingPathComponent("manifest.json").path)
    else { throw CAMError.invalid("\(folder) is not a job folder: it has no manifest.json.") }
    try JobIntegrity.verify(url)
    if output.json {
      try Output.json(Report(folder: folder, valid: true))
    } else {
      print("\(folder): every file matches the manifest.")
    }
  }
}
