import Foundation

public enum CarveraWire: String, Sendable {
  case smoothie = "Smoothie text"
  case makera = "Makera framed"
}

public struct CarveraStatus: Equatable, Sendable {
  public let state: String
  public let machine: Position3
  public let work: Position3?
  public let spindleRPM: Double?
  public let feed: Double?
  public let tool: Int?
  public let rotation: Double
  public let unitsKnown: Bool

  public static func parse(_ text: String) -> Self? {
    let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard line.first == "<", line.last == ">", line.utf8.count <= 8192 else { return nil }
    let fields = line.dropFirst().dropLast().split(separator: "|", omittingEmptySubsequences: false)
    guard let first = fields.first, !first.isEmpty, first.count <= 50 else { return nil }
    var values: [String: [Double]] = [:]
    for field in fields.dropFirst() {
      let pair = field.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
      let key = String(pair[0])
      guard ["MPos", "WPos", "F", "S", "T", "R", "C"].contains(key) else { continue }
      guard pair.count == 2, !pair[1].isEmpty, values[key] == nil else { return nil }
      let components = pair[1].split(separator: ",", omittingEmptySubsequences: false)
      let numbers = components.compactMap { Double($0) }
      guard numbers.count == components.count,
        numbers.allSatisfy({ $0.isFinite && abs($0) < 1_000_000 })
      else { return nil }
      values[key] = numbers
    }
    let configuration = values["C"] ?? []
    let unitsKnown = configuration.count >= 3 && (configuration[2] == 0 || configuration[2] == 1)
    let factor = unitsKnown && configuration[2] == 1 ? 25.4 : 1.0
    func position(_ key: String) -> Position3? {
      guard let xyz = values[key], xyz.count >= 3 else { return nil }
      return Position3(xyz[0] * factor, xyz[1] * factor, xyz[2] * factor)
    }
    guard let m = position("MPos"), values["WPos"] == nil || position("WPos") != nil else {
      return nil
    }
    let t = values["T"]?.first
    return Self(
      state: String(first), machine: m, work: position("WPos"),
      spindleRPM: values["S"]?.first, feed: values["F"]?.first.map { $0 * factor },
      tool: t.flatMap { $0 >= 0 && $0 <= 999 && $0.rounded() == $0 ? Int($0) : nil },
      rotation: values["R"]?.first ?? 0, unitsKnown: unitsKnown)
  }
}

public enum CarveraMessage: Sendable {
  case echo
  case status(CarveraStatus, CarveraWire)
}

/// Independent implementation of the published wire format; no command/motion API.
public enum CarveraProtocol {
  public static let probe = Data("echo echo\n".utf8)
  /// Smoothieware answers `echo echo` with `echo: echo`; a bare `echo` is accepted as well.
  public static func isEchoReply(_ line: String) -> Bool {
    let t = line.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return t == "echo" || t.range(of: "^echo:\\s*echo$", options: .regularExpression) != nil
  }
  public static func statusQuery(_ wire: CarveraWire) -> Data {
    wire == .smoothie ? Data([0x3f]) : frame(type: 0xa1, payload: Data([0x3f]))
  }
  public static func crc16(_ bytes: some Sequence<UInt8>) -> UInt16 {
    var crc: UInt16 = 0
    for byte in bytes {
      crc ^= UInt16(byte) << 8
      for _ in 0..<8 { crc = crc & 0x8000 != 0 ? (crc &<< 1) ^ 0x1021 : crc &<< 1 }
    }
    return crc
  }
  public static func frame(type: UInt8, payload: Data) -> Data {
    guard payload.count <= 8197 else { return Data() }
    let size = payload.count + 3
    var body: [UInt8] = [UInt8(size >> 8), UInt8(size & 255), type]
    body += payload
    let crc = crc16(body)
    return Data([0x86, 0x68] + body + [UInt8(crc >> 8), UInt8(crc & 255), 0x55, 0xaa])
  }
}

public struct CarveraDecoder: Sendable {
  private var buffer: [UInt8] = []
  private var line: [UInt8] = []
  public init() {}
  public var bufferedCount: Int { buffer.count + line.count }
  public mutating func feed(_ data: Data) -> [CarveraMessage] {
    var messages: [CarveraMessage] = []
    // Process bounded chunks even if a caller supplies a large hostile input.
    for byte in data {
      buffer.append(byte)
      if buffer[0] == 0x86 {
        if buffer.count < 2 { continue }
        guard buffer[1] == 0x68 else {
          buffer.removeAll(keepingCapacity: true)
          line.removeAll()
          continue
        }
        if buffer.count < 4 { continue }
        let length = Int(buffer[2]) * 256 + Int(buffer[3])
        guard (3...8200).contains(length) else {
          buffer.removeAll()
          line.removeAll()
          continue
        }
        if buffer.count < length + 6 { continue }
        let crcIndex = length + 2
        let expected = UInt16(buffer[crcIndex]) << 8 | UInt16(buffer[crcIndex + 1])
        if buffer.suffix(2) == [0x55, 0xaa], buffer[4] == 0x81,
          CarveraProtocol.crc16(buffer[2..<crcIndex]) == expected,
          let text = String(bytes: buffer[5..<crcIndex], encoding: .utf8),
          let status = CarveraStatus.parse(text)
        {
          messages.append(.status(status, .makera))
        }
        buffer.removeAll(keepingCapacity: true)
        line.removeAll(keepingCapacity: true)
      } else {
        buffer.removeAll(keepingCapacity: true)
        if byte == 10 || byte == 62 {
          if byte == 62 { line.append(byte) }
          let text = String(bytes: line, encoding: .utf8) ?? ""
          if let status = CarveraStatus.parse(text) {
            messages.append(.status(status, .smoothie))
          } else if CarveraProtocol.isEchoReply(text) {
            messages.append(.echo)
          }
          line.removeAll(keepingCapacity: true)
        } else {
          if line.count < 8192 { line.append(byte) } else { line = [0] }  // Preserve an invalid prefix until the next line boundary.
        }
      }
    }
    return messages
  }
}

public enum ControllerEndpoint: Equatable, Sendable {
  case network(host: String, port: UInt16)
  case usb(path: String)
  #if os(Linux)
    /// USB serial adapters (CH340, CP210x, FTDI) and CDC-ACM devices; `/dev/pts/` is for tests.
    static let serialPrefixes = ["/dev/ttyUSB", "/dev/ttyACM", "/dev/pts/"]
    static let serialHint = "Choose a local USB serial device from /dev/ttyUSB* or /dev/ttyACM*."
  #else
    /// Call-out devices; `/dev/ttys` pseudo-terminals are for tests.
    static let serialPrefixes = ["/dev/cu.", "/dev/ttys"]
    static let serialHint = "Choose a local USB serial device from /dev/cu.*."
  #endif
  public func validate() throws {
    switch self {
    case .network(let host, let port):
      guard !host.isEmpty, host.count <= 253, port > 0,
        host.unicodeScalars.allSatisfy({
          CharacterSet(
            charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-.:_%"
          ).contains($0)
        })
      else {
        throw CAMError.invalid(
          "Enter a hostname or IP address and port 1–65535, without a URL prefix.")
      }
    case .usb(let path):
      // Nothing after the prefix may add a path level.
      guard let prefix = Self.serialPrefixes.first(where: { path.hasPrefix($0) }),
        !path.dropFirst(prefix.count).contains("/"), !path.contains(".."), !path.contains("\0")
      else { throw CAMError.invalid(Self.serialHint) }
    }
  }
}
