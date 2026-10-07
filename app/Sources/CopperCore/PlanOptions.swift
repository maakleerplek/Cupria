import Foundation

/// How the planner turns holes into steps.
public enum HoleStrategy: String, Codable, Sendable {
  /// Follow `FabricationSetup.preferHoleMilling`.
  case auto, drill, mill
}

/// What "Plan all toolpaths" does for a board. Every field has a sensible default.
public struct PlanOptions: Codable, Equatable, Sendable {
  /// nil = `project.board?.copperSide`, else the only copper side.
  public var copperSide: BoardSide?
  public var clearing = true
  public var holes: HoleStrategy = .auto
  public var tabs = 4
  public var cutoutStage: JobStage = .machining
  /// nil = automatic: only when a mask layer for the chosen side exists.
  public var maskStage: Bool?
  public init() {}
  // Saved projects keep opening when a field is added later.
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    copperSide = try c.decodeIfPresent(BoardSide.self, forKey: .copperSide)
    clearing = try c.decodeIfPresent(Bool.self, forKey: .clearing) ?? true
    holes = try c.decodeIfPresent(HoleStrategy.self, forKey: .holes) ?? .auto
    tabs = try c.decodeIfPresent(Int.self, forKey: .tabs) ?? 4
    cutoutStage = try c.decodeIfPresent(JobStage.self, forKey: .cutoutStage) ?? .machining
    maskStage = try c.decodeIfPresent(Bool.self, forKey: .maskStage)
  }
}

/// What the planner wants the user to know about a plan.
public struct PlanReport: Sendable {
  /// Things to look at: a cutter that could not be honoured, a combined program that would not
  /// pause for the mask, a thickness mismatch. Each names the fix.
  public var warnings: [String]
  /// Plain facts: which side, where the mask openings come from, duplicate holes dropped.
  public var notes: [String]
  public init(warnings: [String] = [], notes: [String] = []) {
    self.warnings = warnings
    self.notes = notes
  }
}
