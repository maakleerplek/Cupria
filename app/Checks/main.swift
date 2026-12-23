#if canImport(Darwin)
  import Darwin
#else
  import Glibc
#endif
#if canImport(Vision)
  // Only the macOS QR scan check uses these.
  import CoreGraphics
  import ImageIO
  import Vision
#endif
#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif
import Foundation

import CopperCore

final class CoreTests {
  let gerber = """
    %FSLAX24Y24*%
    %MOMM*%
    %ADD10C,0.500*%
    %ADD11C,2.000*%
    D10*X000000Y000000D02*X200000Y000000D01*X200000Y100000D01*X000000Y100000D01*X000000Y000000D01*
    D11*X050000Y050000D03*X150000Y050000D03*M02*
    """
  let drill =
    "M48\n;FILE_FORMAT=3:3\nMETRIC,LZ\nT01C0.8\n%\nT01\nX005000Y005000\nX015000Y005000\nM30"
  func board() throws -> Layer { try GerberParser.parse(gerber) }
  func testCarveraStatusUnitsAndExtraAxes() throws {
    let status = try XCTUnwrap(
      CarveraStatus.parse(
        "<Run|MPos:-2,1,0.5,30,0|WPos:1,2,3,0,0|C:2,0,1,1|S:12000,12000,100|T:3,8,3,0|R:90>"))
    XCTAssertEqual(status.machine.x, -50.8, accuracy: 0.0001)
    XCTAssertEqual(status.work?.y, 50.8)
    XCTAssertEqual(status.tool, 3)
    XCTAssertEqual(status.rotation, 90)
    XCTAssertTrue(status.unitsKnown)
    let unknown = try XCTUnwrap(CarveraStatus.parse("<Idle|MPos:1,2,3>"))
    XCTAssertFalse(unknown.unitsKnown)
  }
  func testCarveraRejectsMalformedStatus() {
    for line in [
      "<Idle|MPos:NaN,0,0>", "<Idle|MPos:1,2>", "<Run|MPos:0,0,0|MPos:1,1,1>",
      "<Idle|MPos:0,0,0|WPos:0,,0>", "<Idle|MPos:inf,0,0>", "garbage<Idle|MPos:0,0,0>",
    ] {
      XCTAssertTrue(CarveraStatus.parse(line) == nil)
    }
  }
  func testCarveraStatusQueryMatchesCommunityFrame() {
    XCTAssertEqual(
      CarveraProtocol.statusQuery(.makera),
      Data([0x86, 0x68, 0, 4, 0xa1, 0x3f, 0x35, 0x33, 0x55, 0xaa]))
    XCTAssertEqual(CarveraProtocol.statusQuery(.smoothie), Data([0x3f]))
    XCTAssertEqual(CarveraProtocol.crc16(Data("123456789".utf8)), 0x31c3)
  }
  func testCarveraRejectsEmptyRecognizedFields() {
    for field in ["R:", "R", "C:", "S:", "MPos:", "WPos:", "T:"] {
      XCTAssertTrue(CarveraStatus.parse("<Idle|MPos:0,0,0|\(field)>") == nil)
    }
    XCTAssertTrue(CarveraStatus.parse("<Idle|MPos:0,0,0||Vendor:|C:2,0,0,1>") != nil)
  }
  func testCarveraEveryFrameSplitAndCorruption() {
    let frame = CarveraProtocol.frame(
      type: 0x81, payload: Data("<Idle|MPos:1,2,3|WPos:0,1,2|C:2,0,0,1>".utf8))
    for split in 0...frame.count {
      var decoder = CarveraDecoder()
      let messages =
        decoder.feed(Data(frame.prefix(split))) + decoder.feed(Data(frame.dropFirst(split)))
      XCTAssertEqual(messages.count, 1)
    }
    for i in 5..<(frame.count - 2) {
      var corrupt = frame
      corrupt[i] ^= 1
      var decoder = CarveraDecoder()
      XCTAssertTrue(decoder.feed(corrupt).isEmpty)
      XCTAssertEqual(decoder.feed(frame).count, 1)
    }
  }
  func testCarveraDecoderRecognisesSmoothieEchoReply() {
    for reply in ["echo: echo\r\n", "echo:echo\n", "echo\n"] {
      var decoder = CarveraDecoder()
      let messages = decoder.feed(Data(reply.utf8))
      XCTAssertEqual(messages.count, 1)
      if case .echo = messages.first {} else { XCTAssertTrue(false) }
    }
    var decoder = CarveraDecoder()
    XCTAssertEqual(decoder.feed(Data("echo: hello\nok\n".utf8)).count, 0)
  }
  func testCarveraDecoderBoundedNoiseRecovery() {
    var decoder = CarveraDecoder()
    var state: UInt64 = 73
    var noise = Data()
    for _ in 0..<100_000 {
      state = state &* 6_364_136_223_846_793_005 &+ 1
      noise.append(UInt8(truncatingIfNeeded: state >> 32))
    }
    _ = decoder.feed(noise)
    XCTAssertTrue(decoder.bufferedCount <= 16_400)
    // Flush a possible partial bounded frame and text before the next report.
    _ = decoder.feed(Data(repeating: 10, count: 20_000))
    XCTAssertEqual(decoder.feed(Data("<Idle|MPos:1,2,3>\n".utf8)).count, 1)
  }
  func testCarveraTimeoutDespiteUnrelatedTraffic() throws {
    let peer = try ControllerTestPeer(usb: false, framed: false, silent: true)
    let failed = DispatchSemaphore(value: 0)
    let monitor = ControllerMonitor { event in
      if case .failed(let message) = event, message.contains("8 seconds") { failed.signal() }
    }
    monitor.connect(peer.endpoint)
    XCTAssertEqual(failed.wait(timeout: .now() + 11), .success)
    monitor.disconnect()
    peer.stop.signal()
    XCTAssertEqual(peer.finished.wait(timeout: .now() + 2), .success)
  }
  func testCarveraUSBReleaseOnDeinitialization() throws {
    let peer = try ControllerTestPeer(usb: true, framed: false, replies: 2)
    let received = DispatchSemaphore(value: 0)
    var monitor: ControllerMonitor? = ControllerMonitor { event in
      if case .status = event { received.signal() }
    }
    weak var previous = monitor
    monitor?.connect(peer.endpoint)
    XCTAssertEqual(received.wait(timeout: .now() + 3), .success)
    monitor = nil
    for _ in 0..<100 where previous != nil { usleep(10_000) }
    XCTAssertTrue(previous == nil)
    previous = nil
    let next = ControllerMonitor { event in
      if case .status = event { received.signal() }
    }
    next.connect(peer.endpoint)
    XCTAssertEqual(received.wait(timeout: .now() + 3), .success)
    next.disconnect()
    peer.stop.signal()
    XCTAssertEqual(peer.finished.wait(timeout: .now() + 2), .success)
    XCTAssertTrue(peer.onlyQueries)
  }
  func testCarveraFragmentedAndCorruptFrames() {
    let frame = CarveraProtocol.frame(type: 0x81, payload: Data("<Idle|MPos:1,2,3|C:2,0,0,1>".utf8))
    var decoder = CarveraDecoder()
    var messages: [CarveraMessage] = []
    for b in frame { messages += decoder.feed(Data([b])) }
    XCTAssertEqual(messages.count, 1)
    if case .status(let s, .makera) = messages.first {
      XCTAssertEqual(s.machine, Position3(1, 2, 3))
    } else {
      XCTAssertTrue(false)
    }
    var broken = frame
    broken[6] ^= 1
    XCTAssertTrue(decoder.feed(broken).isEmpty)
    XCTAssertEqual(decoder.feed(frame + frame).count, 2)
    XCTAssertTrue(
      decoder.feed(CarveraProtocol.frame(type: 0xb3, payload: Data("<Idle|MPos:0,0,0>".utf8)))
        .isEmpty)
  }
  func testCarveraTextFragmentationAndBounds() {
    var decoder = CarveraDecoder()
    XCTAssertTrue(decoder.feed(Data("ec".utf8)).isEmpty)
    XCTAssertEqual(decoder.feed(Data("ho\r\n<Idle|MPos:1,".utf8)).count, 1)
    XCTAssertEqual(decoder.feed(Data("2,3>\n".utf8)).count, 1)
    _ = decoder.feed(Data(repeating: 65, count: 100_000))
    XCTAssertTrue(decoder.bufferedCount <= 16_400)
    _ = decoder.feed(Data([10]))
    XCTAssertEqual(decoder.feed(Data("<Idle|MPos:0,0,0>".utf8)).count, 1)
  }
  func testControllerEndpointValidation() throws {
    try ControllerEndpoint.network(host: "carvera.local", port: 2222).validate()
    try ControllerEndpoint.network(host: "::1", port: 2222).validate()
    #if os(Linux)
      try ControllerEndpoint.usb(path: "/dev/ttyUSB0").validate()
      try ControllerEndpoint.usb(path: "/dev/ttyACM1").validate()
      try ControllerEndpoint.usb(path: "/dev/pts/4").validate()
      XCTAssertThrowsError(try ControllerEndpoint.usb(path: "/dev/cu.usbserial-123").validate())
      XCTAssertThrowsError(try ControllerEndpoint.usb(path: "/dev/ttyUSB0/../sda").validate())
      XCTAssertThrowsError(try ControllerEndpoint.usb(path: "/dev/pts/4/x").validate())
    #else
      try ControllerEndpoint.usb(path: "/dev/cu.usbserial-123").validate()
      XCTAssertThrowsError(try ControllerEndpoint.usb(path: "/dev/ttyUSB0").validate())
      XCTAssertThrowsError(try ControllerEndpoint.usb(path: "/dev/cu.x/../file").validate())
    #endif
    XCTAssertThrowsError(
      try ControllerEndpoint.network(host: "http://machine", port: 2222).validate())
    XCTAssertThrowsError(try ControllerEndpoint.network(host: "", port: 2222).validate())
    XCTAssertThrowsError(try ControllerEndpoint.usb(path: "/tmp/device").validate())
  }
  func testMachineRegistrationAndNCOffsetSeparation() throws {
    var setup = FabricationSetup()
    setup.machine = .air
    var scene = MachineSceneSetup.preset(for: .air)
    scene.bedOrigin = Position3(-300, -200, -130)
    XCTAssertEqual(
      scene.bedPosition(machinePosition: Position3(-290, -180, -100)), Position3(10, 20, 30))
    // Already-offset NC position gets only stock placement, never a second artwork offset.
    setup.origin = Point(3, 3)
    XCTAssertEqual(scene.workToBed(Point(3, 3), z: -0.1, thickness: 1.6), Position3(23, 23, 11.5))
    XCTAssertTrue(scene.fitsStock(setup))
    scene.stockX = 250
    XCTAssertFalse(scene.fitsStock(setup))
    XCTAssertFalse(scene.contains(Position3(301, 50, 30), machine: .air))
    scene.stockX = .nan
    XCTAssertThrowsError(try scene.validate())
  }
  func testMachineSceneRoundTripAndOldProjects() throws {
    var p = Project()
    p.fabrication = FabricationSetup()
    let legacy = try Project.decode(p.encoded())
    XCTAssertTrue(legacy.fabrication?.machineScene == nil)
    var scene = MachineSceneSetup.preset(for: .air)
    scene.stockX = 35
    scene.registeredMachineID = "carvera-air"
    p.fabrication?.machineScene = scene
    let restored = try Project.decode(p.encoded())
    XCTAssertEqual(restored.fabrication?.machineScene, scene)
  }
  func testMachineAlignmentUsesReportedWorkZero() throws {
    let status = try XCTUnwrap(
      CarveraStatus.parse("<Idle|MPos:-260,-150,-80|WPos:10,20,5|C:2,0,0,1|R:0>"))
    var scene = MachineSceneSetup.preset(for: .air)
    scene.bedOrigin = Position3(-300, -200, -100)
    let aligned = try scene.alignedToWorkZero(status, thickness: 1.6)
    XCTAssertEqual(aligned.stockX, 30)
    XCTAssertEqual(aligned.stockY, 30)
    XCTAssertEqual(aligned.stockBaseZ, 13.4, accuracy: 0.00001)
    let rotated = try XCTUnwrap(CarveraStatus.parse("<Idle|MPos:0,0,0|WPos:0,0,0|C:2,0,0,1|R:90>"))
    XCTAssertThrowsError(try scene.alignedToWorkZero(rotated, thickness: 1.6))
  }
  func testCarveraNetworkTextMonitor() throws {
    try exerciseControllerMonitor(framed: false, usb: false)
  }
  func testCarveraNetworkFramedMonitor() throws {
    try exerciseControllerMonitor(framed: true, usb: false)
  }
  func testCarveraUSBMonitor() throws { try exerciseControllerMonitor(framed: false, usb: true) }
  func testCarveraUSBImmediateReconnect() throws {
    let peer = try ControllerTestPeer(usb: true, framed: false, replies: 2)
    defer { peer.stop.signal() }
    let received = DispatchSemaphore(value: 0)
    let monitor = ControllerMonitor { event in
      if case .status = event { received.signal() }
    }
    monitor.connect(peer.endpoint)
    XCTAssertEqual(received.wait(timeout: .now() + 3), .success)
    monitor.connect(peer.endpoint)
    XCTAssertEqual(received.wait(timeout: .now() + 3), .success)
    monitor.disconnect()
    peer.stop.signal()
    XCTAssertEqual(peer.finished.wait(timeout: .now() + 2), .success)
    XCTAssertTrue(peer.onlyQueries)
  }
  func testCarveraReconnectResetsProtocolAndReportsClosure() throws {
    let received = DispatchSemaphore(value: 0)
    let disconnected = DispatchSemaphore(value: 0)
    let failed = DispatchSemaphore(value: 0)
    let result = ControllerTestResult()
    let monitor = ControllerMonitor { event in
      if case .status(let status, let wire) = event {
        result.record(status, wire)
        received.signal()
      }
      if case .disconnected = event { disconnected.signal() }
      if case .failed = event { failed.signal() }
    }
    for framed in [true, false] {
      let peer = try ControllerTestPeer(usb: false, framed: framed)
      monitor.connect(peer.endpoint)
      XCTAssertEqual(received.wait(timeout: .now() + 6), .success)
      XCTAssertEqual(result.snapshot().1, framed ? .makera : .smoothie)
      peer.stop.signal()
      XCTAssertEqual(failed.wait(timeout: .now() + 2), .success)
      monitor.disconnect()
      XCTAssertEqual(disconnected.wait(timeout: .now() + 2), .success)
      XCTAssertEqual(peer.finished.wait(timeout: .now() + 2), .success)
    }
  }
  func exerciseControllerMonitor(framed: Bool, usb: Bool) throws {
    let peer = try ControllerTestPeer(usb: usb, framed: framed)
    defer { peer.stop.signal() }
    let received = DispatchSemaphore(value: 0)
    let disconnected = DispatchSemaphore(value: 0)
    let result = ControllerTestResult()
    let monitor = ControllerMonitor { event in
      if case .status(let status, let wire) = event {
        result.record(status, wire)
        received.signal()
      }
      if case .disconnected = event { disconnected.signal() }
    }
    monitor.connect(peer.endpoint)
    XCTAssertEqual(received.wait(timeout: .now() + 6), .success)
    let snapshot = result.snapshot()
    XCTAssertEqual(snapshot.0?.machine, Position3(10, 20, 30))
    XCTAssertEqual(snapshot.1, framed ? .makera : .smoothie)
    monitor.disconnect()
    XCTAssertEqual(disconnected.wait(timeout: .now() + 2), .success)
    peer.stop.signal()
    XCTAssertEqual(peer.finished.wait(timeout: .now() + 2), .success)
    XCTAssertTrue(peer.onlyQueries)
  }
  func testGerberDimensions() throws {
    let l = try board()
    XCTAssertEqual(l.bounds.width, 20.5, accuracy: 0.001)
    XCTAssertEqual(l.bounds.height, 10.5, accuracy: 0.001)
    XCTAssertTrue(Geometry.contains(Point(5, 5), in: l.contours))
    XCTAssertFalse(Geometry.contains(Point(10, 5), in: l.contours))
  }
  func testGerberClearPolarity() throws {
    let l = try GerberParser.parse(
      "%FSLAX24Y24*%%MOMM*%%ADD10C,4*%%ADD11C,2*%D10*X0Y0D03*%LPC*%D11*X0Y0D03*M02*")
    XCTAssertFalse(Geometry.contains(Point(0, 0), in: l.contours))
    XCTAssertTrue(Geometry.contains(Point(1.5, 0), in: l.contours))
  }
  func testGerberHole() throws {
    let l = try GerberParser.parse("%FSLAX24Y24*%%MOMM*%%ADD10C,4X2*%D10*X0Y0D03*M02*")
    XCTAssertFalse(Geometry.contains(Point(0, 0), in: l.contours))
    XCTAssertEqual(l.area, 3 * .pi, accuracy: 0.03)
  }
  func testGerberInches() throws {
    let l = try GerberParser.parse("%FSLAX24Y24*%%MOIN*%%ADD10C,0.1*%D10*X010000Y010000D03*M02*")
    XCTAssertEqual(l.bounds.center.x, 25.4, accuracy: 0.001)
    XCTAssertEqual(l.bounds.width, 2.54, accuracy: 0.001)
  }
  func testGerberStepRepeat() throws {
    let l = try GerberParser.parse(
      "%FSLAX24Y24*%%MOMM*%%ADD10C,1*%%SRX2Y2I10J20*%D10*X0Y0D03*%SR*%M02*")
    XCTAssertEqual(l.contours.count, 4)
    XCTAssertEqual(l.bounds.width, 11, accuracy: 0.001)
    XCTAssertEqual(l.bounds.height, 21, accuracy: 0.001)
  }
  func testGerberRegion() throws {
    let l = try GerberParser.parse(
      "%FSLAX24Y24*%%MOMM*%G36*X0Y0D02*X100000Y0D01*X100000Y100000D01*X0Y100000D01*X0Y0D01*G37*M02*"
    )
    XCTAssertEqual(l.area, 100, accuracy: 0.001)
  }
  func testGerberArc() throws {
    let l = try GerberParser.parse(
      "%FSLAX24Y24*%%MOMM*%%ADD10C,0.2*%D10*G75*X100000Y0D02*G03X0Y100000I-100000J0D01*M02*")
    XCTAssertEqual(l.follow[0].length, 5 * .pi, accuracy: 0.01)
  }
  func testGerberRejectMacro() {
    XCTAssertThrowsError(try GerberParser.parse("%AMFOO*1,1,1,0,0*%"))
  }
  func testGerberRejectMissingUnits() {
    XCTAssertThrowsError(try GerberParser.parse("%FSLAX24Y24*%%ADD10C,1*%D10*X0Y0D03*M02*"))
  }
  func testGerberRejectTransform() {
    XCTAssertThrowsError(try GerberParser.parse("%MOMM*%%LR90*%"))
  }
  func testNumericInputIgnoresLocale() throws {
    XCTAssertEqual(NumericInput.parse("-0.08"), -0.08)
    XCTAssertEqual(NumericInput.parse("-0,08"), -0.08)
    XCTAssertEqual(NumericInput.parse(" 1.6 "), 1.6)
    XCTAssertEqual(NumericInput.parse("12000"), 12000)
    for bad in ["1.000,5", "1,000.5", "nan", "inf", "", "0x10", "1.2.3", "-"] {
      XCTAssertTrue(NumericInput.parse(bad) == nil)
    }
    let decimal = try DecimalInputStyle.Strategy().parse("-0.08")
    XCTAssertEqual(decimal, -0.08)
    XCTAssertEqual(DecimalInputStyle(maximumFractionDigits: 4).format(-0.08), "-0.08")
    XCTAssertEqual(DecimalInputStyle(maximumFractionDigits: 3).format(12), "12")
    XCTAssertEqual(DecimalInputStyle(maximumFractionDigits: 3).format(-0.0001), "0")
    let rpm = try IntegerInputStyle.Strategy().parse("12000")
    XCTAssertEqual(rpm, 12000)
    XCTAssertThrowsError(try IntegerInputStyle.Strategy().parse("1.5"))
    XCTAssertEqual(NumericInput.list("2,0.8,0.3"), [2, 0.8, 0.3])
    XCTAssertEqual(NumericInput.list("2; 0,8; 0,3"), [2, 0.8, 0.3])
    XCTAssertTrue(NumericInput.list("2,,0.3") == nil)
  }
  func testBottomAuxiliaryLayersAreNotCopper() throws {
    var layer = try board()
    for name in [
      "silkscreen_bottom.gbo", "soldermask_bottom.gbs", "Gerber_BottomSilkscreenLayer.GBO",
      "Gerber_BottomSolderMaskLayer.GBS", "board-B_Paste.gbp",
    ] {
      layer.name = name
      let role = PCBRole.inferred(for: layer)
      XCTAssertTrue(role != .bottomCopper && role != .topCopper)
      XCTAssertTrue([.bottomMask, .silkscreen].contains(role))
    }
    for name in ["copper_bottom.gbl", "board-B_Cu.gbr", "Gerber_BottomLayer.GBL"] {
      layer.name = name
      XCTAssertEqual(PCBRole.inferred(for: layer), .bottomCopper)
    }
  }
  func testUndoCoalescingMergesOneFieldEdit() {
    var c = UndoCoalescing()
    XCTAssertTrue(c.needsCheckpoint(for: nil, hasHistory: true))
    XCTAssertTrue(c.needsCheckpoint(for: "name A", hasHistory: true))
    XCTAssertFalse(c.needsCheckpoint(for: "name A", hasHistory: true))
    XCTAssertFalse(c.needsCheckpoint(for: "name A", hasHistory: true))
    XCTAssertTrue(c.needsCheckpoint(for: "name B", hasHistory: true))
    XCTAssertTrue(c.needsCheckpoint(for: nil, hasHistory: true))
    XCTAssertTrue(c.needsCheckpoint(for: "name B", hasHistory: true))
    c.reset()
    XCTAssertTrue(c.needsCheckpoint(for: "name B", hasHistory: true))
    XCTAssertTrue(c.needsCheckpoint(for: "name B", hasHistory: false))
  }
  func testBoardRolesFromKiCadProtelAndEasyEDANames() {
    let cases: [(String, LayerKind, PCBRole)] = [
      ("sensor-F.Cu.gtl", .copper, .topCopper), ("sensor-B.Cu.gbl", .copper, .bottomCopper),
      ("sensor-F_Cu.gbr", .copper, .topCopper), ("sensor-B_Cu.gbr", .copper, .bottomCopper),
      ("sensor-In1_Cu.gbr", .copper, .auxiliary), ("sensor-In2.Cu.g2", .copper, .auxiliary),
      ("sensor-Edge.Cuts.gm1", .copper, .outline), ("sensor-Edge_Cuts.gbr", .copper, .outline),
      ("sensor-F.Mask.gts", .copper, .topMask), ("sensor-B_Mask.gbr", .copper, .bottomMask),
      ("sensor-F.SilkS.gto", .copper, .silkscreen), ("sensor-B_Silkscreen.gbr", .copper, .silkscreen),
      ("sensor-F.Paste.gtp", .copper, .silkscreen), ("sensor-B_Paste.gbr", .copper, .silkscreen),
      ("sensor-PTH.drl", .drill, .drills), ("sensor-NPTH.drl", .drill, .drills),
      ("sensor.gtl", .copper, .topCopper), ("sensor.gbl", .copper, .bottomCopper),
      ("sensor.gts", .copper, .topMask), ("sensor.gbs", .copper, .bottomMask),
      ("sensor.gto", .copper, .silkscreen), ("sensor.gbo", .copper, .silkscreen),
      ("sensor.gko", .copper, .outline), ("sensor.g1", .copper, .auxiliary),
      ("Gerber_TopLayer.GTL", .copper, .topCopper), ("Gerber_BottomLayer.GBL", .copper, .bottomCopper),
      ("Gerber_TopSolderMaskLayer.GTS", .copper, .topMask),
      ("Gerber_BottomSolderMaskLayer.GBS", .copper, .bottomMask),
      ("Gerber_TopSilkscreenLayer.GTO", .copper, .silkscreen),
      ("Gerber_TopPasteMaskLayer.GTP", .copper, .silkscreen),
      ("Gerber_BoardOutlineLayer.GKO", .copper, .outline),
      ("Drill_PTH_Through.DRL", .drill, .drills), ("Drill_NPTH_Through.DRL", .drill, .drills),
    ]
    for (name, kind, role) in cases {
      XCTAssertEqual(PCBRole.inferred(for: Layer(name: name, kind: kind)), role)
    }
    // An unlabelled Gerber keeps the old behaviour; an explicit role still wins.
    XCTAssertEqual(PCBRole.inferred(for: Layer(name: "sensor.gbr", kind: .copper)), .topCopper)
    var forced = Layer(name: "sensor-F_Cu.gbr", kind: .copper)
    forced.pcbRole = .silkscreen
    XCTAssertEqual(PCBRole.inferred(for: forced), .silkscreen)
  }
  func testBoardPlatingFromNamesAndX2() throws {
    func plating(_ name: String) -> Bool? {
      PCBRole.inferredPlating(for: Layer(name: name, kind: .drill))
    }
    XCTAssertEqual(plating("sensor-PTH.drl"), true)
    XCTAssertEqual(plating("sensor-NPTH.drl"), false)
    XCTAssertEqual(plating("Drill_PTH_Through.DRL"), true)
    XCTAssertEqual(plating("Drill_NPTH_Through.DRL"), false)
    XCTAssertTrue(plating("sensor.drl") == nil)
    XCTAssertTrue(plating("depth.drl") == nil)
    XCTAssertTrue(PCBRole.inferredPlating(for: Layer(name: "sensor-F_Cu.gbr", kind: .copper)) == nil)
    let nonPlated = try ExcellonParser.parse(kicadDrill("NonPlated,1,2,NPTH", "T1C3.200", "T1\nX5.0Y5.0"), name: "mount.drl")
    XCTAssertEqual(PCBRole.inferredPlating(for: nonPlated), false)
    let imported = FileManager.default.temporaryDirectory.appendingPathComponent("cupria-plated-\(UUID()).drl")
    defer { try? FileManager.default.removeItem(at: imported) }
    try kicadDrill("Plated,1,2,PTH", "T1C0.800", "T1\nX5.0Y5.0").write(to: imported, atomically: true, encoding: .utf8)
    let layer = try Importer.load(imported)
    XCTAssertEqual(layer.plated, true)
  }
  func kicadDrill(_ function: String, _ tools: String, _ hits: String) -> String {
    "M48\n; DRILL file {KiCad 8.0.4} date 2026-10-01T12:00:00+0200\n"
      + "; FORMAT={-:-/ absolute / metric / decimal}\n"
      + "; #@! TF.CreationDate,2026-10-01T12:00:00+02:00\n"
      + "; #@! TF.GenerationSoftware,Kicad,Pcbnew,8.0.4\n; #@! TF.FileFunction,\(function)\n"
      + "FMAT,2\nMETRIC\n\(tools)\n%\nG90\nG05\n\(hits)\nT0\nM30\n"
  }
  func kicadJob(thickness: Double = 1.6, layers: Int = 2) -> String {
    """
    {"Header":{"GenerationSoftware":{"Vendor":"KiCad","Application":"Pcbnew","Version":"8.0.4"},"CreationDate":"2026-10-01T12:00:00+02:00"},
     "GeneralSpecs":{"ProjectId":{"Name":"my%20sensor","GUID":"73656e73","Revision":"rev1"},"Size":{"X":20.0,"Y":15.0},"LayerNumber":\(layers),"BoardThickness":\(thickness),"Finish":"None"},
     "FilesAttributes":[{"Path":"my sensor-F_Cu.gbr","FileFunction":"Copper,L1,Top","FilePolarity":"Positive"},
       {"Path":"my sensor-B_Cu.gbr","FileFunction":"Copper,L2,Bot","FilePolarity":"Positive"}]}
    """
  }
  func testBoardSetClassifierKiCad8SetWithJobAndIgnoredFiles() throws {
    let files = [
      BoardFile(name: "sensor-F_Cu.gbr", text: kicadGerber("Copper,L1,Top", comment: true)),
      BoardFile(name: "sensor-B_Cu.gbr", text: kicadGerber("Copper,L2,Bot", comment: true)),
      BoardFile(name: "sensor-In1_Cu.gbr", text: kicadGerber("Copper,L2,Inr", comment: true)),
      BoardFile(name: "sensor-Edge_Cuts.gbr", text: kicadGerber("Profile,NP", comment: true)),
      BoardFile(name: "sensor-F_Mask.gbr", text: kicadGerber("Soldermask,Top", comment: true)),
      BoardFile(name: "sensor-B_Mask.gbr", text: kicadGerber("Soldermask,Bot", comment: true)),
      BoardFile(name: "sensor-F_Silkscreen.gbr", text: kicadGerber("Legend,Top", comment: true)),
      BoardFile(name: "sensor-F_Paste.gbr", text: kicadGerber("Paste,Top")),
      BoardFile(name: "sensor-F_Fab.gbr", text: kicadGerber("Other,Comment")),
      BoardFile(name: "sensor-PTH.drl", text: kicadDrill("Plated,1,2,PTH", "T1C0.8", "T1\nX5.0Y5.0")),
      BoardFile(name: "sensor-NPTH.drl", text: kicadDrill("NonPlated,1,2,NPTH", "T1C3.2", "T1\nX5.0Y5.0")),
      BoardFile(name: "sensor-PTH-drl_map.gbr", text: kicadGerber("Other,Comment")),
      BoardFile(name: "sensor-top.pos", text: "### Module positions - created on 2026-10-01 ###\n"),
      BoardFile(name: "sensor.rpt", text: "** Drill report **\n"),
      BoardFile(name: "sensor.d356", text: "P  VERSION 1\n"),
      BoardFile(name: "sensor-job.gbrjob", text: kicadJob()),
    ]
    let c = BoardSetClassifier.classify(files)
    func entry(_ name: String) -> (name: String, role: PCBRole, plated: Bool?, side: BoardSide?)? {
      c.entries.first { $0.name == name }
    }
    XCTAssertEqual(c.entries.count, 10)
    XCTAssertEqual(entry("sensor-F_Cu.gbr")?.role, .topCopper)
    XCTAssertEqual(entry("sensor-F_Cu.gbr")?.side, .top)
    XCTAssertEqual(entry("sensor-B_Cu.gbr")?.role, .bottomCopper)
    XCTAssertEqual(entry("sensor-B_Cu.gbr")?.side, .bottom)
    XCTAssertEqual(entry("sensor-In1_Cu.gbr")?.role, .auxiliary)
    XCTAssertEqual(entry("sensor-Edge_Cuts.gbr")?.role, .outline)
    XCTAssertEqual(entry("sensor-F_Mask.gbr")?.role, .topMask)
    XCTAssertEqual(entry("sensor-B_Mask.gbr")?.role, .bottomMask)
    XCTAssertEqual(entry("sensor-F_Silkscreen.gbr")?.role, .silkscreen)
    XCTAssertEqual(entry("sensor-F_Paste.gbr")?.role, .silkscreen)
    XCTAssertEqual(entry("sensor-PTH.drl")?.role, .drills)
    XCTAssertEqual(entry("sensor-PTH.drl")?.plated, true)
    XCTAssertEqual(entry("sensor-NPTH.drl")?.plated, false)
    XCTAssertTrue(entry("sensor-F_Cu.gbr")?.plated == nil)
    XCTAssertEqual(
      Set(c.board.ignoredFiles),
      ["sensor-F_Fab.gbr", "sensor-PTH-drl_map.gbr", "sensor-top.pos", "sensor.rpt", "sensor.d356"])
    XCTAssertEqual(c.board.name, "my sensor")
    XCTAssertEqual(c.board.producer, "KiCad 8")
    XCTAssertEqual(c.board.thickness, 1.6)
    XCTAssertEqual(c.board.size, Point(20, 15))
    XCTAssertEqual(c.board.layerCount, 2)
    XCTAssertEqual(c.board.copperSide, .top)
  }
  func testBoardSetClassifierUsesJobFileFunctionAndNamesWithoutX2() throws {
    // Neither the files nor their names say much; the .gbrjob does, and the project prefix names the board.
    let plain = "%FSLAX24Y24*%\n%MOMM*%\n%ADD10C,0.5*%\nD10*X0Y0D02*X10000Y0D01*M02*\n"
    let c = BoardSetClassifier.classify([
      BoardFile(name: "my sensor-F_Cu.gbr", text: plain),
      BoardFile(name: "my sensor-B_Cu.gbr", text: plain),
      BoardFile(name: "layer7.gbr", text: plain),
      BoardFile(name: "my sensor-job.gbrjob", text: kicadJob(thickness: 1.0)),
    ])
    XCTAssertEqual(c.entries.map(\.role), [.topCopper, .bottomCopper])
    XCTAssertEqual(c.board.ignoredFiles, ["layer7.gbr"])
    XCTAssertEqual(c.board.thickness, 1.0)
    // Only a bottom layer: that is the side to machine.
    let bottom = BoardSetClassifier.classify([
      BoardFile(name: "proj-B_Cu.gbr", text: plain),
      BoardFile(name: "proj-Edge_Cuts.gbr", text: plain),
    ])
    XCTAssertEqual(bottom.board.copperSide, .bottom)
    XCTAssertEqual(bottom.board.name, "proj")
    XCTAssertTrue(bottom.board.producer == "KiCad")
    XCTAssertTrue(bottom.board.thickness == nil)
  }
  func testBoardSetClassifierProtelAndEasyEDASets() throws {
    let plain = "%FSLAX24Y24*%\n%MOMM*%\n%ADD10C,0.5*%\nD10*X0Y0D02*X10000Y0D01*M02*\n"
    let drill = kicadDrill("Plated,1,2,PTH", "T1C0.8", "T1\nX5.0Y5.0").replacingOccurrences(of: "TF", with: "XX")
    let protel = BoardSetClassifier.classify([
      BoardFile(name: "board.GTL", text: plain), BoardFile(name: "board.GBL", text: plain),
      BoardFile(name: "board.GTS", text: plain), BoardFile(name: "board.GTO", text: plain),
      BoardFile(name: "board.GKO", text: plain), BoardFile(name: "board.TXT", text: drill),
      BoardFile(name: "notes.pdf", text: "%PDF"),
    ])
    XCTAssertEqual(
      protel.entries.map(\.role),
      [.topCopper, .bottomCopper, .topMask, .silkscreen, .outline, .drills])
    XCTAssertEqual(protel.board.name, "board")
    XCTAssertEqual(protel.board.ignoredFiles, ["notes.pdf"])
    let easy = BoardSetClassifier.classify([
      BoardFile(name: "Gerber_TopLayer.GTL", text: plain),
      BoardFile(name: "Gerber_BottomLayer.GBL", text: plain),
      BoardFile(name: "Gerber_TopSolderMaskLayer.GTS", text: plain),
      BoardFile(name: "Gerber_BoardOutlineLayer.GKO", text: plain),
      BoardFile(name: "Drill_PTH_Through.DRL", text: drill),
      BoardFile(name: "Drill_NPTH_Through.DRL", text: drill),
    ])
    XCTAssertEqual(
      easy.entries.map(\.role), [.topCopper, .bottomCopper, .topMask, .outline, .drills, .drills])
    XCTAssertEqual(easy.entries.map(\.plated), [nil, nil, nil, nil, true, false])
    XCTAssertEqual(easy.board.producer, "EasyEDA")
    XCTAssertEqual(easy.board.name, "Board")
  }
  func testBoardGbrjobIsToleratedWhenMalformed() {
    let plain = "%FSLAX24Y24*%\n%MOMM*%\n%ADD10C,0.5*%\nD10*X0Y0D02*X10000Y0D01*M02*\n"
    let c = BoardSetClassifier.classify([
      BoardFile(name: "p-F_Cu.gbr", text: plain), BoardFile(name: "p-job.gbrjob", text: "{ not json"),
    ])
    XCTAssertEqual(c.entries.count, 1)
    XCTAssertTrue(c.board.thickness == nil)
    let silly = BoardSetClassifier.classify([
      BoardFile(name: "p-F_Cu.gbr", text: plain),
      BoardFile(name: "p-job.gbrjob", text: "{\"GeneralSpecs\":{\"BoardThickness\":-4,\"Size\":{\"X\":0,\"Y\":3}}}"),
    ])
    XCTAssertTrue(silly.board.thickness == nil)
    XCTAssertTrue(silly.board.size == nil)
  }
  func testBoardSummaryGroupsHolesAndListsLayers() throws {
    var pth = try ExcellonParser.parse(
      kicadDrill(
        "Plated,1,2,PTH", "T1C0.800\nT2C1.000",
        "T1\nX5.0Y5.0\nX7.0Y5.0\nT2\nX10.0Y5.0\nX12.0Y9.0G85X14.0Y9.0"), name: "PTH")
    pth.plated = true
    let npth = try ExcellonParser.parse(
      kicadDrill("NonPlated,1,2,NPTH", "T1C0.800", "T1\nX2.0Y2.0"), name: "NPTH")
    var p = Project()
    p.layers = [
      try GerberParser.parse(kicadGerber("Copper,L1,Top"), name: "F.Cu"),
      try GerberParser.parse(kicadGerber("Soldermask,Top"), name: "F.Mask"),
      try GerberParser.parse(gerber, name: "Edge.Cuts"), pth, npth,
    ]
    XCTAssertTrue(BoardSummary.make(p) == nil)
    p.board = BoardInfo(name: "sensor", thickness: 1.6, ignoredFiles: ["a.pos"])
    let s = try XCTUnwrap(BoardSummary.make(p))
    XCTAssertEqual(s.name, "sensor")
    XCTAssertEqual(s.thickness, 1.6)
    XCTAssertEqual(s.copperSide, .top)
    XCTAssertEqual(s.layers.map(\.role), [.topCopper, .topMask, .outline, .drills, .drills])
    XCTAssertEqual(s.layers.map(\.source), ["Gerber X2", "Gerber X2", "file name", "Gerber X2", "Gerber X2"])
    XCTAssertTrue(s.hasMask)
    XCTAssertEqual(s.ignoredFiles, ["a.pos"])
    // Ø0.8 appears plated (2 holes) and non-plated (1); Ø1.0 plated with 1 hole and 1 slot.
    XCTAssertEqual(s.holes.map(\.diameter), [0.8, 0.8, 1.0])
    XCTAssertEqual(s.holes.map(\.plated), [true, false, true])
    XCTAssertEqual(s.holes.map(\.count), [2, 1, 1])
    XCTAssertEqual(s.holes.map(\.slots), [0, 0, 1])
    let outline = try XCTUnwrap(s.size)
    XCTAssertGreaterThan(outline.x, 0)
    p.layers[0].pcbRole = .bottomCopper
    let manual = try XCTUnwrap(BoardSummary.make(p))
    XCTAssertEqual(manual.layers[0].source, "set manually")
    p.board?.size = Point(20, 15)
    XCTAssertEqual(BoardSummary.make(p)?.size, Point(20, 15))
  }
  func testOldProjectsDecodeWithoutBoardInfo() throws {
    var p = Project()
    p.layers = [try GerberParser.parse(gerber, name: "board.gbr")]
    let encoded = try p.encoded()
    var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    XCTAssertTrue(json["board"] == nil)
    var layers = try XCTUnwrap(json["layers"] as? [[String: Any]])
    XCTAssertTrue(layers[0]["plated"] == nil)
    layers[0].removeValue(forKey: "pcbRole")
    json["layers"] = layers
    let old = try Project.decode(JSONSerialization.data(withJSONObject: json))
    XCTAssertTrue(old.board == nil)
    XCTAssertTrue(old.layers[0].plated == nil)
    p.board = BoardInfo(name: "x", producer: "KiCad 8", copperSide: .bottom, thickness: 1.6, size: Point(20, 15), layerCount: 2, ignoredFiles: ["a.pos"])
    p.layers[0].plated = false
    let round = try Project.decode(p.encoded())
    XCTAssertEqual(round.board, p.board)
    XCTAssertEqual(round.layers[0].plated, false)
  }
  func kicadFixtureFolder() throws -> URL {
    var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    for _ in 0..<5 {
      let candidate = directory.appendingPathComponent("Fixtures/kicad-board")
      if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
      directory = directory.deletingLastPathComponent()
    }
    throw AssertionFailureMessage.missingFixture
  }
  enum AssertionFailureMessage: Error { case missingFixture, zipFailed }
  func scratchFolder() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cupria-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }
  func copyKiCadFixture(to folder: URL) throws {
    let source = try kicadFixtureFolder()
    for name in try FileManager.default.contentsOfDirectory(atPath: source.path) {
      try FileManager.default.copyItem(at: source.appendingPathComponent(name), to: folder.appendingPathComponent(name))
    }
  }
  func unpackedBoardFolders() -> Set<String> {
    Set(((try? FileManager.default.contentsOfDirectory(atPath: NSTemporaryDirectory())) ?? []).filter { $0.hasPrefix("cupria-board-") })
  }
  func expectKiCadFixtureBoard(_ set: BoardImport, name: String = "kicad-board") throws {
    XCTAssertEqual(set.layers.map(\.name), ["F.Cu", "Edge.Cuts", "PTH", "NPTH", "F.Mask", "F.Silkscreen"])
    XCTAssertEqual(
      set.layers.map { PCBRole.inferred(for: $0) },
      [.topCopper, .outline, .drills, .drills, .topMask, .silkscreen])
    XCTAssertEqual(set.layers.map(\.plated), [nil, nil, true, false, nil, nil])
    XCTAssertEqual(set.layers[2].drills.count, 4)
    XCTAssertEqual(set.layers[2].drills.filter { $0.end != nil }.count, 1)
    XCTAssertEqual(set.board.name, name)
    XCTAssertEqual(set.board.producer, "KiCad 8")
    XCTAssertEqual(set.board.thickness, 1.6)
    XCTAssertEqual(set.board.size, Point(20.05, 15.05))
    XCTAssertEqual(set.board.layerCount, 2)
    XCTAssertEqual(set.board.copperSide, .top)
    XCTAssertEqual(Set(set.board.ignoredFiles), ["kicad-board-PTH-drl_map.gbr", "kicad-board-top.pos"])
  }
  func testBoardImportFromKiCadFolder() throws {
    let set = try BoardSetImporter.load([try kicadFixtureFolder()])
    try expectKiCadFixtureBoard(set)
    var project = Project()
    project.layers = set.layers
    project.board = set.board
    let summary = try XCTUnwrap(BoardSummary.make(project))
    XCTAssertTrue(summary.hasMask)
    XCTAssertEqual(summary.holes.map(\.diameter), [0.8, 1.0, 3.2])
    XCTAssertEqual(summary.holes.map(\.plated), [true, true, false])
    XCTAssertEqual(summary.holes.map(\.count), [2, 1, 1])
    XCTAssertEqual(summary.holes.map(\.slots), [0, 1, 0])
    XCTAssertEqual(summary.layers.map(\.source), ["Gerber X2", "Gerber X2", "Gerber X2", "Gerber X2", "Gerber X2", "Gerber X2"])
    let isSet = BoardSetImporter.isBoardSet([try kicadFixtureFolder()])
    XCTAssertTrue(isSet)
  }
  func testBoardImportFromZipUnpacksAndCleansUp() throws {
    let scratch = try scratchFolder()
    defer { try? FileManager.default.removeItem(at: scratch) }
    let folder = scratch.appendingPathComponent("fab")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try copyKiCadFixture(to: folder)
    // Resource forks and a stray link, as macOS zips carry them, must not matter.
    try FileManager.default.createDirectory(at: folder.appendingPathComponent("__MACOSX"), withIntermediateDirectories: true)
    try "x".write(to: folder.appendingPathComponent("__MACOSX/._kicad-board-F_Cu.gbr"), atomically: true, encoding: .utf8)
    let zip = scratch.appendingPathComponent("my-fab.zip")
    // Info-ZIP `zip` exists on macOS and Linux; run inside the folder so entries carry no parent.
    let zipper = Process()
    zipper.executableURL = URL(
      fileURLWithPath: ["/usr/bin/zip", "/bin/zip"].first {
        FileManager.default.isExecutableFile(atPath: $0)
      } ?? "/usr/bin/zip")
    zipper.currentDirectoryURL = folder
    zipper.arguments = ["-q", "-r", zip.path, "."]
    try zipper.run()
    zipper.waitUntilExit()
    XCTAssertEqual(zipper.terminationStatus, 0)
    let before = unpackedBoardFolders()
    let set = try BoardSetImporter.load([zip])
    try expectKiCadFixtureBoard(set)
    XCTAssertEqual(unpackedBoardFolders(), before)
    XCTAssertTrue(BoardSetImporter.isBoardSet([zip]))
  }
  func testBoardImportRejectsZipEntriesOutsideTheirFolder() throws {
    let scratch = try scratchFolder()
    defer { try? FileManager.default.removeItem(at: scratch) }
    // A minimal stored zip with one empty entry named "../evil.gbr".
    func le(_ v: Int, _ bytes: Int) -> [UInt8] { (0..<bytes).map { UInt8((v >> (8 * $0)) & 0xff) } }
    let name: [UInt8] = Array("../evil.gbr".utf8)
    let signature: [UInt8] = [0x50, 0x4b]
    var zip: [UInt8] = signature + [0x03, 0x04]
    for (value, bytes) in [(20, 2), (0, 2), (0, 2), (0, 2), (0x21, 2), (0, 4), (0, 4), (0, 4), (name.count, 2), (0, 2)] {
      zip += le(value, bytes)
    }
    zip += name
    let central = zip.count
    zip += signature + [0x01, 0x02]
    for (value, bytes) in [
      (20, 2), (20, 2), (0, 2), (0, 2), (0, 2), (0x21, 2), (0, 4), (0, 4), (0, 4), (name.count, 2),
      (0, 2), (0, 2), (0, 2), (0, 2), (0, 4), (0, 4),
    ] {
      zip += le(value, bytes)
    }
    zip += name
    let size = zip.count - central
    zip += signature + [0x05, 0x06]
    for (value, bytes) in [(0, 2), (0, 2), (1, 2), (1, 2), (size, 4), (central, 4), (0, 2)] {
      zip += le(value, bytes)
    }
    let url = scratch.appendingPathComponent("evil.zip")
    try Data(zip).write(to: url)
    let before = unpackedBoardFolders()
    var message = ""
    do { _ = try BoardSetImporter.load([url]) } catch { message = error.localizedDescription }
    XCTAssertTrue(message.contains("outside its folder"))
    XCTAssertEqual(unpackedBoardFolders(), before)
    XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.deletingLastPathComponent().appendingPathComponent("evil.gbr").path))
    let notAZip = scratch.appendingPathComponent("broken.zip")
    try Data("not a zip".utf8).write(to: notAZip)
    XCTAssertThrowsError(try BoardSetImporter.load([notAZip]))
    let empty = scratch.appendingPathComponent("empty")
    try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
    XCTAssertThrowsError(try BoardSetImporter.load([empty]))
  }
  func testBoardImportFromSeveralFiles() throws {
    let folder = try kicadFixtureFolder()
    let urls = ["F_Cu.gbr", "Edge_Cuts.gbr", "PTH.drl", "NPTH.drl", "job.gbrjob"].map {
      folder.appendingPathComponent("kicad-board-" + $0)
    }
    XCTAssertTrue(BoardSetImporter.isBoardSet(urls))
    let set = try BoardSetImporter.load(urls)
    XCTAssertEqual(set.layers.map(\.name), ["F.Cu", "Edge.Cuts", "PTH", "NPTH"])
    XCTAssertEqual(set.board.thickness, 1.6)
    XCTAssertEqual(set.board.name, "kicad-board")
    XCTAssertTrue(set.board.ignoredFiles.isEmpty)
    // Two unrelated Gerbers, a lone file or other formats are not a board.
    let scratch = try scratchFolder()
    defer { try? FileManager.default.removeItem(at: scratch) }
    let a = scratch.appendingPathComponent("a.gbr")
    let b = scratch.appendingPathComponent("b.gbr")
    try gerber.write(to: a, atomically: true, encoding: .utf8)
    try gerber.write(to: b, atomically: true, encoding: .utf8)
    XCTAssertFalse(BoardSetImporter.isBoardSet([a, b]))
    XCTAssertFalse(BoardSetImporter.isBoardSet([urls[0]]))
    XCTAssertFalse(BoardSetImporter.isBoardSet([urls[0], scratch.appendingPathComponent("art.svg")]))
  }
  func testBoardImportSkipsAnUnsupportedSilkscreenButNotCopper() throws {
    let scratch = try scratchFolder()
    defer { try? FileManager.default.removeItem(at: scratch) }
    try copyKiCadFixture(to: scratch)
    let unsupported = kicadGerber("Legend,Top", comment: true)
      .replacingOccurrences(of: "%ADD10C,0.500*%", with: "%ADD10T,0.500*%")
      .replacingOccurrences(of: "%ADD11C,2.000*%", with: "")
    let silk = scratch.appendingPathComponent("kicad-board-F_Silkscreen.gbr")
    try unsupported.write(to: silk, atomically: true, encoding: .utf8)
    XCTAssertThrowsError(try Importer.load(silk))
    let set = try BoardSetImporter.load([scratch])
    XCTAssertEqual(set.layers.map(\.name), ["F.Cu", "Edge.Cuts", "PTH", "NPTH", "F.Mask"])
    XCTAssertEqual(set.board.ignoredFiles.filter { $0.hasPrefix("kicad-board-F_Silkscreen.gbr (not imported") }.count, 1)
    XCTAssertTrue(set.board.ignoredFiles.contains("kicad-board-top.pos"))
    // A failing copper layer is a real error.
    try "%FSLAX46Y46*%\nnot a gerber".write(
      to: scratch.appendingPathComponent("kicad-board-F_Cu.gbr"), atomically: true, encoding: .utf8)
    XCTAssertThrowsError(try BoardSetImporter.load([scratch]))
  }
  func testEmptyKiCadFilesDoNotStopABoardImport() throws {
    let scratch = try scratchFolder()
    defer { try? FileManager.default.removeItem(at: scratch) }
    try copyKiCadFixture(to: scratch)
    func write(_ text: String, _ name: String) throws {
      try text.write(to: scratch.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    // As KiCad 10 writes them for a single-sided board without unplated holes.
    let copper =
      "%TF.FileFunction,Copper,L2,Bot*%\n%FSLAX46Y46*%\nG04 Created by KiCad (X Y)*\n%MOMM*%\n%LPD*%\nG01*\nG04 APERTURE LIST*\nM02*\n"
    let holes =
      "M48\n; DRILL file\n; #@! TF.FileFunction,NonPlated,1,2,NPTH\nFMAT,2\nMETRIC\n%\nG90\nG05\nM30\n"
    try write(copper, "kicad-board-B_Cu.gbr")
    try write(holes, "kicad-board-NPTH.drl")
    let set = try BoardSetImporter.load([scratch])
    XCTAssertEqual(set.layers.map(\.name), ["F.Cu", "Edge.Cuts", "PTH", "F.Mask", "F.Silkscreen"])
    XCTAssertEqual(set.board.copperSide, .top)
    XCTAssertEqual(set.fileNames[set.layers[0].id], "kicad-board-F_Cu.gbr")
    XCTAssertTrue(set.board.ignoredFiles.contains("kicad-board-B_Cu.gbr (empty)"))
    XCTAssertTrue(set.board.ignoredFiles.contains("kicad-board-NPTH.drl (empty)"))
    // Cut off before the end, or with coordinates that give no copper: still an error.
    try write(copper.replacingOccurrences(of: "M02*\n", with: ""), "kicad-board-B_Cu.gbr")
    XCTAssertThrowsError(try BoardSetImporter.load([scratch]))
    try write(copper.replacingOccurrences(of: "M02*", with: "X0Y0D02*\nM02*"), "kicad-board-B_Cu.gbr")
    XCTAssertThrowsError(try BoardSetImporter.load([scratch]))
    try write(copper, "kicad-board-B_Cu.gbr")
    try write(holes.replacingOccurrences(of: "M30\n", with: ""), "kicad-board-NPTH.drl")
    XCTAssertThrowsError(try BoardSetImporter.load([scratch]))
  }
  func testBoardPreparationSharedByAppAndTool() throws {
    var p = Project()
    p.layers = [try board()]
    p.adopt(BoardInfo(name: "sensor", thickness: 1.0))
    XCTAssertEqual(p.title, "sensor")
    XCTAssertTrue(p.fabrication == nil)
    var ready = p.readyForPlanning()
    XCTAssertEqual(ready.fabrication?.thickness, 1.0)
    // A measured thickness stays; importing another board into a set-up project replaces it.
    ready.fabrication?.thickness = 0.95
    XCTAssertEqual(ready.readyForPlanning().fabrication?.thickness, 0.95)
    ready.adopt(BoardInfo(name: "other", thickness: 0.8))
    XCTAssertEqual(ready.title, "sensor")
    XCTAssertEqual(ready.fabrication?.thickness, 0.8)
    let machined = ready.machinedLayers
    ready.fabrication?.placeArtwork(machined)
    XCTAssertEqual(ready.fabrication!.origin, AirRecipe.apply(to: ready).fabrication!.origin)
    XCTAssertEqual(ready.fabrication!.origin.x + p.layers[0].bounds.minX, 3, accuracy: 1e-9)
  }
  func testIsolationReportsIslandsTheCutterCannotSeparate() throws {
    func square(_ x: Double) -> Contour { Bounds(minX: x, minY: 0, maxX: x + 1, maxY: 1).polygon }
    // Gaps of 0.2, 0.25 and 1 mm.
    let copper = Layer(
      name: "F.Cu", kind: .copper, contours: [square(0), square(1.2), square(2.45), square(4.45)])
    let joined = try [0.1, 0.2, 0.22, 0.3].map { try CAM.unseparatedIslands(copper, diameter: $0) }
    XCTAssertEqual(joined, [0, 0, 1, 2])
    let gaps = try CAM.narrowGaps(copper, diameter: 0.22)
    XCTAssertEqual(gaps.count, 1)
    XCTAssertEqual(Geometry.bounds(gaps).center.x, 1.1, accuracy: 0.01)
    XCTAssertEqual(Geometry.bounds(gaps).width, 0.2, accuracy: 0.01)
    let both = try CAM.narrowGaps(copper, diameter: 0.3)
    XCTAssertEqual(both.count, 2)
    // A notch in one island is no gap between two.
    let notched = Layer(
      name: "F.Cu", kind: .copper,
      contours: [
        Contour([
          Point(0, 0), Point(3, 0), Point(3, 2), Point(1.6, 2), Point(1.6, 1), Point(1.4, 1),
          Point(1.4, 2), Point(0, 2),
        ])
      ])
    let none = try CAM.narrowGaps(notched, diameter: 0.3)
    XCTAssertEqual(none.count, 0)
  }
  // MARK: cupria-cli. `scripts/check-local.sh` builds it and names it in CUPRIA_CLI.
  func cupria(_ arguments: [String]) throws -> (status: Int32, output: String, messages: String) {
    guard let path = ProcessInfo.processInfo.environment["CUPRIA_CLI"] else {
      throw XCTSkip("CUPRIA_CLI does not name a cupria-cli build; run scripts/check-local.sh.")
    }
    let scratch = try scratchFolder()
    defer { try? FileManager.default.removeItem(at: scratch) }
    // Files rather than pipes: neither stream can fill up and block the tool.
    let files = ["out", "err"].map { scratch.appendingPathComponent($0) }
    for file in files { try Data().write(to: file) }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.standardOutput = try FileHandle(forWritingTo: files[0])
    process.standardError = try FileHandle(forWritingTo: files[1])
    try process.run()
    process.waitUntilExit()
    return (
      process.terminationStatus, try String(contentsOf: files[0], encoding: .utf8),
      try String(contentsOf: files[1], encoding: .utf8)
    )
  }
  func ledBadgeFolder() throws -> URL {
    var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    for _ in 0..<5 {
      let candidate = directory.appendingPathComponent("examples/kicad-led-badge")
      if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
      directory = directory.deletingLastPathComponent()
    }
    throw AssertionFailureMessage.missingFixture
  }
  func json(_ text: String) throws -> [String: Any] {
    try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
  }
  func testCommandLineInspect() throws {
    let folder = try ledBadgeFolder().path
    let text = try cupria(["inspect", folder])
    XCTAssertEqual(text.status, 0)
    XCTAssertTrue(text.output.contains("led-badge-F_Cu.gbr       Top copper"))
    XCTAssertTrue(text.output.contains("Thickness: 1.60 mm"))
    let result = try cupria(["inspect", folder, "--json"])
    let report = try json(result.output)
    XCTAssertEqual(result.messages, "")
    XCTAssertEqual(report["thickness"] as? Double, 1.6)
    let layers = try XCTUnwrap(report["layers"] as? [[String: Any]])
    let roles = Dictionary(uniqueKeysWithValues: layers.map { ($0["file"] as! String, $0["role"] as! String) })
    XCTAssertEqual(
      roles,
      [
        "led-badge-F_Cu.gbr": "Top copper", "led-badge-Edge_Cuts.gbr": "Board outline",
        "led-badge-F_Mask.gbr": "Top solder mask", "led-badge-PTH.drl": "Holes and slots",
        "led-badge-NPTH.drl": "Holes and slots",
      ])
    XCTAssertEqual((report["holes"] as? [[String: Any]])?.count, 3)
  }
  func testCommandLinePlanReproducesAnExportedJob() throws {
    let scratch = try scratchFolder()
    defer { try? FileManager.default.removeItem(at: scratch) }
    let board = try ledBadgeFolder()
    // The app's route: import, Air setup, a measured thickness, plan, export.
    let set = try BoardSetImporter.load([board])
    var p = Project()
    p.layers = set.layers
    p.adopt(set.board)
    p = AirRecipe.apply(to: p.readyForPlanning())
    p.fabrication!.thickness = 1.55
    let planned = try PCBPlanner.plan(p, options: PlanOptions()).project
    let setup = planned.fabrication!
    let steps = planned.jobSteps!
    let exported = scratch.appendingPathComponent("app")
    try JobExport.write(
      try JobBuilder.build(project: planned, setup: setup, steps: steps), project: planned,
      setup: setup, steps: steps, to: exported)
    let again = scratch.appendingPathComponent("tool")
    let result = try cupria([
      "plan", board.path, "--setup", exported.appendingPathComponent("machine-and-tools.json").path,
      "--out", again.path,
    ])
    XCTAssertEqual(result.status, 0)
    for name in ["00_complete_job.nc", "SETUP.txt", "machine-and-tools.json"] {
      let mine = try Data(contentsOf: again.appendingPathComponent(name))
      let theirs = try Data(contentsOf: exported.appendingPathComponent(name))
      XCTAssertTrue(mine == theirs)
    }
    let names = try [again, exported].map {
      try FileManager.default.contentsOfDirectory(atPath: $0.path).sorted()
    }
    XCTAssertEqual(names[0], names[1])
    // Verify: intact, then with an edited program, then without it.
    let intact = try cupria(["verify", again.path])
    XCTAssertEqual(intact.status, 0)
    let program = again.appendingPathComponent("00_complete_job.nc")
    try (try String(contentsOf: program, encoding: .utf8) + "(edited)\n").write(
      to: program, atomically: true, encoding: .utf8)
    let edited = try cupria(["verify", again.path, "--json"])
    XCTAssertEqual(edited.status, 1)
    let message = try json(edited.output)["error"] as? String
    XCTAssertTrue(message?.contains("00_complete_job.nc") == true)
    try FileManager.default.removeItem(at: program)
    let missing = try cupria(["verify", again.path])
    XCTAssertEqual(missing.status, 1)
    XCTAssertTrue(missing.messages.contains("missing: 00_complete_job.nc"))
  }
  func testCommandLinePlanOptions() throws {
    let scratch = try scratchFolder()
    defer { try? FileManager.default.removeItem(at: scratch) }
    let board = try ledBadgeFolder().path
    let out = scratch.appendingPathComponent("job").path
    let result = try cupria([
      "plan", board, "--machine", "generic", "--holes", "mill", "--no-clearing", "--no-mask",
      "--stock", "120x90", "--thickness", "1.5", "--out", out, "--json",
    ])
    XCTAssertEqual(result.status, 0)
    let report = try json(result.output)
    let steps = try XCTUnwrap(report["steps"] as? [[String: Any]])
    XCTAssertEqual(
      steps.map { $0["operation"] as? String },
      ["isolation", "holeMilling", "holeMilling", "holeMilling", "cutout"])
    // Generic has no tool changes: one file per step, placed on the stock.
    XCTAssertEqual((report["files"] as? [String])?.count, 5)
    XCTAssertEqual(report["stockWidth"] as? Double, 120)
    XCTAssertEqual(report["thickness"] as? Double, 1.5)
    XCTAssertTrue(((report["cuttingBounds"] as? [String: Any])?["minX"] as? Double ?? -1) > 0)
    XCTAssertTrue((report["warnings"] as? [String])?.contains { $0.contains("1.60 mm thick") } == true)
  }
  func testCommandLineRefusals() throws {
    let scratch = try scratchFolder()
    defer { try? FileManager.default.removeItem(at: scratch) }
    let board = try ledBadgeFolder()
    let out = scratch.appendingPathComponent("job")
    let plan = ["plan", board.path, "--machine", "carvera-air", "--out", out.path]
    // Usage errors: 2, help on standard error, nothing on standard output.
    for arguments in [
      plan + ["--colour", "red"], plan + ["--setup", "x.json"], plan + ["--stock", "150"],
      ["plan", board.path, "--out", out.path], ["mill"],
    ] {
      let result = try cupria(arguments)
      XCTAssertEqual(result.status, 2)
      XCTAssertEqual(result.output, "")
      XCTAssertTrue(result.messages.contains("Usage: cupria-cli"))
    }
    let help = try cupria(["--help"])
    XCTAssertEqual(help.status, 0)
    // A blocking preflight issue: one program needs M6 tool changes, which this machine lacks.
    let refused = try cupria([
      "plan", board.path, "--machine", "generic", "--output-mode", "combined", "--out", out.path,
      "--json",
    ])
    XCTAssertEqual(refused.status, 1)
    let issues = try XCTUnwrap(try json(refused.output)["issues"] as? [[String: Any]])
    XCTAssertTrue(issues.contains { ($0["message"] as? String)?.contains("no M6") == true })
    // The top side must not be mirrored.
    let mirroredTop = try cupria(plan + ["--flip"])
    XCTAssertEqual(mirroredTop.status, 1)
    // Two outlines.
    let double = scratch.appendingPathComponent("double")
    try FileManager.default.createDirectory(at: double, withIntermediateDirectories: false)
    for name in try FileManager.default.contentsOfDirectory(atPath: board.path) {
      let data = try Data(contentsOf: board.appendingPathComponent(name))
      try data.write(to: double.appendingPathComponent(name))
      if name.hasSuffix("Edge_Cuts.gbr") {
        try data.write(to: double.appendingPathComponent("second-Edge_Cuts.gbr"))
      }
    }
    let outlines = try cupria(["plan", double.path, "--machine", "carvera-air", "--out", out.path])
    XCTAssertEqual(outlines.status, 1)
    XCTAssertTrue(outlines.messages.contains("outline"))
    XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
    // An existing folder is left alone.
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: false)
    let existing = try cupria(plan)
    XCTAssertEqual(existing.status, 1)
    XCTAssertTrue(existing.messages.contains("never overwritten"))
    let written = try FileManager.default.contentsOfDirectory(atPath: out.path)
    XCTAssertEqual(written, [])
    let noJob = try cupria(["verify", out.path])
    XCTAssertEqual(noJob.status, 1)
  }
  func testCommandLineBottomSideIsMirroredOnlyWithFlip() throws {
    let scratch = try scratchFolder()
    defer { try? FileManager.default.removeItem(at: scratch) }
    let folder = scratch.appendingPathComponent("board")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    // Copper: a tall bar near the left edge of a 20 × 10 mm board, seen from above.
    func gerber(_ function: String, _ body: String) -> String {
      "%TF.FileFunction,\(function)*%\n%FSLAX24Y24*%\n%MOMM*%\n%ADD10C,0.500*%\nD10*\n\(body)M02*\n"
    }
    try gerber("Copper,L2,Bot", "X020000Y020000D02*X020000Y080000D01*").write(
      to: folder.appendingPathComponent("b-B_Cu.gbr"), atomically: true, encoding: .utf8)
    try gerber(
      "Profile,NP",
      "X000000Y000000D02*X200000Y000000D01*X200000Y100000D01*X000000Y100000D01*X000000Y000000D01*"
    ).write(to: folder.appendingPathComponent("b-Edge_Cuts.gbr"), atomically: true, encoding: .utf8)
    func isolationCenter(_ flags: [String], _ name: String) throws -> (x: Double, messages: String) {
      let out = scratch.appendingPathComponent(name)
      let result = try cupria([
        "plan", folder.path, "--machine", "generic", "--no-clearing", "--out", out.path,
      ] + flags)
      XCTAssertEqual(result.status, 0)
      let code = try String(contentsOf: out.appendingPathComponent("01_T2.nc"), encoding: .utf8)
      return (try GCodeParser.parse(code).bounds.center.x, result.messages)
    }
    let plain = try isolationCenter([], "plain")
    let flipped = try isolationCenter(["--flip"], "flipped")
    XCTAssertTrue(plain.messages.contains("MIRRORED"))
    XCTAssertFalse(flipped.messages.contains("MIRRORED"))
    // The board starts 3 mm from the stock corner and is 20 mm (plus the 0.5 mm line) wide.
    XCTAssertTrue(plain.x < 8)
    XCTAssertTrue(flipped.x > 18)
    XCTAssertEqual(plain.x + flipped.x, 2 * 3 + 20.5, accuracy: 0.3)
  }
  /// One request to a running `cupria-cli serve`.
  func fetch(
    _ method: String, _ url: String, _ headers: [String: String] = [:], _ body: Data? = nil
  ) throws -> (status: Int, body: Data) {
    final class Reply: @unchecked Sendable { var status = 0, body = Data() }
    var request = URLRequest(url: try XCTUnwrap(URL(string: url)), timeoutInterval: 30)
    request.httpMethod = method
    request.httpBody = body
    headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
    let reply = Reply()
    let done = DispatchSemaphore(value: 0)
    URLSession.shared.dataTask(with: request) { data, response, _ in
      reply.status = (response as? HTTPURLResponse)?.statusCode ?? 0
      reply.body = data ?? Data()
      done.signal()
    }.resume()
    done.wait()
    return (reply.status, reply.body)
  }
  func testBrowserInterfaceServer() throws {
    guard let path = ProcessInfo.processInfo.environment["CUPRIA_CLI"] else {
      throw XCTSkip("CUPRIA_CLI does not name a cupria-cli build; run scripts/check-local.sh.")
    }
    let board = try ledBadgeFolder()
    let port = 20000 + Int(ProcessInfo.processInfo.processIdentifier) % 20000
    let server = Process()
    server.executableURL = URL(fileURLWithPath: path)
    server.arguments = ["serve", board.path, "--no-open", "--port", "\(port)"]
    server.standardError = FileHandle.nullDevice
    try server.run()
    defer {
      server.terminate()
      server.waitUntilExit()
    }
    let base = "http://127.0.0.1:\(port)"
    let own = ["X-Cupria": "1", "Content-Type": "application/json"]
    var page = try fetch("GET", base + "/")
    for _ in 0..<100 where page.status == 0 {
      Thread.sleep(forTimeInterval: 0.1)
      page = try fetch("GET", base + "/")
    }
    XCTAssertEqual(page.status, 200)
    XCTAssertTrue(String(decoding: page.body, as: UTF8.self).contains("app.js"))
    // Another website: a rebound host name, or a request without the page's header.
    let rebound = try fetch("GET", base + "/api/board", ["Host": "example.test"])
    XCTAssertEqual(rebound.status, 403)
    let foreign = try fetch("DELETE", base + "/api/plan")
    XCTAssertEqual(foreign.status, 403)
    let early = try fetch("GET", base + "/api/job/zip")
    XCTAssertEqual(early.status, 400)
    // The page's defaults give the program of the command line.
    let defaults = try json(String(decoding: try fetch("GET", base + "/api/setup?machine=carvera-air").body, as: UTF8.self))
    var body: [String: Any] = [
      "setup": try XCTUnwrap(defaults["setup"]), "retractHeight": try XCTUnwrap(defaults["retractHeight"]),
      "flip": false, "clearing": true, "holes": "auto", "tabs": 4,
    ]
    func plan() throws -> [String: Any] {
      let started = try fetch(
        "POST", base + "/api/plan", own, try JSONSerialization.data(withJSONObject: body))
      XCTAssertEqual(started.status, 200)
      while true {
        let state = try json(String(decoding: try fetch("GET", base + "/api/plan").body, as: UTF8.self))
        if state["state"] as? String != "running" { return state }
        Thread.sleep(forTimeInterval: 0.1)
      }
    }
    let planned = try plan()
    XCTAssertEqual(planned["state"] as? String, "done")
    let scratch = try scratchFolder()
    defer { try? FileManager.default.removeItem(at: scratch) }
    let out = scratch.appendingPathComponent("job")
    let tool = try cupria(["plan", board.path, "--machine", "carvera-air", "--out", out.path])
    XCTAssertEqual(tool.status, 0)
    let program = try fetch("GET", base + "/api/job/program/0")
    let expected = try Data(contentsOf: out.appendingPathComponent("00_complete_job.nc"))
    XCTAssertTrue(program.body == expected)
    let zip = try fetch("GET", base + "/api/job/zip")
    XCTAssertTrue(zip.body.starts(with: Data("PK".utf8)))
    // Cancel, then a plan that is refused.
    _ = try fetch("POST", base + "/api/plan", own, try JSONSerialization.data(withJSONObject: body))
    let cancelled = try fetch("DELETE", base + "/api/plan", own)
    let idle = try json(String(decoding: cancelled.body, as: UTF8.self))
    XCTAssertEqual(idle["state"] as? String, "idle")
    let gone = try fetch("GET", base + "/api/job/program/0")
    XCTAssertEqual(gone.status, 400)
    body["flip"] = true
    let refused = try plan()
    XCTAssertEqual(refused["state"] as? String, "failed")
    // A bad upload is named, and the open board stays.
    let upload = try fetch(
      "POST", base + "/api/board", own,
      Data(#"{"files":[{"name":"../x-F_Cu.gbr","data":"bm90IGEgZ2VyYmVy"}]}"#.utf8))
    XCTAssertEqual(upload.status, 400)
    XCTAssertTrue(String(decoding: upload.body, as: UTF8.self).contains("x-F_Cu.gbr"))
    let kept = try json(String(decoding: try fetch("GET", base + "/api/board").body, as: UTF8.self))
    XCTAssertEqual((kept["summary"] as? [String: Any])?["name"] as? String, "LED badge")
  }
  func testDesktopApplicationIsReusedAndStopsWithItsLastPage() throws {
    guard let path = ProcessInfo.processInfo.environment["CUPRIA_CLI"] else {
      throw XCTSkip("CUPRIA_CLI does not name a cupria-cli build; run scripts/check-local.sh.")
    }
    let port = 41000 + Int(ProcessInfo.processInfo.processIdentifier) % 20000
    let server = Process()
    server.executableURL = URL(fileURLWithPath: path)
    server.arguments = ["serve", "--app", "--no-open", "--port", "\(port)"]
    server.standardError = FileHandle.nullDevice
    try server.run()
    defer { if server.isRunning { server.terminate() } }
    let base = "http://127.0.0.1:\(port)"
    for _ in 0..<100 {
      if try fetch("GET", base + "/").status == 200 { break }
      Thread.sleep(forTimeInterval: 0.1)
    }
    // A second start finds the first one and ends, also past a free port.
    let second = try cupria(["serve", "--app", "--no-open", "--port", "\(port - 1)"])
    XCTAssertEqual(second.status, 0)
    XCTAssertFalse(second.messages.contains("running at"))
    // An open page keeps it alive longer than the waiting time after the last page.
    let session = URLSession(configuration: .ephemeral)
    let page = session.dataTask(with: try XCTUnwrap(URL(string: base + "/api/alive")))
    page.resume()
    Thread.sleep(forTimeInterval: 6)
    XCTAssertTrue(server.isRunning)
    page.cancel()
    session.invalidateAndCancel()
    for _ in 0..<150 where server.isRunning { Thread.sleep(forTimeInterval: 0.1) }
    XCTAssertFalse(server.isRunning)
    XCTAssertEqual(server.isRunning ? -1 : server.terminationStatus, 0)
  }
  func testSingleFileImportIsUnchanged() throws {
    let url = try kicadFixtureFolder().appendingPathComponent("kicad-board-F_Cu.gbr")
    XCTAssertFalse(BoardSetImporter.isBoardSet([url]))
    let layer = try Importer.load(url)
    XCTAssertEqual(layer.name, "kicad-board-F_Cu.gbr")
    XCTAssertEqual(PCBRole.inferred(for: layer), .topCopper)
    XCTAssertTrue(layer.plated == nil)
    XCTAssertGreaterThan(layer.contours.count, 0)
    let drill = try Importer.load(try kicadFixtureFolder().appendingPathComponent("kicad-board-NPTH.drl"))
    XCTAssertEqual(drill.name, "kicad-board-NPTH.drl")
    XCTAssertEqual(drill.plated, false)
  }
  func testExcellonCoordinates() throws {
    let l = try ExcellonParser.parse(drill)
    XCTAssertEqual(l.drills.count, 2)
    XCTAssertEqual(l.drills[0].position, Point(5, 5))
    XCTAssertEqual(l.drills[0].diameter, 0.8)
  }
  func testExcellonSlots() throws {
    let l = try ExcellonParser.parse(
      drill.replacingOccurrences(of: "X005000Y005000", with: "X005000Y005000G85X010000Y005000"))
    XCTAssertEqual(l.drills[0].end, Point(10, 5))
  }
  func testExcellonInchDecimals() throws {
    let l = try ExcellonParser.parse("M48\nINCH,LZ\nT1C0.0315\n%\nT1\nX1.0Y0.5\nM30")
    XCTAssertEqual(l.drills[0].position, Point(25.4, 12.7))
  }
  func testUndefinedDrill() {
    XCTAssertThrowsError(try ExcellonParser.parse("M48\nMETRIC,LZ\n%\nT9\nX1Y2\nM30"))
  }
  func testUnion() throws {
    let a = Bounds(minX: 0, minY: 0, maxX: 10, maxY: 10).polygon
    let b = Bounds(minX: 5, minY: 0, maxX: 15, maxY: 10).polygon
    let out = try Geometry.boolean([a], [b])
    XCTAssertEqual(out.reduce(0) { $0 + $1.signedArea }, 150, accuracy: 0.001)
  }
  func testDifference() throws {
    let a = Bounds(minX: 0, minY: 0, maxX: 10, maxY: 10).polygon
    let b = Bounds(minX: 2, minY: 2, maxX: 8, maxY: 8).polygon
    let out = try Geometry.boolean([a], [b], operation: 3)
    XCTAssertEqual(out.reduce(0) { $0 + $1.signedArea }, 64, accuracy: 0.001)
    XCTAssertFalse(Geometry.contains(Point(5, 5), in: out))
  }
  func testOffsetHole() throws {
    let l = try board()
    let expanded = try Geometry.offset(l.contours, by: 0.1)
    XCTAssertEqual(Geometry.bounds(expanded).width, 20.7, accuracy: 0.005)
  }
  func testIsolation() throws {
    let l = try board()
    var s = Machining()
    s.passes = 2
    let out = try CAM.isolation(l, settings: s)
    XCTAssertEqual(out.kind, .toolpath)
    XCTAssertEqual(out.bounds.width, 20.98, accuracy: 0.01)
    XCTAssertGreaterThan(out.contours.count, l.contours.count)
  }
  func testTabs() throws {
    let l = try board()
    var s = Machining()
    s.diameter = 1
    s.tabWidth = 2
    let out = try CAM.cutout(l, settings: s, tabs: true)
    XCTAssertEqual(out.contours.count, 4)
    XCTAssertTrue(out.contours.allSatisfy { !$0.closed })
  }
  func testPocketTermination() throws {
    let l = Layer(
      name: "square", kind: .geometry,
      contours: [Bounds(minX: 0, minY: 0, maxX: 10, maxY: 10).polygon])
    var s = Machining()
    s.diameter = 2
    s.overlap = 0.5
    let p = try CAM.pocket(l, settings: s, clearCopper: false)
    XCTAssertEqual(p.contours.count, 4)
    XCTAssertEqual(p.bounds.width, 8, accuracy: 0.01)
  }
  func testPocketClearsCentreStripWithoutGouging() throws {
    let r = Bounds(minX: 0, minY: 0, maxX: 10, maxY: 2.3)
    let l = Layer(name: "strip", kind: .geometry, contours: [r.polygon])
    var s = Machining()
    s.diameter = 1
    s.overlap = 0.3
    let p = try CAM.pocket(l, settings: s, clearCopper: false)
    let swept = try RestMachining.swept(p.contours, diameter: 1)
    let uncut = try Geometry.boolean(l.contours, swept, operation: 3)
    let area = abs(uncut.reduce(0) { $0 + $1.signedArea })
    XCTAssertTrue(area < 0.3)
    let safe = [r.expanded(-0.5 + 0.000001).polygon]
    for q in p.contours.flatMap(\.points) { XCTAssertTrue(Geometry.contains(q, in: safe)) }
  }
  func testPanelSpacing() throws {
    let l = try board()
    let p = try CAM.panel(l, columns: 3, rows: 2, gap: 2)
    XCTAssertEqual(p.bounds.width, 65.5, accuracy: 0.001)
    XCTAssertEqual(p.bounds.height, 23, accuracy: 0.001)
  }
  func testSeparatelyPanelisedLayersStayInRegister() throws {
    let copper = Layer(
      name: "copper", kind: .copper, contours: [Bounds(minX: 2, minY: 2, maxX: 8, maxY: 8).polygon])
    let outline = Layer(
      name: "outline", kind: .geometry,
      contours: [Bounds(minX: 0, minY: 0, maxX: 10, maxY: 10).polygon])
    var p = Project()
    p.layers = [copper, outline]
    let board = try XCTUnwrap(p.artworkBounds)
    let a = try CAM.panel(copper, columns: 2, rows: 1, gap: 2, boundary: board)
    let b = try CAM.panel(outline, columns: 2, rows: 1, gap: 2, boundary: board)
    XCTAssertEqual(Geometry.bounds([a.contours[1]]).minX, 14, accuracy: 1e-9)
    XCTAssertEqual(Geometry.bounds([b.contours[1]]).minX, 12, accuracy: 1e-9)
  }
  func testPanelRejectNegative() {
    XCTAssertThrowsError(
      try CAM.panel(Layer(name: "x", kind: .geometry), columns: -1, rows: 2, gap: 1))
  }
  func testMultiPassGCode() throws {
    let l = Layer(
      name: "line", kind: .toolpath,
      contours: [Contour([Point(0, 0), Point(10, 0)], closed: false)])
    var s = Machining()
    s.depth = -1
    s.stepDown = 0.4
    let code = try XCTUnwrap(CAM.gcode(l, settings: s).gcode)
    XCTAssertTrue(code.contains("Z-0.4000"))
    XCTAssertTrue(code.contains("Z-0.8000"))
    XCTAssertTrue(code.contains("Z-1.0000"))
    XCTAssertTrue(code.hasSuffix("M5\nM2\n"))
    XCTAssertFalse(code.contains("nan"))
  }
  func testStepDownFloatingPointPassCount() throws {
    XCTAssertEqual(passCount(depth: -2.1, stepDown: 0.3), 7)
    XCTAssertEqual(passCount(depth: -1, stepDown: 0.4), 3)
    XCTAssertEqual(passCount(depth: -0.08, stepDown: 0.4), 1)
    var tiny = Machining()
    tiny.stepDown = 1e-320
    XCTAssertThrowsError(try tiny.validate())
    let l = Layer(
      name: "square", kind: .toolpath,
      contours: [Contour([Point(0, 0), Point(10, 0), Point(10, 10)], closed: true)])
    var s = Machining()
    s.depth = -2.1
    s.stepDown = 0.3
    let code = try XCTUnwrap(CAM.gcode(l, settings: s).gcode)
    let plunges = code.components(separatedBy: "\n").filter { $0.hasPrefix("G1 Z") }
    XCTAssertEqual(plunges.count, 7)
    XCTAssertEqual(plunges.filter { $0.hasPrefix("G1 Z-2.1000") }.count, 1)
  }
  func testSafeRapidOrdering() throws {
    let l = try CAM.isolation(board(), settings: Machining())
    let code = try XCTUnwrap(CAM.gcode(l, settings: Machining()).gcode)
    let lines = code.components(separatedBy: "\n")
    for i in lines.indices where lines[i].hasPrefix("G0 X") {
      XCTAssertTrue(lines[i - 1].hasPrefix("G0 Z2.0000"))
    }
  }
  func testInchGCode() throws {
    var s = Machining()
    s.units = .inch
    let l = Layer(
      name: "line", kind: .toolpath,
      contours: [Contour([Point(0, 0), Point(25.4, 0)], closed: false)])
    let code = try XCTUnwrap(CAM.gcode(l, settings: s).gcode)
    XCTAssertTrue(code.contains("G20"))
    XCTAssertTrue(code.contains("X1.0000"))
  }
  func testRejectRawCopperGCode() {
    XCTAssertThrowsError(try CAM.gcode(board(), settings: Machining()))
  }
  func testRejectWrongDrill() {
    XCTAssertThrowsError(try CAM.gcode(ExcellonParser.parse(drill), settings: Machining()))
  }
  func testDrillGCode() throws {
    var s = Machining()
    s.diameter = 0.8
    let l = try CAM.gcode(ExcellonParser.parse(drill), settings: s)
    XCTAssertTrue(l.gcode!.contains("X5.0000 Y5.0000"))
  }
  func testEditedDrillNCReturnsToDrillHits() throws {
    var s = Machining()
    s.diameter = 0.8
    let nc = try CAM.gcode(ExcellonParser.parse(drill), settings: s)
    var legacy = nc
    legacy.drills = []
    for source in [nc, legacy] {
      let moved = source.transformed { $0 + Point(10, 0) }
      XCTAssertEqual(moved.kind, .drill)
      XCTAssertTrue(moved.contours.isEmpty)
      XCTAssertTrue(moved.toolDiameter == nil)
      XCTAssertEqual(moved.drills.count, 2)
      XCTAssertEqual(moved.drills[0].position.x, 15, accuracy: 1e-9)
      XCTAssertEqual(moved.drills[0].diameter, 0.8, accuracy: 1e-9)
    }
    let panel = try CAM.panel(nc, columns: 2, rows: 1, gap: 2)
    XCTAssertEqual(panel.kind, .drill)
    XCTAssertEqual(panel.drills.count, 4)
    XCTAssertTrue(panel.contours.isEmpty)
    let shared = try BoardLayout.panel(
      [nc], boundary: Bounds(minX: 0, minY: 0, maxX: 20, maxY: 10), columns: 2, rows: 1, gap: 2)
    XCTAssertEqual(shared[0].kind, .drill)
    XCTAssertEqual(shared[0].drills.map(\.diameter), [0.8, 0.8, 0.8, 0.8])
    // Milling NC keeps its tool-centre paths as a toolpath.
    let milling = try CAM.gcode(CAM.isolation(board(), settings: Machining()), settings: Machining())
    XCTAssertEqual(milling.transformed { $0 }.kind, .toolpath)
  }
  func testProjectRoundTrip() throws {
    var p = Project()
    p.layers = [try board(), try ExcellonParser.parse(drill)]
    p.title = "Round trip"
    let decoded = try Project.decode(p.encoded())
    XCTAssertEqual(decoded, p)
  }
  func testFutureProjectVersion() {
    var p = Project()
    p.schema = 2
    XCTAssertThrowsError(try Project.decode(p.encoded()))
  }
  func testGerberExportRoundtrip() throws {
    let l = try board()
    let r = try GerberParser.parse(Export.gerber(l))
    XCTAssertEqual(l.area, r.area, accuracy: 0.01)
    XCTAssertEqual(l.bounds.width, r.bounds.width, accuracy: 0.001)
  }
  func testExcellonExportRoundtrip() throws {
    let l = try ExcellonParser.parse(drill)
    let r = try ExcellonParser.parse(Export.excellon(l))
    XCTAssertEqual(l.drills, r.drills)
  }
  func testDXFExportRoundtrip() throws {
    let l = try board()
    let r = try DXFParser.parse(Export.dxf(l))
    XCTAssertEqual(l.bounds.width, r.bounds.width, accuracy: 0.001)
  }
  func testSVGCompactPointList() throws {
    let l = try SVGParser.parse(
      "<svg width=\"40mm\" height=\"40mm\" viewBox=\"0 0 40 40\"><polyline points=\"0,0 10-5 20,0 30,30\"/></svg>"
    )
    XCTAssertEqual(l.contours.first?.points.count, 4)
    XCTAssertThrowsError(
      try SVGParser.parse(
        "<svg width=\"40mm\" height=\"40mm\" viewBox=\"0 0 40 40\"><polyline points=\"0,0 1x0 2,2 3,3\"/></svg>"
      ))
  }
  func testSVGPhysicalDimensions() throws {
    let l = try SVGParser.parse(
      "<svg width=\"20mm\" height=\"10mm\" viewBox=\"0 0 200 100\"><rect x=\"0\" y=\"0\" width=\"200\" height=\"100\"/></svg>"
    )
    XCTAssertEqual(l.bounds.width, 20, accuracy: 0.001)
    XCTAssertEqual(l.bounds.height, 10, accuracy: 0.001)
  }
  func testSVGRejectTransform() {
    XCTAssertThrowsError(
      try SVGParser.parse("<svg><g transform=\"scale(2)\"><circle r=\"5\"/></g></svg>"))
  }
  func testGCodePreview() throws {
    let p = try GCodeParser.parse(
      "G21 G90\nG0 Z2\nG0 X0 Y0\nG1 Z-1\nG1 X10 Y0\nG1 X10 Y10\nG0 Z2\nM2")
    XCTAssertEqual(p.contours.count, 1)
    XCTAssertEqual(p.pathLength, 20, accuracy: 0.001)
  }
  func testGCodeIgnoresHarmlessCodes() throws {
    let p = try GCodeParser.parse(
      "G17 G21 G40 G49 G80 G90 G94 G61 G98\nM3 S1000\nG4 P1\nG4 X2\nG43 H1\nG28 X0 Y0 Z0\nG30\nG0 X0 Y0\nG1 Z-1\nG1 X10 Y0\nG0 Z2\nM5")
    XCTAssertEqual(p.contours.count, 1)
    XCTAssertEqual(p.pathLength, 10, accuracy: 0.001)
    XCTAssertThrowsError(try GCodeParser.parse("G53 G0 X1\nG1 Z-1\nG1 X5"))
    XCTAssertThrowsError(try GCodeParser.parse("G81 X1 Y1 Z-1 R1"))
  }
  func testGCodeFullCircleWithoutEndpoint() throws {
    for g in ["G2", "G3"] {
      let p = try GCodeParser.parse("G21 G90\nG0 X10 Y0\nG1 Z-0.1 F100\n\(g) I-10 J0\nG0 Z1")
      XCTAssertEqual(p.contours.count, 1)
      XCTAssertEqual(p.pathLength, 2 * Double.pi * 10, accuracy: 0.1)
    }
    XCTAssertThrowsError(try GCodeParser.parse("G21 G90\nG0 X10 Y0\nG1 Z-0.1\nG2 R10"))
  }
  func testGCodeDrillingProgram() throws {
    let p = try GCodeParser.parse(
      "G21 G90\nG0 Z2\nG0 X3 Y4\nG1 Z-1.5 F60\nG0 Z2\nG0 X7 Y4\nG1 Z-0.5\nG1 Z-1.5\nG0 Z2\nM2")
    XCTAssertEqual(p.kind, .drill)
    XCTAssertEqual(p.drills.map { $0.position }, [Point(3, 4), Point(7, 4)])
    XCTAssertEqual(p.drills[0].diameter, 0.8, accuracy: 0.0001)
    XCTAssertTrue(p.notes.contains { $0.contains("aangenomen") })
    let mixed = try GCodeParser.parse(
      "G21 G90\nG0 Z2\nG0 X0 Y0\nG1 Z-1\nG1 X10 Y0\nG0 Z2\nG0 X5 Y5\nG1 Z-1\nG0 Z2\nM2")
    XCTAssertEqual(mixed.contours.count, 1)
    XCTAssertEqual(mixed.pathLength, 10, accuracy: 0.001)
    XCTAssertEqual(mixed.drills.map { $0.position }, [Point(5, 5)])
  }
  func testGCodeDrillExportRoundtrip() throws {
    var s = Machining()
    s.diameter = 0.8
    s.stepDown = 0.5
    let src = try ExcellonParser.parse(drill)
    let nc = try CAM.gcode(src, settings: s)
    let parsed = try GCodeParser.parse(nc.gcode!)
    XCTAssertEqual(parsed.kind, .drill)
    XCTAssertEqual(Set(parsed.drills.map { $0.position }), Set(src.drills.map { $0.position }))
    XCTAssertEqual(parsed.drills.count, 2)
    XCTAssertEqual(parsed.drills[0].diameter, 0.8, accuracy: 0.0001)
    XCTAssertFalse(parsed.notes.contains { $0.contains("aangenomen") })
  }
  func testGCodeDrillDiameterFollowsActiveTool() throws {
    let hole = "G0 Z2\nG0 X%@ Y1\nG1 Z-1.5 F60\nG0 Z2\n"
    let program =
      "(Tool diameter 0.8 mm)\nG21 G90\n" + String(format: hole, "1") + "(T6: Drill)\nM6 T6\n"
      + "(Tool diameter 1.0 mm)\n" + String(format: hole, "2") + String(format: hole, "3")
      + "(T7: No size)\nM6 T7\n" + String(format: hole, "4") + "M2"
    let p = try GCodeParser.parse(program)
    XCTAssertEqual(p.drills.map { $0.position.x }, [1, 2, 3, 4])
    XCTAssertEqual(p.drills.map { $0.diameter }, [0.8, 1.0, 1.0, 0.8])
    XCTAssertTrue(p.notes.contains { $0.contains("aangenomen") })
    let sized = try GCodeParser.parse(
      "M6 T1\n(tool diameter 1.2 mm)\n" + String(format: hole, "1") + "(Tool diameter 0.6 MM)\n"
        + String(format: hole, "2"))
    XCTAssertEqual(sized.drills.map { $0.diameter }, [1.2, 0.6])
    XCTAssertFalse(sized.notes.contains { $0.contains("aangenomen") })
    // Diameter comment before its M6 still applies to that tool.
    let early = try GCodeParser.parse(
      "(Tool diameter 1.5 mm)\nM6 T2\n" + String(format: hole, "1"))
    XCTAssertEqual(early.drills.map { $0.diameter }, [1.5])
  }
  func testCombinedJobDrillStepsKeepTheirOwnDiameters() throws {
    var project = Project()
    let small = Layer(
      name: "Small", kind: .drill,
      drills: [Drill(Point(2, 2), diameter: 0.8), Drill(Point(6, 2), diameter: 0.8)])
    let large = Layer(name: "Large", kind: .drill, drills: [Drill(Point(2, 6), diameter: 1.0)])
    project.layers = [small, large]
    var setup = FabricationSetup()
    setup.machine = .air
    setup.origin = Point(5, 5)
    setup.tools.append(Cutter(name: "1.0 mm drill", number: 6, kind: .drill, diameter: 1.0))
    let steps = [
      JobStep(
        name: "Drill 0.8", layerID: small.id, toolID: setup.tools[2].id, operation: .drilling,
        depth: -1.7),
      JobStep(
        name: "Drill 1.0", layerID: large.id, toolID: setup.tools[4].id, operation: .drilling,
        depth: -1.7),
    ]
    project.fabrication = setup
    project.jobSteps = steps
    let package = try JobBuilder.build(project: project, setup: setup, steps: steps)
    let parsed = try GCodeParser.parse(package.files[0].code)
    XCTAssertEqual(parsed.kind, .drill)
    XCTAssertEqual(parsed.drills.count, 3)
    let expected = [Point(7, 7): 0.8, Point(11, 7): 0.8, Point(7, 11): 1.0]
    for d in parsed.drills {
      let want = try XCTUnwrap(expected[d.position])
      XCTAssertEqual(d.diameter, want, accuracy: 0.0001)
    }
    XCTAssertEqual(Set(parsed.drills.map { $0.position }), Set(expected.keys))
    XCTAssertFalse(parsed.notes.contains { $0.contains("aangenomen") })
  }
  func testGCodeRejectUnknown() { XCTAssertThrowsError(try GCodeParser.parse("G18\nG1 X10")) }
  func testValidationNaN() {
    var s = Machining()
    s.feed = .nan
    XCTAssertThrowsError(try s.validate())
  }
  func testValidationZeroOverlapStep() {
    var s = Machining()
    s.overlap = 1
    XCTAssertThrowsError(try s.validate())
  }
  func testRotationPreservesArea() throws {
    let l = try board()
    let r = l.transformed { Point(-$0.y, $0.x) }
    XCTAssertEqual(r.area, l.area, accuracy: 0.001)
    XCTAssertEqual(r.bounds.height, l.bounds.width, accuracy: 0.001)
  }
  func testArcRadiusMismatch() {
    XCTAssertThrowsError(
      try Geometry.arc(from: Point(1, 0), to: Point(0, 2), center: Point(0, 0), clockwise: false))
  }
  func testMillDrills() throws {
    let l = try ExcellonParser.parse(drill)
    let result = try CAM.millDrills(l, settings: Machining())
    XCTAssertEqual(result.contours.count, 8)
    XCTAssertEqual(Geometry.bounds([result.contours[3]]).width, 0.6, accuracy: 0.001)
  }

  func testExcellonZeroSuppression() throws {
    func first(_ header: String, _ hit: String) throws -> Point {
      try ExcellonParser.parse("M48\n;FILE_FORMAT=3:3\n\(header)\nT1C0.8\n%\nT1\n\(hit)\nM30")
        .drills[0].position
    }
    let tz = try first("METRIC,TZ", "X12500Y500")
    let lz = try first("METRIC,LZ", "X0125Y005")
    let negative = try first("METRIC,LZ", "X-0125Y005")
    XCTAssertEqual(tz, Point(12.5, 0.5))
    XCTAssertEqual(lz, Point(12.5, 5))
    XCTAssertEqual(negative, Point(-12.5, 5))
    let inch = try ExcellonParser.parse("M48\nINCH,TZ\nT1C0.03\n%\nT1\nX5650Y10000\nM30")
    XCTAssertEqual(inch.drills[0].position.x, 14.351, accuracy: 1e-9)
    XCTAssertEqual(inch.drills[0].position.y, 25.4, accuracy: 1e-9)
  }

  func testExcellonToolParametersBeforeDiameter() throws {
    let l = try ExcellonParser.parse(
      "M48\nMETRIC\nT01F00S00C0.8\nT2F200S55C1.2\n%\nT01\nX1.0Y1.0\nT2\nX2.0Y1.0\nM30")
    XCTAssertEqual(l.drills.map(\.diameter), [0.8, 1.2])
  }

  func testExcellonExplicitFormatSurvivesUnits() throws {
    let l = try ExcellonParser.parse(
      "M48\n;FILE_FORMAT=2:4\nMETRIC,LZ\nT1C0.8\n%\nT1\nX010000Y020000\nM30")
    XCTAssertEqual(l.drills[0].position, Point(1, 2))
  }
  func testSlotBounds() throws {
    let l = Layer(
      name: "slot", kind: .drill, drills: [Drill(Point(0, 0), diameter: 2, end: Point(10, 0))])
    XCTAssertEqual(l.bounds.width, 12, accuracy: 0.001)
    XCTAssertEqual(l.bounds.height, 2, accuracy: 0.001)
  }
  func testChangedCutterRejected() throws {
    let l = try CAM.isolation(board(), settings: Machining())
    var s = Machining()
    s.diameter = 0.4
    XCTAssertThrowsError(try CAM.gcode(l, settings: s))
  }
  func testToolDiameterProjectRoundtrip() throws {
    var p = Project()
    p.layers = [try CAM.isolation(board(), settings: p.machining)]
    let decoded = try Project.decode(p.encoded())
    XCTAssertEqual(decoded.layers[0].toolDiameter, 0.2)
  }
  func testHollowApertureStrokeRejected() {
    XCTAssertThrowsError(
      try GerberParser.parse("%FSLAX24Y24*%%MOMM*%%ADD10C,4X2*%D10*X0Y0D02*X100000Y0D01*M02*"))
  }
  func testDuplicateLayerIDsRejected() throws {
    var p = Project()
    let l = try board()
    p.layers = [l, l]
    XCTAssertThrowsError(try Project.decode(p.encoded()))
  }
  func testIntersection() throws {
    let a = Bounds(minX: 0, minY: 0, maxX: 10, maxY: 10).polygon
    let b = Bounds(minX: 5, minY: 0, maxX: 15, maxY: 10).polygon
    let out = try Geometry.boolean([a], [b], operation: 1)
    XCTAssertEqual(out.reduce(0) { $0 + $1.signedArea }, 50, accuracy: 0.001)
  }
  func testFiducials() throws {
    let l = try CAM.fiducials(board(), diameter: 1, margin: 2)
    XCTAssertEqual(l.contours.count, 3)
    XCTAssertEqual(l.area, 3 * .pi / 4, accuracy: 0.005)
  }
  func testDrillSplitting() {
    let l = Layer(
      name: "d", kind: .drill,
      drills: [
        Drill(Point(0, 0), diameter: 1), Drill(Point(2, 2), diameter: 2),
        Drill(Point(3, 3), diameter: 1),
      ])
    let parts = CAM.splitDrills(l)
    XCTAssertEqual(parts.count, 2)
    XCTAssertEqual(parts[0].drills.count, 2)
  }
  func testClearingAvoidsCopper() throws {
    let l = Layer(
      name: "c", kind: .copper, contours: [Bounds(minX: 0, minY: 0, maxX: 2, maxY: 2).polygon])
    var s = Machining()
    s.diameter = 0.5
    s.margin = 1
    let out = try CAM.pocket(l, settings: s, clearCopper: true)
    XCTAssertTrue(!out.contours.isEmpty)
    for p in out.contours.flatMap(\.points) { XCTAssertFalse(Geometry.contains(p, in: l.contours)) }
  }
  func testCutoutToolCompensation() throws {
    let l = try board()
    let out = try CAM.cutout(l, settings: Machining(), tabs: false)
    XCTAssertEqual(out.bounds.width, 22.7, accuracy: 0.002)
  }
  func testSlotMillingClearsCentre() throws {
    let l = Layer(
      name: "slot", kind: .drill, drills: [Drill(Point(0, 0), diameter: 1, end: Point(10, 0))])
    var s = Machining()
    s.diameter = 0.4
    let out = try CAM.millDrills(l, settings: s)
    XCTAssertFalse(out.contours[0].closed)
    XCTAssertEqual(out.contours[0].points, [Point(0, 0), Point(10, 0)])
    XCTAssertEqual(out.bounds.height, 0.6, accuracy: 0.01)
  }
  func testSimplificationRetainsCorners() {
    let c = Contour([Point(0, 0), Point(5, 0), Point(10, 0), Point(10, 10), Point(0, 10)])
    let r = Geometry.simplified(c, tolerance: 0.01)
    XCTAssertEqual(r.points.count, 4)
    XCTAssertEqual(r.signedArea, 100, accuracy: 0.001)
  }
  func testPanelCNCInvalidatesProgram() throws {
    let l = try CAM.gcode(CAM.isolation(board(), settings: Machining()), settings: Machining())
    let p = try CAM.panel(l, columns: 2, rows: 2, gap: 2)
    XCTAssertEqual(p.kind, .toolpath)
    XCTAssertEqual(p.gcode, nil)
    XCTAssertEqual(p.toolDiameter, 0.2)
  }
  func testLinuxCNCOutput() throws {
    var s = Machining()
    s.post = .linuxCNC
    let out = try CAM.gcode(CAM.isolation(board(), settings: s), settings: s)
    XCTAssertTrue(out.gcode!.contains("LinuxCNC"))
    XCTAssertTrue(out.gcode!.contains("G54"))
  }
  func testDXFWindowsLineEndings() throws {
    let unix =
      "0\nSECTION\n2\nENTITIES\n0\nLINE\n8\n0\n10\n0\n20\n0\n11\n10\n21\n5\n0\nENDSEC\n0\nEOF"
    let crlf = try DXFParser.parse(unix.replacingOccurrences(of: "\n", with: "\r\n"))
    let reference = try DXFParser.parse(unix)
    XCTAssertEqual(crlf.contours, reference.contours)
    XCTAssertEqual(crlf.bounds.width, 10, accuracy: 1e-9)
  }
  func testDXFRejectsBulges() {
    XCTAssertThrowsError(
      try DXFParser.parse(
        "0\nSECTION\n2\nENTITIES\n0\nLWPOLYLINE\n90\n2\n10\n0\n20\n0\n42\n1\n10\n10\n20\n0\n0\nENDSEC\n0\nEOF"
      ))
  }
  func testGerberRegionOrientationIsIgnored() throws {
    let head = "%FSLAX36Y36*%%MOMM*%%ADD10C,4*%G01*G36*X0Y0D02*"
    let flash = "G37*D10*X5000000Y5000000D03*M02*"
    let clockwise = try GerberParser.parse(
      head + "X0Y10000000D01*X10000000Y10000000D01*X10000000Y0D01*X0Y0D01*" + flash)
    let counter = try GerberParser.parse(
      head + "X10000000Y0D01*X10000000Y10000000D01*X0Y10000000D01*X0Y0D01*" + flash)
    XCTAssertEqual(clockwise.area, 100, accuracy: 1e-6)
    XCTAssertEqual(counter.area, 100, accuracy: 1e-6)
    XCTAssertTrue(Geometry.contains(Point(5, 5), in: clockwise.contours))
  }
  func testGerberZeroWidthOutline() throws {
    let l = try GerberParser.parse(
      "%FSLAX24Y24*%%MOMM*%%ADD10C,0*%D10*X0Y0D02*X300000Y0D01*X300000Y200000D01*X0Y200000D01*X0Y0D01*M02*"
    )
    XCTAssertEqual(l.kind, .geometry)
    XCTAssertEqual(l.bounds.width, 30, accuracy: 1e-9)
    XCTAssertEqual(l.bounds.height, 20, accuracy: 1e-9)
    let cut = try BoardOutline.cutout(l, settings: Machining(), tabs: 0)
    XCTAssertGreaterThan(cut.contours.count, 0)
  }
  func testMalformedNumbersThrowInsteadOfTrapping() {
    let huge = "99999999999999999999"
    for text in [
      "M48\nMETRIC\nT\(huge)C0.8\n%\nT1\nX1.0Y1.0\nM30",
      "M48\nMETRIC\nT1C0.8\n%\nT\(huge)\nX1.0Y1.0\nM30",
    ] {
      XCTAssertThrowsError(try ExcellonParser.parse(text))
    }
    let head = "%FSLAX24Y24*%%MOMM*%%ADD10C,1*%"
    for text in [
      head + "D\(huge)*X0Y0D03*M02*",
      head + "%SRX\(huge)Y1*%D10*X0Y0D03*%SR*%M02*",
      "%FSLAX24Y24*%%MOMM*%%ADD10P,1Xnan*%D10*X0Y0D03*M02*",
    ] {
      XCTAssertThrowsError(try GerberParser.parse(text))
    }
    XCTAssertThrowsError(
      try DXFParser.parse(
        "0\nSECTION\n2\nENTITIES\n0\nLWPOLYLINE\n70\nnan\n10\n0\n20\n0\n10\n5\n20\n0\n0\nENDSEC\n0\nEOF"
      ))
  }
  func testGerberPolygonAndObround() throws {
    let l = try GerberParser.parse(
      "%FSLAX24Y24*%%MOMM*%%ADD10O,4X2*%%ADD11P,2X6X30*%D10*X0Y0D03*D11*X100000Y0D03*M02*")
    XCTAssertTrue(Geometry.contains(Point(0, 0), in: l.contours))
    XCTAssertTrue(Geometry.contains(Point(10, 0), in: l.contours))
    XCTAssertEqual(
      Geometry.bounds([l.contours.max { $0.length < $1.length }!]).width, 4, accuracy: 0.001)
  }
  func testSVGExportRoundtrip() throws {
    let l = try board()
    let r = try SVGParser.parse(Export.svg(l))
    XCTAssertEqual(r.bounds.width, l.bounds.width, accuracy: 0.001)
    XCTAssertEqual(r.bounds.height, l.bounds.height, accuracy: 0.001)
  }
  func testSVGExportRoundtripKeepsCoordinates() throws {
    let square = Contour(Bounds(minX: 1, minY: 2, maxX: 11, maxY: 12).polygon.points, closed: true)
    let line = Contour([Point(0, 0), Point(5, 3)], closed: false)
    let l = Layer(name: "T", kind: .geometry, contours: [square, line])
    let r = try SVGParser.parse(Export.svg(l))
    XCTAssertEqual(r.bounds.minX, l.bounds.minX, accuracy: 1e-6)
    XCTAssertEqual(r.bounds.minY, l.bounds.minY, accuracy: 1e-6)
    XCTAssertEqual(r.bounds.maxX, l.bounds.maxX, accuracy: 1e-6)
    XCTAssertEqual(r.bounds.maxY, l.bounds.maxY, accuracy: 1e-6)
    let third = try SVGParser.parse(
      "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10mm\" height=\"10mm\" viewBox=\"0 0 10 10\"><rect x=\"2\" y=\"3\" width=\"4\" height=\"4\"/></svg>")
    XCTAssertEqual(third.bounds.minX, 2, accuracy: 1e-6)
    XCTAssertEqual(third.bounds.minY, 3, accuracy: 1e-6)
  }
  func testGCodeExportRoundtrip() throws {
    let l = try CAM.isolation(board(), settings: Machining())
    let nc = try CAM.gcode(l, settings: Machining())
    let parsed = try GCodeParser.parse(nc.gcode!)
    XCTAssertEqual(parsed.pathLength, l.pathLength, accuracy: 0.02)
  }
  func testReferenceArtifacts() throws {
    guard let folder = ProcessInfo.processInfo.environment["COPPERCAM_REFERENCE_DIR"] else {
      return
    }
    let dir = URL(fileURLWithPath: folder)
    let l = try board()
    var s = Machining()
    s.passes = 2
    let iso = try CAM.isolation(l, settings: s)
    let nc = try CAM.gcode(iso, settings: s)
    var project = Project()
    project.layers = [l, iso, nc]
    project.machining = s
    try project.encoded().write(to: dir.appendingPathComponent("native-reference.coppercam"))
    try Export.svg(iso).write(
      to: dir.appendingPathComponent("native-reference.svg"), atomically: true, encoding: .utf8)
    try nc.gcode!.write(
      to: dir.appendingPathComponent("native-reference.nc"), atomically: true, encoding: .utf8)
  }
  func testVBitEffectiveWidth() throws {
    let t = Cutter.makeraPCB[0]
    let width = try t.effectiveDiameter(depth: -0.1)
    XCTAssertEqual(width, 0.253589838, accuracy: 0.000001)
  }
  func testMakeraToolModes() {
    XCTAssertEqual(MachineProfile.air.change, .manualM6)
    XCTAssertEqual(MachineProfile.carvera.change, .automaticM6)
    XCTAssertEqual(MachineProfile.generic.change, .separateFiles)
  }
  func testSetupRoundtripAndDuplicateTool() throws {
    var p = Project()
    p.fabrication = FabricationSetup()
    let r = try Project.decode(p.encoded())
    XCTAssertEqual(r.fabrication, p.fabrication)
    p.fabrication!.tools[1].number = 2
    XCTAssertThrowsError(try Project.decode(p.encoded()))
  }
  func testJobToolChangesAndGRBLFiles() throws {
    var p = Project()
    let l = try board()
    p.layers = [l]
    var setup = FabricationSetup()
    setup.origin = Point(5, 5)
    setup.machine = .air
    let step = JobStep(
      name: "Isolation", layerID: l.id, toolID: setup.tools[0].id, operation: .isolation,
      depth: -0.08)
    let air = try JobBuilder.build(project: p, setup: setup, steps: [step])
    XCTAssertTrue(air.files[0].code.contains("M6 T2"))
    XCTAssertTrue(air.files[0].code.contains("M3 S12000"))
    setup.machine = .generic
    let generic = try JobBuilder.build(project: p, setup: setup, steps: [step])
    XCTAssertEqual(generic.files.count, 1)
    XCTAssertFalse(generic.files[0].code.contains("M6"))
    setup.stockWidth = 1
    XCTAssertThrowsError(try JobBuilder.build(project: p, setup: setup, steps: [step]))
  }
  func testJobRejectsCutoutBeforeOtherOperations() throws {
    var p = Project()
    let l = try board()
    p.layers = [l]
    let setup = FabricationSetup()
    let step = JobStep(
      name: "Cutout", layerID: l.id, toolID: setup.tools[1].id, operation: .cutout, depth: -1.7)
    XCTAssertThrowsError(try JobBuilder.build(project: p, setup: setup, steps: [step, step]))
  }
  func testHeightMapInterpolationAndCoverage() throws {
    let m = try HeightMap.csv("x,y,z\n0,0,0\n10,0,1\n0,10,2\n10,10,3")
    let z = try m.height(at: Point(5, 5))
    XCTAssertEqual(z, 1.5, accuracy: 0.00001)
    XCTAssertThrowsError(try m.height(at: Point(11, 0)))
    XCTAssertThrowsError(try HeightMap.csv("0,0,0\n1,0,0\n0,1,0"))
  }
  func testCompensatedCutAndSafeZ() throws {
    let m = try HeightMap(xs: [0, 10], ys: [0, 10], offsets: [0, 1, 0, 1])
    let l = Layer(
      name: "path", kind: .toolpath,
      contours: [Contour([Point(0, 5), Point(10, 5)], closed: false)])
    var s = Machining()
    s.depth = -0.1
    let nc = try CAM.gcode(l, settings: s, heightMap: m)
    XCTAssertTrue(nc.gcode!.contains("X10.0000 Y5.0000 Z0.9000"))
    s.safeZ = 0.5
    XCTAssertThrowsError(try CAM.gcode(l, settings: s, heightMap: m))
  }
  func testRejectDoubleLeveling() throws {
    var p = Project()
    p.heightMap = try HeightMap(xs: [0, 1], ys: [0, 1], offsets: [0, 0, 0, 0])
    var setup = FabricationSetup()
    setup.machine = .air
    setup.controllerLeveling = true
    XCTAssertThrowsError(try JobBuilder.build(project: p, setup: setup, steps: []))
  }
  func testDistanceWitnessCrossingAndParallel() throws {
    let a = Contour([Point(0, 0), Point(10, 0)], closed: false)
    let b = Contour([Point(5, -1), Point(5, 1)], closed: false)
    let d = try Distances.minimum([a], [b])
    XCTAssertEqual(d.distance, 0, accuracy: 1e-9)
    let e = try Distances.minimum([a], [a.map { Point($0.x, $0.y + 2) }])
    XCTAssertEqual(e.distance, 2, accuracy: 1e-9)
  }
  func testDFMClearanceAndDrillFindings() throws {
    let copper = Layer(
      name: "copper", kind: .copper,
      contours: [
        Bounds(minX: 0, minY: 0, maxX: 1, maxY: 1).polygon,
        Bounds(minX: 1.1, minY: 0, maxX: 2, maxY: 1).polygon,
      ])
    let drill = Layer(name: "drill", kind: .drill, drills: [Drill(Point(0, 0), diameter: 0.1)])
    let f = try ManufacturingChecks.run(copper: copper, drills: drill)
    XCTAssertTrue(f.contains { $0.title == "Copper clearance" })
    XCTAssertTrue(f.contains { $0.title == "Small drill" })
    XCTAssertTrue(f.contains { $0.title.hasPrefix("Annular") })
  }
  func testEdgeCheckUsesDerivedBoardBoundary() throws {
    let edge = try GerberParser.parse(
      "%FSLAX46Y46*%%MOMM*%%ADD10C,0.1*%D10*X0Y0D02*X30000000Y0D01*X30000000Y20000000D01*X0Y20000000D01*X0Y0D01*M02*",
      name: "Edge_Cuts.gm1")
    let pad = Layer(
      name: "pad", kind: .copper, contours: [Bounds(minX: 14, minY: 9, maxX: 16, maxY: 11).polygon])
    let gerberEdge = try ManufacturingChecks.run(copper: pad, outline: edge)
    XCTAssertFalse(gerberEdge.contains { $0.title == "Copper to board edge" })
    // An inner cutout drawn with the same winding as the outer boundary must still be a hole.
    let outer = Bounds(minX: 0, minY: 0, maxX: 30, maxY: 20).polygon
    let cutout = Bounds(minX: 10, minY: 5, maxX: 20, maxY: 15).polygon
    let holed = Layer(name: "outline", kind: .geometry, contours: [outer, cutout])
    let inCutout = Layer(
      name: "pad", kind: .copper, contours: [Bounds(minX: 14, minY: 9, maxX: 16, maxY: 11).polygon])
    let onBoard = Layer(
      name: "pad", kind: .copper, contours: [Bounds(minX: 2, minY: 2, maxX: 4, maxY: 4).polygon])
    let bad = try ManufacturingChecks.run(copper: inCutout, outline: holed)
    let good = try ManufacturingChecks.run(copper: onBoard, outline: holed)
    XCTAssertTrue(bad.contains { $0.title == "Copper to board edge" })
    XCTAssertFalse(good.contains { $0.title == "Copper to board edge" })
  }
  func testSharedPanelKeepsDrillRegistration() throws {
    let copper = try board()
    let drill = Layer(name: "drill", kind: .drill, drills: [Drill(Point(5, 5), diameter: 0.8)])
    let result = try BoardLayout.panel(
      [copper, drill], boundary: Bounds(minX: 0, minY: 0, maxX: 20, maxY: 10), columns: 2, rows: 1,
      gap: 3)
    XCTAssertEqual(result[1].drills[1].position, Point(28, 5))
    XCTAssertEqual(result[0].bounds.maxX, copper.bounds.maxX + 23, accuracy: 0.001)
  }
  func testRigidAlignmentAndFlipRoundtrip() throws {
    let l = Layer(
      name: "line", kind: .geometry,
      contours: [Contour([Point(0, 0), Point(10, 0)], closed: false)])
    let a = try BoardLayout.align(
      l, sourceA: Point(0, 0), sourceB: Point(10, 0), targetA: Point(2, 3), targetB: Point(2, 13))
    XCTAssertEqual(a.contours[0].points[1].y, 13, accuracy: 0.0001)
    XCTAssertThrowsError(
      try BoardLayout.align(
        l, sourceA: Point(0, 0), sourceB: Point(10, 0), targetA: Point(0, 0), targetB: Point(20, 0))
    )
    let f = try BoardLayout.flip(BoardLayout.flip([l], axisX: 3), axisX: 3)
    XCTAssertEqual(f[0].contours, l.contours)
  }
  func testStitchedOutlineAndOpenFailure() throws {
    let lines = [
      Contour([Point(0, 0), Point(10, 0)], closed: false),
      Contour([Point(10, 10), Point(10, 0)], closed: false),
      Contour([Point(10, 10), Point(0, 0)], closed: false),
    ]
    let r = try BoardOutline.stitched(lines)
    XCTAssertEqual(r.count, 1)
    XCTAssertEqual(r[0].signedArea, 50, accuracy: 0.001)
    XCTAssertThrowsError(try BoardOutline.stitched(Array(lines.prefix(2))))
  }
  func testActualCutoutTabsPreserveLength() throws {
    let l = Layer(
      name: "triangle", kind: .geometry,
      contours: [Contour([Point(0, 0), Point(20, 0), Point(10, 20)])])
    var s = Machining()
    s.diameter = 1
    s.margin = 0
    s.tabWidth = 2
    let full = try BoardOutline.cutout(l, settings: s, tabs: 0)
    let tabbed = try BoardOutline.cutout(l, settings: s, tabs: 4)
    XCTAssertEqual(tabbed.contours.count, 4)
    XCTAssertEqual(full.pathLength - tabbed.pathLength, 12, accuracy: 0.02)
    XCTAssertTrue(full.bounds.width < 22)
  }
  func testOutlineTabsSitOnStraightEdges() throws {
    let l = Layer(
      name: "board", kind: .geometry,
      contours: [Bounds(minX: 0, minY: 0, maxX: 40, maxY: 20).polygon])
    var s = Machining()
    s.diameter = 1
    s.margin = 0
    s.tabWidth = 2
    let cut = try BoardOutline.cutout(l, settings: s, tabs: 4)
    XCTAssertEqual(cut.contours.count, 4)
    var centres: [Point] = []
    for (k, path) in cut.contours.enumerated() {
      let start = try XCTUnwrap(path.points.last)
      let end = try XCTUnwrap(cut.contours[(k + 1) % 4].points.first)
      // A full-width straight bridge: both ends on the same edge, one tab gap apart.
      XCTAssertTrue(abs(start.x - end.x) < 1e-6 || abs(start.y - end.y) < 1e-6)
      XCTAssertEqual(start.distance(to: end), 3, accuracy: 1e-6)
      centres.append(Point((start.x + end.x) / 2, (start.y + end.y) / 2))
    }
    for expected in [Point(20, -0.5), Point(40.5, 10), Point(20, 20.5), Point(-0.5, 10)] {
      XCTAssertTrue(centres.contains { $0.distance(to: expected) < 0.05 })
    }
  }
  func testRestMachiningReportsResidualAndToolDiameters() throws {
    let l = Layer(
      name: "pocket", kind: .geometry,
      contours: [Bounds(minX: 0, minY: 0, maxX: 10, maxY: 10).polygon])
    let r = try RestMachining.clear(l, diameters: [2, 0.5], settings: Machining())
    XCTAssertTrue(r.removedArea > 90)
    XCTAssertTrue(r.residual.area < l.area)
    XCTAssertEqual(r.paths[0].toolDiameter, 2)
    for path in r.paths {
      let swept = try RestMachining.swept(path.contours, diameter: path.toolDiameter!)
      let outside = try Geometry.boolean(swept, l.contours, operation: 3)
      XCTAssertTrue(abs(outside.reduce(0) { $0 + $1.signedArea }) < 0.1)
    }
  }
  func testRestMachiningSmallerCutterClearsLargerCuttersCorners() throws {
    let r = Bounds(minX: 0, minY: 0, maxX: 10, maxY: 10)
    let l = Layer(name: "square", kind: .geometry, contours: [r.polygon])
    let big = try RestMachining.clear(l, diameters: [4], settings: Machining())
    let both = try RestMachining.clear(l, diameters: [4, 1], settings: Machining())
    XCTAssertEqual(big.residual.area, 3.47, accuracy: 0.01)
    XCTAssertEqual(both.residual.area, 0.215, accuracy: 0.02)
    XCTAssertEqual(both.paths.count, 2)
    let small = try XCTUnwrap(both.paths.last)
    XCTAssertEqual(small.toolDiameter, 1)
    XCTAssertFalse(small.contours.isEmpty)
    let safe = [r.expanded(-0.5 + 0.000001).polygon]
    for q in small.contours.flatMap(\.points) { XCTAssertTrue(Geometry.contains(q, in: safe)) }
  }
  func testRestMachiningRejectsDuplicateAndReportsNoFit() throws {
    let l = Layer(
      name: "tiny", kind: .geometry,
      contours: [Bounds(minX: 0, minY: 0, maxX: 0.1, maxY: 0.1).polygon])
    XCTAssertThrowsError(try RestMachining.clear(l, diameters: [1, 1], settings: Machining()))
    let r = try RestMachining.clear(l, diameters: [1], settings: Machining())
    XCTAssertTrue(r.paths.isEmpty)
    XCTAssertEqual(r.residual.area, l.area, accuracy: 0.0001)
  }
  func testGerberMacroVariablesAndClearExposure() throws {
    let l = try GerberParser.parse(
      "%FSLAX24Y24*%%MOMM*%%AMRING*$2=$1/2*1,1,$1,0,0*1,0,$2,0,0*%%ADD10RING,4*%D10*X0Y0D03*M02*")
    XCTAssertFalse(Geometry.contains(Point(0, 0), in: l.contours))
    XCTAssertTrue(Geometry.contains(Point(1.5, 0), in: l.contours))
    XCTAssertEqual(l.bounds.width, 4, accuracy: 0.01)
  }
  func testGerberApertureRotationScaleMirror() throws {
    let l = try GerberParser.parse(
      "%FSLAX24Y24*%%MOMM*%%ADD10R,2X1*%%LR90*%%LS2*%%LMX*%D10*X30000Y40000D03*M02*")
    XCTAssertEqual(l.bounds.width, 2, accuracy: 0.001)
    XCTAssertEqual(l.bounds.height, 4, accuracy: 0.001)
    XCTAssertEqual(l.bounds.center.x, 3, accuracy: 0.001)
  }
  func testGerberSingleQuadrantArc() throws {
    let l = try GerberParser.parse(
      "%FSLAX24Y24*%%MOMM*%%ADD10C,0.1*%D10*G74*X10000Y0D02*G03X0Y10000I10000J0D01*M02*")
    XCTAssertTrue(l.follow[0].length > 1.5)
    XCTAssertTrue(l.follow[0].length < 1.6)
  }
  func testGerberMacroThermalAndOutline() throws {
    let t = try GerberParser.parse(
      "%FSLAX24Y24*%%MOMM*%%AMT*7,0,0,4,2,0.2,0*%%ADD10T*%D10*X0Y0D03*M02*")
    XCTAssertFalse(Geometry.contains(Point(1.5, 0), in: t.contours))
    XCTAssertTrue(Geometry.contains(Point(1, 1), in: t.contours))
    let p = try GerberParser.parse(
      "%FSLAX24Y24*%%MOMM*%%AMP*4,1,3,0,0,2,0,0,2,0,0,0*%%ADD10P*%D10*X0Y0D03*M02*")
    XCTAssertEqual(p.area, 2, accuracy: 0.001)
  }
  func testGerberMacroInvalidExpression() {
    XCTAssertThrowsError(
      try GerberParser.parse("%FSLAX24Y24*%%MOMM*%%AMB*1,1,1/0,0,0*%%ADD10B*%D10*X0Y0D03*M02*"))
  }
  func testPadExtractionAndMarkers() throws {
    let l = try board()
    let d = try Artwork.extractDrills(l, diameter: 0.8)
    XCTAssertEqual(d.drills.count, 2)
    XCTAssertEqual(d.drills[0].position, Point(5, 5))
    let m = try Artwork.markers(bounds: l.bounds, size: 2, width: 0.2, margin: 2)
    XCTAssertEqual(m.contours.count, 4)
  }
  func testThievingClearance() throws {
    let l = Layer(
      name: "copper", kind: .copper, contours: [Bounds(minX: 2, minY: 2, maxX: 8, maxY: 8).polygon])
    let t = try Artwork.thieving(l, margin: 3, clearance: 0.5, diameter: 0.5, pitch: 1)
    XCTAssertFalse(t.contours.isEmpty)
    let collision = try Geometry.boolean(
      t.contours, Geometry.offset(l.contours, by: 0.49), operation: 1)
    XCTAssertTrue(collision.isEmpty)
  }
  func testQRAndPhysicalFilmExport() throws {
    let q = try Artwork.qr("Cupria PCB", width: 20)
    XCTAssertFalse(q.contours.isEmpty)
    XCTAssertTrue(q.bounds.width < 20)
    let pdf = try Artwork.filmPDF(q)
    XCTAssertTrue(pdf.starts(with: Data("%PDF".utf8)))
    let imported = try Artwork.pdf(pdf)
    XCTAssertFalse(imported.contours.isEmpty)
  }
  func testRasterImportKeepsImageUpright() throws {
    // A 10×10 RGB PNG whose top three rows are black (written byte by byte, no image library).
    let png = try XCTUnwrap(
      Data(
        base64Encoded:
          "iVBORw0KGgoAAAANSUhEUgAAAAoAAAAKCAIAAAACUFjqAAAAEUlEQVR42mNgoCX4jxcMXWkArl3RL/PEgF4AAAAASUVORK5CYII="
      ))
    let raster = try Artwork.raster(png, widthMM: 10)
    XCTAssertEqual(raster.bounds.minY, 7, accuracy: 1e-9)
    XCTAssertEqual(raster.bounds.maxY, 10, accuracy: 1e-9)
  }
  func testPDFImportKeepsPhysicalScale() throws {
    // Film PDF round trip of an asymmetric layer: wide bar on top, small square bottom-left.
    let layer = Layer(
      name: "art", kind: .copper,
      contours: [
        Bounds(minX: 0, minY: 6, maxX: 10, maxY: 10).polygon,
        Bounds(minX: 0, minY: 0, maxX: 2, maxY: 2).polygon,
      ])
    let imported = try Artwork.pdf(Artwork.filmPDF(layer, margin: 2))
    XCTAssertTrue(Geometry.contains(Point(10, 10), in: imported.contours))
    XCTAssertFalse(Geometry.contains(Point(10, 3), in: imported.contours))
    XCTAssertTrue(Geometry.contains(Point(3, 3), in: imported.contours))
    XCTAssertEqual(imported.bounds.maxX, 12, accuracy: 0.2)
    XCTAssertEqual(imported.bounds.maxY, 12, accuracy: 0.2)
  }
  func testQRModulesFollowTheSymbolGrid() throws {
    // "Cupria PCB" is 10 bytes: version 1 at level M, 21 modules. 21 + 8 quiet-zone modules over
    // 29 mm make each module 1 mm, starting 4 mm in from the requested square.
    let q = try Artwork.qr("Cupria PCB", width: 29)
    XCTAssertEqual(q.minimumExportMargin ?? 0, 4, accuracy: 1e-9)
    XCTAssertEqual(q.bounds.minX, 4, accuracy: 1e-9)
    XCTAssertEqual(q.bounds.minY, 4, accuracy: 1e-9)
    XCTAssertEqual(q.bounds.maxX, 25, accuracy: 1e-9)
    XCTAssertEqual(q.bounds.maxY, 25, accuracy: 1e-9)
    // Centre of module (column, row); row 0 is the top of the symbol.
    func dark(_ column: Int, _ row: Int) -> Bool {
      Geometry.contains(Point(4.5 + Double(column), 24.5 - Double(row)), in: q.contours)
    }
    // Every version and mask shares the finder patterns and the timing patterns.
    for corner in [(0, 0), (14, 0), (0, 14)] {
      for i in 0..<7 {
        XCTAssertTrue(dark(corner.0 + i, corner.1))  // finder top edge
        XCTAssertTrue(dark(corner.0, corner.1 + i))  // finder left edge
      }
      XCTAssertFalse(dark(corner.0 + 1, corner.1 + 1))  // finder light ring
      XCTAssertTrue(dark(corner.0 + 3, corner.1 + 3))  // finder centre
    }
    XCTAssertFalse(dark(7, 0))  // separator
    for i in 8...12 { XCTAssertEqual(dark(i, 6), i % 2 == 0) }  // timing row
  }
  func testQRFilmIsMachineReadable() throws {
    #if !canImport(Vision)
      throw XCTSkip("Scanning the QR film needs Apple's Vision framework.")
    #else
    let q = try Artwork.qr("Cupria PCB", width: 30)
    let data = try Artwork.filmPDF(q)
    let provider = CGDataProvider(data: data as CFData)!
    let doc = CGPDFDocument(provider)!
    let page = doc.page(at: 1)!
    let box = page.getBoxRect(.mediaBox)
    let ctx = CGContext(
      data: nil, width: 512, height: 512, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: 512, height: 512))
    ctx.scaleBy(x: 512 / box.width, y: 512 / box.height)
    ctx.drawPDFPage(page)
    let req = VNDetectBarcodesRequest()
    try VNImageRequestHandler(cgImage: ctx.makeImage()!, options: [:]).perform([req])
    XCTAssertTrue(req.results?.contains { $0.payloadStringValue == "Cupria PCB" } ?? false)
    #endif
  }
  func testMachinePlacementDoesNotChangeToolpathInput() throws {
    var p = Project()
    let l = try board()
    p.layers = [l]
    var setup = FabricationSetup()
    setup.origin = Point(5, 5)
    let step = JobStep(
      name: "isolate", layerID: l.id, toolID: setup.tools[0].id, operation: .isolation,
      depth: -0.08)
    p.fabrication = setup
    p.jobSteps = [step]
    let before = try JobBuilder.build(project: p, setup: setup, steps: [step])
    var placed = p
    setup.machineScene = .preset(for: setup.machine)
    setup.machineScene?.stockX = 55
    setup.machineScene?.registeredMachineID = setup.machine.id
    placed.fabrication = setup
    XCTAssertTrue(placed != p)
    XCTAssertTrue(placed.toolpathInput == p.toolpathInput)
    let after = try JobBuilder.build(project: placed, setup: setup, steps: [step])
    XCTAssertTrue(before.paths.map(\.contours) == after.paths.map(\.contours))
    placed.fabrication?.origin = Point(6, 5)
    XCTAssertTrue(placed.toolpathInput != p.toolpathInput)
  }
  /// Carvera job with a second stage: T2 and T3 steps after the solder mask, listed after stage 1.
  func twoStageJob() throws -> (Project, FabricationSetup, [JobStep]) {
    var (project, setup, steps) = try carveraJob()
    let copper = steps[0].layerID
    var mask = JobStep(
      name: "Mask pass", layerID: copper, toolID: setup.tools[0].id, operation: .isolation,
      depth: -0.05)
    mask.stage = .afterMask
    mask.origin = .planned
    var wide = JobStep(
      name: "Mask wide", layerID: copper, toolID: setup.tools[1].id, operation: .isolation,
      depth: -0.05)
    wide.stage = .afterMask
    steps += [mask, wide]
    project.jobSteps = steps
    return (project, setup, steps)
  }
  func nonEmptyLines(_ code: String) -> [String] {
    code.components(separatedBy: "\n").filter { !$0.isEmpty }
  }
  func testStageGroupsDefaultsAndOldStepsDecode() throws {
    let groups: [JobOperation: JobGroup] = [
      .isolation: .copper, .clearing: .copper, .drilling: .holes, .holeMilling: .holes,
      .cutout: .outline, .preparedPaths: .custom, .maskOpening: .mask,
    ]
    for operation in JobOperation.allCases {
      XCTAssertEqual(operation.group, groups[operation])
      XCTAssertEqual(operation.defaultStage, operation == .maskOpening ? .afterMask : .machining)
    }
    XCTAssertEqual(JobStage.machining.title, "Machining")
    XCTAssertEqual(JobStage.afterMask.title, "After solder mask")
    XCTAssertEqual(JobStage.machining.shortTitle, "Before mask")
    XCTAssertEqual(JobStage.afterMask.shortTitle, "After mask")
    XCTAssertEqual(JobGroup.allCases.map(\.title), ["Copper", "Holes", "Outline", "Mask", "Custom"])
    var (project, _, steps) = try twoStageJob()
    XCTAssertEqual(steps[0].resolvedStage, .machining)
    XCTAssertEqual(steps[4].resolvedStage, .afterMask)
    // A project saved before stages existed has neither key.
    let plain = try Project.decode(project.encoded())
    XCTAssertTrue(plain.jobSteps?[4].stage == .afterMask)
    XCTAssertTrue(plain.jobSteps?[4].origin == .planned)
    for i in steps.indices {
      steps[i].stage = nil
      steps[i].origin = nil
    }
    project.jobSteps = steps
    let old = String(decoding: try project.encoded(), as: UTF8.self)
    XCTAssertFalse(old.contains("afterMask"))
    XCTAssertFalse(old.contains("planned"))
    XCTAssertFalse(old.contains("\"stage\""))
    let reopened = try Project.decode(Data(old.utf8))
    XCTAssertEqual(reopened.jobSteps, steps)
    XCTAssertEqual(reopened.jobSteps?[4].resolvedStage, .machining)
    XCTAssertTrue(reopened.jobSteps?[4].origin == nil)
  }
  func testSingleStageOutputIsUnchanged() throws {
    let (project, setup, steps) = try carveraJob()
    let plain = try JobBuilder.build(project: project, setup: setup, steps: steps)
    var explicit = steps
    for i in explicit.indices {
      explicit[i].stage = .machining
      explicit[i].origin = .manual
    }
    let tagged = try JobBuilder.build(project: project, setup: setup, steps: explicit)
    XCTAssertEqual(plain.files.map(\.name), ["00_complete_job.nc"])
    XCTAssertEqual(plain.files.map(\.code), tagged.files.map(\.code))
    XCTAssertFalse(plain.files[0].code.contains("STAGE"))
    XCTAssertEqual(plain.stages.count, 1)
    XCTAssertEqual(plain.stages[0].stage, .machining)
    XCTAssertEqual(plain.stages[0].fileNames, ["00_complete_job.nc"])
    XCTAssertEqual(plain.stages[0].toolSequence, plain.toolSequence)
    XCTAssertEqual(plain.stages[0].toolChanges, plain.toolChanges)
    XCTAssertEqual(plain.stages[0].minutes, plain.cuttingMinutes, accuracy: 1e-9)
    XCTAssertFalse(plain.stages[0].startsWithPause)
    // A lone stage-2 job is a single program too, and "per stage" then means the one file.
    var only = steps
    for i in only.indices { only[i].stage = .afterMask }
    var split = setup
    split.output = .perStage
    let lone = try JobBuilder.build(project: project, setup: split, steps: only)
    XCTAssertEqual(lone.files.map(\.name), ["00_complete_job.nc"])
    XCTAssertEqual(lone.stages.map(\.stage), [.afterMask])
    split.output = .perStep
    let perStep = try JobBuilder.build(project: project, setup: split, steps: steps)
    XCTAssertEqual(
      perStep.files.map(\.name), ["01_T2.nc", "02_T4.nc", "03_T3.nc", "04_T3.nc"])
    let (_, _, sheet) = try exportedNames(plain, project, setup, steps)
    XCTAssertFalse(sheet.contains("STAGES"))
    XCTAssertFalse(sheet.contains("solder mask"))
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    try JobExport.write(plain, project: project, setup: setup, steps: steps, to: dir)
    let manifest = try String(
      contentsOf: dir.appendingPathComponent("manifest.json"), encoding: .utf8)
    XCTAssertFalse(manifest.contains("stages"))
  }
  func testTwoStageCombinedProgramPausesAtTheToolChange() throws {
    let (project, setup, steps) = try twoStageJob()
    let package = try JobBuilder.build(project: project, setup: setup, steps: steps)
    XCTAssertEqual(package.files.map(\.name), ["00_complete_job.nc"])
    let lines = nonEmptyLines(package.files[0].code)
    XCTAssertEqual(lines[0], "(Cupria - Makera Carvera Air)")
    XCTAssertEqual(lines.filter { $0.hasPrefix("(Cupria") }.count, 1)
    for word in ["G21", "G90", "G17", "G94", "G54"] {
      XCTAssertEqual(lines.filter { $0 == word }.count, 1)
    }
    XCTAssertEqual(Array(lines.suffix(2)), ["M5", "M30"])
    XCTAssertEqual(lines.filter { $0 == "M30" || $0 == "M2" }.count, 1)
    // The cutout reuses T3 inside stage 1: no extra change there.
    XCTAssertEqual(
      lines.filter { $0.hasPrefix("M6 ") }, ["M6 T2", "M6 T4", "M6 T3", "M6 T2", "M6 T3"])
    XCTAssertEqual(lines.filter { $0.hasPrefix("(==== STAGE") }.count, 2)
    XCTAssertTrue(lines.contains("(==== STAGE 1: Machining ====)"))
    let banner = try XCTUnwrap(lines.firstIndex(of: "(==== STAGE 2: After solder mask ====)"))
    XCTAssertTrue(lines[banner + 1].hasPrefix("G0 Z"))
    XCTAssertEqual(lines[banner + 2], "M5")
    XCTAssertTrue(lines[banner + 3].hasPrefix("(PAUSE FOR SOLDER MASK"))
    XCTAssertFalse(lines.joined().contains(";"))
    let change = try XCTUnwrap(lines[banner...].firstIndex { $0.hasPrefix("M6 ") })
    XCTAssertEqual(lines[banner...change].filter { $0.hasPrefix("M6 ") }.count, 1)
    XCTAssertEqual(lines[change], "M6 T2")
    XCTAssertTrue(lines[change - 1].hasPrefix("(TOOL CHANGE: T2 "))
    XCTAssertTrue(lines[change + 1].hasPrefix("(Tool diameter "))
    XCTAssertTrue(lines[change + 2].hasPrefix("M3 S"))
    XCTAssertEqual(lines[change + 3], "G4 S2")
    // The spindle is stopped before every change, also at the boundary.
    let lastM3 = try XCTUnwrap(lines[..<change].lastIndex { $0.hasPrefix("M3 ") })
    let lastM5 = try XCTUnwrap(lines[..<change].lastIndex { $0 == "M5" })
    XCTAssertGreaterThan(lastM5, lastM3)
    let parsed = try GCodeParser.parse(package.files[0].code)
    XCTAssertTrue(parsed.pathLength > 0)
    // Per stage.
    XCTAssertEqual(package.stages.map(\.stage), [.machining, .afterMask])
    XCTAssertEqual(package.stages.map(\.id), [.machining, .afterMask])
    XCTAssertEqual(package.stages[0].toolSequence, [2, 4, 3])
    XCTAssertEqual(package.stages[1].toolSequence, [2, 3])
    XCTAssertEqual(package.stages.map(\.toolChanges), [2, 1])
    XCTAssertEqual(package.stages.map(\.startsWithPause), [false, true])
    XCTAssertEqual(
      package.stages.map(\.fileNames), [["00_complete_job.nc"], ["00_complete_job.nc"]])
    XCTAssertEqual(package.stages[0].summaries.map(\.name), ["Isolation", "Drilling", "Wide isolation", "Outline"])
    XCTAssertEqual(package.stages[1].summaries.map(\.name), ["Mask pass", "Mask wide"])
    XCTAssertEqual(package.toolSequence, [2, 4, 3, 2, 3])
    XCTAssertEqual(package.toolChanges, 4)
    XCTAssertEqual(
      package.stages.reduce(0) { $0 + $1.minutes }, package.cuttingMinutes, accuracy: 1e-9)
    XCTAssertEqual(package.summaries.count, 6)
    // Plain GRBL/LinuxCNC: one preamble, one M2, the same boundary.
    var linux = setup
    linux.machine = .linuxCNC
    let grbl = try JobBuilder.build(project: project, setup: linux, steps: steps)
    let g = nonEmptyLines(grbl.files[0].code)
    XCTAssertEqual(grbl.files.count, 1)
    XCTAssertEqual(g.filter { $0 == "(Cupria ordered PCB job)" }.count, 1)
    XCTAssertEqual(Array(g.suffix(2)), ["M5", "M2"])
    XCTAssertEqual(g.filter { $0 == "M2" }.count, 1)
    XCTAssertEqual(g.filter { $0.hasPrefix("M6 ") }.count, 5)
    let gb = try XCTUnwrap(g.firstIndex(of: "(==== STAGE 2: After solder mask ====)"))
    XCTAssertTrue(g[gb + 3].hasPrefix("(PAUSE FOR SOLDER MASK"))
    let gc = try XCTUnwrap(g[gb...].firstIndex { $0.hasPrefix("M6 ") })
    XCTAssertEqual(g[gc], "M6 T2")
  }
  func testCombinedStageBoundaryNeedsADifferentTool() throws {
    var (project, setup, steps) = try twoStageJob()
    // Stage 1 ends with T3; make stage 2 start with it too.
    steps[4].toolID = setup.tools[1].id
    project.jobSteps = steps
    var message = ""
    do { _ = try JobBuilder.build(project: project, setup: setup, steps: steps) } catch {
      message = error.localizedDescription
    }
    XCTAssertEqual(message, JobStages.pauseConflictMessage)
    XCTAssertTrue(message.contains("would not pause for the solder mask"))
    let issues = JobPreflight.evaluate(project)
    XCTAssertTrue(issues.contains { $0.id == "stagepause" && $0.blocking && $0.page == 5 })
    // One program per stage or per step has no such problem.
    for mode in [NCOutputMode.perStage, .perStep] {
      var other = setup
      other.output = mode
      project.fabrication = other
      let package = try JobBuilder.build(project: project, setup: other, steps: steps)
      XCTAssertEqual(package.stages.count, 2)
      XCTAssertFalse(package.stages[1].startsWithPause)
      XCTAssertFalse(JobPreflight.evaluate(project).contains { $0.id == "stagepause" })
    }
    // A single stage never has a boundary.
    XCTAssertFalse(
      JobStages.pauseConflict(steps.filter { $0.resolvedStage == .machining }, tools: setup.tools))
  }
  // MARK: Mask openings (#144)
  func kicadProject() throws -> Project {
    let set = try BoardSetImporter.load([try kicadFixtureFolder()])
    var p = Project()
    p.title = set.board.name
    p.layers = set.layers
    p.board = set.board
    return AirRecipe.apply(to: p)
  }
  func layer(_ project: Project, _ name: String) throws -> Layer {
    try XCTUnwrap(project.layers.first { $0.name == name })
  }
  /// Stage 1 (isolate F.Cu, cut out) plus a mask-opening step on `source`.
  func maskJob(source: String = "F.Mask") throws -> (Project, FabricationSetup, [JobStep]) {
    var project = try kicadProject()
    let setup = try XCTUnwrap(project.fabrication)
    let copper = try layer(project, "F.Cu")
    let outline = try layer(project, "Edge.Cuts")
    let mask = try layer(project, source)
    var opening = JobStep(
      name: "Mask openings", layerID: mask.id, toolID: setup.tools[3].id, operation: .maskOpening,
      depth: JobOperation.maskDepth)
    opening.stage = nil
    let steps = [
      JobStep(
        name: "Isolate", layerID: copper.id, toolID: setup.tools[0].id, operation: .isolation,
        depth: -0.1),
      JobStep(
        name: "Cut out", layerID: outline.id, toolID: setup.tools[1].id, operation: .cutout,
        depth: -1.7),
      opening,
    ]
    project.jobSteps = steps
    return (project, setup, steps)
  }
  func testMaskOpeningDefaultsAndToolSupport() throws {
    XCTAssertEqual(JobOperation.maskOpening.group, .mask)
    XCTAssertEqual(JobOperation.maskOpening.defaultStage, .afterMask)
    XCTAssertEqual(JobOperation.maskDepth, -0.05)
    XCTAssertEqual(JobOperation.maskOpening.defaultDepth(thickness: 1.6), -0.05)
    XCTAssertEqual(JobOperation.cutout.defaultDepth(thickness: 1.6), -1.7, accuracy: 1e-9)
    XCTAssertEqual(JobOperation.isolation.defaultDepth(thickness: 1.6), -0.1)
    let tools = FabricationSetup().tools
    let remover = try XCTUnwrap(tools.first { $0.kind == .maskRemover })
    let endMill = try XCTUnwrap(tools.first { $0.kind == .endMill })
    let vBit = try XCTUnwrap(tools.first { $0.kind == .vBit })
    let drill = try XCTUnwrap(tools.first { $0.kind == .drill })
    XCTAssertTrue(ToolLibrary.supports(remover, operation: .maskOpening))
    XCTAssertTrue(ToolLibrary.supports(endMill, operation: .maskOpening))
    XCTAssertFalse(ToolLibrary.supports(vBit, operation: .maskOpening))
    XCTAssertFalse(ToolLibrary.supports(drill, operation: .maskOpening))
    // A mask remover cuts nothing else.
    for operation in JobOperation.allCases where operation != .maskOpening && operation != .preparedPaths {
      XCTAssertFalse(ToolLibrary.supports(remover, operation: operation))
    }
    let (_, _, steps) = try maskJob()
    XCTAssertEqual(steps[2].resolvedStage, .afterMask)
    XCTAssertEqual(steps[2].depth, -0.05)
    // Old projects without the case still decode; the new operation round-trips.
    let again = try JSONDecoder().decode(JobStep.self, from: JSONEncoder().encode(steps[2]))
    XCTAssertEqual(again, steps[2])
    XCTAssertTrue(again.operation == .maskOpening)
  }
  func testMaskOpeningsComeFromTheMaskLayer() throws {
    let (project, setup, steps) = try maskJob()
    let mask = try layer(project, "F.Mask")
    XCTAssertTrue(MaskOpenings.isMaskLayer(mask))
    let package = try JobBuilder.build(project: project, setup: setup, steps: [steps[2]])
    XCTAssertEqual(package.stages.map(\.stage), [.afterMask])
    let summary = try XCTUnwrap(package.summaries.first)
    XCTAssertFalse(summary.skipped)
    XCTAssertEqual(summary.toolNumber, 5)
    XCTAssertTrue(summary.contextNotes.isEmpty)
    let region = try MaskOpenings.region(mask, options: JobOptions())
    XCTAssertEqual(region.count, 4)
    // Cutter-centre paths stay inside the four openings (offset by the work origin).
    let path = try XCTUnwrap(package.paths.first)
    let box = mask.bounds
    let b = path.bounds
    let origin = setup.origin
    XCTAssertTrue(b.minX >= box.minX + origin.x && b.maxX <= box.maxX + origin.x)
    XCTAssertTrue(b.minY >= box.minY + origin.y && b.maxY <= box.maxY + origin.y)
    for c in path.contours {
      let inside = c.points.allSatisfy {
        Geometry.contains($0 - origin, in: region)
      }
      XCTAssertTrue(inside)
    }
    // Every opening gets a pass: one pocket per pad centre.
    for pad in [Point(4, 4), Point(4, 8), Point(10, 4), Point(11.5, 10)] {
      let near = path.contours.contains { c in
        Geometry.bounds([c]).center.distance(to: pad + origin) < 0.3
      }
      XCTAssertTrue(near)
    }
    XCTAssertTrue(package.files[0].code.contains("T5"))
    // Depth is the editable step depth.
    var deeper = steps[2]
    deeper.depth = -0.1
    let other = try JobBuilder.build(project: project, setup: setup, steps: [deeper])
    XCTAssertTrue(other.files[0].code.contains("Z-0.1"))
    XCTAssertTrue(package.files[0].code.contains("Z-0.05"))
    // Expansion grows the openings.
    var grown = steps[2]
    var options = JobOptions()
    options.maskExpansion = 0.1
    grown.options = options
    let wide = try MaskOpenings.region(mask, options: options)
    let before = abs(region.reduce(0) { $0 + $1.signedArea })
    let after = abs(wide.reduce(0) { $0 + $1.signedArea })
    XCTAssertGreaterThan(after, before)
    _ = try JobBuilder.build(project: project, setup: setup, steps: [grown])
  }
  func testMaskOpeningsFallBackToThePadsOfTheCopper() throws {
    var (project, setup, steps) = try maskJob()
    let copper = try layer(project, "F.Cu")
    // No mask layer imported: the step points at the copper.
    project.layers.removeAll { $0.name == "F.Mask" }
    steps[2].layerID = copper.id
    project.jobSteps = steps
    XCTAssertFalse(MaskOpenings.isMaskLayer(copper))
    XCTAssertTrue(MaskOpenings.fromPads(copper, options: JobOptions()))
    let package = try JobBuilder.build(project: project, setup: setup, steps: [steps[2]])
    let summary = try XCTUnwrap(package.summaries.first)
    XCTAssertFalse(summary.skipped)
    XCTAssertTrue(summary.contextNotes.contains { $0.contains("No solder-mask layer") })
    let expected = try Artwork.mask(copper, expansion: 0).contours
    XCTAssertGreaterThan(expected.count, 0)
    // The explicit switch forces pads even on a mask layer, and false forces the layer.
    let mask = try kicadProject().layers.first { $0.name == "F.Mask" }!
    var forced = JobOptions()
    forced.maskFromPads = true
    XCTAssertTrue(MaskOpenings.fromPads(mask, options: forced))
    forced.maskFromPads = false
    XCTAssertFalse(MaskOpenings.fromPads(mask, options: forced))
    XCTAssertTrue(JobPreflight.evaluate(project).filter(\.blocking).isEmpty)
  }
  func testMaskFallbackOpensOnlyTheFlashedPadsNeverTracesOrPours() throws {
    // A 10 x 10 mm pour and one round 1 mm pad flashed beside it.
    let copper = try GerberParser.parse(
      "%FSLAX36Y36*%%MOMM*%%ADD10C,1*%G01*G36*X0Y0D02*X10000000Y0D01*X10000000Y10000000D01*X0Y10000000D01*X0Y0D01*G37*D10*X20000000Y5000000D03*M02*",
      name: "F_Cu.gbr")
    XCTAssertTrue(MaskOpenings.hasPads(copper))
    let region = try MaskOpenings.region(copper, options: JobOptions())
    let area = abs(region.reduce(0) { $0 + $1.signedArea })
    XCTAssertEqual(area, Double.pi * 0.25, accuracy: 0.02)
    XCTAssertTrue(Geometry.contains(Point(20, 5), in: region))
    XCTAssertFalse(Geometry.contains(Point(5, 5), in: region))
    var grown = JobOptions()
    grown.maskExpansion = 0.1
    let wide = try MaskOpenings.region(copper, options: grown)
    XCTAssertGreaterThan(abs(wide.reduce(0) { $0 + $1.signedArea }), area)
    // Copper without pad shapes cannot stand in for a mask layer.
    var plain = copper
    plain.padShapes = nil
    XCTAssertFalse(MaskOpenings.hasPads(plain))
    XCTAssertThrowsError(try MaskOpenings.region(plain, options: JobOptions()))
  }
  func testMaskStageWithoutALayerOrPadsIsLeftOutWithAWarning() throws {
    var project = try kicadProject()
    project.layers.removeAll { $0.name == "F.Mask" }
    for i in project.layers.indices { project.layers[i].padShapes = nil }
    project.fabrication = AirRecipe.apply(to: project).fabrication
    var options = PlanOptions()
    options.maskStage = true
    let result = try PCBPlanner.plan(project, options: options)
    XCTAssertFalse(result.project.jobSteps?.contains { $0.operation == .maskOpening } ?? true)
    XCTAssertTrue(result.report.warnings.contains { $0.contains("Mask openings need the solder-mask layer") })
    // With the flashed pads present the same request plans a mask step.
    let withPads = try kicadProject()
    var noMask = withPads
    noMask.layers.removeAll { $0.name == "F.Mask" }
    noMask.fabrication = AirRecipe.apply(to: noMask).fabrication
    let padded = try PCBPlanner.plan(noMask, options: options)
    XCTAssertTrue(padded.project.jobSteps?.contains { $0.operation == .maskOpening } ?? false)
  }
  func testNarrowMaskOpeningsAreSkippedAndSaid() throws {
    var layer = Layer(
      name: "F.Mask", kind: .copper,
      contours: [
        Bounds(minX: 2, minY: 2, maxX: 4, maxY: 4).polygon,
        Bounds(minX: 6, minY: 2, maxX: 6.2, maxY: 5).polygon,
        Bounds(minX: 8, minY: 2, maxX: 8.25, maxY: 2.25).polygon,
        // A ring 1 mm wide: the hole must stay a hole.
        Bounds(minX: 10, minY: 2, maxX: 14, maxY: 6).polygon,
        Contour(Bounds(minX: 11, minY: 3, maxX: 13, maxY: 5).polygon.points.reversed()),
      ])
    layer.pcbRole = .topMask
    let cut = try MaskOpenings.cuttable(layer, options: JobOptions(), diameter: 0.3)
    XCTAssertEqual(cut.notes, ["2 openings narrower than the tool skipped"])
    XCTAssertEqual(cut.region.filter { $0.signedArea > 0 }.count, 2)
    XCTAssertEqual(cut.region.filter { $0.signedArea < 0 }.count, 1)
    let wide = try MaskOpenings.cuttable(layer, options: JobOptions(), diameter: 0.2)
    XCTAssertEqual(wide.notes, ["1 opening narrower than the tool skipped"])
    var setup = FabricationSetup()
    setup.machine = .air
    var project = Project()
    project.layers = [layer]
    project.fabrication = setup
    project.machining.safeZ = 5
    let step = JobStep(
      name: "Mask openings", layerID: layer.id, toolID: setup.tools[3].id, operation: .maskOpening,
      depth: -0.05)
    let package = try JobBuilder.build(project: project, setup: setup, steps: [step])
    let summary = try XCTUnwrap(package.summaries.first)
    XCTAssertFalse(summary.skipped)
    XCTAssertEqual(summary.contextNotes, ["2 openings narrower than the tool skipped"])
    // Nothing cuttable: the step says so and the rest of the job still builds.
    var narrow = layer
    narrow.contours = Array(layer.contours[1...2])
    var copper = narrow
    copper.pcbRole = .topCopper
    project.layers = [narrow, copper]
    var lone = step
    lone.layerID = narrow.id
    let isolate = JobStep(
      name: "Isolate", layerID: copper.id, toolID: setup.tools[0].id, operation: .isolation,
      depth: -0.1)
    let job = try JobBuilder.build(project: project, setup: setup, steps: [isolate, lone])
    let skipped = try XCTUnwrap(job.summaries.last)
    XCTAssertTrue(skipped.skipped)
    XCTAssertTrue(skipped.contextNotes[0].contains("nothing left to cut"))
    XCTAssertTrue(skipped.contextNotes[0].contains("2 openings narrower than the tool skipped"))
  }
  func testMaskOpeningPreflightNeedsAMaskCutter() throws {
    var (project, setup, steps) = try maskJob()
    let key = steps[2].id.uuidString + "mask"
    XCTAssertFalse(JobPreflight.evaluate(project).contains { $0.id == key })
    // A V-bit cannot open the mask: blocking, with the fix.
    steps[2].toolID = setup.tools[0].id
    project.jobSteps = steps
    let wrong = try XCTUnwrap(JobPreflight.evaluate(project).first { $0.id == key })
    XCTAssertTrue(wrong.blocking)
    XCTAssertTrue(wrong.message.contains("assign a mask remover"))
    var message = ""
    do { _ = try JobBuilder.build(project: project, setup: setup, steps: steps) } catch {
      message = error.localizedDescription
    }
    XCTAssertTrue(message.contains("Mask openings need a mask remover"))
    // A flat end mill is fine.
    steps[2].toolID = setup.tools[1].id
    project.jobSteps = steps
    XCTAssertFalse(JobPreflight.evaluate(project).contains { $0.id == key })
    // No suitable cutter at all in the setup.
    steps[2].toolID = setup.tools[0].id
    setup.tools = [setup.tools[0], setup.tools[2]]
    project.fabrication = setup
    project.jobSteps = steps
    let none = try XCTUnwrap(JobPreflight.evaluate(project).first { $0.id == key })
    XCTAssertTrue(none.blocking)
    XCTAssertTrue(none.message.contains("add a mask remover"))
    // Cutting deep is only a warning.
    (project, setup, steps) = try maskJob()
    steps[2].depth = -0.5
    project.jobSteps = steps
    let deep = try XCTUnwrap(JobPreflight.evaluate(project).first { $0.id == steps[2].id.uuidString + "maskdepth" })
    XCTAssertFalse(deep.blocking)
  }
  func testMaskStageBuildsInEveryOutputMode() throws {
    var (project, setup, steps) = try maskJob()
    // The combined program: stage 1 ends with the corn bit (T3), stage 2 starts with the remover (T5).
    let combined = try JobBuilder.build(project: project, setup: setup, steps: steps)
    XCTAssertEqual(combined.files.map(\.name), ["00_complete_job.nc"])
    XCTAssertEqual(combined.stages.map(\.stage), [.machining, .afterMask])
    XCTAssertEqual(combined.stages.map(\.startsWithPause), [false, true])
    XCTAssertEqual(combined.stages[0].toolSequence, [2, 3])
    XCTAssertEqual(combined.stages[1].toolSequence, [5])
    let lines = nonEmptyLines(combined.files[0].code)
    let banner = try XCTUnwrap(lines.firstIndex(of: "(==== STAGE 2: After solder mask ====)"))
    XCTAssertTrue(lines[banner + 3].hasPrefix("(PAUSE FOR SOLDER MASK"))
    let change = try XCTUnwrap(lines[banner...].firstIndex { $0.hasPrefix("M6 ") })
    XCTAssertEqual(lines[change], "M6 T5")
    XCTAssertTrue(lines[change - 1].hasPrefix("(TOOL CHANGE: T5 "))
    XCTAssertEqual(lines[..<banner].filter { $0.hasPrefix("M6 ") }, ["M6 T2", "M6 T3"])
    XCTAssertEqual(lines.filter { $0.hasPrefix("M6 ") }, ["M6 T2", "M6 T3", "M6 T5"])
    XCTAssertTrue(JobPreflight.evaluate(project).filter(\.blocking).isEmpty)
    for mode in [NCOutputMode.perStage, .perStep] {
      var other = setup
      other.output = mode
      project.fabrication = other
      let package = try JobBuilder.build(project: project, setup: other, steps: steps)
      XCTAssertEqual(package.stages.map(\.stage), [.machining, .afterMask])
      XCTAssertEqual(package.stages[1].startsWithPause, false)
      XCTAssertEqual(package.files.count, mode == .perStage ? 2 : 3)
      XCTAssertTrue(JobPreflight.evaluate(project).filter(\.blocking).isEmpty)
    }
    // A machine with separate files may still hold a stage 2.
    setup.machine = .generic
    setup.controllerLeveling = false
    project.fabrication = setup
    let separate = try JobBuilder.build(project: project, setup: setup, steps: steps)
    XCTAssertEqual(separate.stages.count, 2)
    XCTAssertEqual(separate.files.count, 3)
    XCTAssertTrue(JobPreflight.evaluate(project).filter(\.blocking).isEmpty)
    // The remover as the last stage-1 tool leaves no pause: blocked with the fix.
    steps[1].toolID = setup.tools[3].id
    setup.machine = .air
    project.fabrication = setup
    project.jobSteps = steps
    XCTAssertTrue(JobPreflight.evaluate(project).contains { $0.id == "stagepause" && $0.blocking })
  }
  // MARK: Planner v2 (#145)
  func stepList(_ project: Project) -> [String] {
    let tools = project.fabrication?.tools ?? []
    return (project.jobSteps ?? []).map { step in
      let number = tools.first { $0.id == step.toolID }?.number ?? -1
      return "\(step.resolvedStage == .machining ? 1 : 2) T\(number) \(step.name)"
    }
  }
  func testPlannerBoardAwareKiCadPlan() throws {
    let board = try kicadProject()
    let result = try PCBPlanner.plan(board, options: PlanOptions())
    let planned = result.project
    // The Air recipe prefers milling, so the holes are milled with the 0.8 corn bit (T3).
    XCTAssertEqual(
      stepList(planned),
      [
        "1 T2 Isolate F.Cu", "1 T3 Clear copper inside board", "1 T3 Mill Ø0.8 mm · PTH",
        "1 T3 Mill Ø1.0 mm · PTH", "1 T3 Mill Ø3.2 mm · NPTH", "1 T3 Cut board outline",
        "2 T5 Mask openings",
      ])
    let steps = try XCTUnwrap(planned.jobSteps)
    XCTAssertEqual(
      steps.map { $0.planKey ?? "" },
      [
        "isolation:top", "clearing:top", "holes:0.8:pth", "holes:1.0:pth", "holes:3.2:npth",
        "cutout", "mask:top",
      ])
    XCTAssertEqual(
      steps.map(\.operation),
      [.isolation, .clearing, .holeMilling, .holeMilling, .holeMilling, .cutout, .maskOpening])
    XCTAssertTrue(steps.allSatisfy { $0.origin == .planned && $0.stage != nil && $0.enabled })
    XCTAssertEqual(Set(steps.map(\.planKey)).count, steps.count)
    XCTAssertEqual(steps.map(\.operation.group), [.copper, .copper, .holes, .holes, .holes, .outline, .mask])
    XCTAssertEqual(steps[6].depth, JobOperation.maskDepth)
    XCTAssertEqual(steps[5].options?.tabs, 4)
    XCTAssertEqual(steps[1].options?.boundaryLayerID, planned.layers.first { $0.name == "Edge.Cuts" }?.id)
    let mask = try layer(planned, "F.Mask")
    XCTAssertEqual(steps[6].layerID, mask.id)
    let copperLayer = try layer(planned, "F.Cu")
    XCTAssertEqual(steps[0].layerID, copperLayer.id)
    XCTAssertTrue(result.report.warnings.isEmpty)
    XCTAssertTrue(result.report.notes.contains("Mask openings follow F.Mask."))
    // Generated drill layers carry the plating; imported artwork stays.
    let generated = planned.layers.filter { $0.generatedForJob == true }
    XCTAssertEqual(generated.map(\.plated), [true, true, false])
    XCTAssertEqual(generated.map { $0.drills.count }, [2, 2, 1])
    XCTAssertEqual(planned.layers.count, board.layers.count + 3)
    let again = try PCBPlanner.plan(planned, options: PlanOptions()).project
    XCTAssertEqual(again.layers.count, planned.layers.count)
    XCTAssertEqual(stepList(again), stepList(planned))
    // Without options a project with a board takes the same route.
    let plain = try PCBPlanner.plan(board)
    XCTAssertEqual(stepList(plain), stepList(planned))
    XCTAssertEqual(plain.jobSteps?.map(\.planKey), steps.map(\.planKey))
    // Both the combined and the per-stage programs build.
    var project = planned
    var setup = try XCTUnwrap(project.fabrication)
    let combined = try JobBuilder.build(project: project, setup: setup, steps: steps)
    XCTAssertEqual(combined.files.map(\.name), ["00_complete_job.nc"])
    XCTAssertEqual(combined.stages.map(\.stage), [.machining, .afterMask])
    XCTAssertEqual(combined.stages[1].toolSequence, [5])
    XCTAssertEqual(combined.stages.map(\.startsWithPause), [false, true])
    XCTAssertTrue(JobPreflight.evaluate(project).filter(\.blocking).isEmpty)
    // The through-cuts skip the holes and the mounting hole under the clearing.
    let clearing = try XCTUnwrap(combined.summaries.first { $0.operation == .clearing })
    XCTAssertTrue(clearing.contextNotes.contains { $0.hasPrefix("Skips") })
    setup.output = .perStage
    project.fabrication = setup
    let perStage = try JobBuilder.build(project: project, setup: setup, steps: steps)
    XCTAssertEqual(perStage.files.map(\.name), ["01_machining.nc", "02_after-mask.nc"])
    setup.output = .perStep
    project.fabrication = setup
    let perStep = try JobBuilder.build(project: project, setup: setup, steps: steps)
    XCTAssertEqual(perStep.stages.map(\.stage), [.machining, .afterMask])
  }
  func testPlannerDrillsWhenAnExactDrillExistsAndNamesPlating() throws {
    var board = try kicadProject()
    board.fabrication?.preferHoleMilling = false
    let result = try PCBPlanner.plan(board, options: PlanOptions())
    XCTAssertEqual(
      stepList(result.project).dropFirst(2).prefix(3),
      ["1 T4 Drill Ø0.8 mm · PTH", "1 T3 Mill Ø1.0 mm · PTH", "1 T3 Mill Ø3.2 mm · NPTH"])
    XCTAssertEqual(result.project.jobSteps?[2].operation, .drilling)
    XCTAssertEqual(result.project.jobSteps?[2].throughAllowance, 0.1)
    XCTAssertTrue(result.report.warnings.isEmpty)
    // The slot is milled whatever is asked for, and says so.
    var options = PlanOptions()
    options.holes = .drill
    let drill = try PCBPlanner.plan(board, options: options)
    XCTAssertTrue(drill.report.warnings.contains { $0.contains("No Ø3.2 mm drill") })
    XCTAssertTrue(drill.report.warnings.contains { $0.contains("Ø1.0 mm has slots") })
    XCTAssertEqual(drill.project.jobSteps?[2].operation, .drilling)
    // Milling everything: the 0.8 drill is not used, no warning because an end mill fits.
    options.holes = .mill
    let mill = try PCBPlanner.plan(board, options: options)
    XCTAssertEqual(
      mill.project.jobSteps?.map(\.operation).filter { [.drilling, .holeMilling].contains($0) },
      [.holeMilling, .holeMilling, .holeMilling])
    XCTAssertTrue(mill.report.warnings.isEmpty)
    // The builder keeps the drill steps' rules (matching diameter, no slots).
    var project = result.project
    XCTAssertTrue(JobPreflight.evaluate(project).filter(\.blocking).isEmpty)
    _ = try JobBuilder.build(project: project, setup: project.fabrication!, steps: project.jobSteps!)
    // Auto follows the setup.
    board.fabrication?.preferHoleMilling = true
    project = try PCBPlanner.plan(board, options: PlanOptions()).project
    XCTAssertEqual(project.jobSteps?[2].operation, .holeMilling)
  }
  func testPlannerOptionsClearingTabsCutoutAndMaskStage() throws {
    let board = try kicadProject()
    var options = PlanOptions()
    options.clearing = false
    var result = try PCBPlanner.plan(board, options: options)
    XCTAssertFalse(result.project.jobSteps!.contains { $0.operation == .clearing })
    XCTAssertEqual(result.project.jobSteps?.count, 6)
    options = PlanOptions()
    options.tabs = 6
    result = try PCBPlanner.plan(board, options: options)
    XCTAssertEqual(result.project.jobSteps?.first { $0.operation == .cutout }?.options?.tabs, 6)
    // Cut-out after the mask: stage 2 is mask openings, then the cut-out last.
    options = PlanOptions()
    options.cutoutStage = .afterMask
    result = try PCBPlanner.plan(board, options: options)
    XCTAssertEqual(stepList(result.project).suffix(2), ["2 T5 Mask openings", "2 T3 Cut board outline"])
    XCTAssertEqual(result.project.jobSteps?.filter { $0.resolvedStage == .machining }.count, 5)
    XCTAssertTrue(JobPreflight.evaluate(result.project).filter(\.blocking).isEmpty)
    let late = try JobBuilder.build(
      project: result.project, setup: result.project.fabrication!, steps: result.project.jobSteps!)
    XCTAssertEqual(late.stages[1].toolSequence, [5, 3])
    // No mask stage on request, although a mask layer exists.
    options = PlanOptions()
    options.maskStage = false
    result = try PCBPlanner.plan(board, options: options)
    XCTAssertFalse(result.project.jobSteps!.contains { $0.operation == .maskOpening })
    XCTAssertEqual(JobStages.present(result.project.jobSteps!), [.machining])
    // Automatic: no mask layer, no mask stage; true falls back to the pads of the copper.
    var bare = board
    bare.layers.removeAll { $0.name == "F.Mask" }
    result = try PCBPlanner.plan(bare, options: PlanOptions())
    XCTAssertFalse(result.project.jobSteps!.contains { $0.operation == .maskOpening })
    options = PlanOptions()
    options.maskStage = true
    result = try PCBPlanner.plan(bare, options: options)
    let step = try XCTUnwrap(result.project.jobSteps?.last)
    XCTAssertTrue(step.operation == .maskOpening)
    let bareCopper = try layer(bare, "F.Cu")
    XCTAssertEqual(step.layerID, bareCopper.id)
    XCTAssertTrue(result.report.notes.contains { $0.contains("No solder-mask layer") })
    let job = try JobBuilder.build(
      project: result.project, setup: result.project.fabrication!, steps: result.project.jobSteps!)
    XCTAssertEqual(job.stages.map(\.stage), [.machining, .afterMask])
  }
  func testPlannerChoosesTheCopperSide() throws {
    var board = try kicadProject()
    var back = try layer(board, "F.Cu")
    back.id = UUID()
    back.name = "B.Cu"
    back.pcbRole = .bottomCopper
    board.layers.append(back)
    // The board model names the side.
    board.board?.copperSide = .bottom
    var result = try PCBPlanner.plan(board, options: PlanOptions())
    XCTAssertEqual(result.project.jobSteps?[0].name, "Isolate B.Cu")
    XCTAssertEqual(result.project.jobSteps?[0].planKey, "isolation:bottom")
    // No B.Mask: automatic means no mask stage.
    XCTAssertFalse(result.project.jobSteps!.contains { $0.operation == .maskOpening })
    var options = PlanOptions()
    options.copperSide = .top
    result = try PCBPlanner.plan(board, options: options)
    XCTAssertEqual(result.project.jobSteps?[0].planKey, "isolation:top")
    XCTAssertEqual(result.project.jobSteps?.last?.planKey, "mask:top")
    // An explicit layer wins.
    result = try PCBPlanner.plan(board, options: PlanOptions(), copperID: back.id)
    XCTAssertEqual(result.project.jobSteps?[0].layerID, back.id)
    // Without a board model and two sides there is no guess.
    board.board = nil
    XCTAssertThrowsError(try PCBPlanner.plan(board, options: PlanOptions()))
    board.layers.removeAll { $0.name == "B.Cu" }
    board.board = nil
    options.copperSide = .bottom
    XCTAssertThrowsError(try PCBPlanner.plan(board, options: options))
    let front = try PCBPlanner.plan(board, options: PlanOptions())
    XCTAssertEqual(front.project.jobSteps?[0].name, "Isolate F.Cu")
  }
  func testPlannerWarnsAndNamesTheFix() throws {
    var board = try kicadProject()
    // Only the corn bit can open the mask: stage 2 would start with the tool stage 1 ends with.
    var setup = try XCTUnwrap(board.fabrication)
    setup.tools.removeAll { $0.kind == .maskRemover }
    board.fabrication = setup
    var result = try PCBPlanner.plan(board, options: PlanOptions())
    XCTAssertTrue(result.report.warnings.contains { $0.contains("No mask remover in Tools") })
    XCTAssertTrue(result.report.warnings.contains(JobStages.pauseConflictMessage))
    XCTAssertTrue(JobPreflight.evaluate(result.project).contains { $0.id == "stagepause" })
    // A second end mill gives the mask a different cutter, so the program pauses.
    setup.tools.append(Cutter(name: "1.5 mm end mill", number: 6, diameter: 1.5))
    board.fabrication = setup
    result = try PCBPlanner.plan(board, options: PlanOptions())
    XCTAssertFalse(result.report.warnings.contains(JobStages.pauseConflictMessage))
    XCTAssertEqual(stepList(result.project).last, "2 T3 Mask openings")
    // Stock thickness against the board.
    board = try kicadProject()
    board.fabrication?.thickness = 1.2
    result = try PCBPlanner.plan(board, options: PlanOptions())
    XCTAssertTrue(result.report.warnings.contains { $0.contains("1.60 mm thick") && $0.contains("1.20 mm") })
    // Missing tools name the fix and nothing is skipped silently.
    board = try kicadProject()
    board.fabrication?.preferHoleMilling = false
    var sparse = try XCTUnwrap(board.fabrication)
    sparse.tools = sparse.tools.filter { $0.kind == .vBit } + [
      Cutter(name: "1.5 mm end mill", number: 3, diameter: 1.5)
    ]
    board.fabrication = sparse
    var message = ""
    do { _ = try PCBPlanner.plan(board, options: PlanOptions()) } catch { message = error.localizedDescription }
    XCTAssertTrue(message.contains("PTH: add a Ø0.8 drill, or a smaller end mill"))
    XCTAssertTrue(message.contains("No holes were silently skipped"))
    sparse.tools = [Cutter(name: "0.8 mm drill", number: 4, kind: .drill, diameter: 0.8)]
    board.fabrication = sparse
    do { _ = try PCBPlanner.plan(board, options: PlanOptions()) } catch { message = error.localizedDescription }
    XCTAssertEqual(message, "Add an engraving cutter in Tools.")
    board.fabrication?.tools = []
    XCTAssertThrowsError(try PCBPlanner.plan(board, options: PlanOptions()))
  }
  func testPlannerExampleBoardWithoutABoardModel() throws {
    // The example is a recognised board; without the board model it plans like loose layers.
    var example = AirRecipe.apply(to: try ExampleBoard.project())
    XCTAssertTrue(example.board != nil)
    example.board = nil
    // The flat plan is what it was (it ignores the mask layer).
    let flat = try PCBPlanner.plan(example)
    XCTAssertEqual(
      flat.jobSteps?.map(\.operation),
      [.isolation, .clearing, .holeMilling, .holeMilling, .holeMilling, .cutout])
    XCTAssertTrue(flat.jobSteps!.allSatisfy { $0.planKey == nil && $0.stage == nil && $0.origin == nil })
    XCTAssertEqual(flat.jobSteps?[2].name, "Mill Ø0.800 mm")
    var result = try PCBPlanner.plan(example, options: PlanOptions())
    XCTAssertEqual(
      stepList(result.project),
      [
        "1 T2 Isolate F.Cu", "1 T3 Clear copper inside board", "1 T3 Mill Ø0.8 mm · PTH",
        "1 T3 Mill Ø1.0 mm · PTH", "1 T3 Mill Ø3.2 mm · NPTH", "1 T3 Cut board outline",
        "2 T5 Mask openings",
      ])
    XCTAssertEqual(
      result.project.jobSteps?.map { $0.planKey ?? "" },
      [
        "isolation:top", "clearing:top", "holes:0.8:pth", "holes:1.0:pth", "holes:3.2:npth",
        "cutout", "mask:top",
      ])
    XCTAssertEqual(
      result.project.layers.filter { $0.generatedForJob == true }.map(\.plated),
      [true, true, false])
    var package = try JobBuilder.build(
      project: result.project, setup: result.project.fabrication!, steps: result.project.jobSteps!)
    XCTAssertEqual(package.stages.map(\.stage), [.machining, .afterMask])
    XCTAssertEqual(package.files.map(\.name), ["00_complete_job.nc"])
    // The mount holes are cut through: the clearing says what it saved.
    XCTAssertTrue(package.summaries[1].contextNotes.contains { $0.contains("4 holes") })
    // The mask stage follows the F.Mask layer; the cut-out can follow it.
    var options = PlanOptions()
    options.maskStage = true
    options.cutoutStage = .afterMask
    result = try PCBPlanner.plan(example, options: options)
    XCTAssertEqual(stepList(result.project).suffix(2), ["2 T5 Mask openings", "2 T3 Cut board outline"])
    for mode in [NCOutputMode.combined, .perStage] {
      var project = result.project
      project.fabrication?.output = mode
      package = try JobBuilder.build(
        project: project, setup: project.fabrication!, steps: project.jobSteps!)
      XCTAssertEqual(package.stages.map(\.stage), [.machining, .afterMask])
      XCTAssertEqual(package.files.count, mode == .combined ? 1 : 2)
    }
    // The generic machine drills with the exact 0.8 drill (T4).
    var generic = try ExampleBoard.project()
    generic.fabrication = FabricationSetup()
    generic.machining.safeZ = 5
    let drilled = try PCBPlanner.plan(generic, options: PlanOptions())
    XCTAssertEqual(stepList(drilled.project)[2], "1 T4 Drill Ø0.8 mm · PTH")
    XCTAssertEqual(drilled.project.jobSteps?[2].operation, .drilling)
  }
  func testOldJobStepsDecodeWithoutPlanKeys() throws {
    var (project, _, steps) = try twoStageJob()
    XCTAssertTrue(steps.allSatisfy { $0.planKey == nil })
    steps[0].planKey = "isolation:top"
    project.jobSteps = steps
    let round = try Project.decode(project.encoded())
    XCTAssertEqual(round.jobSteps?[0].planKey, "isolation:top")
    XCTAssertTrue(round.jobSteps?[1].planKey == nil)
    var plain = project
    plain.jobSteps?[0].planKey = nil
    let text = String(decoding: try plain.encoded(), as: UTF8.self)
    XCTAssertFalse(text.contains("planKey"))
    let options = try JSONDecoder().decode(PlanOptions.self, from: Data("{\"tabs\":2}".utf8))
    XCTAssertEqual(options.tabs, 2)
    XCTAssertEqual(options.clearing, true)
    XCTAssertEqual(options.holes, .auto)
    XCTAssertEqual(options.cutoutStage, .machining)
    XCTAssertTrue(options.maskStage == nil && options.copperSide == nil)
  }
  // MARK: Re-plan keeps manual work (#146)
  func plannedKiCad() throws -> Project {
    try PCBPlanner.plan(try kicadProject(), options: PlanOptions()).project
  }
  func names(_ project: Project) -> [String] { (project.jobSteps ?? []).map(\.name) }
  func testReplanWithoutChangesIsTheSamePlan() throws {
    let first = try plannedKiCad()
    XCTAssertEqual(first.jobPlan, JobPlanState(options: PlanOptions(), dismissedKeys: []))
    let preview = try PCBPlanner.preview(first, options: PlanOptions())
    XCTAssertTrue(preview.isEmpty)
    XCTAssertEqual(preview.kept, [])
    let second = try PCBPlanner.plan(first, options: PlanOptions()).project
    // Same steps with the same ids, same generated layers.
    XCTAssertEqual(second.jobSteps, first.jobSteps)
    XCTAssertEqual(second.layers, first.layers)
    XCTAssertEqual(second, first)
    // The signature without options repeats the recorded ones.
    var options = PlanOptions()
    options.clearing = false
    let noClearing = try PCBPlanner.plan(first, options: options).project
    XCTAssertEqual(noClearing.jobPlan?.options.clearing, false)
    let again = try PCBPlanner.plan(noClearing)
    XCTAssertEqual(names(again), names(noClearing))
    XCTAssertFalse(again.jobSteps!.contains { $0.operation == .clearing })
    // A project saved before this existed has no plan state; the state round-trips.
    let round = try Project.decode(first.encoded())
    XCTAssertEqual(round.jobPlan, first.jobPlan)
    var old = first
    old.jobPlan = nil
    let text = String(decoding: try old.encoded(), as: UTF8.self)
    XCTAssertFalse(text.contains("jobPlan"))
    let reopened = try Project.decode(Data(text.utf8))
    XCTAssertTrue(reopened.jobPlan == nil)
  }
  func testReplanKeepsAMovedStepInItsStage() throws {
    var project = try plannedKiCad()
    let index = try XCTUnwrap(project.jobSteps?.firstIndex { $0.planKey == "holes:3.2:npth" })
    // The user moves the mounting-hole step behind the mask and marks it as their own.
    project.jobSteps?[index].stage = .afterMask
    project.jobSteps?[index].origin = .manual
    let change = try PCBPlanner.preview(project, options: PlanOptions())
    XCTAssertEqual(change.kept, ["Mill Ø3.2 mm · NPTH"])
    XCTAssertEqual(change.added, [])
    XCTAssertEqual(change.removed, [])
    let result = try PCBPlanner.plan(project, options: PlanOptions()).project
    let steps = try XCTUnwrap(result.jobSteps)
    XCTAssertEqual(steps.filter { $0.planKey == "holes:3.2:npth" }.count, 1)
    let moved = try XCTUnwrap(steps.first { $0.planKey == "holes:3.2:npth" })
    XCTAssertEqual(moved.id, project.jobSteps?[index].id)
    XCTAssertEqual(moved.resolvedStage, .afterMask)
    XCTAssertTrue(moved.origin == .manual)
    XCTAssertEqual(steps.count, project.jobSteps?.count)
    XCTAssertEqual(
      stepList(result),
      [
        "1 T2 Isolate F.Cu", "1 T3 Clear copper inside board", "1 T3 Mill Ø0.8 mm · PTH",
        "1 T3 Mill Ø1.0 mm · PTH", "1 T3 Cut board outline", "2 T3 Mill Ø3.2 mm · NPTH",
        "2 T5 Mask openings",
      ])
    // The step sits after the cut-out where it was, now first in stage 2 with the same cutter stage 1
    // ends with: the plan says so, and one program per stage still builds.
    let report = try PCBPlanner.plan(project, options: PlanOptions()).report
    XCTAssertTrue(report.warnings.contains(JobStages.pauseConflictMessage))
    XCTAssertEqual(steps.firstIndex { $0.operation == .cutout }, 4)
    var perStage = result
    perStage.fabrication?.output = .perStage
    let package = try JobBuilder.build(project: perStage, setup: perStage.fabrication!, steps: steps)
    XCTAssertEqual(package.stages.map(\.stage), [.machining, .afterMask])
    // A planned step the user did not touch is replaced, whatever order the list is in.
    var shuffled = try plannedKiCad()
    shuffled.jobSteps?.swapAt(2, 3)
    let fixed = try PCBPlanner.plan(shuffled, options: PlanOptions()).project
    let reference = try plannedKiCad()
    XCTAssertEqual(fixed.jobSteps?.map(\.planKey), reference.jobSteps?.map(\.planKey))
  }
  func testReplanKeepsAChangedToolAndDoesNotAddItTwice() throws {
    var project = try plannedKiCad()
    let setup = try XCTUnwrap(project.fabrication)
    let index = try XCTUnwrap(project.jobSteps?.firstIndex { $0.planKey == "clearing:top" })
    // Editing the cutter or the depth marks the step as the user's.
    project.jobSteps?[index].toolID = setup.tools[0].id
    project.jobSteps?[index].depth = -0.15
    project.jobSteps?[index].origin = .manual
    let result = try PCBPlanner.plan(project, options: PlanOptions()).project
    let clearing = result.jobSteps!.filter { $0.operation == .clearing }
    XCTAssertEqual(clearing.count, 1)
    XCTAssertEqual(clearing[0].toolID, setup.tools[0].id)
    XCTAssertEqual(clearing[0].depth, -0.15)
    XCTAssertEqual(names(result), names(project))
    // With clearing switched off, the edited step is still the user's: it stays.
    var options = PlanOptions()
    options.clearing = false
    let off = try PCBPlanner.plan(project, options: options)
    XCTAssertTrue(off.project.jobSteps!.contains { $0.planKey == "clearing:top" })
    let offChange = try PCBPlanner.preview(project, options: options)
    XCTAssertEqual(offChange.kept, ["Clear copper inside board"])
    // An untouched planned step takes new options: the cut-out tabs change, the step is "changed".
    options = PlanOptions()
    options.tabs = 2
    let change = try PCBPlanner.preview(project, options: options)
    XCTAssertEqual(change.changed, ["Cut board outline"])
    let tabbed = try PCBPlanner.plan(project, options: options).project
    XCTAssertEqual(tabbed.jobSteps?.first { $0.operation == .cutout }?.options?.tabs, 2)
  }
  func testReplanKeepsAManualExtraStepWhereItWas() throws {
    var project = try plannedKiCad()
    let setup = try XCTUnwrap(project.fabrication)
    let copper = try layer(project, "F.Cu")
    var extra = JobStep(
      name: "Second look", layerID: copper.id, toolID: setup.tools[0].id, operation: .isolation,
      depth: -0.08)
    extra.origin = .manual
    // After the last hole, before the cut-out.
    let cutout = try XCTUnwrap(project.jobSteps?.firstIndex { $0.operation == .cutout })
    project.jobSteps?.insert(extra, at: cutout)
    var late = extra
    late.id = UUID()
    late.name = "After the mask"
    late.stage = .afterMask
    project.jobSteps?.append(late)
    let change = try PCBPlanner.preview(project, options: PlanOptions())
    XCTAssertEqual(change.kept, ["Second look", "After the mask"])
    XCTAssertTrue(change.isEmpty)
    let result = try PCBPlanner.plan(project, options: PlanOptions())
    XCTAssertEqual(
      stepList(result.project),
      [
        "1 T2 Isolate F.Cu", "1 T3 Clear copper inside board", "1 T3 Mill Ø0.8 mm · PTH",
        "1 T3 Mill Ø1.0 mm · PTH", "1 T3 Mill Ø3.2 mm · NPTH", "1 T2 Second look",
        "1 T3 Cut board outline", "2 T5 Mask openings", "2 T2 After the mask",
      ])
    XCTAssertTrue(result.report.notes.contains("Kept 2 steps you made or changed."))
    XCTAssertEqual(result.project.jobSteps?.filter { $0.origin == .manual }.map(\.name), ["Second look", "After the mask"])
    // Planning again does not stack them up.
    let third = try PCBPlanner.plan(result.project, options: PlanOptions()).project
    XCTAssertEqual(third, result.project)
    let package = try JobBuilder.build(project: third, setup: setup, steps: third.jobSteps!)
    XCTAssertEqual(package.stages.map(\.stage), [.machining, .afterMask])
    // Options that remove a planned step leave the manual ones: no mask stage, the late step stays.
    var options = PlanOptions()
    options.maskStage = false
    let noMask = try PCBPlanner.plan(project, options: options).project
    XCTAssertEqual(noMask.jobSteps?.last?.name, "After the mask")
    XCTAssertFalse(noMask.jobSteps!.contains { $0.operation == .maskOpening })
  }
  func testReplanDoesNotBringBackADeletedPlannedStep() throws {
    var project = try plannedKiCad()
    let victim = try XCTUnwrap(project.jobSteps?.first { $0.planKey == "holes:1.0:pth" })
    project = PCBPlanner.dismiss(stepID: victim.id, in: project)
    XCTAssertEqual(project.jobPlan?.dismissedKeys, ["holes:1.0:pth"])
    XCTAssertFalse(project.jobSteps!.contains { $0.id == victim.id })
    XCTAssertEqual(project.jobSteps?.count, 6)
    // Twice is the same; an unknown id changes nothing.
    XCTAssertEqual(PCBPlanner.dismiss(stepID: victim.id, in: project), project)
    XCTAssertEqual(PCBPlanner.dismiss(stepID: UUID(), in: project), project)
    let change = try PCBPlanner.preview(project, options: PlanOptions())
    XCTAssertTrue(change.isEmpty)
    let result = try PCBPlanner.plan(project, options: PlanOptions())
    XCTAssertEqual(result.project.jobSteps, project.jobSteps)
    XCTAssertEqual(result.project.jobPlan?.dismissedKeys, ["holes:1.0:pth"])
    XCTAssertTrue(result.report.notes.contains("1 planned step you deleted stays deleted."))
    // The hole group is still in the board: nothing was silently lost, the plan just does not cut it.
    // Bringing steps back is explicit.
    let back = PCBPlanner.restoreDismissed(in: project)
    XCTAssertEqual(back.jobPlan?.dismissedKeys, [])
    let restored = try PCBPlanner.plan(back, options: PlanOptions()).project
    XCTAssertEqual(restored.jobSteps?.count, 7)
    let original = try plannedKiCad()
    XCTAssertEqual(names(restored), names(original))
    // Deleting a manual step without a key records nothing.
    var manual = try plannedKiCad()
    manual.jobSteps?[0].planKey = nil
    manual.jobSteps?[0].origin = .manual
    let gone = PCBPlanner.dismiss(stepID: manual.jobSteps![0].id, in: manual)
    XCTAssertTrue(gone.jobPlan?.dismissedKeys.isEmpty == true)
  }
  func testReplanOptionsRemoveAndAddPlannedSteps() throws {
    let project = try plannedKiCad()
    var options = PlanOptions()
    options.clearing = false
    let change = try PCBPlanner.preview(project, options: options)
    XCTAssertEqual(change.removed, ["Clear copper inside board"])
    XCTAssertEqual(change.added, [])
    XCTAssertEqual(change.kept, [])
    let off = try PCBPlanner.plan(project, options: options).project
    XCTAssertFalse(off.jobSteps!.contains { $0.operation == .clearing })
    XCTAssertEqual(off.jobPlan?.options.clearing, false)
    // And on again.
    let back = try PCBPlanner.preview(off, options: PlanOptions())
    XCTAssertEqual(back.added, ["Clear copper inside board"])
    let on = try PCBPlanner.plan(off, options: PlanOptions()).project
    XCTAssertEqual(names(on), names(project))
    // Cut-out after the mask moves a planned step to the other stage.
    options = PlanOptions()
    options.cutoutStage = .afterMask
    let moved = try PCBPlanner.preview(project, options: options)
    XCTAssertEqual(moved.changed, ["Cut board outline"])
    let late = try PCBPlanner.plan(project, options: options).project
    XCTAssertEqual(late.jobSteps?.last?.resolvedStage, .afterMask)
    XCTAssertEqual(late.jobSteps?.last?.operation, .cutout)
  }
  func testReplanPreviewMatchesTheAppliedResult() throws {
    var project = try plannedKiCad()
    var extra = project.jobSteps![0]
    extra.id = UUID()
    extra.name = "Mine"
    extra.planKey = nil
    extra.origin = .manual
    project.jobSteps?.append(extra)
    project.jobSteps?[1].origin = .manual
    project.jobSteps?[1].depth = -0.2
    let victim = try XCTUnwrap(project.jobSteps?.first { $0.planKey == "holes:0.8:pth" })
    project = PCBPlanner.dismiss(stepID: victim.id, in: project)
    var choices: [PlanOptions] = []
    for clearing in [true, false] {
      for tabs in [4, 6] {
        for stage in [JobStage.machining, .afterMask] {
          for mask in [nil, false, true] as [Bool?] {
            var options = PlanOptions()
            options.clearing = clearing
            options.tabs = tabs
            options.cutoutStage = stage
            options.maskStage = mask
            choices.append(options)
          }
        }
      }
    }
    for options in choices {
      let change = try PCBPlanner.preview(project, options: options)
      let result = try PCBPlanner.plan(project, options: options).project
      let before = names(project)
      var expected = before.filter { !change.removed.contains($0) }
      expected += change.added
      XCTAssertEqual(expected.sorted(), names(result).sorted())
      XCTAssertEqual(change.kept.sorted(), ["Clear copper inside board", "Mine"])
      XCTAssertTrue(change.kept.allSatisfy { names(result).contains($0) })
      // Whatever the options, the result is a job that builds in every output mode.
      for mode in [NCOutputMode.combined, .perStage, .perStep] {
        var shown = result
        shown.fabrication?.output = mode
        XCTAssertTrue(JobPreflight.evaluate(shown).filter(\.blocking).isEmpty)
        _ = try JobBuilder.build(project: shown, setup: shown.fabrication!, steps: shown.jobSteps!)
      }
    }
  }
  func testReplanKeepsHandMadeStepsOnHoleLayersOfAnEarlierPlan() throws {
    var project = try plannedKiCad()
    let index = try XCTUnwrap(project.jobSteps?.firstIndex { $0.planKey == "holes:3.2:npth" })
    project.jobSteps?[index].depth = -1.9
    project.jobSteps?[index].origin = .manual
    let layerID = project.jobSteps![index].layerID
    // The hole group goes away from the board; the edited step keeps working on its layer.
    project.layers.removeAll { $0.name == "NPTH" }
    let result = try PCBPlanner.plan(project, options: PlanOptions()).project
    let step = try XCTUnwrap(result.jobSteps?.first { $0.planKey == "holes:3.2:npth" })
    XCTAssertEqual(step.layerID, layerID)
    XCTAssertTrue(result.layers.contains { $0.id == layerID })
    XCTAssertEqual(result.jobSteps?.count, 7)
    _ = try JobBuilder.build(project: result, setup: result.fabrication!, steps: result.jobSteps!)
    // Layers of unchanged groups keep their ids from plan to plan.
    let ids = project.layers.filter { $0.generatedForJob == true }.map(\.id)
    XCTAssertEqual(
      result.layers.filter { $0.generatedForJob == true }.map(\.id).filter { ids.contains($0) }.count, 3)
  }
  func testReplanTreatsFlatPlanStepsAsReplaceableUntilV2Planned() throws {
    // A flat job (steps without origin) is replaced by the first board-aware plan.
    var project = try kicadProject()
    var bare = project
    bare.board = nil
    let flat = try PCBPlanner.plan(bare)
    XCTAssertTrue(flat.jobSteps!.allSatisfy { $0.planKey == nil })
    project.jobSteps = flat.jobSteps
    project.layers = flat.layers
    XCTAssertTrue(project.jobPlan == nil)
    XCTAssertEqual(project.board == nil, false)
    let result = try PCBPlanner.plan(project, options: PlanOptions()).project
    XCTAssertEqual(result.jobSteps?.count, 7)
    XCTAssertTrue(result.jobSteps!.allSatisfy { $0.origin == .planned })
    // Once v2 has planned, a step without origin counts as the user's.
    var later = result
    var legacy = later.jobSteps![0]
    legacy.id = UUID()
    legacy.name = "Old step"
    legacy.planKey = nil
    legacy.origin = nil
    later.jobSteps?.append(legacy)
    let kept = try PCBPlanner.plan(later, options: PlanOptions()).project
    XCTAssertTrue(kept.jobSteps!.contains { $0.name == "Old step" })
  }
  func testTwoStageProgramPerStageAndPerStepFiles() throws {
    let (project, original, steps) = try twoStageJob()
    var setup = original
    setup.output = .perStage
    let staged = try JobBuilder.build(project: project, setup: setup, steps: steps)
    XCTAssertEqual(staged.files.map(\.name), ["01_machining.nc", "02_after-mask.nc"])
    XCTAssertEqual(staged.stages.map(\.fileNames), [["01_machining.nc"], ["02_after-mask.nc"]])
    XCTAssertEqual(staged.stages.map(\.startsWithPause), [false, false])
    for file in staged.files {
      let lines = nonEmptyLines(file.code)
      XCTAssertEqual(lines.filter { $0.hasPrefix("(Cupria") }.count, 1)
      XCTAssertEqual(Array(lines.suffix(2)), ["M5", "M30"])
      XCTAssertEqual(lines.filter { $0 == "M30" }.count, 1)
      XCTAssertFalse(file.code.contains("STAGE"))
    }
    XCTAssertEqual(
      nonEmptyLines(staged.files[0].code).filter { $0.hasPrefix("M6 ") }, ["M6 T2", "M6 T4", "M6 T3"])
    XCTAssertEqual(
      nonEmptyLines(staged.files[1].code).filter { $0.hasPrefix("M6 ") }, ["M6 T2", "M6 T3"])
    XCTAssertFalse(staged.files[0].code.contains("Mask pass"))
    XCTAssertTrue(staged.files[1].code.contains("Mask pass"))
    setup.output = .perStep
    let perStep = try JobBuilder.build(project: project, setup: setup, steps: steps)
    XCTAssertEqual(
      perStep.files.map(\.name),
      ["S1_01_T2.nc", "S1_02_T4.nc", "S1_03_T3.nc", "S1_04_T3.nc", "S2_01_T2.nc", "S2_02_T3.nc"])
    XCTAssertEqual(perStep.stages[0].fileNames.count, 4)
    XCTAssertEqual(perStep.stages[1].fileNames, ["S2_01_T2.nc", "S2_02_T3.nc"])
    for file in perStep.files {
      XCTAssertEqual(Array(nonEmptyLines(file.code).suffix(2)), ["M5", "M30"])
    }
  }
  func testTwoStageSetupSheetHandoffAndManifest() throws {
    let (project, original, steps) = try twoStageJob()
    let between = JobStages.betweenStages
    XCTAssertEqual(
      between,
      "Apply and cure the solder mask, refit the board with the same work zero, re-probe Z on the masked surface.")
    var setup = original
    let combined = try JobBuilder.build(project: project, setup: setup, steps: steps)
    let (names, listed, sheet) = try exportedNames(combined, project, setup, steps)
    XCTAssertEqual(names.filter { $0.hasSuffix(".nc") }, ["00_complete_job.nc"])
    XCTAssertEqual(listed.filter { $0.hasSuffix(".nc") }, ["00_complete_job.nc"])
    XCTAssertTrue(sheet.contains("STAGES\n1. Machining"))
    XCTAssertTrue(sheet.contains("2. After solder mask"))
    XCTAssertTrue(sheet.contains("Stage 2: After solder mask\n"))
    XCTAssertTrue(sheet.contains(between))
    XCTAssertTrue(sheet.contains("Load 00_complete_job.nc and start it once."))
    XCTAssertTrue(sheet.contains("leave the board where it is (same work zero)"))
    XCTAssertTrue(sheet.contains("tools T2 → T4 → T3"))
    XCTAssertTrue(combined.instructions.contains { $0.contains("start it once") })
    let handoff = ControllerHandoff.instructions(setup: setup, project: project)
    XCTAssertTrue(handoff.contains { $0.hasPrefix("Stage 1, Machining: T2, T4, T3") })
    XCTAssertTrue(handoff.contains { $0.hasPrefix("Stage 2, After solder mask: T2, T3") })
    XCTAssertTrue(handoff.contains("Between stages: " + between))
    XCTAssertTrue(handoff.contains { $0.contains("Load 00_complete_job.nc and start it once") })
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    try JobExport.write(combined, project: project, setup: setup, steps: steps, to: dir)
    let manifest = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("manifest.json")))
        as? [String: Any])
    let stages = try XCTUnwrap(manifest["stages"] as? [[String: Any]])
    XCTAssertEqual(stages.map { $0["stage"] as? String }, ["machining", "afterMask"])
    XCTAssertEqual(stages.map { $0["pauseBefore"] as? Bool }, [false, true])
    XCTAssertEqual(stages[1]["workBefore"] as? String, between)
    try JobIntegrity.verify(dir)
    setup.output = .perStage
    let perStage = try JobBuilder.build(project: project, setup: setup, steps: steps)
    let (sNames, _, sSheet) = try exportedNames(perStage, project, setup, steps)
    XCTAssertEqual(
      sNames.filter { $0.hasSuffix(".nc") }, ["01_machining.nc", "02_after-mask.nc"])
    XCTAssertTrue(sSheet.contains("Run 01_machining.nc, then 02_after-mask.nc. Between stages: " + between))
    XCTAssertFalse(sSheet.contains("00_complete_job"))
    XCTAssertTrue(sSheet.contains("   Then: " + between))
  }
  func testStagesRunInOrderAndCutoutIsLastWithinItsStage() throws {
    var (project, setup, steps) = try twoStageJob()
    // Stage 2 listed first still runs after stage 1.
    let reordered = Array(steps[4...]) + Array(steps[..<4])
    project.jobSteps = reordered
    let package = try JobBuilder.build(project: project, setup: setup, steps: reordered)
    XCTAssertEqual(
      package.summaries.map(\.name),
      ["Isolation", "Drilling", "Wide isolation", "Outline", "Mask pass", "Mask wide"])
    XCTAssertEqual(package.stages.map(\.stage), [.machining, .afterMask])
    let issues = JobPreflight.evaluate(project)
    XCTAssertTrue(issues.contains { $0.id.hasSuffix("stageorder") && !$0.blocking })
    XCTAssertFalse(JobPreflight.evaluate(project).contains(where: \.blocking))
    // The cutout may sit in the middle of the list when it is the last of its stage...
    XCTAssertFalse(issues.contains { $0.id.hasSuffix("order") && !$0.id.hasSuffix("stageorder") })
    // ...but not before another step of its own stage.
    var late = steps
    late.swapAt(2, 3)
    project.jobSteps = late
    var message = ""
    do { _ = try JobBuilder.build(project: project, setup: setup, steps: late) } catch {
      message = error.localizedDescription
    }
    XCTAssertTrue(message.contains("Move board cutout to the final step"))
    XCTAssertTrue(
      JobPreflight.evaluate(project).contains {
        $0.id == late[2].id.uuidString + "order" && $0.blocking
      })
    // A cutout in stage 2 is fine when it ends that stage; moving it there keeps the board held in stage 1.
    var moved = steps
    moved[3].stage = .afterMask
    moved.append(moved.remove(at: 3))
    project.jobSteps = moved
    setup.output = .perStage
    project.fabrication = setup
    let relocated = try JobBuilder.build(project: project, setup: setup, steps: moved)
    XCTAssertEqual(relocated.stages[1].summaries.last?.operation, .cutout)
    XCTAssertEqual(relocated.stages[0].summaries.map(\.operation), [.isolation, .drilling, .isolation])
    XCTAssertFalse(JobPreflight.evaluate(project).contains(where: \.blocking))
    // Disabled stage-2 steps leave a one-stage job.
    var off = steps
    off[4].enabled = false
    off[5].enabled = false
    let single = try JobBuilder.build(project: project, setup: setup, steps: off)
    XCTAssertEqual(single.stages.map(\.stage), [.machining])
    XCTAssertEqual(single.files.map(\.name), ["00_complete_job.nc"])
  }

  func area(_ contours: [Contour]) -> Double { abs(contours.reduce(0) { $0 + $1.signedArea }) }
  /// The LED badge planned for the Air; clearing is step 1, the mounting holes are milled.
  func badgeJob() throws -> (Project, FabricationSetup, [JobStep], [Contour]) {
    let planned = try PCBPlanner.plan(AirRecipe.apply(to: try ExampleBoard.project()))
    let setup = try XCTUnwrap(planned.fabrication)
    let steps = try XCTUnwrap(planned.jobSteps)
    let mounts = planned.layers.filter { $0.generatedForJob == true }.flatMap(\.drills)
      .filter { abs($0.diameter - 3.2) < 1e-6 }
    let discs = try mounts.flatMap { try ProcessContext.footprint(of: $0) }
    return (planned, setup, steps, discs.map { $0.map { $0 + setup.origin } })
  }
  func clearedOverlap(_ package: JobPackage, _ step: Int, _ discs: [Contour]) throws -> Double {
    let path = package.paths[step]
    let swept = try RestMachining.swept(path.contours, diameter: try XCTUnwrap(path.toolDiameter))
    return area(try Geometry.boolean(swept, discs, operation: 1))
  }
  func testClearingSkipsThroughCutsAndTheToggleRestoresThem() throws {
    var (project, setup, steps, discs) = try badgeJob()
    XCTAssertEqual(steps.map(\.operation).prefix(2), [.isolation, .clearing])
    XCTAssertEqual(discs.count, 4)
    XCTAssertEqual(area(discs), 4 * Double.pi * 1.6 * 1.6, accuracy: 0.05)
    let skipping = try JobBuilder.build(project: project, setup: setup, steps: steps)
    let overlap1 = try clearedOverlap(skipping, 1, discs)
    XCTAssertEqual(overlap1, 0, accuracy: 0.05)
    let note = try XCTUnwrap(skipping.summaries[1].contextNotes.first)
    XCTAssertTrue(note.hasPrefix("Skips 4 holes"))
    XCTAssertTrue(note.contains(" · −"))
    XCTAssertTrue(note.hasSuffix(" min"))
    XCTAssertGreaterThan(skipping.summaries[1].savedMinutes, 0)
    XCTAssertTrue(skipping.summaries[0].contextNotes.isEmpty)
    XCTAssertEqual(skipping.summaries[0].savedMinutes, 0)
    // Off for this step: the old overlap (about 32 mm²) is back, and the step is slower by what was saved.
    steps[1].options?.skipThroughCuts = false
    let plain = try JobBuilder.build(project: project, setup: setup, steps: steps)
    let overlap2 = try clearedOverlap(plain, 1, discs)
    XCTAssertEqual(overlap2, 32, accuracy: 4)
    XCTAssertTrue(plain.summaries[1].contextNotes.isEmpty)
    XCTAssertEqual(plain.summaries[1].savedMinutes, 0)
    XCTAssertEqual(
      plain.summaries[1].minutes - skipping.summaries[1].minutes, skipping.summaries[1].savedMinutes,
      accuracy: 1e-9)
    XCTAssertGreaterThan(plain.cuttingMinutes, skipping.cuttingMinutes)
    // Only enabled hole steps count.
    steps[1].options?.skipThroughCuts = nil
    for i in steps.indices where steps[i].operation == .holeMilling { steps[i].enabled = false }
    let without = try JobBuilder.build(project: project, setup: setup, steps: steps)
    let overlap3 = try clearedOverlap(without, 1, discs)
    XCTAssertEqual(overlap3, 32, accuracy: 4)
    XCTAssertTrue(without.summaries[1].contextNotes.isEmpty)
    // A hole that does not reach through the stock is not a through-cut.
    for i in steps.indices where steps[i].operation == .holeMilling {
      steps[i].enabled = true
      steps[i].throughAllowance = nil
      steps[i].depth = -0.5
    }
    project.jobSteps = steps
    // What remains is the board's own inner cut-out (the lanyard hole).
    let features = ProcessContext.throughCutFeatures(project: project, steps: steps, setup: setup)
    XCTAssertEqual(features.count, 1)
    XCTAssertTrue(features.allSatisfy { $0.kind == .innerCutout })
  }
  func testThroughCutsFootprint() throws {
    let (project, setup, steps, _) = try badgeJob()
    let cuts = ProcessContext.throughCuts(project: project, steps: steps, setup: setup)
    XCTAssertGreaterThan(area(cuts), 40)
    let holes = project.layers.filter { $0.generatedForJob == true }.flatMap(\.drills)
    var expected = 0.0
    for hole in holes {
      let shape = try ProcessContext.footprint(of: hole)
      expected += area(shape)
    }
    // Holes plus the badge's inner cut-out.
    let features = ProcessContext.throughCutFeatures(project: project, steps: steps, setup: setup)
    let inner = features.filter { $0.kind == .innerCutout }
    XCTAssertEqual(inner.count, 1)
    XCTAssertEqual(area(cuts), expected + area(inner.flatMap(\.footprint)), accuracy: 0.5)
    let slot = Drill(Point(0, 0), diameter: 2, end: Point(10, 0))
    let capsule = area(try ProcessContext.footprint(of: slot))
    XCTAssertEqual(capsule, 10 * 2 + Double.pi, accuracy: 0.05)
    var off = steps
    for i in off.indices { off[i].enabled = false }
    XCTAssertTrue(ProcessContext.throughCuts(project: project, steps: off, setup: setup).isEmpty)
  }
  func testHitInsideLargerMilledHoleOrSlotIsSkipped() throws {
    var (project, setup, _) = try carveraJob()
    setup.origin = Point(20, 20)
    let copper = try XCTUnwrap(project.layers.first { $0.kind == .copper })
    let outline = try XCTUnwrap(project.layers.first { $0.name == "Board outline" })
    let slot = Layer(
      name: "slot", kind: .drill,
      drills: [
        Drill(Point(5, 5), diameter: 3, end: Point(15, 5)), Drill(Point(10, 9), diameter: 3.2),
      ])
    let small = Layer(
      name: "small", kind: .drill,
      drills: [
        Drill(Point(10, 5), diameter: 0.8), Drill(Point(14, 5.5), diameter: 0.8),
        Drill(Point(10, 7), diameter: 0.8), Drill(Point(3.2, 5), diameter: 0.8),
        Drill(Point(10, 9), diameter: 0.8),
      ])
    project.layers += [slot, small]
    let mill = JobStep(
      name: "Mill", layerID: slot.id, toolID: setup.tools[1].id, operation: .holeMilling,
      depth: -1.7)
    var drillStep = JobStep(
      name: "Drill", layerID: small.id, toolID: setup.tools[2].id, operation: .drilling, depth: -1.7)
    let cut = JobStep(
      name: "Outline", layerID: outline.id, toolID: setup.tools[1].id, operation: .cutout,
      depth: -1.7)
    var steps = [mill, drillStep, cut]
    project.fabrication = setup
    project.jobSteps = steps
    let package = try JobBuilder.build(project: project, setup: setup, steps: steps)
    // (10,5) and (14,5.5) are in the slot, (10,9) in the Ø3.2 hole; (10,7) and (3.2,5) are outside.
    XCTAssertEqual(package.paths[1].drills.map(\.position), [Point(10, 7) + setup.origin, Point(3.2, 5) + setup.origin])
    let summary = package.summaries[1]
    XCTAssertEqual(summary.contextNotes.count, 1)
    XCTAssertTrue(summary.contextNotes[0].hasPrefix("Skips 3 holes inside larger milled holes · −"))
    XCTAssertGreaterThan(summary.savedMinutes, 0)
    XCTAssertFalse(summary.skipped)
    // A hit is only covered by a milled hole that cuts as deep.
    var shallow = steps
    shallow[0].depth = -0.5
    let shallowJob = try JobBuilder.build(project: project, setup: setup, steps: shallow)
    XCTAssertEqual(shallowJob.paths[1].drills.count, 5)
    // The toggle works per step.
    drillStep.options = JobOptions()
    drillStep.options?.skipThroughCuts = false
    steps[1] = drillStep
    let all = try JobBuilder.build(project: project, setup: setup, steps: steps)
    XCTAssertEqual(all.paths[1].drills.count, 5)
    XCTAssertTrue(all.summaries[1].contextNotes.isEmpty)
    // Every hit covered: the step is skipped and reported, not an error.
    var covered = small
    covered.drills = [Drill(Point(10, 5), diameter: 0.8), Drill(Point(12, 5), diameter: 0.8)]
    project.layers = project.layers.map { $0.id == small.id ? covered : $0 }
    steps[1].options = nil
    let skipped = try JobBuilder.build(project: project, setup: setup, steps: steps)
    XCTAssertEqual(skipped.summaries.count, 3)
    XCTAssertTrue(skipped.summaries[1].skipped)
    XCTAssertEqual(skipped.summaries[1].minutes, 0)
    XCTAssertTrue(skipped.summaries[1].contextNotes[0].hasPrefix("Skipped"))
    XCTAssertEqual(skipped.paths.count, 2)
    XCTAssertEqual(skipped.toolSequence, [3])
    XCTAssertFalse(skipped.files[0].code.contains("M6 T4"))
    _ = copper
  }
  func testClearingWithNothingLeftIsSkippedWithANote() throws {
    var (project, setup, _) = try carveraJob()
    setup.origin = Point(20, 20)
    let copper = try XCTUnwrap(project.layers.first { $0.kind == .copper })
    let outline = try XCTUnwrap(project.layers.first { $0.name == "Board outline" })
    // A Ø26 hole swallows the whole 22 × 12 board area.
    let big = Layer(name: "big", kind: .drill, drills: [Drill(Point(10, 5), diameter: 26)])
    project.layers.append(big)
    var clear = JobStep(
      name: "Clear", layerID: copper.id, toolID: setup.tools[1].id, operation: .clearing,
      depth: -0.1)
    var options = JobOptions()
    options.boundaryLayerID = outline.id
    clear.options = options
    let mill = JobStep(
      name: "Mill", layerID: big.id, toolID: setup.tools[1].id, operation: .holeMilling,
      depth: -1.7)
    var steps = [clear, mill]
    project.fabrication = setup
    project.jobSteps = steps
    let package = try JobBuilder.build(project: project, setup: setup, steps: steps)
    XCTAssertTrue(package.summaries[0].skipped)
    XCTAssertTrue(package.summaries[0].contextNotes[0].hasPrefix("Skipped"))
    XCTAssertEqual(package.paths.count, 1)
    XCTAssertEqual(package.stages[0].summaries.count, 2)
    // Without the rule the step still clears the area.
    steps[0].options?.skipThroughCuts = false
    let plain = try JobBuilder.build(project: project, setup: setup, steps: steps)
    XCTAssertFalse(plain.summaries[0].skipped)
    XCTAssertEqual(plain.paths.count, 2)
    // The primitive itself: an empty remainder is an empty layer, an empty region still throws.
    let region = try CopperClearing.region(copper: copper, outline: outline)
    let everything = region.map { $0 }
    let none = try CopperClearing.paths(
      copper: copper, outline: outline, settings: Machining(), exclude: everything)
    XCTAssertTrue(none.contours.isEmpty)
    XCTAssertFalse(none.notes.isEmpty)
  }

  func testJobExportSnapshotAndOverwriteProtection() throws {
    var p = Project()
    let l = try board()
    p.layers = [l]
    var setup = FabricationSetup()
    setup.origin = Point(5, 5)
    let steps = [
      JobStep(
        name: "isolate", layerID: l.id, toolID: setup.tools[0].id, operation: .isolation,
        depth: -0.08)
    ]
    p.fabrication = setup
    p.jobSteps = steps
    let job = try JobBuilder.build(project: p, setup: setup, steps: steps)
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    try JobExport.write(job, project: p, setup: setup, steps: steps, to: url)
    let saved = try Project.decode(Data(contentsOf: url.appendingPathComponent("project.cupria")))
    XCTAssertEqual(saved, p)
    XCTAssertTrue(
      FileManager.default.fileExists(atPath: url.appendingPathComponent("SETUP.txt").path))
    XCTAssertThrowsError(try JobExport.write(job, project: p, setup: setup, steps: steps, to: url))
  }
  func testLinuxCNCAppliesToolLengthOffsetAfterEveryM6() throws {
    var project = Project()
    let copper = try board()
    let holes = try ExcellonParser.parse(drill)
    project.layers = [copper, holes]
    var setup = FabricationSetup()
    setup.machine = .linuxCNC
    setup.origin = Point(5, 5)
    let steps = [
      JobStep(
        name: "Isolation", layerID: copper.id, toolID: setup.tools[0].id,
        operation: .isolation, depth: -0.08),
      JobStep(
        name: "Drilling", layerID: holes.id, toolID: setup.tools[2].id,
        operation: .drilling, depth: -1.7),
    ]
    project.fabrication = setup
    project.jobSteps = steps
    let linux = try JobBuilder.build(project: project, setup: setup, steps: steps)
    XCTAssertEqual(linux.files.count, 1)
    var split = setup
    split.output = .perStep
    let steps2 = try JobBuilder.build(project: project, setup: split, steps: steps)
    XCTAssertEqual(steps2.files.count, 2)
    for file in linux.files + steps2.files {
      let lines = file.code.components(separatedBy: "\n")
      let changes = lines.indices.filter { lines[$0].hasPrefix("M6 T") }
      XCTAssertGreaterThan(changes.count, 0)
      for i in changes {
        let n = lines[i].dropFirst("M6 T".count)
        XCTAssertEqual(lines[i + 1], "G43 H\(n)")
      }
      XCTAssertEqual(lines.filter { $0.hasPrefix("G43") }.count, changes.count)
    }
    let combined = linux.files[0].code.components(separatedBy: "\n")
    XCTAssertEqual(combined.filter { $0.hasPrefix("M6 T") }.count, 2)
    for target in [MachineProfile.generic, .carvera, .air] {
      setup.machine = target
      for output in NCOutputMode.allCases where output == .perStep || target.change != .separateFiles {
        setup.output = output
        let other = try JobBuilder.build(project: project, setup: setup, steps: steps)
        XCTAssertTrue(other.files.allSatisfy { !$0.code.contains("G43") })
      }
    }
  }
  func testCompleteMakeraJobSequenceAndMappedExport() throws {
    var project = Project()
    let copper = try board()
    let holes = try ExcellonParser.parse(drill)
    let outline = Layer(
      name: "Board outline", kind: .geometry,
      contours: [Bounds(minX: -1, minY: -1, maxX: 21, maxY: 11).polygon])
    project.layers = [copper, holes, outline]
    var setup = FabricationSetup()
    setup.machine = .air
    setup.origin = Point(5, 5)
    let steps = [
      JobStep(
        name: "Isolation", layerID: copper.id, toolID: setup.tools[0].id,
        operation: .isolation, depth: -0.08),
      JobStep(
        name: "Drilling", layerID: holes.id, toolID: setup.tools[2].id,
        operation: .drilling, depth: -1.7),
      JobStep(
        name: "Outline", layerID: outline.id, toolID: setup.tools[1].id,
        operation: .cutout, depth: -1.7),
    ]
    project.fabrication = setup
    project.jobSteps = steps
    project.heightMap = try HeightMap(xs: [0, 40], ys: [0, 40], offsets: [0, 0.1, 0, 0.1])
    let package = try JobBuilder.build(project: project, setup: setup, steps: steps)
    XCTAssertEqual(package.files.count, 1)
    XCTAssertEqual(package.paths.count, 3)
    let lines = package.files[0].code.components(separatedBy: "\n")
    XCTAssertEqual(lines.filter { $0.hasPrefix("M6 ") }, ["M6 T2", "M6 T4", "M6 T3"])
    XCTAssertEqual(lines.filter { $0 == "M30" }.count, 1)
    for i in lines.indices where lines[i].hasPrefix("M6 ") {
      XCTAssertEqual(lines[i - 2], "M5")
      XCTAssertTrue(lines[i - 3].hasPrefix("G0 Z"))
    }
    let parsed = try GCodeParser.parse(package.files[0].code)
    XCTAssertTrue(parsed.pathLength > 0)
    XCTAssertTrue(package.paths[2].contours.allSatisfy { !$0.closed })
    XCTAssertTrue(
      JobExport.setupSheet(package, project: project, setup: setup, steps: steps)
        .contains("Baked height map: YES"))
    setup.machine = .carvera
    let atc = try JobBuilder.build(project: project, setup: setup, steps: steps)
    XCTAssertTrue(atc.instructions.contains { $0.contains("magazine slot") })
    setup.machine = .generic
    let generic = try JobBuilder.build(project: project, setup: setup, steps: steps)
    XCTAssertEqual(generic.files.count, 3)
    XCTAssertTrue(generic.files.allSatisfy { !$0.code.contains("M6") })
  }

  func carveraJob() throws -> (Project, FabricationSetup, [JobStep]) {
    var project = Project()
    let copper = try board()
    let holes = try ExcellonParser.parse(drill)
    let outline = Layer(
      name: "Board outline", kind: .geometry,
      contours: [Bounds(minX: -1, minY: -1, maxX: 21, maxY: 11).polygon])
    project.layers = [copper, holes, outline]
    var setup = FabricationSetup()
    setup.machine = .air
    setup.origin = Point(5, 5)
    let steps = [
      JobStep(
        name: "Isolation", layerID: copper.id, toolID: setup.tools[0].id,
        operation: .isolation, depth: -0.08),
      JobStep(
        name: "Drilling", layerID: holes.id, toolID: setup.tools[2].id,
        operation: .drilling, depth: -1.7),
      JobStep(
        name: "Wide isolation", layerID: copper.id, toolID: setup.tools[1].id,
        operation: .isolation, depth: -0.1),
      JobStep(
        name: "Outline", layerID: outline.id, toolID: setup.tools[1].id,
        operation: .cutout, depth: -1.7),
    ]
    project.fabrication = setup
    project.jobSteps = steps
    return (project, setup, steps)
  }
  func testCarveraCombinedProgramStructure() throws {
    let (project, setup, steps) = try carveraJob()
    let package = try JobBuilder.build(project: project, setup: setup, steps: steps)
    XCTAssertEqual(package.files[0].name, "00_complete_job.nc")
    let lines = package.files[0].code.components(separatedBy: "\n").filter { !$0.isEmpty }
    XCTAssertEqual(lines[0], "(Cupria - Makera Carvera Air)")
    XCTAssertEqual(lines.filter { $0.hasPrefix("(Cupria") }.count, 1)
    for word in ["G21", "G90", "G17", "G94", "G54"] {
      XCTAssertEqual(lines.filter { $0 == word }.count, 1)
    }
    XCTAssertFalse(package.files[0].code.contains("GRBL"))
    XCTAssertEqual(lines.filter { $0.hasPrefix("M6 ") }, ["M6 T2", "M6 T4", "M6 T3"])
    for i in lines.indices where lines[i].hasPrefix("M6 T") {
      let t = lines[i].dropFirst(3)
      let lastM3 = lines[..<i].lastIndex { $0.hasPrefix("M3 ") } ?? -1
      let lastM5 = lines[..<i].lastIndex { $0 == "M5" } ?? -1
      XCTAssertGreaterThan(lastM5, lastM3)
      XCTAssertTrue(lines[i - 1].hasPrefix("(TOOL CHANGE: \(t) "))
      XCTAssertTrue(lines[i + 1].hasPrefix("(Tool diameter "))
      XCTAssertTrue(lines[i + 2].hasPrefix("M3 S"))
      XCTAssertEqual(lines[i + 3], "G4 S2")
    }
    XCTAssertTrue(
      lines.contains("(TOOL CHANGE: T3 0.8 mm corn bit - fit tool, confirm, controller measures length)"))
    // The cutout reuses T3: no second change or spindle restart.
    XCTAssertEqual(lines.filter { $0.hasPrefix("M3 ") }.count, 3)
    XCTAssertEqual(lines.filter { $0 == "M5" }.count, 4)
    XCTAssertEqual(Array(lines.suffix(2)), ["M5", "M30"])
    XCTAssertEqual(lines.filter { $0 == "M30" || $0 == "M2" }.count, 1)
    let parsed = try GCodeParser.parse(package.files[0].code)
    let holes = try ExcellonParser.parse(drill)
    XCTAssertEqual(parsed.drills.count, holes.drills.count)
    var split = setup
    split.output = .perStep
    let perStep = try JobBuilder.build(project: project, setup: split, steps: steps)
    XCTAssertEqual(perStep.files.count, 4)
    for file in perStep.files {
      let step = file.code.components(separatedBy: "\n").filter { !$0.isEmpty }
      XCTAssertEqual(step.filter { $0.hasPrefix("(Cupria") }.count, 1)
      XCTAssertEqual(step.filter { $0.hasPrefix("M6 ") }.count, 1)
      XCTAssertEqual(Array(step.suffix(2)), ["M5", "M30"])
    }
  }
  func testCarveraRejectsSharedAndProbeToolNumbers() throws {
    let (project, original, steps) = try carveraJob()
    var setup = original
    setup.tools[1].number = 2
    var message = ""
    do { _ = try JobBuilder.build(project: project, setup: setup, steps: steps) } catch {
      message = error.localizedDescription
    }
    XCTAssertTrue(message.contains("both use T2"))
    setup.tools[1].number = 3
    setup.tools[0].number = 0
    message = ""
    do { _ = try JobBuilder.build(project: project, setup: setup, steps: steps) } catch {
      message = error.localizedDescription
    }
    XCTAssertTrue(message.contains("T0 is the Carvera wireless probe"))
  }
  func testGRBLCombinedProgramEndsWithSingleM5() throws {
    let (project, original, steps) = try carveraJob()
    var setup = original
    setup.machine = .linuxCNC
    let package = try JobBuilder.build(project: project, setup: setup, steps: steps)
    let lines = package.files[0].code.components(separatedBy: "\n").filter { !$0.isEmpty }
    XCTAssertEqual(lines[0], "(Cupria ordered PCB job)")
    XCTAssertEqual(lines.filter { $0 == "(Cupria - LinuxCNC)" }.count, 4)
    XCTAssertEqual(Array(lines.suffix(2)), ["M5", "M2"])
    XCTAssertTrue(lines[lines.count - 3].hasPrefix("G0 Z"))
    XCTAssertFalse(package.files[0].code.contains("M30"))
    setup.output = .perStep
    let perStep = try JobBuilder.build(project: project, setup: setup, steps: steps)
    XCTAssertEqual(perStep.files.count, 4)
    for file in perStep.files {
      XCTAssertTrue(file.code.hasSuffix("M5\nM2\n"))
      XCTAssertTrue(file.code.contains("(Cupria - LinuxCNC)"))
    }
  }

  func exportedNames(_ package: JobPackage, _ project: Project, _ setup: FabricationSetup,
    _ steps: [JobStep]) throws -> ([String], [String], String)
  {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    try JobExport.write(package, project: project, setup: setup, steps: steps, to: dir)
    let names = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
    let manifest = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("manifest.json")))
        as? [String: Any])
    let entries = try XCTUnwrap(manifest["files"] as? [[String: Any]])
    let sheet = try String(contentsOf: dir.appendingPathComponent("SETUP.txt"), encoding: .utf8)
    return (names, entries.compactMap { $0["name"] as? String }.sorted(), sheet)
  }
  func testOutputModeWritesOnlyTheChosenFiles() throws {
    var (project, setup, steps) = try carveraJob()
    let extra = ["SETUP.txt", "job-steps.json", "machine-and-tools.json", "project.cupria"]
    XCTAssertEqual(setup.resolvedOutput, .combined)
    let combined = try JobBuilder.build(project: project, setup: setup, steps: steps)
    let (names, listed, sheet) = try exportedNames(combined, project, setup, steps)
    XCTAssertEqual(names, (["00_complete_job.nc", "manifest.json"] + extra).sorted())
    XCTAssertEqual(listed, (["00_complete_job.nc"] + extra).sorted())
    XCTAssertTrue(sheet.contains("NC files: 00_complete_job.nc\n"))
    XCTAssertTrue(sheet.contains("Run 00_complete_job.nc."))
    XCTAssertFalse(sheet.contains("never both"))
    XCTAssertFalse(sheet.contains("_T2.nc"))
    XCTAssertFalse(sheet.contains("alternatives"))

    setup.output = .perStep
    steps[1].enabled = false
    project.fabrication = setup
    project.jobSteps = steps
    let split = try JobBuilder.build(project: project, setup: setup, steps: steps)
    let files = ["01_T2.nc", "02_T3.nc", "03_T3.nc"]
    XCTAssertEqual(split.files.map(\.name), files)
    let (splitNames, splitListed, splitSheet) = try exportedNames(split, project, setup, steps)
    XCTAssertEqual(splitNames, (files + ["manifest.json"] + extra).sorted())
    XCTAssertEqual(splitListed, (files + extra).sorted())
    XCTAssertTrue(splitSheet.contains("NC files: 01_T2.nc, 02_T3.nc, 03_T3.nc\n"))
    XCTAssertTrue(splitSheet.contains("Each file starts with its own M6 tool change."))
    XCTAssertFalse(splitSheet.contains("00_complete_job"))
    XCTAssertFalse(split.files.contains { $0.code.contains("M6 T4") })

    // Disabled steps are left out of the combined program too.
    setup.output = .combined
    let partial = try JobBuilder.build(project: project, setup: setup, steps: steps)
    XCTAssertFalse(partial.files[0].code.contains("M6 T4"))
    XCTAssertFalse(partial.files[0].code.contains("Drilling"))
  }
  func testCombinedOutputNeedsToolChanges() throws {
    let (original, base, steps) = try carveraJob()
    var project = original
    var setup = base
    setup.machine = .generic
    XCTAssertEqual(setup.resolvedOutput, .perStep)
    let generic = try JobBuilder.build(project: project, setup: setup, steps: steps)
    XCTAssertEqual(generic.files.count, 4)
    setup.output = .combined
    project.fabrication = setup
    var message = ""
    do { _ = try JobBuilder.build(project: project, setup: setup, steps: steps) } catch {
      message = error.localizedDescription
    }
    XCTAssertEqual(message, "This machine has no M6 tool changes; export one file per step.")
    XCTAssertTrue(JobPreflight.evaluate(project).contains { $0.id == "output" && $0.blocking })
    // A stale choice must not make the project unreadable.
    let reopened = try Project.decode(project.encoded())
    XCTAssertEqual(reopened.fabrication?.output, .combined)
  }
  func testOlderSetupsDecodeWithoutOutputMode() throws {
    var setup = FabricationSetup()
    setup.machine = .air
    let data = try JSONEncoder().encode(setup)
    let json = String(decoding: data, as: UTF8.self)
    XCTAssertFalse(json.contains("\"output\""))
    let decoded = try JSONDecoder().decode(FabricationSetup.self, from: data)
    XCTAssertTrue(decoded.output == nil)
    XCTAssertEqual(decoded.resolvedOutput, .combined)
    setup.output = .perStep
    let again = try JSONDecoder().decode(FabricationSetup.self, from: JSONEncoder().encode(setup))
    XCTAssertEqual(again.resolvedOutput, .perStep)
  }

  func testJobStepSummariesAndToolSequence() throws {
    let (project, setup, original) = try carveraJob()
    let job = try JobBuilder.build(project: project, setup: setup, steps: original)
    XCTAssertEqual(job.summaries.map(\.id), original.map(\.id))
    XCTAssertEqual(job.summaries.map(\.name), original.map(\.name))
    XCTAssertEqual(job.summaries.map(\.operation), [.isolation, .drilling, .isolation, .cutout])
    XCTAssertEqual(job.summaries.map(\.toolNumber), [2, 4, 3, 3])
    XCTAssertEqual(job.summaries[1].toolName, "0.8 mm drill")
    XCTAssertEqual(job.toolSequence, [2, 4, 3])
    XCTAssertEqual(job.toolChanges, 2)
    XCTAssertEqual(job.cuttingMinutes, job.summaries.reduce(0) { $0 + $1.minutes }, accuracy: 1e-9)
    XCTAssertTrue(job.summaries.allSatisfy { $0.minutes > 0 && $0.pathLength > 0 })
    // Drilling has no lateral moves: four pecks from 2 mm retract to -0.5/-1/-1.5/-1.7 mm per hole.
    let holes = try ExcellonParser.parse(drill).drills.count
    XCTAssertEqual(job.summaries[1].pathLength, Double(holes) * 12.7, accuracy: 1e-6)
    var steps = original
    steps[1].enabled = false
    steps[0].enabled = false
    let single = try JobBuilder.build(project: project, setup: setup, steps: steps)
    XCTAssertEqual(single.summaries.map(\.id), [steps[2].id, steps[3].id])
    XCTAssertEqual(single.toolSequence, [3])
    XCTAssertEqual(single.toolChanges, 0)
  }

  func kicadGerber(_ function: String, comment: Bool = false) -> String {
    let attributes = [
      "TF.GenerationSoftware,KiCad,Pcbnew,8.0.4", "TF.CreationDate,2026-10-01T12:00:00+02:00",
      "TF.ProjectId,sensor,73656e73-6f72-0000-0000-000000000000,rev1",
      "TF.SameCoordinates,Original", "TF.FileFunction,\(function)", "TF.FilePolarity,Positive",
    ].map { comment ? "G04 #@! \($0)*" : "%\($0)*%" }
    return (attributes + ["G04 Gerber Fmt 2.4, Leading zero omitted, Abs format (unit mm)*", gerber])
      .joined(separator: "\n")
  }
  func testPCBRolesFromGerberX2FileFunction() throws {
    let cases: [(String, String, PCBRole)] = [
      ("Copper,L1,Top", "bottom.gbr", .topCopper),
      ("Copper,L2,Bot", "sensor.gbr", .bottomCopper),
      ("Copper,L4,Bot,Signal", "F_Cu.gbr", .bottomCopper),
      ("Copper,L2,Inr", "sensor.gbr", .auxiliary),
      ("Profile,NP", "sensor.gbr", .outline),
      ("Soldermask,Top", "sensor-F_Cu.gbr", .topMask),
      ("Soldermask,Bot", "sensor.gbr", .bottomMask),
      ("Legend,Bot", "copper.gbr", .silkscreen),
      ("Paste,Top", "sensor.gbr", .silkscreen),
      ("Glue,Bot", "sensor.gbr", .auxiliary),
      ("Other,Comment", "sensor.gbr", .auxiliary),
      ("Plated,1,2,PTH", "sensor-PTH.gbr", .drills),
      ("NonPlated,1,2,NPTH", "sensor.gbr", .drills),
    ]
    for (function, name, role) in cases {
      for comment in [false, true] {
        let layer = try GerberParser.parse(kicadGerber(function, comment: comment), name: name)
        XCTAssertEqual(PCBRole.detectedFromX2(layer), role)
        XCTAssertEqual(PCBRole.inferred(for: layer), role)
      }
    }
    var explicit = try GerberParser.parse(kicadGerber("Copper,L1,Top"), name: "top.gbr")
    explicit.pcbRole = .auxiliary
    XCTAssertEqual(PCBRole.inferred(for: explicit), .auxiliary)
    XCTAssertEqual(PCBRole.detectedFromX2(explicit), .topCopper)
    let plain = try GerberParser.parse(gerber, name: "board-B_Cu.gbl")
    XCTAssertTrue(PCBRole.detectedFromX2(plain) == nil)
    XCTAssertEqual(PCBRole.inferred(for: plain), .bottomCopper)
    let excellon = try ExcellonParser.parse(
      "M48\n; DRILL file {KiCad 8.0.4} date 2026-10-01T12:00:00+0200\n"
        + "; FORMAT={-:-/ absolute / metric / decimal}\n"
        + "; #@! TF.CreationDate,2026-10-01T12:00:00+02:00\n"
        + "; #@! TF.GenerationSoftware,Kicad,Pcbnew,8.0.4\n"
        + "; #@! TF.FileFunction,NonPlated,1,2,NPTH\nFMAT,2\nMETRIC\nT1C3.200\n%\nG90\nG05\n"
        + "T1\nX5.0Y5.0\nT0\nM30\n", name: "sensor-NPTH.drl")
    XCTAssertEqual(PCBRole.detectedFromX2(excellon), .drills)
    XCTAssertEqual(PCBRole.inferred(for: excellon), .drills)
    XCTAssertEqual(excellon.drills.count, 1)
  }

  func testJobUsesConfiguredRetractForEveryFile() throws {
    var project = Project()
    let copper = try board()
    project.layers = [copper]
    project.machining.safeZ = 5
    project.heightMap = try HeightMap(xs: [0, 40], ys: [0, 40], offsets: [3, 3, 3, 3])
    var setup = FabricationSetup()
    setup.machine = .air
    setup.origin = Point(5, 5)
    let step = JobStep(
      name: "Isolation", layerID: copper.id, toolID: setup.tools[0].id,
      operation: .isolation, depth: -0.08)
    let package = try JobBuilder.build(project: project, setup: setup, steps: [step])
    for file in package.files {
      let retracts = file.code.components(separatedBy: "\n").filter { $0.hasPrefix("G0 Z") }
      XCTAssertFalse(retracts.isEmpty)
      XCTAssertTrue(retracts.allSatisfy { Double($0.dropFirst(4)) == 5 })
    }
    project.machining.safeZ = 2
    XCTAssertThrowsError(try JobBuilder.build(project: project, setup: setup, steps: [step]))
    project.machining.safeZ = .nan
    XCTAssertThrowsError(try JobBuilder.build(project: project, setup: setup, steps: [step]))
  }
  func testJobRejectsDrillUsedForLateralMilling() throws {
    var project = Project()
    let copper = try board()
    let geometry = Layer(
      name: "Path", kind: .geometry,
      contours: [Bounds(minX: 0, minY: 0, maxX: 20, maxY: 10).polygon])
    project.layers = [copper, geometry]
    var setup = FabricationSetup()
    setup.origin = Point(5, 5)
    for operation in [JobOperation.isolation, .clearing, .preparedPaths, .cutout] {
      let layer = operation == .preparedPaths || operation == .cutout ? geometry : copper
      let step = JobStep(
        name: "Invalid drill use", layerID: layer.id, toolID: setup.tools[2].id,
        operation: operation, depth: -0.08)
      XCTAssertThrowsError(try JobBuilder.build(project: project, setup: setup, steps: [step]))
    }
    let invalidDrilling = JobStep(
      name: "Geometry is not drill holes", layerID: geometry.id,
      toolID: setup.tools[2].id, operation: .drilling, depth: -0.08)
    XCTAssertThrowsError(
      try JobBuilder.build(project: project, setup: setup, steps: [invalidDrilling]))
  }
  func testJobRejectsVBitForCutoutAndHoleMilling() throws {
    var project = Project()
    let holes = try ExcellonParser.parse(drill)
    let outline = Layer(
      name: "Outline", kind: .geometry,
      contours: [Bounds(minX: 0, minY: 0, maxX: 20, maxY: 10).polygon])
    project.layers = [holes, outline]
    var setup = FabricationSetup()
    setup.origin = Point(5, 5)
    for operation in [JobOperation.cutout, .holeMilling] {
      let layer = operation == .cutout ? outline : holes
      let step = JobStep(
        name: "Invalid V-bit use", layerID: layer.id, toolID: setup.tools[0].id,
        operation: operation, depth: -0.08)
      XCTAssertThrowsError(try JobBuilder.build(project: project, setup: setup, steps: [step]))
    }
  }
  func testAirRecipeIsUsableWithoutHiddenOriginAssumptions() throws {
    var p = Project()
    p.layers = [try board()]
    let air = AirRecipe.apply(to: p)
    XCTAssertEqual(air.fabrication!.machine, .air)
    XCTAssertTrue(air.fabrication!.controllerLeveling)
    XCTAssertEqual(air.fabrication!.stockWidth, 150)
    XCTAssertEqual(air.machining.depth, -0.1)
    XCTAssertEqual(air.machining.safeZ, 5)
    XCTAssertEqual(p.layers, air.layers)
    XCTAssertEqual(air.layers[0].bounds.minX + air.fabrication!.origin.x, 3, accuracy: 0.001)
    p.heightMap = try HeightMap(xs: [0, 1], ys: [0, 1], offsets: [0, 0, 0, 0])
    XCTAssertFalse(AirRecipe.apply(to: p).fabrication!.controllerLeveling)
  }
  func testRefreshingPresetsPreservesJobsAndCustomTools() throws {
    var setup = FabricationSetup()
    let ids = setup.tools.map(\.id)
    setup.tools[0].feed = 1
    let custom = Cutter(name: "Custom", number: 6, diameter: 2)
    setup.tools.append(custom)
    let refreshed = try ToolLibrary.applyingMakeraPCB(to: setup)
    XCTAssertEqual(Array(refreshed.tools.prefix(4)).map(\.id), ids)
    XCTAssertEqual(refreshed.tools[0].feed, 500)
    XCTAssertEqual(refreshed.tools.last, custom)
    let repeated = try ToolLibrary.applyingMakeraPCB(to: refreshed)
    XCTAssertEqual(repeated, refreshed)
  }
  func testPCBRolesDistinguishOutlineAndIgnoredArtwork() throws {
    var outline = Layer(name: "board-Edge_Cuts.gbr", kind: .copper)
    XCTAssertEqual(PCBRole.inferred(for: outline), .outline)
    outline.pcbRole = .auxiliary
    XCTAssertEqual(PCBRole.inferred(for: outline), .auxiliary)
    XCTAssertEqual(PCBRole.inferred(for: Layer(name: "board.gbl", kind: .copper)), .bottomCopper)
    XCTAssertEqual(PCBRole.inferred(for: Layer(name: "F_Silkscreen", kind: .copper)), .silkscreen)
    var p = Project()
    p.layers = [outline]
    let saved = try Project.decode(p.encoded())
    XCTAssertEqual(saved.layers[0].pcbRole, .auxiliary)
  }
  func testPCBPlannerAssignsMixedHolesAndSlotsWithoutDuplicates() throws {
    var p = Project()
    let copper = try board()
    let holes = Layer(
      name: "Drills", kind: .drill,
      drills: [
        Drill(Point(5, 5), diameter: 0.8), Drill(Point(10, 5), diameter: 1.2, end: Point(12, 5)),
      ])
    p.layers = [
      copper, holes,
      Layer(
        name: "outline", kind: .geometry,
        contours: [Bounds(minX: -1, minY: -1, maxX: 22, maxY: 12).polygon]),
    ]
    p = AirRecipe.apply(to: p)
    let planned = try PCBPlanner.plan(p)
    XCTAssertEqual(
      planned.jobSteps!.map(\.operation),
      [.isolation, .clearing, .holeMilling, .holeMilling, .cutout])
    let again = try PCBPlanner.plan(planned)
    XCTAssertEqual(again.layers.count, planned.layers.count)
    let job = try JobBuilder.build(
      project: planned, setup: planned.fabrication!, steps: planned.jobSteps!)
    XCTAssertEqual(job.paths.count, 5)
    p.layers[1].drills.append(Drill(Point(6, 5), diameter: 0.3))
    XCTAssertThrowsError(try PCBPlanner.plan(p))
  }
  func testPCBPlannerIgnoresSplitDrillLayersDuplicatingHoles() throws {
    var p = Project()
    let holes = Layer(
      name: "Through holes", kind: .drill,
      drills: [Drill(Point(5, 5), diameter: 0.8), Drill(Point(10, 5), diameter: 1.0)])
    p.layers = [
      try board(), holes,
      Layer(
        name: "outline", kind: .geometry,
        contours: [Bounds(minX: -1, minY: -1, maxX: 22, maxY: 12).polygon]),
    ]
    p.layers += CAM.splitDrills(holes)
    p = AirRecipe.apply(to: p)
    let planned = try PCBPlanner.plan(p)
    let holeSteps = planned.jobSteps!.filter { [.drilling, .holeMilling].contains($0.operation) }
    XCTAssertEqual(holeSteps.count, 2)
    let ids = Set(holeSteps.map(\.layerID))
    let planHoles = planned.layers.filter { ids.contains($0.id) }.flatMap(\.drills)
    XCTAssertEqual(planHoles.count, 2)
    XCTAssertEqual(Set(planHoles.map(\.diameter)), [0.8, 1.0])
    XCTAssertEqual(PCBPlanner.duplicateHoleCount(p), 2)
    XCTAssertTrue(planned.layers.contains { $0.notes.contains { $0.contains("duplicate") } })
    let again = try PCBPlanner.plan(planned)
    XCTAssertEqual(again.jobSteps!.count, planned.jobSteps!.count)
  }
  func testExactSizeEndMillCanPlungeHoleOrSlot() throws {
    let holes = Layer(
      name: "holes", kind: .drill,
      drills: [
        Drill(Point(2, 2), diameter: 0.8), Drill(Point(5, 2), diameter: 0.8, end: Point(7, 2)),
      ])
    var s = Machining()
    s.diameter = 0.8
    let paths = try CAM.millDrills(holes, settings: s)
    XCTAssertEqual(paths.contours[0].points.count, 1)
    let nc = try CAM.gcode(paths, settings: s)
    XCTAssertTrue(nc.gcode!.contains("X7.0000 Y2.0000"))
  }
  func testJobOptionsKeepOutlineAtDesignSizeAndPersist() throws {
    var s = Machining()
    var options = JobOptions()
    try options.apply(to: &s)
    XCTAssertEqual(s.margin, 0)
    XCTAssertEqual(s.passes, 2)
    let layer = Layer(
      name: "outline", kind: .geometry,
      contours: [Bounds(minX: 0, minY: 0, maxX: 10, maxY: 10).polygon])
    let path = try BoardOutline.cutout(layer, settings: s, tabs: 0)
    XCTAssertEqual(path.bounds.width, 10 + s.diameter, accuracy: 0.001)
    options.overlap = 1
    XCTAssertThrowsError(try options.apply(to: &s))
  }
  func testClearingSweptAreaStaysInsideNonrectangularBoard() throws {
    let outline = Layer(
      name: "outline", kind: .geometry,
      contours: [Contour([Point(0, 0), Point(20, 0), Point(0, 20)])])
    let copper = Layer(
      name: "copper", kind: .copper, contours: [Bounds(minX: 3, minY: 3, maxX: 5, maxY: 5).polygon])
    var s = Machining()
    s.diameter = 0.8
    let paths = try CopperClearing.paths(copper: copper, outline: outline, settings: s)
    let swept = try RestMachining.swept(paths.contours, diameter: s.diameter)
    let outside = try Geometry.boolean(swept, outline.contours, operation: 3)
    let damage = try Geometry.boolean(swept, copper.contours, operation: 1)
    XCTAssertTrue(abs(outside.reduce(0) { $0 + $1.signedArea }) < 0.01)
    XCTAssertTrue(abs(damage.reduce(0) { $0 + $1.signedArea }) < 0.01)
  }
  func testInternalCutoutsPrecedeOuterRelease() throws {
    let layer = Layer(
      name: "outline", kind: .geometry,
      contours: [
        Bounds(minX: 0, minY: 0, maxX: 30, maxY: 20).polygon,
        Bounds(minX: 10, minY: 8, maxX: 15, maxY: 12).polygon,
      ])
    var s = Machining()
    s.diameter = 0.8
    s.margin = 0
    let path = try BoardOutline.cutout(layer, settings: s)
    XCTAssertTrue(path.contours[0].closed)
    XCTAssertTrue(path.contours[0].signedArea < 0)
    XCTAssertFalse(path.contours.last!.closed)
    let nc = try CAM.gcode(path, settings: s, preserveOrder: true)
    let first = path.contours[0].points[0]
    let rapid = nc.gcode!.components(separatedBy: "\n").first { $0.hasPrefix("G0 X") }
    XCTAssertEqual(rapid, "G0 X\(number(first.x)) Y\(number(first.y))")
  }
  func testOrderingUsesNearestClosedVertexAndNeverWorsensTravel() {
    let path = Contour([Point(100, 100), Point(1, 1), Point(100, 0)])
    let other = Contour([Point(5, 10), Point(6, 10)], closed: false)
    let input = [other, path]
    let ordered = PathOrdering.optimized(input)
    XCTAssertEqual(ordered[0].points[0], Point(1, 1))
    XCTAssertTrue(PathOrdering.travel(ordered) <= PathOrdering.travel(input))
    XCTAssertEqual(
      ordered.reduce(0) { $0 + $1.length }, input.reduce(0) { $0 + $1.length }, accuracy: 1e-8)
    XCTAssertEqual(PathOrdering.optimized(input, budget: 0), input)
  }
  func testHoleMillingCutsFromTheCentreOutward() throws {
    var s = Machining()
    s.diameter = 0.8
    s.depth = -1.8
    s.stepDown = 0.6
    let holes = Layer(
      name: "holes", kind: .drill,
      drills: [Drill(Point(10, 10), diameter: 3), Drill(Point(2, 2), diameter: 3.2)])
    let milled = try CAM.millDrills(holes, settings: s)
    let ordered = PathOrdering.optimized(milled.contours)
    XCTAssertEqual(ordered.count, milled.contours.count)
    // Every path is cut only after all paths that lie inside it.
    for (i, outer) in ordered.enumerated() where outer.closed {
      for inner in ordered[(i + 1)...] where abs(inner.signedArea) < abs(outer.signedArea) {
        XCTAssertFalse(Geometry.contains(inner.points[0], in: [outer]))
      }
    }
    let code = try XCTUnwrap(CAM.gcode(milled, settings: s).gcode)
    let entries = code.components(separatedBy: "\n").filter { $0.hasPrefix("G0 X") }
    let first = try XCTUnwrap(entries.first)
    // The first entry is a hole centre, not a point on an outer ring.
    XCTAssertTrue(first == "G0 X2.0000 Y2.0000" || first == "G0 X10.0000 Y10.0000")
  }
  func testDrillRoutingRetainsDuplicateHolesAndReducesTravel() {
    let drills = [
      Drill(Point(20, 0), diameter: 0.8), Drill(Point(1, 0), diameter: 0.8),
      Drill(Point(10, 0), diameter: 0.8), Drill(Point(1, 0), diameter: 0.8),
    ]
    let ordered = PathOrdering.drills(drills)
    XCTAssertEqual(ordered.map(\.position), [Point(1, 0), Point(1, 0), Point(10, 0), Point(20, 0)])
    XCTAssertEqual(ordered.count, drills.count)
    XCTAssertTrue(ordered.allSatisfy { $0.diameter == 0.8 })
  }
  func testHeightMapDecodeCannotCreateInvalidInterpolationGrid() throws {
    let data = Data("{\"xs\":[],\"ys\":[],\"offsets\":[]}".utf8)
    XCTAssertThrowsError(try JSONDecoder().decode(HeightMap.self, from: data))
    let map = try HeightMap.csv("x; y; z\n0;0;0,1\n1;0;0,2\n0;1;0,3\n1;1;0,4")
    let height = try map.height(at: Point(0.5, 0.5))
    XCTAssertEqual(height, 0.25, accuracy: 0.00001)
    XCTAssertThrowsError(try HeightMap.csv("0,,0\n1,0,0\n0,1,0\n1,1,0"))
  }
  func testHugePeckDrillingIsRejectedBeforeAllocatingNC() throws {
    let holes = Layer(
      name: "many holes", kind: .drill,
      drills: (0..<1100).map { Drill(Point(Double($0), 0), diameter: 0.8) })
    var s = Machining()
    s.diameter = 0.8
    s.depth = -1
    s.stepDown = 0.001
    XCTAssertThrowsError(try CAM.gcode(holes, settings: s))
  }
  func testPreflightAggregatesActionableErrors() throws {
    var p = Project()
    p.fabrication = FabricationSetup()
    p.fabrication!.controllerLeveling = true
    p.heightMap = try HeightMap(xs: [0, 1], ys: [0, 1], offsets: [0, 0, 0, 0])
    p.jobSteps = [
      JobStep(
        name: "Lost layer", layerID: UUID(), toolID: UUID(), operation: .isolation, depth: -0.1)
    ]
    let issues = JobPreflight.evaluate(p)
    XCTAssertTrue(issues.contains { $0.id == "leveling" && $0.page == 0 })
    XCTAssertTrue(issues.contains { $0.message.contains("missing layer") && $0.page == 2 })
  }
  func testThroughDepthTracksStockWithoutChangingEngravingDepth() throws {
    var setup = FabricationSetup()
    setup.thickness = 1.6
    var step = JobStep(
      name: "cut", layerID: UUID(), toolID: UUID(), operation: .cutout, depth: -1.7)
    step.throughAllowance = 0.1
    setup.thickness = 2.4
    let depth = try step.resolvedDepth(setup)
    XCTAssertEqual(depth, -2.5, accuracy: 0.000001)
    step.throughAllowance = -1
    XCTAssertThrowsError(try step.resolvedDepth(setup))
    step.throughAllowance = nil
    let manual = try step.resolvedDepth(setup)
    XCTAssertEqual(manual, -1.7)
  }
  func testExportDetectsStaleInputsAndChangedFiles() throws {
    var p = Project()
    let copper = try board()
    p.layers = [copper]
    var setup = FabricationSetup()
    setup.origin = Point(5, 5)
    let steps = [
      JobStep(
        name: "isolate", layerID: copper.id, toolID: setup.tools[0].id, operation: .isolation,
        depth: -0.1)
    ]
    let job = try JobBuilder.build(project: p, setup: setup, steps: steps)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    var changed = p
    changed.title = "changed"
    XCTAssertThrowsError(
      try JobExport.write(job, project: changed, setup: setup, steps: steps, to: dir))
    XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
    try JobExport.write(job, project: p, setup: setup, steps: steps, to: dir)
    try JobIntegrity.verify(dir)
    try Data("altered".utf8).write(to: dir.appendingPathComponent(job.files[0].name))
    XCTAssertThrowsError(try JobIntegrity.verify(dir))
  }
  func testControllerHandoffExplainsAirChangesAndSingleLevelingMethod() throws {
    var p = Project()
    p.fabrication = FabricationSetup()
    var setup = FabricationSetup()
    setup.machine = .air
    setup.controllerLeveling = true
    var text = ControllerHandoff.instructions(setup: setup, project: p).joined(separator: "\n")
    XCTAssertTrue(text.contains("Air pauses"))
    XCTAssertTrue(text.contains("Enable controller auto-leveling"))
    setup.controllerLeveling = false
    p.heightMap = try HeightMap(xs: [0, 1], ys: [0, 1], offsets: [0, 0, 0, 0])
    text = ControllerHandoff.instructions(setup: setup, project: p).joined(separator: "\n")
    XCTAssertTrue(text.contains("Disable controller auto-leveling"))
    XCTAssertTrue(text.contains("not an anchor-coordinate command"))
  }
  func testDrillEnvelopeDoesNotCountRadiusTwice() throws {
    let drill = Layer(name: "drill", kind: .drill, drills: [Drill(Point(0.4, 0.4), diameter: 0.8)])
    var p = Project()
    p.layers = [drill]
    var setup = FabricationSetup()
    setup.stockWidth = 1
    setup.stockHeight = 1
    let step = JobStep(
      name: "drill", layerID: drill.id, toolID: setup.tools[2].id, operation: .drilling, depth: -0.1
    )
    let job = try JobBuilder.build(project: p, setup: setup, steps: [step])
    XCTAssertEqual(job.machiningBounds.minX, 0, accuracy: 0.000001)
    XCTAssertEqual(job.machiningBounds.width, 0.8, accuracy: 0.000001)
    setup.origin = Point(-0.01, 0)
    XCTAssertThrowsError(try JobBuilder.build(project: p, setup: setup, steps: [step]))
  }
  func testJobTimeEstimateIncludesPlungeTravel() throws {
    let holes = (0..<100).map { Drill(Point(1 + Double($0 % 10) * 2, 1 + Double($0 / 10) * 2), diameter: 0.8) }
    let drill = Layer(name: "drill", kind: .drill, drills: holes)
    var p = Project()
    p.layers = [drill]
    var setup = FabricationSetup()
    setup.stockWidth = 40
    setup.stockHeight = 40
    let step = JobStep(
      name: "drill", layerID: drill.id, toolID: setup.tools[2].id, operation: .drilling,
      depth: -1.8)
    let job = try JobBuilder.build(project: p, setup: setup, steps: [step])
    var x = 0.0, y = 0.0, z = 0.0, feed = 0.0, minutes = 0.0
    for line in job.files[0].code.components(separatedBy: "\n") {
      let words = line.split(separator: " ")
      guard let head = words.first, head == "G0" || head == "G1" else { continue }
      var (nx, ny, nz) = (x, y, z)
      for w in words.dropFirst() {
        guard let v = Double(w.dropFirst()) else { continue }
        switch w.first {
        case "X": nx = v
        case "Y": ny = v
        case "Z": nz = v
        case "F": feed = v
        default: break
        }
      }
      if head == "G1" {
        minutes += ((nx - x) * (nx - x) + (ny - y) * (ny - y) + (nz - z) * (nz - z)).squareRoot()
          / feed
      }
      (x, y, z) = (nx, ny, nz)
    }
    XCTAssertGreaterThan(minutes, 1)
    XCTAssertEqual(job.cuttingMinutes, minutes, accuracy: minutes * 0.05)
  }
  func testExampleBoardPassesChecksAndBuildsAirJob() throws {
    let p = try ExampleBoard.project()
    XCTAssertEqual(
      p.layers.map { PCBRole.inferred(for: $0) },
      [.topCopper, .outline, .drills, .drills, .topMask])
    let copper = p.layers[0], outline = p.layers[1]
    // The checks see one drill layer with every hole.
    var holes = p.layers[2]
    holes.drills += p.layers[3].drills
    XCTAssertTrue(copper.contours.allSatisfy { $0.closed && $0.points.count > 2 })
    XCTAssertGreaterThan(Set(holes.drills.map { number($0.diameter) }).count, 2)
    XCTAssertEqual(holes.drills.filter { $0.end != nil }.count, 1)
    let boundary = try BoardOutline.boundary(of: outline)
    XCTAssertEqual(boundary.count, 2)
    var rules = DFMRuleSet()
    for clearance in [rules.copperClearance, 0.39] {
      rules.copperClearance = clearance
      let findings = try ManufacturingChecks.run(
        copper: copper, drills: holes, outline: outline, rules: rules)
      XCTAssertFalse(
        findings.contains { ["Copper clearance", "Copper to board edge"].contains($0.title) })
    }
    // Every hole except the unplated mounting holes sits on copper.
    let plated = holes.drills.filter { $0.diameter < 3 }
    XCTAssertTrue(plated.allSatisfy { Geometry.contains($0.position, in: copper.contours) })
    let planned = try PCBPlanner.plan(AirRecipe.apply(to: p))
    let steps = try XCTUnwrap(planned.jobSteps)
    let ops = steps.map(\.operation)
    XCTAssertEqual(ops.first, .isolation)
    XCTAssertTrue(ops.contains(.holeMilling) || ops.contains(.drilling))
    XCTAssertTrue(ops.contains(.cutout))
    XCTAssertEqual(ops.last, .maskOpening)
    let job = try JobBuilder.build(
      project: planned, setup: try XCTUnwrap(planned.fabrication), steps: steps)
    // The Air default is one program with M6 tool changes.
    XCTAssertEqual(job.files.map(\.name), ["00_complete_job.nc"])
    XCTAssertGreaterThan(job.toolChanges, 0)
    XCTAssertEqual(job.summaries.count, steps.filter(\.enabled).count)
    XCTAssertGreaterThan(job.cuttingMinutes, 1)
  }
  func testExampleBoardIsAKiCadFileSet() throws {
    let files = try ExampleBoard.files()
    XCTAssertEqual(
      files.map(\.name),
      [
        "led-badge-F_Cu.gbr", "led-badge-Edge_Cuts.gbr", "led-badge-F_Mask.gbr",
        "led-badge-PTH.drl", "led-badge-NPTH.drl", "led-badge-job.gbrjob",
      ])
    for (file, function) in zip(
      files,
      [
        "TF.FileFunction,Copper,L1,Top*", "TF.FileFunction,Profile,NP*",
        "TF.FileFunction,Soldermask,Top*", "TF.FileFunction,Plated,1,2,PTH",
        "TF.FileFunction,NonPlated,1,2,NPTH",
      ])
    {
      XCTAssertTrue(file.text.contains(function))
      XCTAssertTrue(file.text.contains("TF.GenerationSoftware,KiCad,Pcbnew,8.0.4"))
    }
    XCTAssertTrue(files[0].text.contains("%TF.GenerationSoftware,KiCad,Pcbnew,8.0.4*%"))
    XCTAssertTrue(files[3].text.contains("; #@! TF.FileFunction,Plated,1,2,PTH"))
    XCTAssertTrue(files[4].text.contains("; #@! TF.FileFunction,NonPlated,1,2,NPTH"))
    // Recognised from the files alone, the way a user's board is.
    let found = BoardSetClassifier.classify(files)
    XCTAssertEqual(
      found.entries.map(\.role), [.topCopper, .outline, .topMask, .drills, .drills])
    XCTAssertEqual(found.entries.map(\.plated), [nil, nil, nil, true, false])
    XCTAssertEqual(found.board.name, "LED badge")
    XCTAssertEqual(found.board.producer, "KiCad 8")
    XCTAssertEqual(found.board.thickness, 1.6)
    XCTAssertEqual(found.board.layerCount, 2)
    let size = try XCTUnwrap(found.board.size)
    XCTAssertEqual(size.x, 50)
    XCTAssertEqual(size.y, 40)
    let p = try ExampleBoard.project()
    XCTAssertEqual(p.title, "LED badge · Example")
    XCTAssertEqual(p.layers.map(\.name), ["F.Cu", "Edge.Cuts", "PTH", "NPTH", "F.Mask"])
    XCTAssertEqual(p.layers.map(\.plated), [nil, nil, true, false, nil])
    let board = try XCTUnwrap(p.board)
    XCTAssertEqual(board.name, "LED badge")
    XCTAssertEqual(board.producer, "KiCad 8")
    XCTAssertEqual(board.copperSide, .top)
    XCTAssertEqual(board.thickness, 1.6)
    XCTAssertTrue(board.ignoredFiles.isEmpty)
    let summary = try XCTUnwrap(BoardSummary.make(p))
    XCTAssertTrue(summary.hasMask)
    XCTAssertEqual(summary.holes.map(\.count), [8, 6, 4])
    XCTAssertEqual(summary.holes.map(\.slots), [0, 1, 0])
    // The in-memory import is the folder import: same layers, roles and names.
    let again = try BoardSetImporter.load(files: files.reversed(), name: nil)
    XCTAssertEqual(again.layers.map(\.name), p.layers.map(\.name))
    XCTAssertEqual(again.layers.map { PCBRole.inferred(for: $0) }, p.layers.map { PCBRole.inferred(for: $0) })
    XCTAssertEqual(again.board.name, "LED badge")
  }
  func testExampleMaskOpensThePadsAndNotThePour() throws {
    let p = AirRecipe.apply(to: try ExampleBoard.project())
    let copper = try XCTUnwrap(p.layers.first { $0.name == "F.Cu" })
    let mask = try XCTUnwrap(p.layers.first { $0.name == "F.Mask" })
    XCTAssertTrue(MaskOpenings.isMaskLayer(mask))
    XCTAssertEqual(PCBRole.inferred(for: mask), .topMask)
    let openings = try MaskOpenings.region(mask, options: JobOptions())
    // Header pads, SOIC pads, a stitching via and the slot pad are open ...
    let pads = [
      Point(44.5, 26.35), Point(44.5, 13.65), Point(15.8, 21.905),
      Point(21.2, 18.095), Point(11.5, 3.7), Point(34.5, 6),
    ]
    for pad in pads { XCTAssertTrue(Geometry.contains(pad, in: openings)) }
    // ... the ground pour, the traces and the mounting holes are not.
    for covered in [Point(3, 20), Point(30, 3), Point(10, 30)] {
      XCTAssertTrue(Geometry.contains(covered, in: copper.contours))
      XCTAssertFalse(Geometry.contains(covered, in: openings))
    }
    XCTAssertFalse(Geometry.contains(Point(4.5, 4.5), in: openings))
    let pour = area(copper.contours), open = area(openings)
    XCTAssertGreaterThan(pour, 3 * open)
    XCTAssertGreaterThan(open, 10)
    // Each opening is its pad grown by 0.05 mm: the 1.5 × 0.6 SOIC pad becomes 1.6 × 0.7.
    let soic = try XCTUnwrap(openings.first { Geometry.contains(Point(15.8, 21.905), in: [$0]) })
    let b = Geometry.bounds([soic])
    XCTAssertEqual(b.width, 1.6, accuracy: 0.02)
    XCTAssertEqual(b.height, 0.7, accuracy: 0.02)
  }
  func testExampleBoardPlansBothStagesWithTheMaskLayer() throws {
    let planned = try PCBPlanner.plan(AirRecipe.apply(to: try ExampleBoard.project()))
    let tools = planned.fabrication?.tools ?? []
    let steps = try XCTUnwrap(planned.jobSteps)
    XCTAssertEqual(
      steps.map { "\($0.resolvedStage == .machining ? 1 : 2) \($0.name)" },
      [
        "1 Isolate F.Cu", "1 Clear copper inside board", "1 Mill Ø0.8 mm · PTH",
        "1 Mill Ø1.0 mm · PTH", "1 Mill Ø3.2 mm · NPTH", "1 Cut board outline",
        "2 Mask openings",
      ])
    let mask = try XCTUnwrap(steps.last)
    XCTAssertEqual(mask.operation, .maskOpening)
    XCTAssertEqual(mask.stage, .afterMask)
    XCTAssertEqual(mask.planKey, "mask:top")
    XCTAssertEqual(tools.first { $0.id == mask.toolID }?.kind, .maskRemover)
    let layer = try XCTUnwrap(planned.layers.first { $0.id == mask.layerID })
    XCTAssertEqual(layer.name, "F.Mask")
    XCTAssertTrue(layer.generatedForJob != true)
    let result = try PCBPlanner.plan(AirRecipe.apply(to: try ExampleBoard.project()), options: PlanOptions())
    XCTAssertTrue(result.report.warnings.isEmpty)
    XCTAssertTrue(result.report.notes.contains("Mask openings follow F.Mask."))
    // One program with the pause between the stages.
    let package = try JobBuilder.build(
      project: planned, setup: try XCTUnwrap(planned.fabrication), steps: steps)
    XCTAssertEqual(package.stages.map(\.stage), [.machining, .afterMask])
    XCTAssertEqual(package.files.map(\.name), ["00_complete_job.nc"])
    XCTAssertTrue(package.files[0].code.contains("M6 T5"))
  }
  func testCommittedKiCadExampleIsCurrentAndImportsLikeTheBuiltInOne() throws {
    let files = try ExampleBoard.files()
    var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    var folder: URL?
    for _ in 0..<5 {
      let candidate = directory.appendingPathComponent("examples/kicad-led-badge")
      if FileManager.default.fileExists(atPath: candidate.path) {
        folder = candidate
        break
      }
      directory = directory.deletingLastPathComponent()
    }
    // CUPRIA_KICAD_EXAMPLE_DIR=<dir> writes the files instead (see scripts/make-kicad-example.sh).
    if let output = ProcessInfo.processInfo.environment["CUPRIA_KICAD_EXAMPLE_DIR"] {
      let target = URL(fileURLWithPath: output)
      try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
      for file in files {
        try file.text.write(to: target.appendingPathComponent(file.name), atomically: true, encoding: .utf8)
      }
      return
    }
    let regenerate = "Regenerate it with ./scripts/make-kicad-example.sh and commit the result."
    guard let folder else {
      throw CAMError.invalid("examples/kicad-led-badge is missing. " + regenerate)
    }
    var stale: [String] = []
    for file in files {
      let committed = try? String(contentsOf: folder.appendingPathComponent(file.name), encoding: .utf8)
      if committed != file.text { stale.append(file.name) }
    }
    if !stale.isEmpty {
      throw CAMError.invalid(
        "examples/kicad-led-badge is out of date (\(stale.joined(separator: ", "))). " + regenerate)
    }
    let builtIn = try ExampleBoard.project()
    let fromFolder = try BoardSetImporter.load([folder])
    XCTAssertEqual(fromFolder.layers.map(\.name), builtIn.layers.map(\.name))
    XCTAssertEqual(
      fromFolder.layers.map { PCBRole.inferred(for: $0) },
      builtIn.layers.map { PCBRole.inferred(for: $0) })
    XCTAssertEqual(fromFolder.layers.map(\.plated), builtIn.layers.map(\.plated))
    XCTAssertEqual(fromFolder.layers.map(\.contours), builtIn.layers.map(\.contours))
    XCTAssertEqual(fromFolder.layers.map(\.drills), builtIn.layers.map(\.drills))
    let board = try XCTUnwrap(builtIn.board)
    XCTAssertEqual(fromFolder.board.name, board.name)
    XCTAssertEqual(fromFolder.board.producer, board.producer)
    XCTAssertEqual(fromFolder.board.thickness, board.thickness)
    XCTAssertEqual(fromFolder.board.size, board.size)
    XCTAssertEqual(fromFolder.board.layerCount, board.layerCount)
    XCTAssertEqual(fromFolder.board.copperSide, board.copperSide)
    // The README is the only file in the folder that is no board file.
    XCTAssertEqual(fromFolder.board.ignoredFiles.filter { $0 != "README.md" }, board.ignoredFiles)
  }
  func testManifestOfAnOlderMacJobStillMatches() throws {
    // SHA-256 of "abc", from the standard (FIPS 180-4).
    XCTAssertEqual(
      JobIntegrity.hash(Data("abc".utf8)),
      "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    // This job was written on macOS with CryptoKit, before the engine moved to swift-crypto.
    let example = try ledBadgeFolder().deletingLastPathComponent()
      .appendingPathComponent("carvera-air-sensor")
    try JobIntegrity.verify(example)
  }
  func testAirSensorFixtureEndToEnd() throws {
    var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    var fixture: URL?
    for _ in 0..<5 {
      let candidate = directory.appendingPathComponent("Fixtures/Cupria-demo.cupria")
      if FileManager.default.fileExists(atPath: candidate.path) {
        fixture = candidate
        break
      }
      directory = directory.deletingLastPathComponent()
    }
    let imported = try Project.decode(Data(contentsOf: try XCTUnwrap(fixture)))
    let planned = try PCBPlanner.plan(AirRecipe.apply(to: imported))
    XCTAssertFalse(JobPreflight.evaluate(planned).contains(where: \.blocking))
    let setup = planned.fabrication!
    let steps = planned.jobSteps!
    let package = try JobBuilder.build(project: planned, setup: setup, steps: steps)
    XCTAssertEqual(steps.map(\.operation), [.isolation, .clearing, .holeMilling, .cutout])
    XCTAssertEqual(package.files.map(\.name), ["00_complete_job.nc"])
    var split = setup
    split.output = .perStep
    let perStep = try JobBuilder.build(project: planned, setup: split, steps: steps)
    XCTAssertEqual(perStep.files.count, 4)
    for file in perStep.files {
      XCTAssertEqual(
        file.code.components(separatedBy: "\n").filter { $0.hasPrefix("M6 ") }.count, 1)
    }
    let changes = package.files[0].code.components(separatedBy: "\n").filter { $0.hasPrefix("M6") }
    XCTAssertEqual(changes, ["M6 T2", "M6 T3"])
    XCTAssertTrue(package.machiningBounds.minX >= 0)
    XCTAssertTrue(package.machiningBounds.maxX <= setup.stockWidth)
    let parsed = try GCodeParser.parse(package.files[0].code)
    XCTAssertTrue(parsed.pathLength > 100)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    try JobExport.write(package, project: planned, setup: setup, steps: steps, to: dir)
    try JobIntegrity.verify(dir)
    let restored = try Project.decode(
      Data(contentsOf: dir.appendingPathComponent("project.cupria")))
    XCTAssertEqual(restored, planned)
    if let output = ProcessInfo.processInfo.environment["CUPRIA_AIR_SAMPLE_DIR"] {
      try JobExport.write(
        package, project: planned, setup: setup, steps: steps, to: URL(fileURLWithPath: output))
    }
  }
  func testAirPlacementIgnoresSilkscreenAndExplicitAuxiliaryGeometry() throws {
    var p = Project()
    p.layers = [
      try board(),
      Layer(
        name: "silkscreen.gto", kind: .copper,
        contours: [Bounds(minX: -100, minY: -100, maxX: 0, maxY: 0).polygon]),
    ]
    let air = AirRecipe.apply(to: p)
    XCTAssertEqual(air.fabrication!.origin.x, 3 - p.layers[0].bounds.minX, accuracy: 0.001)
    XCTAssertEqual(PCBRole.inferred(for: p.layers[1]), .silkscreen)
  }
  func testAirCannotAccidentallyBecomeAnATCProfile() throws {
    var profile = MachineProfile.air
    profile.change = .automaticM6
    XCTAssertThrowsError(try profile.validate())
    profile.change = .separateFiles
    try profile.validate()
    var setup = FabricationSetup()
    setup.machine = profile
    let handoff = ControllerHandoff.instructions(setup: setup, project: Project()).joined(
      separator: "\n")
    XCTAssertFalse(handoff.contains("ATC"))
    XCTAssertTrue(handoff.contains("calibrate"))
  }
  func testAirPlannerCanUseOnlyOfficialExampleCutters() throws {
    var p = Project()
    p.layers = [
      try board(), Layer(name: "drills", kind: .drill, drills: [Drill(Point(5, 5), diameter: 0.8)]),
      Layer(
        name: "outline", kind: .geometry,
        contours: [Bounds(minX: -1, minY: -1, maxX: 21, maxY: 11).polygon]),
    ]
    p = AirRecipe.apply(to: p)
    p.fabrication!.tools.removeAll { $0.kind == .drill || $0.kind == .maskRemover }
    let planned = try PCBPlanner.plan(p)
    let job = try JobBuilder.build(
      project: planned, setup: planned.fabrication!, steps: planned.jobSteps!)
    XCTAssertFalse(job.files[0].code.contains("M6 T4"))
    XCTAssertEqual(planned.jobSteps![2].operation, .holeMilling)
  }
  func testCancelledWorkerStopsAtCAMCheckpoint() throws {
    final class Result: @unchecked Sendable {
      let lock = NSLock()
      private var cancelled = false
      func record() {
        lock.lock()
        cancelled = true
        lock.unlock()
      }
      func read() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
      }
    }
    let entered = DispatchSemaphore(value: 0)
    let (stream, continuation) = AsyncStream<Void>.makeStream()
    let finished = DispatchSemaphore(value: 0)
    let result = Result()
    let task = Task.detached {
      entered.signal()
      for await _ in stream { break }
      do {
        let region = Layer(
          name: "pocket", kind: .geometry,
          contours: [Bounds(minX: 0, minY: 0, maxX: 30, maxY: 30).polygon])
        _ = try CAM.pocket(region, settings: Machining(), clearCopper: false)
      } catch is CancellationError { result.record() } catch {}
      finished.signal()
    }
    let started = entered.wait(timeout: .now() + 5)
    task.cancel()
    continuation.finish()
    XCTAssertEqual(started, .success)
    XCTAssertEqual(finished.wait(timeout: .now() + 5), .success)
    XCTAssertTrue(result.read())
  }

}

