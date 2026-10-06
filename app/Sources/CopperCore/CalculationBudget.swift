import Foundation

public enum CalculationBudget {
  public static func check(estimatedLines: Double = 0) throws {
    try Task.checkCancellation()
    guard estimatedLines.isFinite, estimatedLines <= 2_000_000 else {
      throw CAMError.invalid(
        "This job exceeds two million NC lines. Increase stepdown, simplify paths or split the job."
      )
    }
  }
}
