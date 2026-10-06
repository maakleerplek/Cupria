import Foundation

public enum ControllerHandoff {
  public static func instructions(setup: FabricationSetup, project: Project) -> [String] {
    let active = (project.jobSteps ?? []).filter(\.enabled)
    let ids = Set(active.map(\.toolID))
    let tools = setup.tools.filter { ids.contains($0.id) }.sorted { $0.number < $1.number }
    let names = tools.map { "T\($0.number): \($0.name)" }.joined(separator: "; ")
    var instructions = [
      "Secure the measured \(number(setup.thickness,2)) mm PCB on a wasteboard. Confirm \(number(project.machining.safeZ,2)) mm retract clears the fixture.",
      "Prepare assigned cutters: \(names). Match the physical tools and collars to these numbers.",
      "Set XY work zero in the controller for this board placement. The exported offset is X\(number(setup.origin.x,3)) Y\(number(setup.origin.y,3)) mm; it is not an anchor-coordinate command.",
    ]
    if setup.machine.id.hasPrefix("carvera") {
      instructions.append(
        "In Carvera Controller, select the job and complete the wired/wireless probe and Z-detection setup appropriate to your model."
      )
      instructions.append(
        setup.controllerLeveling
          ? "Enable controller auto-leveling across the complete cutting envelope. Choose grid density for the measured board; Cupria does not bake a second map."
          : (project.heightMap != nil
            ? "The NC already contains height compensation. Disable controller auto-leveling to avoid double correction."
            : "No surface map is selected. Establish work Z and verify PCB flatness before engraving.")
      )
      instructions.append(
        setup.machine.change == .separateFiles
          ? "For individual files, change and calibrate the assigned tool before each program."
          : setup.machine.change == .manualM6
            ? "Air pauses for each M6 tool change. Fit the prompted tool, then follow the controller's calibration and resume procedure."
            : "Carvera ATC uses the assigned magazine numbers. Confirm the loaded slots and tool calibration."
      )
    }
    if setup.machine.id == "linuxcnc" {
      instructions.append(
        "Each M6 is followed by G43 Hn, so the tool length offset comes from the LinuxCNC tool table.")
    }
    instructions.append(
      setup.resolvedOutput == .combined
        ? "Load 00_complete_job.nc; it runs every operation with its tool changes."
        : setup.machine.change == .separateFiles
          ? "Load the numbered files one at a time in order; change and calibrate each cutter between files."
          : "Load the numbered files one at a time in order; each file starts with its own tool change."
    )
    return instructions
  }
}