private final class ControllerTestResult: @unchecked Sendable {
  private let lock = NSLock()
  private var status: CarveraStatus?
  private var wire: CarveraWire?
  func record(_ status: CarveraStatus, _ wire: CarveraWire) {
    lock.lock()
    self.status = status
    self.wire = wire
    lock.unlock()
  }
  func snapshot() -> (CarveraStatus?, CarveraWire?) {
    lock.lock()
    defer { lock.unlock() }
    return (status, wire)
  }
}

/// Loopback TCP / PTY fixtures exercise the real transport without CNC hardware.
private final class ControllerTestPeer: @unchecked Sendable {
  let endpoint: ControllerEndpoint
  let stop = DispatchSemaphore(value: 0)
  let finished = DispatchSemaphore(value: 0)
  private(set) var onlyQueries = true
  init(usb: Bool, framed: Bool, replies: Int = 1, silent: Bool = false) throws {
    var fd: Int32 = -1
    var slave: Int32 = -1
    if usb {
      var name = [CChar](repeating: 0, count: 256)
      guard openpty(&fd, &slave, &name, nil, nil) == 0 else {
        throw CAMError.invalid("openpty failed")
      }
      endpoint = .usb(path: String(cString: name))
    } else {
      #if canImport(Darwin)
        fd = socket(AF_INET, SOCK_STREAM, 0)
      #else
        fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
      #endif
      guard fd >= 0 else { throw CAMError.invalid("socket failed") }
      var addr = sockaddr_in()
      #if canImport(Darwin)
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
      #endif
      addr.sin_family = sa_family_t(AF_INET)
      addr.sin_addr.s_addr = inet_addr("127.0.0.1")
      let bound = withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
      }
      guard bound == 0, listen(fd, 1) == 0 else {
        close(fd)
        throw CAMError.invalid("loopback bind failed")
      }
      var length = socklen_t(MemoryLayout<sockaddr_in>.size)
      _ = withUnsafeMutablePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
      }
      endpoint = .network(host: "127.0.0.1", port: UInt16(bigEndian: addr.sin_port))
    }
    let server = fd
    let slaveFD = slave
    DispatchQueue.global().async { [self] in
      let client: Int32
      if usb {
        client = server
      } else {
        var ready = pollfd(fd: server, events: Int16(POLLIN), revents: 0)
        guard poll(&ready, 1, 6000) > 0 else {
          close(server)
          finished.signal()
          return
        }
        client = accept(server, nil, nil)
      }
      defer {
        if client >= 0 { close(client) }
        if !usb { close(server) }
        if slaveFD >= 0 { close(slaveFD) }
        finished.signal()
      }
      var bytes: [UInt8] = []
      var remaining = replies
      let until = Date().addingTimeInterval(silent ? 12 : 5)
      let query = Array(CarveraProtocol.statusQuery(framed ? .makera : .smoothie))
      while Date() < until {
        if silent, stop.wait(timeout: .now()) == .success { return }
        var ready = pollfd(fd: client, events: Int16(POLLIN), revents: 0)
        guard poll(&ready, 1, 200) > 0 else { continue }
        var chunk = [UInt8](repeating: 0, count: 1024)
        let count = read(client, &chunk, chunk.count)
        guard count > 0 else { break }
        if silent {
          let noise = Data("ok\n".utf8)
          _ = noise.withUnsafeBytes { write(client, $0.baseAddress, $0.count) }
          continue
        }
        bytes += chunk.prefix(count)
        if bytes.suffix(query.count).elementsEqual(query) {
          let probe = Array(CarveraProtocol.probe)
          var prefix = Array(bytes.dropLast(query.count))
          while prefix.starts(with: probe) { prefix.removeFirst(probe.count) }
          onlyQueries = onlyQueries && prefix.isEmpty
          if !prefix.isEmpty { print("Unexpected controller fixture bytes: \(prefix)") }
          let payload = Data("<Idle|MPos:10,20,30,0,0|WPos:1,2,3|C:2,0,0,1|T:2>\n".utf8)
          let response = framed ? CarveraProtocol.frame(type: 0x81, payload: payload) : payload
          for fragment in [Data(response.prefix(3)), Data(response.dropFirst(3))] {
            _ = fragment.withUnsafeBytes { write(client, $0.baseAddress, $0.count) }
            usleep(10_000)
          }
          remaining -= 1
          if remaining > 0 {
            bytes = []
            continue
          }
          _ = stop.wait(timeout: .now() + 2)
          return
        }
        if !framed, bytes.suffix(CarveraProtocol.probe.count).elementsEqual(CarveraProtocol.probe) {
          let echo = Data("echo: echo\r\n".utf8)  // Smoothieware reply format
          _ = echo.withUnsafeBytes { write(client, $0.baseAddress, $0.count) }
        }
      }
      onlyQueries = false
    }
  }
}


