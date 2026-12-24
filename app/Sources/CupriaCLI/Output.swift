import ArgumentParser
import CopperCore
import Foundation

struct OutputOptions: ParsableArguments {
  @Flag(help: "Print one JSON document on standard output; messages go to standard error.")
  var json = false
}
protocol JSONCommand: ParsableCommand {
  var output: OutputOptions { get }
}

enum Output {
  static func message(_ text: String) {
    FileHandle.standardError.write(Data((text + "\n").utf8))
  }
  static func json<T: Encodable>(_ value: T) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    print(String(decoding: try encoder.encode(value), as: UTF8.self))
  }
}

struct Issue: Encodable, Sendable {
  var message: String
  var blocking: Bool
}
struct Failure: Encodable {
  var error: String
  var issues: [Issue]
}
/// Preflight found something that must be fixed first.
struct JobRefused: LocalizedError {
  var issues: [Issue]
  var errorDescription: String? { "The job is not ready; nothing was written." }
}
