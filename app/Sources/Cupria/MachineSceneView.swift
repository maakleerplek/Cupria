import AppKit
import CopperCore
import SceneKit
import SwiftUI

enum MachineCamera: String, CaseIterable {
  case perspective = "Perspective"
  case top = "Top"
  case front = "Front"
}

struct MachineSceneView: NSViewRepresentable {
  let project: Project
  let paths: [Layer]
  let revision: Int
  let placement: MachineSceneSetup
  let position: Position3?
  let enclosure: Bool
  let toolVisible: Bool
  let showPaths: Bool
  let camera: MachineCamera
  let reset: Int

  final class Coordinator {
    var revision = -1
    var placement: MachineSceneSetup?
    var pathIDs: [UUID] = []
    var camera: MachineCamera?
    var reset = -1
  }
  func makeCoordinator() -> Coordinator { Coordinator() }
  func makeNSView(context: Context) -> SCNView {
    let view = SCNView()
    view.antialiasingMode = .multisampling4X
    view.allowsCameraControl = true
    view.autoenablesDefaultLighting = false
    view.setAccessibilityLabel(
      "3D CNC machine, PCB stock and toolpaths. Drag to orbit; scroll to zoom.")
    return view
  }
  func updateNSView(_ view: SCNView, context: Context) {
    apply(to: view, coordinator: context.coordinator)
  }
  func apply(to view: SCNView, coordinator c: Coordinator) {
    let setup = project.fabrication ?? FabricationSetup()
    var resetProjection = c.camera != camera || c.reset != reset
    if c.revision != revision || c.placement != placement || c.pathIDs != paths.map(\.id) {
      let oldCamera = view.pointOfView
      view.scene = MachineScene.make(project: project, paths: paths, placement: placement)
      view.pointOfView = view.scene?.rootNode.childNode(withName: "camera", recursively: false)
      if let oldCamera {
        view.pointOfView?.transform = oldCamera.transform
        view.pointOfView?.camera = oldCamera.camera?.copy() as? SCNCamera
      } else {
        resetProjection = true
      }
      c.revision = revision
      c.placement = placement
      c.pathIDs = paths.map(\.id)
    }
    view.scene?.rootNode.childNode(withName: "enclosure", recursively: false)?.isHidden = !enclosure
    view.scene?.rootNode.childNode(withName: "toolpaths", recursively: false)?.isHidden = !showPaths
    let spindle = view.scene?.rootNode.childNode(withName: "spindle", recursively: false)
    spindle?.isHidden = !toolVisible || position?.isFinite != true
    if let position, position.isFinite { spindle?.position = MachineScene.vector(position) }
    if resetProjection {
      if let node = view.pointOfView { MachineScene.camera(node, mode: camera, setup: setup) }
      view.defaultCameraController.target = SCNVector3(
        setup.machine.width / 2, 60, -setup.machine.height / 2)
      c.camera = camera
      c.reset = reset
    }
  }
}

