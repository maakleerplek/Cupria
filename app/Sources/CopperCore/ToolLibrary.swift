import Foundation

public enum ToolLibrary {
  public static func supports(_ tool: Cutter, operation: JobOperation) -> Bool {
    switch operation {
    case .drilling: tool.kind == .drill
    case .cutout, .holeMilling: tool.kind == .endMill
    case .isolation, .clearing: tool.kind == .endMill || tool.kind == .vBit
    case .preparedPaths: tool.kind != .drill
    case .maskOpening: tool.kind == .maskRemover || tool.kind == .endMill
    }
  }
  /// Refresh recognized cutters without breaking job references or removing custom tools.
  public static func applyingMakeraPCB(to setup: FabricationSetup) throws -> FabricationSetup {
    var next = setup
    for preset in Cutter.makeraPCB {
      if let i = next.tools.firstIndex(where: {
        $0.kind == preset.kind && abs($0.diameter - preset.diameter) < 0.0001
          && ($0.kind != .vBit || abs($0.angle - preset.angle) < 0.001)
      }) {
        var refreshed = preset
        refreshed.id = next.tools[i].id
        refreshed.number = next.tools[i].number
        refreshed.name = next.tools[i].name
        next.tools[i] = refreshed
      } else {
        let used = Set(next.tools.map(\.number))
        guard
          let number = ([preset.number] + Array(1...setup.machine.slots)).first(where: {
            $0 <= setup.machine.slots && !used.contains($0)
          })
        else {
          throw CAMError.invalid(
            "No free tool number. Existing tools were retained; remove an unused cutter first.")
        }
        var added = preset
        added.number = number
        next.tools.append(added)
      }
    }
    try next.validate()
    return next
  }
}
