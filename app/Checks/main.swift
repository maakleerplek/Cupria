import CoreGraphics
import Vision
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
  func testPanelSpacing() throws {
    let l = try board()
    let p = try CAM.panel(l, columns: 3, rows: 2, gap: 2)
    XCTAssertEqual(p.bounds.width, 65.5, accuracy: 0.001)
    XCTAssertEqual(p.bounds.height, 23, accuracy: 0.001)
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
  func testDXFRejectsBulges() {
    XCTAssertThrowsError(
      try DXFParser.parse(
        "0\nSECTION\n2\nENTITIES\n0\nLWPOLYLINE\n90\n2\n10\n0\n20\n0\n42\n1\n10\n10\n20\n0\n0\nENDSEC\n0\nEOF"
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
  func testQRFilmIsMachineReadable() throws {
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
    XCTAssertEqual(package.files.count, 4)
    XCTAssertEqual(package.paths.count, 3)
    let lines = package.files[0].code.components(separatedBy: "\n")
    XCTAssertEqual(lines.filter { $0.hasPrefix("M6 ") }, ["M6 T2", "M6 T4", "M6 T3"])
    XCTAssertEqual(lines.filter { $0 == "M2" }.count, 1)
    for i in lines.indices where lines[i].hasPrefix("M6 ") {
      XCTAssertEqual(lines[i - 1], "M5")
      XCTAssertTrue(lines[i - 2].hasPrefix("G0 Z"))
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
    XCTAssertEqual(PCBRole.inferred(for: Layer(name: "F_Silkscreen", kind: .copper)), .auxiliary)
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
    let other = Contour([Point(5, 5), Point(6, 5)], closed: false)
    let input = [other, path]
    let ordered = PathOrdering.optimized(input)
    XCTAssertEqual(ordered[0].points[0], Point(1, 1))
    XCTAssertTrue(PathOrdering.travel(ordered) <= PathOrdering.travel(input))
    XCTAssertEqual(
      ordered.reduce(0) { $0 + $1.length }, input.reduce(0) { $0 + $1.length }, accuracy: 1e-8)
    XCTAssertEqual(PathOrdering.optimized(input, budget: 0), input)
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
    XCTAssertEqual(package.files.count, 5)
    for file in package.files.dropFirst() {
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
    XCTAssertEqual(PCBRole.inferred(for: p.layers[1]), .auxiliary)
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
    let resume = DispatchSemaphore(value: 0)
    let finished = DispatchSemaphore(value: 0)
    let result = Result()
    let task = Task.detached {
      entered.signal()
      resume.wait()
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
    resume.signal()
    XCTAssertEqual(started, .success)
    XCTAssertEqual(finished.wait(timeout: .now() + 5), .success)
    XCTAssertTrue(result.read())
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

let suite=CoreTests()
let tests:[(String,() throws->Void)] = [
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
("testPanelSpacing", { try suite.testPanelSpacing() }),
("testPanelRejectNegative", { suite.testPanelRejectNegative() }),
("testMultiPassGCode", { try suite.testMultiPassGCode() }),
("testSafeRapidOrdering", { try suite.testSafeRapidOrdering() }),
("testInchGCode", { try suite.testInchGCode() }),
("testRejectRawCopperGCode", { suite.testRejectRawCopperGCode() }),
("testRejectWrongDrill", { suite.testRejectWrongDrill() }),
("testDrillGCode", { try suite.testDrillGCode() }),
("testProjectRoundTrip", { try suite.testProjectRoundTrip() }),
("testFutureProjectVersion", { suite.testFutureProjectVersion() }),
("testGerberExportRoundtrip", { try suite.testGerberExportRoundtrip() }),
("testExcellonExportRoundtrip", { try suite.testExcellonExportRoundtrip() }),
("testDXFExportRoundtrip", { try suite.testDXFExportRoundtrip() }),
("testSVGPhysicalDimensions", { try suite.testSVGPhysicalDimensions() }),
("testSVGRejectTransform", { suite.testSVGRejectTransform() }),
("testGCodePreview", { try suite.testGCodePreview() }),
("testGCodeRejectUnknown", { suite.testGCodeRejectUnknown() }),
("testValidationNaN", { suite.testValidationNaN() }),
("testValidationZeroOverlapStep", { suite.testValidationZeroOverlapStep() }),
("testRotationPreservesArea", { try suite.testRotationPreservesArea() }),
("testArcRadiusMismatch", { suite.testArcRadiusMismatch() }),
("testMillDrills", { try suite.testMillDrills() }),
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
("testDXFRejectsBulges", { suite.testDXFRejectsBulges() }),
("testGerberPolygonAndObround", { try suite.testGerberPolygonAndObround() }),
("testSVGExportRoundtrip", { try suite.testSVGExportRoundtrip() }),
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
("testSharedPanelKeepsDrillRegistration", { try suite.testSharedPanelKeepsDrillRegistration() }),
("testRigidAlignmentAndFlipRoundtrip", { try suite.testRigidAlignmentAndFlipRoundtrip() }),
("testStitchedOutlineAndOpenFailure", { try suite.testStitchedOutlineAndOpenFailure() }),
("testActualCutoutTabsPreserveLength", { try suite.testActualCutoutTabsPreserveLength() }),
("testRestMachiningReportsResidualAndToolDiameters", { try suite.testRestMachiningReportsResidualAndToolDiameters() }),
("testRestMachiningRejectsDuplicateAndReportsNoFit", { try suite.testRestMachiningRejectsDuplicateAndReportsNoFit() }),
("testGerberMacroVariablesAndClearExposure", { try suite.testGerberMacroVariablesAndClearExposure() }),
("testGerberApertureRotationScaleMirror", { try suite.testGerberApertureRotationScaleMirror() }),
("testGerberSingleQuadrantArc", { try suite.testGerberSingleQuadrantArc() }),
("testGerberMacroThermalAndOutline", { try suite.testGerberMacroThermalAndOutline() }),
("testGerberMacroInvalidExpression", { suite.testGerberMacroInvalidExpression() }),
("testPadExtractionAndMarkers", { try suite.testPadExtractionAndMarkers() }),
("testThievingClearance", { try suite.testThievingClearance() }),
("testQRAndPhysicalFilmExport", { try suite.testQRAndPhysicalFilmExport() }),
("testQRFilmIsMachineReadable", { try suite.testQRFilmIsMachineReadable() }),
("testJobExportSnapshotAndOverwriteProtection", { try suite.testJobExportSnapshotAndOverwriteProtection() }),
("testCompleteMakeraJobSequenceAndMappedExport", { try suite.testCompleteMakeraJobSequenceAndMappedExport() }),
("testJobUsesConfiguredRetractForEveryFile", { try suite.testJobUsesConfiguredRetractForEveryFile() }),
("testJobRejectsDrillUsedForLateralMilling", { try suite.testJobRejectsDrillUsedForLateralMilling() }),
("testJobRejectsVBitForCutoutAndHoleMilling", { try suite.testJobRejectsVBitForCutoutAndHoleMilling() }),
("testAirRecipeIsUsableWithoutHiddenOriginAssumptions", { try suite.testAirRecipeIsUsableWithoutHiddenOriginAssumptions() }),
("testRefreshingPresetsPreservesJobsAndCustomTools", { try suite.testRefreshingPresetsPreservesJobsAndCustomTools() }),
("testPCBRolesDistinguishOutlineAndIgnoredArtwork", { try suite.testPCBRolesDistinguishOutlineAndIgnoredArtwork() }),
("testPCBPlannerAssignsMixedHolesAndSlotsWithoutDuplicates", { try suite.testPCBPlannerAssignsMixedHolesAndSlotsWithoutDuplicates() }),
("testExactSizeEndMillCanPlungeHoleOrSlot", { try suite.testExactSizeEndMillCanPlungeHoleOrSlot() }),
("testJobOptionsKeepOutlineAtDesignSizeAndPersist", { try suite.testJobOptionsKeepOutlineAtDesignSizeAndPersist() }),
("testClearingSweptAreaStaysInsideNonrectangularBoard", { try suite.testClearingSweptAreaStaysInsideNonrectangularBoard() }),
("testInternalCutoutsPrecedeOuterRelease", { try suite.testInternalCutoutsPrecedeOuterRelease() }),
("testOrderingUsesNearestClosedVertexAndNeverWorsensTravel", { suite.testOrderingUsesNearestClosedVertexAndNeverWorsensTravel() }),
("testDrillRoutingRetainsDuplicateHolesAndReducesTravel", { suite.testDrillRoutingRetainsDuplicateHolesAndReducesTravel() }),
("testHeightMapDecodeCannotCreateInvalidInterpolationGrid", { try suite.testHeightMapDecodeCannotCreateInvalidInterpolationGrid() }),
("testHugePeckDrillingIsRejectedBeforeAllocatingNC", { try suite.testHugePeckDrillingIsRejectedBeforeAllocatingNC() }),
("testPreflightAggregatesActionableErrors", { try suite.testPreflightAggregatesActionableErrors() }),
("testThroughDepthTracksStockWithoutChangingEngravingDepth", { try suite.testThroughDepthTracksStockWithoutChangingEngravingDepth() }),
("testExportDetectsStaleInputsAndChangedFiles", { try suite.testExportDetectsStaleInputsAndChangedFiles() }),
("testControllerHandoffExplainsAirChangesAndSingleLevelingMethod", { try suite.testControllerHandoffExplainsAirChangesAndSingleLevelingMethod() }),
("testDrillEnvelopeDoesNotCountRadiusTwice", { try suite.testDrillEnvelopeDoesNotCountRadiusTwice() }),
("testAirSensorFixtureEndToEnd", { try suite.testAirSensorFixtureEndToEnd() }),
("testAirPlacementIgnoresSilkscreenAndExplicitAuxiliaryGeometry", { try suite.testAirPlacementIgnoresSilkscreenAndExplicitAuxiliaryGeometry() }),
("testAirCannotAccidentallyBecomeAnATCProfile", { try suite.testAirCannotAccidentallyBecomeAnATCProfile() }),
("testAirPlannerCanUseOnlyOfficialExampleCutters", { try suite.testAirPlannerCanUseOnlyOfficialExampleCutters() }),
("testCancelledWorkerStopsAtCAMCheckpoint", { try suite.testCancelledWorkerStopsAtCAMCheckpoint() })]
var report:[[String:Any]]=[]
for (name,run) in tests {let before=failures.count;let start=Date();do{try run()}catch{failures.append(error.localizedDescription)};let errors=Array(failures.dropFirst(before));report.append(["name":name,"passed":errors.isEmpty,"errors":errors,"seconds":Date().timeIntervalSince(start)]);print("\(errors.isEmpty ? "PASS":"FAIL") \(name) \(errors.joined(separator:"; "))")}
let json=try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]);if CommandLine.arguments.count>1{try json.write(to:URL(fileURLWithPath:CommandLine.arguments[1]))}
print("\(report.filter { $0["passed"] as? Bool == true }.count)/\(report.count) checks; \(failures.count) assertion failures")
exit(failures.isEmpty ? 0:1)