/// Original procedural model, in millimetres. Travel envelope is dimensional;
/// enclosure/gantry/tool shapes are illustrative, not collision geometry.
enum MachineScene {
  static func vector(_ p: Position3) -> SCNVector3 { SCNVector3(p.x, p.z, -p.y) }
  static func material(_ color: NSColor, metal: CGFloat = 0) -> SCNMaterial {
    let m = SCNMaterial()
    m.diffuse.contents = color
    m.metalness.contents = metal
    m.roughness.contents = 0.48
    m.isDoubleSided = true
    return m
  }
  static func camera(_ node: SCNNode, mode: MachineCamera, setup: FabricationSetup) {
    let w = setup.machine.width
    let h = setup.machine.height
    let span = max(w, h)
    let target = SCNVector3(w / 2, 55, -h / 2)
    switch mode {
    case .perspective:
      node.position = SCNVector3(w / 2 + span * 1.55, span * 1.4, span * 1.8)
    case .top:
      node.position = SCNVector3(w / 2, span * 2, -h / 2 + 0.01)
    case .front:
      node.position = SCNVector3(w / 2, 90, span * 2)
    }
    node.eulerAngles = SCNVector3Zero
    if mode == .top { node.eulerAngles.x = -.pi / 2 } else { node.look(at: target) }
    node.camera?.usesOrthographicProjection = mode != .perspective
    node.camera?.orthographicScale = (span + 200) * 0.65
  }
  static func make(project: Project, paths: [Layer], placement: MachineSceneSetup) -> SCNScene {
    let scene = SCNScene()
    scene.background.contents = NSColor(calibratedRed: 0.045, green: 0.06, blue: 0.08, alpha: 1)
    let setup = project.fabrication ?? FabricationSetup()
    let w = setup.machine.width
    let h = setup.machine.height
    guard (try? setup.validate()) != nil, (try? placement.validate()) != nil,
      w <= 10000, h <= 10000
    else { return scene }
    let root = scene.rootNode
    let body = NSColor(calibratedWhite: 0.18, alpha: 1)
    let silver = NSColor(calibratedWhite: 0.57, alpha: 1)
    let copper = NSColor(calibratedRed: 0.9, green: 0.51, blue: 0.25, alpha: 1)
    @discardableResult
    func box(
      _ parent: SCNNode, _ size: Position3, _ center: Position3, _ color: NSColor,
      _ radius: Double = 1
    ) -> SCNNode {
      let geometry = SCNBox(width: size.x, height: size.z, length: size.y, chamferRadius: radius)
      geometry.materials = [material(color, metal: 0.3)]
      let n = SCNNode(geometry: geometry)
      n.position = vector(center)
      parent.addChildNode(n)
      return n
    }
    box(root, Position3(w + 170, h + 180, 45), Position3(w / 2, h / 2, -42), body, 12)
    box(root, Position3(w + 15, h + 15, 10), Position3(w / 2, h / 2, -5), silver, 2)
    // Fixed gantry and spindle travel hardware, kept behind the board in the default view.
    for x in [-28.0, w + 28] {
      box(root, Position3(24, 42, 240), Position3(x, h + 20, 110), body, 3)
    }
    box(root, Position3(w + 80, 42, 38), Position3(w / 2, h + 20, 220), silver, 3)
    let grid = SCNNode()
    root.addChildNode(grid)
    var lines: [Position3] = []
    for x in stride(from: 0.0, through: w, by: max(10, w / 100)) {
      lines += [Position3(x, 0, 0.1), Position3(x, h, 0.1)]
    }
    for y in stride(from: 0.0, through: h, by: max(10, h / 100)) {
      lines += [Position3(0, y, 0.1), Position3(w, y, 0.1)]
    }
    grid.addChildNode(lineNode(lines, color: NSColor.black.withAlphaComponent(0.35)))
    let shell = SCNNode()
    shell.name = "enclosure"
    root.addChildNode(shell)
    for x in [-70.0, w + 70] {
      box(
        shell, Position3(5, h + 145, 310), Position3(x, h / 2, 115), silver.withAlphaComponent(0.10)
      )
    }
    box(
      shell, Position3(w + 145, 5, 310), Position3(w / 2, h + 75, 115),
      body.withAlphaComponent(0.20))
    box(
      shell, Position3(w + 150, h + 150, 7), Position3(w / 2, h / 2, 270),
      body.withAlphaComponent(0.38), 4)
    box(shell, Position3(110, 12, 12), Position3(w / 2, -77, 245), copper, 5)
    let volume = [Position3(0, 0, 0), Position3(w, 0, 0), Position3(w, h, 0), Position3(0, h, 0)]
    var envelope: [Position3] = []
    for i in 0..<4 {
      let a = volume[i]
      let b = volume[(i + 1) % 4]
      envelope += [
        a, b, Position3(a.x, a.y, placement.travelZ), Position3(b.x, b.y, placement.travelZ), a,
        Position3(a.x, a.y, placement.travelZ),
      ]
    }
    root.addChildNode(lineNode(envelope, color: NSColor.systemCyan.withAlphaComponent(0.3)))
    if placement.stockBaseZ > 0 {
      box(
        root, Position3(setup.stockWidth + 8, setup.stockHeight + 8, placement.stockBaseZ),
        Position3(
          placement.stockX + setup.stockWidth / 2, placement.stockY + setup.stockHeight / 2,
          placement.stockBaseZ / 2),
        NSColor(calibratedRed: 0.38, green: 0.29, blue: 0.20, alpha: 1))
    }
    box(
      root, Position3(setup.stockWidth, setup.stockHeight, setup.thickness),
      Position3(
        placement.stockX + setup.stockWidth / 2, placement.stockY + setup.stockHeight / 2,
        placement.stockBaseZ + setup.thickness / 2),
      placement.fitsStock(setup)
        ? NSColor(calibratedRed: 0.11, green: 0.29, blue: 0.23, alpha: 1) : .systemRed, 0)
    func strokes(_ contours: [Contour], offset: Point, z: Double, budget: inout Int) -> [Position3]
    {
      var vertices: [Position3] = []
      for c in contours where !c.points.isEmpty && budget > 0 {
        if c.points.count == 1 {
          let p = c.points[0] + offset
          vertices += [
            placement.workToBed(Point(p.x - 0.35, p.y), z: z, thickness: setup.thickness),
            placement.workToBed(Point(p.x + 0.35, p.y), z: z, thickness: setup.thickness),
          ]
          budget -= 1
        }
        let count = c.closed ? c.points.count : c.points.count - 1
        for i in 0..<min(count, budget) {
          vertices += [
            placement.workToBed(c.points[i] + offset, z: z, thickness: setup.thickness),
            placement.workToBed(
              c.points[(i + 1) % c.points.count] + offset, z: z, thickness: setup.thickness),
          ]
          budget -= 1
        }
      }
      return vertices
    }
    var artworkBudget = 100_000
    for layer in project.layers
    where layer.visible && layer.generatedForJob != true
      && [.topCopper, .bottomCopper, .outline, .drills].contains(PCBRole.inferred(for: layer))
    {
      root.addChildNode(
        lineNode(
          strokes(layer.displayContours, offset: setup.origin, z: 0.15, budget: &artworkBudget),
          color: copper))
    }
    let toolpaths = SCNNode()
    toolpaths.name = "toolpaths"
    root.addChildNode(toolpaths)
    let colors: [NSColor] = [.systemCyan, .systemGreen, .systemPink, .systemYellow]
    var pathBudget = 100_000
    for (i, layer) in paths.enumerated() {
      toolpaths.addChildNode(
        lineNode(
          strokes(layer.contours, offset: Point(0, 0), z: 0.4, budget: &pathBudget),
          color: colors[i % colors.count]))
    }
    // Work-zero triad (red X, green Y, blue Z).
    let zero = placement.workToBed(Point(0, 0), z: 0, thickness: setup.thickness)
    for (p, color) in [
      (Position3(zero.x + 18, zero.y, zero.z), NSColor.systemRed),
      (Position3(zero.x, zero.y + 18, zero.z), NSColor.systemGreen),
      (Position3(zero.x, zero.y, zero.z + 18), NSColor.systemBlue),
    ] {
      root.addChildNode(lineNode([zero, p], color: color))
    }
    let spindle = SCNNode()
    spindle.name = "spindle"
    root.addChildNode(spindle)
    box(spindle, Position3(40, 40, 90), Position3(0, 0, 76), silver, 6)
    box(spindle, Position3(24, 24, 24), Position3(0, 0, 20), body, 4)
    let bit = SCNCone(topRadius: 1.6, bottomRadius: 0.1, height: 12)
    bit.materials = [material(copper, metal: 0.7)]
    let tip = SCNNode(geometry: bit)
    tip.position.y = 6
    spindle.addChildNode(tip)
    spindle.position = vector(
      placement.workToBed(Point(0, 0), z: project.machining.safeZ, thickness: setup.thickness))
    let camera = SCNNode()
    camera.name = "camera"
    camera.camera = SCNCamera()
    camera.camera?.zNear = 0.1
    camera.camera?.zFar = 100_000
    camera.camera?.fieldOfView = 42
    self.camera(camera, mode: .perspective, setup: setup)
    root.addChildNode(camera)
    let ambient = SCNNode()
    ambient.light = SCNLight()
    ambient.light?.type = .ambient
    ambient.light?.intensity = 450
    root.addChildNode(ambient)
    let light = SCNNode()
    light.light = SCNLight()
    light.light?.type = .omni
    light.light?.intensity = 1700
    light.position = SCNVector3(w / 2 - 200, 450, 250)
    root.addChildNode(light)
    return scene
  }
  static func lineNode(_ points: [Position3], color: NSColor) -> SCNNode {
    guard points.count >= 2 else { return SCNNode() }
    let vertices = points.map(vector)
    let source = SCNGeometrySource(vertices: vertices)
    let indices = Array(0..<Int32(vertices.count))
    let element = SCNGeometryElement(indices: indices, primitiveType: .line)
    let geometry = SCNGeometry(sources: [source], elements: [element])
    let m = material(color)
    m.lightingModel = .constant
    geometry.materials = [m]
    return SCNNode(geometry: geometry)
  }
}
