import Foundation

/// Locale-independent numeric text entry. Labels and exports always print "." decimals, so fields
/// must not depend on the Mac's locale: on nl_BE "." is a grouping separator and "-0.08" would read
/// as -8. Both "." and "," are accepted as the decimal separator; grouping is never accepted.
public enum NumericInput {
  public static func parse(_ text: String) -> Double? {
    let t = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
    guard
      t.range(
        of: "^[+-]?(?:[0-9]+\\.?[0-9]*|\\.[0-9]+)(?:[eE][+-]?[0-9]+)?$", options: .regularExpression)
        != nil, let v = Double(t), v.isFinite
    else { return nil }
    return v
  }
  /// A list of values separated by ";" (which allows "," decimals) or, without ";", by ",".
  public static func list(_ text: String) -> [Double]? {
    let separator: Character = text.contains(";") ? ";" : ","
    let parts = text.split(separator: separator, omittingEmptySubsequences: false)
    let values = parts.map { parse(String($0)) }
    guard !values.isEmpty, values.allSatisfy({ $0 != nil }) else { return nil }
    return values.compactMap { $0 }
  }
}

public struct DecimalInputStyle: ParseableFormatStyle, Sendable {
  public var maximumFractionDigits: Int
  public init(maximumFractionDigits: Int = 4) { self.maximumFractionDigits = maximumFractionDigits }
  public func format(_ value: Double) -> String {
    var s = CopperCore.number(value, maximumFractionDigits)
    if s.contains(".") {
      while s.hasSuffix("0") { s.removeLast() }
      if s.hasSuffix(".") { s.removeLast() }
    }
    return s == "-0" ? "0" : s
  }
  public var parseStrategy: Strategy { Strategy() }
  public struct Strategy: ParseStrategy, Sendable {
    public init() {}
    public func parse(_ value: String) throws -> Double {
      guard let v = NumericInput.parse(value) else { throw CAMError.invalid("Enter a number.") }
      return v
    }
  }
}

public struct IntegerInputStyle: ParseableFormatStyle, Sendable {
  public init() {}
  public func format(_ value: Int) -> String { String(value) }
  public var parseStrategy: Strategy { Strategy() }
  public struct Strategy: ParseStrategy, Sendable {
    public init() {}
    public func parse(_ value: String) throws -> Int {
      guard let v = NumericInput.parse(value)?.parsedInteger else {
        throw CAMError.invalid("Enter a whole number.")
      }
      return v
    }
  }
}

extension FormatStyle where Self == DecimalInputStyle {
  public static func decimal(_ maximumFractionDigits: Int = 4) -> DecimalInputStyle {
    DecimalInputStyle(maximumFractionDigits: maximumFractionDigits)
  }
}
extension FormatStyle where Self == IntegerInputStyle {
  public static var integer: IntegerInputStyle { IntegerInputStyle() }
}
