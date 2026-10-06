import Darwin
import Foundation
import Network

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
  private var connection: NWConnection?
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
    connection?.stateUpdateHandler = nil
    connection?.cancel()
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
      let token = generation
      let ticker = DispatchSource.makeTimerSource(queue: queue)
      ticker.schedule(deadline: .now() + 0.5, repeating: 0.5)
      ticker.setEventHandler { [weak self] in self?.tick() }
      timer = ticker
      ticker.resume()
      switch endpoint {
      case .network(let host, let port):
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
    connection?.stateUpdateHandler = nil
    connection?.cancel()
    connection = nil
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
    if let connection {
      connection.send(
        content: data,
        completion: .contentProcessed { [weak self] error in
          guard let self, self.generation == token else { return }
          if let error { self.fail(error.localizedDescription) }
        })
    } else if descriptor >= 0 {
      let count = data.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
      if count != data.count { fail("USB write failed. Reconnect the serial device.") }
    }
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
  private func openSerial(_ path: String, retry: Int = 0) {
    let fd = Darwin.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK | O_NOFOLLOW)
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
      fail("Cannot open USB: \(String(cString: strerror(errno)))")
      return
    }
    var original = termios()
    guard isatty(fd) == 1, tcgetattr(fd, &original) == 0, ioctl(fd, TIOCEXCL) == 0 else {
      Darwin.close(fd)
      fail("USB device is unavailable or already in use.")
      return
    }
    var settings = original
    cfmakeraw(&settings)
    cfsetspeed(&settings, speed_t(B115200))
    settings.c_cflag |= tcflag_t(CLOCAL | CREAD | CS8)
    settings.c_cflag &= ~tcflag_t(PARENB | CSTOPB | CRTSCTS)
    guard tcsetattr(fd, TCSANOW, &settings) == 0 else {
      _ = ioctl(fd, TIOCNXCL)
      Darwin.close(fd)
      fail("Cannot configure USB at 115200 baud, 8N1.")
      return
    }
    descriptor = fd
    let token = generation
    let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
    source.setEventHandler { [weak self] in
      guard let self, self.generation == token else { return }
      var bytes = [UInt8](repeating: 0, count: 8192)
      let count = Darwin.read(fd, &bytes, bytes.count)
      if count > 0 {
        self.accept(Data(bytes.prefix(count)))
      } else if count == 0 || (errno != EAGAIN && errno != EINTR) {
        self.fail("USB device disconnected.")
      }
    }
    source.setCancelHandler {
      // Leave the device in no-echo raw mode while closing. Restoring a tty's
      // default ECHO flag can send incoming firmware text back to the CNC in
      // the interval before a new controller configures the port.
      _ = ioctl(fd, TIOCNXCL)
      Darwin.close(fd)
    }
    serial = source
    source.resume()
    opened = true
    tick()
  }
}
