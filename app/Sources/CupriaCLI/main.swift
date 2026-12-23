import ArgumentParser
import CopperCore
import Foundation

struct CupriaTool: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "cupria-cli",
    abstract: "Turn PCB fabrication files into a verified CNC job folder.",
    discussion: "Exit status: 0 success, 1 the files or the job have a problem, 2 invalid usage.",
    subcommands: [Serve.self, Inspect.self, Plan.self, Verify.self])
}

/// In an async function, so that the async `run()` is called and not the one that prints help.
func runAsynchronously(_ command: AsyncParsableCommand) async throws {
  var command = command
  try await command.run()
}

// Not `CupriaTool.main()`: usage errors must exit 2 (the library uses 64), and a failure under
// --json must still print one JSON document.
var command: ParsableCommand
do {
  command = try CupriaTool.parseAsRoot()
} catch {
  if CupriaTool.exitCode(for: error) == .success {  // --help
    print(CupriaTool.fullMessage(for: error))
    exit(0)
  }
  Output.message(CupriaTool.fullMessage(for: error))
  exit(2)
}
do {
  if let asynchronous = command as? AsyncParsableCommand {
    try await runAsynchronously(asynchronous)
  } else {
    try command.run()
  }
} catch {
  if CupriaTool.exitCode(for: error) == .success {  // no subcommand: prints help
    print(CupriaTool.fullMessage(for: error))
    exit(0)
  }
  let issues = (error as? JobRefused)?.issues ?? []
  if (command as? JSONCommand)?.output.json == true {
    try? Output.json(Failure(error: error.localizedDescription, issues: issues))
  }
  Output.message("Error: \(error.localizedDescription)")
  issues.filter(\.blocking).forEach { Output.message("  - \($0.message)") }
  issues.filter { !$0.blocking }.forEach { Output.message("Warning: \($0.message)") }
  exit(1)
}
