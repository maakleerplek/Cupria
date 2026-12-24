#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#endif
import Foundation
#if canImport(Network)
  import Network
#endif

public enum ControllerEvent: Sendable {
  case connecting
  case status(CarveraStatus, CarveraWire)
  case disconnected
  case failed(String)
}

/// Read-only telemetry: the only outgoing messages are echo and status queries.
/// All transport state is confined to queue; callbacks arrive on that queue.
public final class ControllerMonitor: @unchecked Sendable {
  private let queue = DispatchQueue(label: "io.cupria.controller", qos: .utility)
  private let receive: @Sendable (ControllerEvent) -> Void
  #if canImport(Network)
    private var connection: NWConnection?
  #else
    /// Pending non-blocking TCP connect; the socket moves to `serial` once connected.
    private var connecting: DispatchSourceWrite?
    private var isSocket = false
  #endif
  private var serial: DispatchSourceRead?
  private var descriptor: Int32 = -1
  private var timer: DispatchSourceTimer?
  private var decoder = CarveraDecoder()
  private var generation = UUID()
  private var wire: CarveraWire?
  private var opened = false
  private var began = Date()
  private var lastStatus: Date?
  private var probes = 0
  public init(receive: @escaping @Sendable (ControllerEvent) -> Void) { self.receive = receive }
  deinit {
    timer?.cancel()
    #if canImport(Network)
      connection?.stateUpdateHandler = nil
      connection?.cancel()
    #else
      connecting?.cancel()
    #endif
    serial?.cancel()
  }
  public func connect(_ endpoint: ControllerEndpoint) {
    queue.async { [self] in
      close()
      do { try endpoint.validate() } catch {
        receive(.failed(error.localizedDescription))
        return
      }
      receive(.connecting)
      began = Date()
      let ticker = DispatchSource.makeTimerSource(queue: queue)
      ticker.schedule(deadline: .now() + 0.5, repeating: 0.5)
      ticker.setEventHandler { [weak self] in self?.tick() }
      timer = ticker
      ticker.resume()
      switch endpoint {
      case .network(let host, let port):
        openNetwork(host: host, port: port)
      case .usb(let path):
        openSerial(path)
      }
    }
  }
  public func disconnect() {
    queue.async { [self] in
      close()
      receive(.disconnected)
    }
  }
  private func close() {
    generation = UUID()
    timer?.cancel()
    timer = nil
    #if canImport(Network)
      connection?.stateUpdateHandler = nil
      connection?.cancel()
      connection = nil
    #else
      connecting?.cancel()
      connecting = nil
      isSocket = false
    #endif
    serial?.cancel()
    serial = nil
    descriptor = -1
    decoder = CarveraDecoder()
    wire = nil
    lastStatus = nil
    probes = 0
    opened = false
  }
  private func fail(_ text: String) {
    close()
    receive(.failed(text))
  }
  private func tick() {
    if Date().timeIntervalSince(lastStatus ?? began) > 8 {
      fail(
        "No valid status for 8 seconds. Check the address/cable and disconnect other controllers, then reconnect."
      )
      return
    }
    guard opened else { return }
    if let wire {
      send(CarveraProtocol.statusQuery(wire))
    } else if probes < 3 {
      probes += 1
      send(CarveraProtocol.probe)
    } else {
      send(CarveraProtocol.statusQuery(.makera))
    }
  }
  private func accept(_ data: Data) {
    for message in decoder.feed(data) {
      switch message {
      case .echo:
        if wire == nil {
          wire = .smoothie
          send(CarveraProtocol.statusQuery(.smoothie))
        }
      case .status(let status, let format):
        wire = format
        lastStatus = Date()
        receive(.status(status, format))
      }
    }
  }
  private func send(_ data: Data) {
    let token = generation
    #if canImport(Network)
      if let connection {
        connection.send(
          content: data,
          completion: .contentProcessed { [weak self] error in
            guard let self, self.generation == token else { return }
            if let error { self.fail(error.localizedDescription) }
          })
        return
      }
    #else
      if isSocket, descriptor >= 0 {
        let count = data.withUnsafeBytes { Sys.sendNoSignal(descriptor, $0.baseAddress, $0.count) }
        if count != data.count { fail("The controller closed the connection.") }
        return
      }
    #endif
    if descriptor >= 0 {
      let count = data.withUnsafeBytes { Sys.write(descriptor, $0.baseAddress, $0.count) }
      if count != data.count { fail("USB write failed. Reconnect the serial device.") }
    }
  }

