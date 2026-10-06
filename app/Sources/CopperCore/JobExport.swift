import Foundation

public enum JobExport {
  /// Writes into a new directory, never overwriting an existing job.
  public static func write(
    _ package: JobPackage, project: Project, setup: FabricationSetup, steps: [JobStep],
    to directory: URL
  ) throws {
    guard
      try package.sourceFingerprint
        == JobIntegrity.fingerprint(project: project, setup: setup, steps: steps)
    else {
      throw CAMError.invalid("This job was built from an older setup. Rebuild before exporting.")
    }
    guard !FileManager.default.fileExists(atPath: directory.path) else {
      throw CAMError.invalid("Choose a new job folder; existing output is never overwritten.")
    }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    do {
      for file in package.files {
        guard !file.name.contains("/"), !file.name.contains("..") else {
          throw CAMError.invalid("Invalid output filename.")
        }
        try file.code.write(
          to: directory.appendingPathComponent(file.name), atomically: true, encoding: .utf8)
      }
      let sheet = setupSheet(package, project: project, setup: setup, steps: steps)
      try sheet.write(
        to: directory.appendingPathComponent("SETUP.txt"), atomically: true, encoding: .utf8)
      try project.encoded().write(
        to: directory.appendingPathComponent("project.cupria"), options: .atomic)
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      try encoder.encode(setup).write(
        to: directory.appendingPathComponent("machine-and-tools.json"), options: .atomic)
      try encoder.encode(steps).write(
        to: directory.appendingPathComponent("job-steps.json"), options: .atomic)
      try JobIntegrity.writeManifest(in: directory, source: package.sourceFingerprint)
      try JobIntegrity.verify(directory)
    } catch {
      try? FileManager.default.removeItem(at: directory)
      throw error
    }
  }
  public static func setupSheet(
    _ package: JobPackage, project: Project, setup: FabricationSetup, steps: [JobStep]
  ) -> String {
    var lines = [
      "CUPRIA — PCB JOB SETUP", project.title, "Machine: \(setup.machine.name)",
      "Stock: \(number(setup.stockWidth,2)) × \(number(setup.stockHeight,2)) × \(number(setup.thickness,2)) mm",
      "Board offset: X\(number(setup.origin.x,3)) Y\(number(setup.origin.y,3)) mm",
      "Cutting envelope: X\(number(package.machiningBounds.minX,3))…\(number(package.machiningBounds.maxX,3)), Y\(number(package.machiningBounds.minY,3))…\(number(package.machiningBounds.maxY,3)) mm",
      "Retract height above work zero: \(number(project.machining.safeZ,3)) mm",
      "Controller leveling: \(setup.controllerLeveling ? "YES":"NO")",
      "Baked height map: \(project.heightMap == nil ? "NO":"YES")",
      "Cutting-time estimate: \(number(package.cuttingMinutes,1)) min (excludes acceleration, travel, probing and tool changes)",
      "",
      "NC files: " + package.files.map(\.name).joined(separator: ", "),
      setup.resolvedOutput == .combined
        ? "Run 00_complete_job.nc. It contains every operation below with M6 tool changes."
        : setup.machine.change == .separateFiles
          ? "Run the numbered NC files in order, changing/calibrating the cutter between files."
          : "Run the numbered NC files in order. Each file starts with its own M6 tool change.",
      "", "ORDERED OPERATIONS",
    ]
    for (i, s) in steps.filter(\.enabled).enumerated() {
      let tool = setup.tools.first { $0.id == s.toolID }
      lines.append(
        "\(i+1). \(s.name) · \(s.operation.rawValue) · T\(tool?.number ?? -1) \(tool?.name ?? "MISSING") · depth \(number((try? s.resolvedDepth(setup)) ?? s.depth,3)) mm"
      )
      if let t = tool {
        lines.append(
          "   \(t.rpm) RPM · feed \(number(t.feed,1)) · plunge \(number(t.plunge,1)) mm/min · stepdown \(number(t.stepDown,3)) mm"
        )
        lines.append("   Source: \(t.source)")
      }
    }
    lines +=
      ["", "CONTROLLER HANDOFF"]
      + ControllerHandoff.instructions(setup: setup, project: project).enumerated().map {
        "\($0.offset+1). \($0.element)"
      }
    lines += [
      "", "REVIEW BEFORE RUNNING",
      "Inspect paths, stock and clamps, set work coordinates, calibrate each tool and verify the controller preview. This package has not been physically machined.",
    ]
    return lines.joined(separator: "\n") + "\n"
  }
}
