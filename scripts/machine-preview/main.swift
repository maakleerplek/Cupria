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