  // MARK: Network

  #if canImport(Network)
    private func openNetwork(host: String, port: UInt16) {
      let token = generation
      let c = NWConnection(
        host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
      connection = c
      c.stateUpdateHandler = { [weak self] state in
        guard let self, self.generation == token else { return }
        switch state {
        case .ready:
          self.opened = true
          self.readNetwork(c, token: token)
          self.tick()
        case .failed(let error): self.fail(error.localizedDescription)
        default: break
        }
      }
      c.start(queue: queue)
    }
    private func readNetwork(_ c: NWConnection, token: UUID) {
      c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, done, error in
        guard let self, self.generation == token else { return }
        if let data, !data.isEmpty { self.accept(data) }
        if let error {
          self.fail(error.localizedDescription)
        } else if done {
          self.fail("The controller closed the connection.")
        } else {
          self.readNetwork(c, token: token)
        }
      }
    }
  #else
    /// A non-blocking POSIX connect, so the queue (and the 8-second stale check) never blocks.
    /// Tries the first address the resolver returns.
    private func openNetwork(host: String, port: UInt16) {
      var hints = addrinfo()
      hints.ai_family = AF_UNSPEC
      hints.ai_socktype = Sys.streamSocket
      var list: UnsafeMutablePointer<addrinfo>?
      let resolved = getaddrinfo(host, String(port), &hints, &list)
      guard resolved == 0, let address = list else {
        fail("Cannot find \(host): \(String(cString: gai_strerror(resolved)))")
        return
      }
      defer { freeaddrinfo(list) }
      let fd = socket(address.pointee.ai_family, address.pointee.ai_socktype, address.pointee.ai_protocol)
      guard fd >= 0 else {
        fail("Cannot open a network socket: \(String(cString: strerror(errno)))")
        return
      }
      _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
      guard Glibc.connect(fd, address.pointee.ai_addr, address.pointee.ai_addrlen) == 0 || errno == EINPROGRESS
      else {
        let reason = String(cString: strerror(errno))
        _ = Sys.close(fd)
        fail("Cannot connect to \(host): \(reason)")
        return
      }
      let token = generation
      let owner = SocketOwner()
      let pending = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: queue)
      pending.setEventHandler { [weak self] in
        guard let self, self.generation == token, !owner.handedOver else { return }
        var error: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        _ = getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &length)
        guard error == 0 else {
          self.fail("Cannot connect to \(host): \(String(cString: strerror(error)))")
          return
        }
        owner.handedOver = true
        self.connecting?.cancel()
        self.connecting = nil
        self.isSocket = true
        self.startReading(fd, token: token, ended: "The controller closed the connection.") {
          _ = Sys.close(fd)
        }
      }
      // Until the read source takes the socket over, this source owns it.
      pending.setCancelHandler { if !owner.handedOver { _ = Sys.close(fd) } }
      connecting = pending
      pending.resume()
    }
  #endif

  // MARK: Serial

  private func openSerial(_ path: String, retry: Int = 0) {
    let fd = Sys.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK | O_NOFOLLOW)
    guard fd >= 0 else {
      // A previous DispatchSource must finish its cancel handler before the
      // same exclusive device can reopen, including across monitor instances.
      if errno == EBUSY, retry < 5 {
        let token = generation
        queue.asyncAfter(deadline: .now() + 0.1) { [weak self] in
          guard let self, self.generation == token else { return }
          self.openSerial(path, retry: retry + 1)
        }
        return
      }
      #if os(Linux)
        if errno == EACCES {
          fail(
            "No permission to open \(path). Add your user to the dialout group (sudo usermod -aG dialout $USER), then log in again."
          )
          return
        }
      #endif
      fail("Cannot open USB: \(String(cString: strerror(errno)))")
      return
    }
    var original = termios()
    guard isatty(fd) == 1, tcgetattr(fd, &original) == 0, Sys.exclusive(fd, true) == 0 else {
      _ = Sys.close(fd)
      fail("USB device is unavailable or already in use.")
      return
    }
    var settings = original
    cfmakeraw(&settings)
    cfsetspeed(&settings, speed_t(B115200))
    settings.c_cflag |= tcflag_t(CLOCAL) | tcflag_t(CREAD) | tcflag_t(CS8)
    settings.c_cflag &= ~(tcflag_t(PARENB) | tcflag_t(CSTOPB) | tcflag_t(CRTSCTS))
    guard tcsetattr(fd, TCSANOW, &settings) == 0 else {
      _ = Sys.exclusive(fd, false)
      _ = Sys.close(fd)
      fail("Cannot configure USB at 115200 baud, 8N1.")
      return
    }
    startReading(fd, token: generation, ended: "USB device disconnected.") {
      // Leave the device in no-echo raw mode while closing. Restoring a tty's
      // default ECHO flag can send incoming firmware text back to the CNC in
      // the interval before a new controller configures the port.
      _ = Sys.exclusive(fd, false)
      _ = Sys.close(fd)
    }
  }

  /// Reads `fd` on the queue until it ends; `cleanup` runs once the source is cancelled.
  private func startReading(
    _ fd: Int32, token: UUID, ended: String, cleanup: @escaping @Sendable () -> Void
  ) {
    descriptor = fd
    let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
    source.setEventHandler { [weak self] in
      guard let self, self.generation == token else { return }
      var bytes = [UInt8](repeating: 0, count: 8192)
      let count = Sys.read(fd, &bytes, bytes.count)
      if count > 0 {
        self.accept(Data(bytes.prefix(count)))
      } else if count == 0 || (errno != EAGAIN && errno != EINTR) {
        self.fail(ended)
      }
    }
    source.setCancelHandler(handler: cleanup)
    serial = source
    source.resume()
    opened = true
    tick()
  }
}

