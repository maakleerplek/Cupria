import AppKit
import CopperCore
import Metal
import SceneKit

let source = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
let project = try Project.decode(Data(contentsOf: source))
let setup = project.fabrication!
let package = try JobBuilder.build(project: project, setup: setup, steps: project.jobSteps ?? [])
let placement = setup.machineScene ?? MachineSceneSetup.preset(for: setup.machine)
// Exercise the same native view-update path used by SwiftUI, without desktop automation.
let view = SCNView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
let coordinator = MachineSceneView.Coordinator()
var report: [[String: Any]] = []
func check(_ name: String, _ success: Bool) {
  report.append(["name": name, "passed": success])
  print("\(success ? "PASS" : "FAIL") \(name)")
}
func update(
  _ p: MachineSceneSetup, revision: Int, mode: MachineCamera = .top,
  position: Position3? = Position3(10, 20, 30), visible: Bool = true
) {
  MachineSceneView(
    project: project, paths: package.paths, revision: revision, placement: p,
    position: position, enclosure: visible, toolVisible: visible, showPaths: visible,
    camera: mode, reset: 0
  ).apply(to: view, coordinator: coordinator)
}
update(placement, revision: 1)
check("top camera is orthographic", view.pointOfView?.camera?.usesOrthographicProjection == true)
var moved = placement
moved.stockX += 5
update(moved, revision: 2)
check(
  "top projection survives scene rebuild",
  view.pointOfView?.camera?.usesOrthographicProjection == true)
update(moved, revision: 2, position: nil, visible: false)
check(
  "missing live position hides spindle",
  view.scene?.rootNode.childNode(withName: "spindle", recursively: false)?.isHidden == true)
check(
  "enclosure toggle applies",
  view.scene?.rootNode.childNode(withName: "enclosure", recursively: false)?.isHidden == true)
check(
  "toolpath toggle applies",
  view.scene?.rootNode.childNode(withName: "toolpaths", recursively: false)?.isHidden == true)
update(moved, revision: 2, position: Position3(11, 22, 33))
let spindle = view.scene!.rootNode.childNode(withName: "spindle", recursively: false)!
check(
  "CNC XYZ maps to SceneKit X Z minus-Y",
  spindle.position.x == 11 && spindle.position.y == 33 && spindle.position.z == -22)
var invalid = moved
invalid.travelZ = .nan
update(invalid, revision: 3)
check("invalid placement yields empty scene", view.pointOfView == nil)
update(moved, revision: 4)
check(
  "top projection recovers after invalid input",
  view.pointOfView?.camera?.usesOrthographicProjection == true)
update(moved, revision: 4, mode: .perspective)
check(
  "perspective mode restores perspective",
  view.pointOfView?.camera?.usesOrthographicProjection == false)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
  .write(to: output.appendingPathComponent("scene-checks.json"))
guard report.allSatisfy({ $0["passed"] as? Bool == true }) else { exit(1) }
let scene = MachineScene.make(project: project, paths: package.paths, placement: placement)
let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
renderer.scene = scene
renderer.pointOfView = scene.rootNode.childNode(withName: "camera", recursively: false)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for mode in MachineCamera.allCases {
  MachineScene.camera(renderer.pointOfView!, mode: mode, setup: setup)
  let snapshot = renderer.snapshot(
    atTime: 0, with: CGSize(width: 1280, height: 900), antialiasingMode: .multisampling4X)
  let bitmap = NSBitmapImageRep(data: snapshot.tiffRepresentation!)!
  try bitmap.representation(using: .png, properties: [:])!.write(
    to: output.appendingPathComponent(mode.rawValue + ".png"))
}
print("Rendered perspective, top and front from the production scene builder.")
