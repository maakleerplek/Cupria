import Foundation

public struct PreflightIssue: Identifiable, Sendable {
  public var id: String
  public var message: String
  public var page: Int
  public var blocking: Bool
}
public enum JobPreflight {
  public static func evaluate(_ p: Project) -> [PreflightIssue] {
    var result: [PreflightIssue] = []
    func issue(_ id: String, _ message: String, _ page: Int, _ blocking: Bool = true) {
      result.append(PreflightIssue(id: id, message: message, page: page, blocking: blocking))
    }
    guard let setup = p.fabrication else {
      return [
        PreflightIssue(id: "setup", message: "Choose a machine setup.", page: 0, blocking: true)
      ]
    }
    do { try setup.validate() } catch { issue("setup", error.localizedDescription, 0) }
    if setup.resolvedOutput == .combined && setup.machine.change == .separateFiles {
      issue("output", "This machine has no M6 tool changes; export one file per step.", 5)
    }
    if !p.machining.safeZ.isFinite || p.machining.safeZ <= 0 {
      issue("safeZ", "Enter a positive retract height above the fixture.", 0)
    }
    if setup.controllerLeveling && p.heightMap != nil {
      issue("leveling", "Choose controller leveling OR the imported height map.", 0)
    }
    if setup.machine.id.hasPrefix("carvera") && !setup.controllerLeveling && p.heightMap == nil {
      issue(
        "surface",
        "No surface compensation selected. PCB engraving depth depends on surface flatness.", 0,
        false)
    }
    let steps = (p.jobSteps ?? []).filter(\.enabled)
    if steps.isEmpty { issue("steps", "Plan a PCB job or add enabled operations.", 2) }
    if Set(steps.map(\.id)).count != steps.count {
      issue("ids", "Duplicate job-step IDs; recreate the affected steps.", 2)
    }
    for (i, step) in steps.enumerated() {
      let key = step.id.uuidString
      guard let layer = p.layers.first(where: { $0.id == step.layerID }) else {
        issue(key + "layer", "\(step.name): reassign the missing layer.", 2)
        continue
      }
      guard let tool = setup.tools.first(where: { $0.id == step.toolID }) else {
        issue(key + "tool", "\(step.name): reassign the missing cutter.", 2)
        continue
      }
      if step.operation == .cutout && i != steps.count - 1 {
        issue(key + "order", "Move \(step.name) to the end of the job.", 2)
      }
      if tool.rpm > setup.machine.maxRPM || max(tool.feed, tool.plunge) > setup.machine.maxFeed {
        issue(key + "limits", "\(tool.name): reduce feeds/RPM or correct machine limits.", 1)
      }
      do {
        var s = try tool.settings(depth: try step.resolvedDepth(setup), safeZ: p.machining.safeZ)
        try (step.options ?? JobOptions()).apply(to: &s)
      } catch { issue(key + "settings", "\(step.name): \(error.localizedDescription)", 2) }
      if step.operation == .drilling
        && (layer.kind != .drill || tool.kind != .drill
          || layer.drills.contains(where: {
            $0.end != nil || abs($0.diameter - tool.diameter) > 0.0001
          }))
      {
        issue(
          key + "drill",
          "\(step.name): use one matching drill diameter; mill slots with an end mill.", 2)
      }
      if [.cutout, .holeMilling].contains(step.operation) && tool.kind != .endMill {
        issue(key + "mill", "\(step.name): assign an end mill.", 2)
      }
      if [.isolation, .clearing].contains(step.operation)
        && ![CutterKind.endMill, .vBit].contains(tool.kind)
      {
        issue(key + "routing", "\(step.name): assign an engraving or milling cutter.", 2)
      }
      if [.cutout, .drilling, .holeMilling].contains(step.operation)
        && abs((try? step.resolvedDepth(setup)) ?? step.depth) < setup.thickness
      {
        issue(key + "depth", "\(step.name) does not reach through the measured stock.", 2, false)
      }
    }
    return result
  }
}