#if !canImport(Network)
  /// Whether a pending connect has handed its socket to the read source.
  private final class SocketOwner: @unchecked Sendable { var handedOver = false }
#endif

/// The C library calls the monitor uses. Darwin and Glibc spell some of them, and the
/// integer types of `ioctl` requests and socket types, differently.
private enum Sys {
  static func open(_ path: String, _ flags: Int32) -> Int32 {
    #if canImport(Darwin)
      Darwin.open(path, flags)
    #else
      Glibc.open(path, flags)
    #endif
  }
  static func close(_ fd: Int32) -> Int32 {
    #if canImport(Darwin)
      Darwin.close(fd)
    #else
      Glibc.close(fd)
    #endif
  }
  static func read(_ fd: Int32, _ buffer: UnsafeMutableRawPointer?, _ count: Int) -> Int {
    #if canImport(Darwin)
      Darwin.read(fd, buffer, count)
    #else
      Glibc.read(fd, buffer, count)
    #endif
  }
  static func write(_ fd: Int32, _ buffer: UnsafeRawPointer?, _ count: Int) -> Int {
    #if canImport(Darwin)
      Darwin.write(fd, buffer, count)
    #else
      Glibc.write(fd, buffer, count)
    #endif
  }
  /// Takes (`TIOCEXCL`) or releases (`TIOCNXCL`) exclusive use of a terminal device.
  static func exclusive(_ fd: Int32, _ on: Bool) -> Int32 {
    #if canImport(Darwin)
      ioctl(fd, on ? TIOCEXCL : TIOCNXCL)
    #else
      ioctl(fd, UInt(on ? TIOCEXCL : TIOCNXCL))
    #endif
  }
  #if !canImport(Network)
    static let streamSocket = Int32(SOCK_STREAM.rawValue)
    /// `send` without SIGPIPE: a closed peer must not end the process.
    static func sendNoSignal(_ fd: Int32, _ buffer: UnsafeRawPointer?, _ count: Int) -> Int {
      Glibc.send(fd, buffer, count, Int32(MSG_NOSIGNAL))
    }
  #endif
}