struct AssertionFailure: Error { let message: String }
var failures: [String] = []
func XCTAssertTrue(_ b: @autoclosure () throws -> Bool, file: StaticString=#filePath, line: UInt=#line) rethrows {if try !b(){failures.append("True assertion at line \(line)")}}
func XCTAssertFalse(_ b: @autoclosure () throws -> Bool, file: StaticString=#filePath, line: UInt=#line) rethrows {if try b(){failures.append("False assertion at line \(line)")}}
func XCTAssertEqual<T: Equatable>(_ a: @autoclosure () throws -> T,_ b: @autoclosure () throws -> T,file: StaticString=#filePath,line: UInt=#line) rethrows {let x=try a(),y=try b();if x != y {failures.append("Equality assertion at line \(line): \(x) != \(y)")}}
func XCTAssertEqual(_ a: @autoclosure () throws -> Double,_ b: @autoclosure () throws -> Double, accuracy:Double,file: StaticString=#filePath,line: UInt=#line) rethrows {let x=try a(),y=try b();if !x.isFinite || !y.isFinite || abs(x-y)>accuracy{failures.append("Accuracy assertion at line \(line): \(x) != \(y)")}}
func XCTAssertGreaterThan<T: Comparable>(_ a:T,_ b:T,file: StaticString=#filePath,line: UInt=#line){if a<=b{failures.append("Greater-than assertion at line \(line)")}}
func XCTAssertThrowsError<T>(_ b: @autoclosure () throws -> T,file: StaticString=#filePath,line: UInt=#line){do{_=try b();failures.append("Expected error at line \(line)")}catch{}}
func XCTUnwrap<T>(_ v:T?)throws->T{guard let v else{throw AssertionFailure(message:"Missing value")};return v}
/// Thrown by a check that cannot run on this platform; reported as SKIP, not as a failure.
struct XCTSkip: Error { let message: String; init(_ message: String) { self.message = message } }

let suite=CoreTests()
let tests:[(String,() throws->Void)] = [
("testCarveraStatusUnitsAndExtraAxes", { try suite.testCarveraStatusUnitsAndExtraAxes() }),
("testCarveraRejectsMalformedStatus", { suite.testCarveraRejectsMalformedStatus() }),
("testCarveraStatusQueryMatchesCommunityFrame", { suite.testCarveraStatusQueryMatchesCommunityFrame() }),
("testCarveraRejectsEmptyRecognizedFields", { suite.testCarveraRejectsEmptyRecognizedFields() }),
("testCarveraEveryFrameSplitAndCorruption", { suite.testCarveraEveryFrameSplitAndCorruption() }),
("testCarveraDecoderRecognisesSmoothieEchoReply", { suite.testCarveraDecoderRecognisesSmoothieEchoReply() }),
("testCarveraDecoderBoundedNoiseRecovery", { suite.testCarveraDecoderBoundedNoiseRecovery() }),
("testCarveraTimeoutDespiteUnrelatedTraffic", { try suite.testCarveraTimeoutDespiteUnrelatedTraffic() }),
("testCarveraUSBReleaseOnDeinitialization", { try suite.testCarveraUSBReleaseOnDeinitialization() }),
("testCarveraFragmentedAndCorruptFrames", { suite.testCarveraFragmentedAndCorruptFrames() }),
("testCarveraTextFragmentationAndBounds", { suite.testCarveraTextFragmentationAndBounds() }),
("testControllerEndpointValidation", { try suite.testControllerEndpointValidation() }),
("testMachineRegistrationAndNCOffsetSeparation", { try suite.testMachineRegistrationAndNCOffsetSeparation() }),
("testMachineSceneRoundTripAndOldProjects", { try suite.testMachineSceneRoundTripAndOldProjects() }),
("testMachineAlignmentUsesReportedWorkZero", { try suite.testMachineAlignmentUsesReportedWorkZero() }),
("testCarveraNetworkTextMonitor", { try suite.testCarveraNetworkTextMonitor() }),
("testCarveraNetworkFramedMonitor", { try suite.testCarveraNetworkFramedMonitor() }),
("testCarveraUSBMonitor", { try suite.testCarveraUSBMonitor() }),
("testCarveraUSBImmediateReconnect", { try suite.testCarveraUSBImmediateReconnect() }),
("testCarveraReconnectResetsProtocolAndReportsClosure", { try suite.testCarveraReconnectResetsProtocolAndReportsClosure() }),
("testGerberDimensions", { try suite.testGerberDimensions() }),
("testGerberClearPolarity", { try suite.testGerberClearPolarity() }),
("testGerberHole", { try suite.testGerberHole() }),
("testGerberInches", { try suite.testGerberInches() }),
("testGerberStepRepeat", { try suite.testGerberStepRepeat() }),
("testGerberRegion", { try suite.testGerberRegion() }),
("testGerberArc", { try suite.testGerberArc() }),
("testGerberRejectMacro", { suite.testGerberRejectMacro() }),
("testGerberRejectMissingUnits", { suite.testGerberRejectMissingUnits() }),
("testGerberRejectTransform", { suite.testGerberRejectTransform() }),
("testNumericInputIgnoresLocale", { try suite.testNumericInputIgnoresLocale() }),
("testBottomAuxiliaryLayersAreNotCopper", { try suite.testBottomAuxiliaryLayersAreNotCopper() }),
("testUndoCoalescingMergesOneFieldEdit", { suite.testUndoCoalescingMergesOneFieldEdit() }),
("testBoardRolesFromKiCadProtelAndEasyEDANames", { suite.testBoardRolesFromKiCadProtelAndEasyEDANames() }),
("testBoardPlatingFromNamesAndX2", { try suite.testBoardPlatingFromNamesAndX2() }),
("testBoardSetClassifierKiCad8SetWithJobAndIgnoredFiles", { try suite.testBoardSetClassifierKiCad8SetWithJobAndIgnoredFiles() }),
("testBoardSetClassifierUsesJobFileFunctionAndNamesWithoutX2", { try suite.testBoardSetClassifierUsesJobFileFunctionAndNamesWithoutX2() }),
("testBoardSetClassifierProtelAndEasyEDASets", { try suite.testBoardSetClassifierProtelAndEasyEDASets() }),
("testBoardGbrjobIsToleratedWhenMalformed", { suite.testBoardGbrjobIsToleratedWhenMalformed() }),
("testBoardSummaryGroupsHolesAndListsLayers", { try suite.testBoardSummaryGroupsHolesAndListsLayers() }),
("testOldProjectsDecodeWithoutBoardInfo", { try suite.testOldProjectsDecodeWithoutBoardInfo() }),
("testBoardImportFromKiCadFolder", { try suite.testBoardImportFromKiCadFolder() }),
("testBoardImportFromZipUnpacksAndCleansUp", { try suite.testBoardImportFromZipUnpacksAndCleansUp() }),
("testBoardImportRejectsZipEntriesOutsideTheirFolder", { try suite.testBoardImportRejectsZipEntriesOutsideTheirFolder() }),
("testBoardImportFromSeveralFiles", { try suite.testBoardImportFromSeveralFiles() }),
("testBoardImportSkipsAnUnsupportedSilkscreenButNotCopper", { try suite.testBoardImportSkipsAnUnsupportedSilkscreenButNotCopper() }),
("testEmptyKiCadFilesDoNotStopABoardImport", { try suite.testEmptyKiCadFilesDoNotStopABoardImport() }),
("testBoardPreparationSharedByAppAndTool", { try suite.testBoardPreparationSharedByAppAndTool() }),
("testIsolationReportsIslandsTheCutterCannotSeparate", { try suite.testIsolationReportsIslandsTheCutterCannotSeparate() }),
("testCommandLineInspect", { try suite.testCommandLineInspect() }),
("testCommandLinePlanReproducesAnExportedJob", { try suite.testCommandLinePlanReproducesAnExportedJob() }),
("testCommandLinePlanOptions", { try suite.testCommandLinePlanOptions() }),
("testCommandLineRefusals", { try suite.testCommandLineRefusals() }),
("testCommandLineBottomSideIsMirroredOnlyWithFlip", { try suite.testCommandLineBottomSideIsMirroredOnlyWithFlip() }),
("testBrowserInterfaceServer", { try suite.testBrowserInterfaceServer() }),
("testDesktopApplicationIsReusedAndStopsWithItsLastPage", { try suite.testDesktopApplicationIsReusedAndStopsWithItsLastPage() }),
("testSingleFileImportIsUnchanged", { try suite.testSingleFileImportIsUnchanged() }),
("testExcellonCoordinates", { try suite.testExcellonCoordinates() }),
("testExcellonSlots", { try suite.testExcellonSlots() }),
("testExcellonInchDecimals", { try suite.testExcellonInchDecimals() }),
("testUndefinedDrill", { suite.testUndefinedDrill() }),
("testUnion", { try suite.testUnion() }),
("testDifference", { try suite.testDifference() }),
("testOffsetHole", { try suite.testOffsetHole() }),
("testIsolation", { try suite.testIsolation() }),
("testTabs", { try suite.testTabs() }),
("testPocketTermination", { try suite.testPocketTermination() }),
("testPocketClearsCentreStripWithoutGouging", { try suite.testPocketClearsCentreStripWithoutGouging() }),
("testPanelSpacing", { try suite.testPanelSpacing() }),
("testSeparatelyPanelisedLayersStayInRegister", { try suite.testSeparatelyPanelisedLayersStayInRegister() }),
("testPanelRejectNegative", { suite.testPanelRejectNegative() }),
("testMultiPassGCode", { try suite.testMultiPassGCode() }),
("testStepDownFloatingPointPassCount", { try suite.testStepDownFloatingPointPassCount() }),
("testSafeRapidOrdering", { try suite.testSafeRapidOrdering() }),
("testInchGCode", { try suite.testInchGCode() }),
("testRejectRawCopperGCode", { suite.testRejectRawCopperGCode() }),
("testRejectWrongDrill", { suite.testRejectWrongDrill() }),
("testDrillGCode", { try suite.testDrillGCode() }),
("testEditedDrillNCReturnsToDrillHits", { try suite.testEditedDrillNCReturnsToDrillHits() }),
("testProjectRoundTrip", { try suite.testProjectRoundTrip() }),
("testFutureProjectVersion", { suite.testFutureProjectVersion() }),
("testGerberExportRoundtrip", { try suite.testGerberExportRoundtrip() }),
("testExcellonExportRoundtrip", { try suite.testExcellonExportRoundtrip() }),
("testDXFExportRoundtrip", { try suite.testDXFExportRoundtrip() }),
("testSVGCompactPointList", { try suite.testSVGCompactPointList() }),
("testSVGPhysicalDimensions", { try suite.testSVGPhysicalDimensions() }),
("testSVGRejectTransform", { suite.testSVGRejectTransform() }),
("testGCodePreview", { try suite.testGCodePreview() }),
("testGCodeIgnoresHarmlessCodes", { try suite.testGCodeIgnoresHarmlessCodes() }),
("testGCodeFullCircleWithoutEndpoint", { try suite.testGCodeFullCircleWithoutEndpoint() }),
("testGCodeDrillingProgram", { try suite.testGCodeDrillingProgram() }),
("testGCodeDrillExportRoundtrip", { try suite.testGCodeDrillExportRoundtrip() }),
("testGCodeDrillDiameterFollowsActiveTool", { try suite.testGCodeDrillDiameterFollowsActiveTool() }),
("testCombinedJobDrillStepsKeepTheirOwnDiameters", { try suite.testCombinedJobDrillStepsKeepTheirOwnDiameters() }),
("testGCodeRejectUnknown", { suite.testGCodeRejectUnknown() }),
("testValidationNaN", { suite.testValidationNaN() }),
("testValidationZeroOverlapStep", { suite.testValidationZeroOverlapStep() }),
("testRotationPreservesArea", { try suite.testRotationPreservesArea() }),
("testArcRadiusMismatch", { suite.testArcRadiusMismatch() }),
("testMillDrills", { try suite.testMillDrills() }),
("testExcellonZeroSuppression", { try suite.testExcellonZeroSuppression() }),
("testExcellonToolParametersBeforeDiameter", { try suite.testExcellonToolParametersBeforeDiameter() }),
("testExcellonExplicitFormatSurvivesUnits", { try suite.testExcellonExplicitFormatSurvivesUnits() }),
("testSlotBounds", { try suite.testSlotBounds() }),
("testChangedCutterRejected", { try suite.testChangedCutterRejected() }),
("testToolDiameterProjectRoundtrip", { try suite.testToolDiameterProjectRoundtrip() }),
("testHollowApertureStrokeRejected", { suite.testHollowApertureStrokeRejected() }),
("testDuplicateLayerIDsRejected", { try suite.testDuplicateLayerIDsRejected() }),
("testIntersection", { try suite.testIntersection() }),
("testFiducials", { try suite.testFiducials() }),
("testDrillSplitting", { suite.testDrillSplitting() }),
("testClearingAvoidsCopper", { try suite.testClearingAvoidsCopper() }),
("testCutoutToolCompensation", { try suite.testCutoutToolCompensation() }),
("testSlotMillingClearsCentre", { try suite.testSlotMillingClearsCentre() }),
("testSimplificationRetainsCorners", { suite.testSimplificationRetainsCorners() }),
("testPanelCNCInvalidatesProgram", { try suite.testPanelCNCInvalidatesProgram() }),
("testLinuxCNCOutput", { try suite.testLinuxCNCOutput() }),
("testDXFWindowsLineEndings", { try suite.testDXFWindowsLineEndings() }),
("testDXFRejectsBulges", { suite.testDXFRejectsBulges() }),
("testGerberRegionOrientationIsIgnored", { try suite.testGerberRegionOrientationIsIgnored() }),
("testGerberZeroWidthOutline", { try suite.testGerberZeroWidthOutline() }),
("testMalformedNumbersThrowInsteadOfTrapping", { suite.testMalformedNumbersThrowInsteadOfTrapping() }),
("testGerberPolygonAndObround", { try suite.testGerberPolygonAndObround() }),
("testSVGExportRoundtrip", { try suite.testSVGExportRoundtrip() }),
("testSVGExportRoundtripKeepsCoordinates", { try suite.testSVGExportRoundtripKeepsCoordinates() }),
("testGCodeExportRoundtrip", { try suite.testGCodeExportRoundtrip() }),
("testReferenceArtifacts", { try suite.testReferenceArtifacts() }),
("testVBitEffectiveWidth", { try suite.testVBitEffectiveWidth() }),
("testMakeraToolModes", { suite.testMakeraToolModes() }),
("testSetupRoundtripAndDuplicateTool", { try suite.testSetupRoundtripAndDuplicateTool() }),
("testJobToolChangesAndGRBLFiles", { try suite.testJobToolChangesAndGRBLFiles() }),
("testJobRejectsCutoutBeforeOtherOperations", { try suite.testJobRejectsCutoutBeforeOtherOperations() }),
("testHeightMapInterpolationAndCoverage", { try suite.testHeightMapInterpolationAndCoverage() }),
("testCompensatedCutAndSafeZ", { try suite.testCompensatedCutAndSafeZ() }),
("testRejectDoubleLeveling", { try suite.testRejectDoubleLeveling() }),
("testDistanceWitnessCrossingAndParallel", { try suite.testDistanceWitnessCrossingAndParallel() }),
("testDFMClearanceAndDrillFindings", { try suite.testDFMClearanceAndDrillFindings() }),
("testEdgeCheckUsesDerivedBoardBoundary", { try suite.testEdgeCheckUsesDerivedBoardBoundary() }),
("testSharedPanelKeepsDrillRegistration", { try suite.testSharedPanelKeepsDrillRegistration() }),
("testRigidAlignmentAndFlipRoundtrip", { try suite.testRigidAlignmentAndFlipRoundtrip() }),
("testStitchedOutlineAndOpenFailure", { try suite.testStitchedOutlineAndOpenFailure() }),
("testActualCutoutTabsPreserveLength", { try suite.testActualCutoutTabsPreserveLength() }),
("testOutlineTabsSitOnStraightEdges", { try suite.testOutlineTabsSitOnStraightEdges() }),
("testRestMachiningReportsResidualAndToolDiameters", { try suite.testRestMachiningReportsResidualAndToolDiameters() }),
("testRestMachiningSmallerCutterClearsLargerCuttersCorners", { try suite.testRestMachiningSmallerCutterClearsLargerCuttersCorners() }),
("testRestMachiningRejectsDuplicateAndReportsNoFit", { try suite.testRestMachiningRejectsDuplicateAndReportsNoFit() }),
("testGerberMacroVariablesAndClearExposure", { try suite.testGerberMacroVariablesAndClearExposure() }),
("testGerberApertureRotationScaleMirror", { try suite.testGerberApertureRotationScaleMirror() }),
("testGerberSingleQuadrantArc", { try suite.testGerberSingleQuadrantArc() }),
("testGerberMacroThermalAndOutline", { try suite.testGerberMacroThermalAndOutline() }),
("testGerberMacroInvalidExpression", { suite.testGerberMacroInvalidExpression() }),
("testPadExtractionAndMarkers", { try suite.testPadExtractionAndMarkers() }),
("testThievingClearance", { try suite.testThievingClearance() }),
("testQRAndPhysicalFilmExport", { try suite.testQRAndPhysicalFilmExport() }),
("testRasterImportKeepsImageUpright", { try suite.testRasterImportKeepsImageUpright() }),
("testPDFImportKeepsPhysicalScale", { try suite.testPDFImportKeepsPhysicalScale() }),
("testQRModulesFollowTheSymbolGrid", { try suite.testQRModulesFollowTheSymbolGrid() }),
("testQRFilmIsMachineReadable", { try suite.testQRFilmIsMachineReadable() }),
("testMachinePlacementDoesNotChangeToolpathInput", { try suite.testMachinePlacementDoesNotChangeToolpathInput() }),
("testStageGroupsDefaultsAndOldStepsDecode", { try suite.testStageGroupsDefaultsAndOldStepsDecode() }),
("testSingleStageOutputIsUnchanged", { try suite.testSingleStageOutputIsUnchanged() }),
("testTwoStageCombinedProgramPausesAtTheToolChange", { try suite.testTwoStageCombinedProgramPausesAtTheToolChange() }),
("testCombinedStageBoundaryNeedsADifferentTool", { try suite.testCombinedStageBoundaryNeedsADifferentTool() }),
("testMaskOpeningDefaultsAndToolSupport", { try suite.testMaskOpeningDefaultsAndToolSupport() }),
("testMaskOpeningsComeFromTheMaskLayer", { try suite.testMaskOpeningsComeFromTheMaskLayer() }),
("testMaskOpeningsFallBackToThePadsOfTheCopper", { try suite.testMaskOpeningsFallBackToThePadsOfTheCopper() }),
("testMaskFallbackOpensOnlyTheFlashedPadsNeverTracesOrPours", { try suite.testMaskFallbackOpensOnlyTheFlashedPadsNeverTracesOrPours() }),
("testMaskStageWithoutALayerOrPadsIsLeftOutWithAWarning", { try suite.testMaskStageWithoutALayerOrPadsIsLeftOutWithAWarning() }),
("testNarrowMaskOpeningsAreSkippedAndSaid", { try suite.testNarrowMaskOpeningsAreSkippedAndSaid() }),
("testMaskOpeningPreflightNeedsAMaskCutter", { try suite.testMaskOpeningPreflightNeedsAMaskCutter() }),
("testMaskStageBuildsInEveryOutputMode", { try suite.testMaskStageBuildsInEveryOutputMode() }),
("testPlannerBoardAwareKiCadPlan", { try suite.testPlannerBoardAwareKiCadPlan() }),
("testPlannerDrillsWhenAnExactDrillExistsAndNamesPlating", { try suite.testPlannerDrillsWhenAnExactDrillExistsAndNamesPlating() }),
("testPlannerOptionsClearingTabsCutoutAndMaskStage", { try suite.testPlannerOptionsClearingTabsCutoutAndMaskStage() }),
("testPlannerChoosesTheCopperSide", { try suite.testPlannerChoosesTheCopperSide() }),
("testPlannerWarnsAndNamesTheFix", { try suite.testPlannerWarnsAndNamesTheFix() }),
("testPlannerExampleBoardWithoutABoardModel", { try suite.testPlannerExampleBoardWithoutABoardModel() }),
("testOldJobStepsDecodeWithoutPlanKeys", { try suite.testOldJobStepsDecodeWithoutPlanKeys() }),
("testReplanWithoutChangesIsTheSamePlan", { try suite.testReplanWithoutChangesIsTheSamePlan() }),
("testReplanKeepsAMovedStepInItsStage", { try suite.testReplanKeepsAMovedStepInItsStage() }),
("testReplanKeepsAChangedToolAndDoesNotAddItTwice", { try suite.testReplanKeepsAChangedToolAndDoesNotAddItTwice() }),
("testReplanKeepsAManualExtraStepWhereItWas", { try suite.testReplanKeepsAManualExtraStepWhereItWas() }),
("testReplanDoesNotBringBackADeletedPlannedStep", { try suite.testReplanDoesNotBringBackADeletedPlannedStep() }),
("testReplanOptionsRemoveAndAddPlannedSteps", { try suite.testReplanOptionsRemoveAndAddPlannedSteps() }),
("testReplanPreviewMatchesTheAppliedResult", { try suite.testReplanPreviewMatchesTheAppliedResult() }),
("testReplanKeepsHandMadeStepsOnHoleLayersOfAnEarlierPlan", { try suite.testReplanKeepsHandMadeStepsOnHoleLayersOfAnEarlierPlan() }),
("testReplanTreatsFlatPlanStepsAsReplaceableUntilV2Planned", { try suite.testReplanTreatsFlatPlanStepsAsReplaceableUntilV2Planned() }),
("testTwoStageProgramPerStageAndPerStepFiles", { try suite.testTwoStageProgramPerStageAndPerStepFiles() }),
("testTwoStageSetupSheetHandoffAndManifest", { try suite.testTwoStageSetupSheetHandoffAndManifest() }),
("testStagesRunInOrderAndCutoutIsLastWithinItsStage", { try suite.testStagesRunInOrderAndCutoutIsLastWithinItsStage() }),
("testClearingSkipsThroughCutsAndTheToggleRestoresThem", { try suite.testClearingSkipsThroughCutsAndTheToggleRestoresThem() }),
("testThroughCutsFootprint", { try suite.testThroughCutsFootprint() }),
("testHitInsideLargerMilledHoleOrSlotIsSkipped", { try suite.testHitInsideLargerMilledHoleOrSlotIsSkipped() }),
("testClearingWithNothingLeftIsSkippedWithANote", { try suite.testClearingWithNothingLeftIsSkippedWithANote() }),
("testJobExportSnapshotAndOverwriteProtection", { try suite.testJobExportSnapshotAndOverwriteProtection() }),
("testLinuxCNCAppliesToolLengthOffsetAfterEveryM6", { try suite.testLinuxCNCAppliesToolLengthOffsetAfterEveryM6() }),
("testCompleteMakeraJobSequenceAndMappedExport", { try suite.testCompleteMakeraJobSequenceAndMappedExport() }),
("testCarveraCombinedProgramStructure", { try suite.testCarveraCombinedProgramStructure() }),
("testCarveraRejectsSharedAndProbeToolNumbers", { try suite.testCarveraRejectsSharedAndProbeToolNumbers() }),
("testGRBLCombinedProgramEndsWithSingleM5", { try suite.testGRBLCombinedProgramEndsWithSingleM5() }),
("testOutputModeWritesOnlyTheChosenFiles", { try suite.testOutputModeWritesOnlyTheChosenFiles() }),
("testCombinedOutputNeedsToolChanges", { try suite.testCombinedOutputNeedsToolChanges() }),
("testOlderSetupsDecodeWithoutOutputMode", { try suite.testOlderSetupsDecodeWithoutOutputMode() }),
("testJobStepSummariesAndToolSequence", { try suite.testJobStepSummariesAndToolSequence() }),
("testPCBRolesFromGerberX2FileFunction", { try suite.testPCBRolesFromGerberX2FileFunction() }),
("testJobUsesConfiguredRetractForEveryFile", { try suite.testJobUsesConfiguredRetractForEveryFile() }),
("testJobRejectsDrillUsedForLateralMilling", { try suite.testJobRejectsDrillUsedForLateralMilling() }),
("testJobRejectsVBitForCutoutAndHoleMilling", { try suite.testJobRejectsVBitForCutoutAndHoleMilling() }),
("testAirRecipeIsUsableWithoutHiddenOriginAssumptions", { try suite.testAirRecipeIsUsableWithoutHiddenOriginAssumptions() }),
("testRefreshingPresetsPreservesJobsAndCustomTools", { try suite.testRefreshingPresetsPreservesJobsAndCustomTools() }),
("testPCBRolesDistinguishOutlineAndIgnoredArtwork", { try suite.testPCBRolesDistinguishOutlineAndIgnoredArtwork() }),
("testPCBPlannerAssignsMixedHolesAndSlotsWithoutDuplicates", { try suite.testPCBPlannerAssignsMixedHolesAndSlotsWithoutDuplicates() }),
("testPCBPlannerIgnoresSplitDrillLayersDuplicatingHoles", { try suite.testPCBPlannerIgnoresSplitDrillLayersDuplicatingHoles() }),
("testExactSizeEndMillCanPlungeHoleOrSlot", { try suite.testExactSizeEndMillCanPlungeHoleOrSlot() }),
("testJobOptionsKeepOutlineAtDesignSizeAndPersist", { try suite.testJobOptionsKeepOutlineAtDesignSizeAndPersist() }),
("testClearingSweptAreaStaysInsideNonrectangularBoard", { try suite.testClearingSweptAreaStaysInsideNonrectangularBoard() }),
("testInternalCutoutsPrecedeOuterRelease", { try suite.testInternalCutoutsPrecedeOuterRelease() }),
("testOrderingUsesNearestClosedVertexAndNeverWorsensTravel", { suite.testOrderingUsesNearestClosedVertexAndNeverWorsensTravel() }),
("testHoleMillingCutsFromTheCentreOutward", { try suite.testHoleMillingCutsFromTheCentreOutward() }),
("testDrillRoutingRetainsDuplicateHolesAndReducesTravel", { suite.testDrillRoutingRetainsDuplicateHolesAndReducesTravel() }),
("testHeightMapDecodeCannotCreateInvalidInterpolationGrid", { try suite.testHeightMapDecodeCannotCreateInvalidInterpolationGrid() }),
("testHugePeckDrillingIsRejectedBeforeAllocatingNC", { try suite.testHugePeckDrillingIsRejectedBeforeAllocatingNC() }),
("testPreflightAggregatesActionableErrors", { try suite.testPreflightAggregatesActionableErrors() }),
("testThroughDepthTracksStockWithoutChangingEngravingDepth", { try suite.testThroughDepthTracksStockWithoutChangingEngravingDepth() }),
("testExportDetectsStaleInputsAndChangedFiles", { try suite.testExportDetectsStaleInputsAndChangedFiles() }),
("testControllerHandoffExplainsAirChangesAndSingleLevelingMethod", { try suite.testControllerHandoffExplainsAirChangesAndSingleLevelingMethod() }),
("testDrillEnvelopeDoesNotCountRadiusTwice", { try suite.testDrillEnvelopeDoesNotCountRadiusTwice() }),
("testJobTimeEstimateIncludesPlungeTravel", { try suite.testJobTimeEstimateIncludesPlungeTravel() }),
("testExampleBoardPassesChecksAndBuildsAirJob", { try suite.testExampleBoardPassesChecksAndBuildsAirJob() }),
("testExampleBoardIsAKiCadFileSet", { try suite.testExampleBoardIsAKiCadFileSet() }),
("testExampleMaskOpensThePadsAndNotThePour", { try suite.testExampleMaskOpensThePadsAndNotThePour() }),
("testExampleBoardPlansBothStagesWithTheMaskLayer", { try suite.testExampleBoardPlansBothStagesWithTheMaskLayer() }),
("testCommittedKiCadExampleIsCurrentAndImportsLikeTheBuiltInOne", { try suite.testCommittedKiCadExampleIsCurrentAndImportsLikeTheBuiltInOne() }),
("testManifestOfAnOlderMacJobStillMatches", { try suite.testManifestOfAnOlderMacJobStillMatches() }),
("testAirSensorFixtureEndToEnd", { try suite.testAirSensorFixtureEndToEnd() }),
("testAirPlacementIgnoresSilkscreenAndExplicitAuxiliaryGeometry", { try suite.testAirPlacementIgnoresSilkscreenAndExplicitAuxiliaryGeometry() }),
("testAirCannotAccidentallyBecomeAnATCProfile", { try suite.testAirCannotAccidentallyBecomeAnATCProfile() }),
("testAirPlannerCanUseOnlyOfficialExampleCutters", { try suite.testAirPlannerCanUseOnlyOfficialExampleCutters() }),
("testCancelledWorkerStopsAtCAMCheckpoint", { try suite.testCancelledWorkerStopsAtCAMCheckpoint() })]
var report:[[String:Any]]=[]
for (name,run) in tests {let before=failures.count;let start=Date();var skipped:String?=nil;do{try run()}catch let skip as XCTSkip{skipped=skip.message}catch{failures.append(error.localizedDescription)};let errors=Array(failures.dropFirst(before));var entry:[String:Any]=["name":name,"passed":errors.isEmpty,"errors":errors,"seconds":Date().timeIntervalSince(start)];if let skipped{entry["skipped"]=skipped};report.append(entry);print("\(!errors.isEmpty ? "FAIL" : skipped != nil ? "SKIP" : "PASS") \(name) \(skipped ?? errors.joined(separator:"; "))")}
let json=try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]);if CommandLine.arguments.count>1{try json.write(to:URL(fileURLWithPath:CommandLine.arguments[1]))}
print("\(report.filter { $0["passed"] as? Bool == true && $0["skipped"] == nil }.count)/\(report.count) checks; \(report.filter { $0["skipped"] != nil }.count) skipped; \(failures.count) assertion failures")
exit(failures.isEmpty ? 0:1)
