import Foundation

/// Merges consecutive edits of one text field into a single undo step. Text bindings fire on
/// every keystroke; without coalescing a long name would evict the 40-step history one character
/// at a time.
public struct UndoCoalescing: Sendable {
  public private(set) var key: String?
  public init() {}
  /// Whether an edit with this key needs a new undo checkpoint. `nil` keys always do.
  public mutating func needsCheckpoint(for key: String?, hasHistory: Bool) -> Bool {
    defer { self.key = key }
    return key == nil || key != self.key || !hasHistory
  }
  public mutating func reset() { key = nil }
}
