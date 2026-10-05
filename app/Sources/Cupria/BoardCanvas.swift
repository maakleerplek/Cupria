import AppKit
import CopperCore
import SwiftUI

let layerColors: [NSColor] = [
  NSColor(red: 0.89, green: 0.60, blue: 0.34, alpha: 1),
  NSColor(red: 0.32, green: 0.82, blue: 0.69, alpha: 1),
  NSColor(red: 0.41, green: 0.70, blue: 1, alpha: 1),
  NSColor(red: 0.67, green: 0.62, blue: 0.91, alpha: 1),
  NSColor(red: 0.95, green: 0.49, blue: 0.58, alpha: 1),
]
struct BoardCanvas: NSViewRepresentable {
  @ObservedObject var model: Workspace
  func makeNSView(context: Context) -> BoardView {
    let view = BoardView()
    view.model = model
    model.canvas = view
    return view
  }
  func updateNSView(_ nsView: BoardView, context: Context) {
    nsView.model = model
    nsView.refreshBounds()
    nsView.needsDisplay = true
    nsView.updateTrackingAreas()
  }
}
final class BoardView: NSView {
  weak var model: Workspace?
  var anchor: Point?
  var lastDrag: CGPoint?
  var tracking: NSTrackingArea?
  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }
  private var cachedRevision = -1
  private var cachedWorld = Bounds(minX: 0, minY: 0, maxX: 50, maxY: 40)
  func refreshBounds() {
    guard let model, cachedRevision != model.geometryRevision else { return }
    cachedRevision = model.geometryRevision
    let b = Geometry.bounds(model.project.layers.flatMap(\.displayContours))
    cachedWorld = b.width > 0 || b.height > 0 ? b : Bounds(minX: 0, minY: 0, maxX: 50, maxY: 40)
  }
  var world: Bounds { cachedWorld }
  var scale: Double {
    guard let model else { return 1 }
    let b = world
    return max(
      0.00001,
      min((bounds.width - 120) / max(b.width, 1), (bounds.height - 120) / max(b.height, 1))
        * model.zoom)
  }
  func screen(_ p: Point) -> CGPoint {
    let c = world.center
    let pan = model?.pan ?? .zero
    return CGPoint(
      x: bounds.midX + (p.x - c.x) * scale + pan.x, y: bounds.midY - (p.y - c.y) * scale + pan.y)
  }
  func physical(_ q: CGPoint, snap: Bool = false) -> Point {
    let c = world.center
    let pan = model?.pan ?? .zero
    var p = Point(
      c.x + (q.x - bounds.midX - pan.x) / scale, c.y - (q.y - bounds.midY - pan.y) / scale)
    if snap, let model, model.snap, model.gridStep > 0 {
      p.x = (p.x / model.gridStep).rounded() * model.gridStep
      p.y = (p.y / model.gridStep).rounded() * model.gridStep
    }
    return p
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let tracking { removeTrackingArea(tracking) }
    tracking = NSTrackingArea(
      rect: bounds, options: [.activeInKeyWindow, .mouseMoved, .inVisibleRect], owner: self,
      userInfo: nil)
    addTrackingArea(tracking!)
  }
  override func resetCursorRects() {
    addCursorRect(bounds, cursor: model?.tool == .pan ? .openHand : .crosshair)
  }
  func path(_ contours: [Contour]) -> NSBezierPath {
    let path = NSBezierPath()
    path.windingRule = .nonZero
    for c in contours {
      guard let p = c.points.first else { continue }
      path.move(to: screen(p))
      for q in c.points.dropFirst() { path.line(to: screen(q)) }
      if c.closed { path.close() }
    }
    return path
  }
  override func draw(_ dirtyRect: NSRect) {
    guard let model else { return }
    NSColor(red: 0.055, green: 0.075, blue: 0.10, alpha: 1).setFill()
    bounds.fill()
    drawGrid(model)
    for layer in model.visibleLayers {
      let color = layerColors[
        ((layer.colorIndex % layerColors.count) + layerColors.count) % layerColors.count]
      let selected = model.selected == layer.id
      if layer.kind == .drill {
        for d in layer.drills {
          let shape =
            d.end.map { Contour([d.position, $0], closed: false) }
            ?? .circle(center: d.position, radius: d.diameter / 2)
          let bp = path([shape])
          if d.end == nil {
            NSColor(red: 0.055, green: 0.075, blue: 0.10, alpha: 1).setFill()
            bp.fill()
            bp.lineWidth = selected ? 1.6 : 1.1
          } else {
            bp.lineWidth = d.diameter * scale
            bp.lineCapStyle = .round
          }
          color.withAlphaComponent(0.95).setStroke()
          bp.stroke()
          let q = screen(d.position)
          let cross = NSBezierPath()
          cross.move(to: CGPoint(x: q.x - 3, y: q.y))
          cross.line(to: CGPoint(x: q.x + 3, y: q.y))
          cross.move(to: CGPoint(x: q.x, y: q.y - 3))
          cross.line(to: CGPoint(x: q.x, y: q.y + 3))
          cross.lineWidth = 0.6
          cross.stroke()
        }
      } else {
        let bp = path(layer.contours)
        if layer.kind == .copper {
          color.withAlphaComponent(selected ? 0.94 : 0.75).setFill()
          bp.fill()
          color.highlight(withLevel: 0.2)!.setStroke()
          bp.lineWidth = 0.5
          bp.stroke()
        } else {
          color.withAlphaComponent(selected ? 1 : 0.7).setStroke()
          bp.lineWidth = layer.kind == .geometry ? 1.4 : 1.15
          bp.lineJoinStyle = .round
          bp.lineCapStyle = .round
          bp.stroke()
        }
      }
    }
    if let a = anchor {
      let b = model.cursor
      let preview: Contour
      switch model.tool {
      case .rectangle:
        preview =
          Bounds(minX: min(a.x, b.x), minY: min(a.y, b.y), maxX: max(a.x, b.x), maxY: max(a.y, b.y))
          .polygon
      case .circle: preview = .circle(center: a, radius: a.distance(to: b))
      default: preview = Contour([a, b], closed: false)
      }
      let p = path([preview])
      NSColor.white.withAlphaComponent(0.8).setStroke()
      p.lineWidth = 1
      p.setLineDash([5, 4], count: 2, phase: 0)
      p.stroke()
    }
    drawRulers(model)
  }
  func gridSpacing() -> Double {
    let wanted = 70 / scale
    let pow10 = pow(10, floor(log10(max(1e-9, wanted))))
    return [1.0, 2, 5, 10].map { $0 * pow10 }.first { $0 >= wanted } ?? pow10 * 10
  }
  func drawGrid(_ model: Workspace) {
    let step = gridSpacing() / 5
    let a = physical(CGPoint(x: 0, y: bounds.maxY))
    let b = physical(CGPoint(x: bounds.maxX, y: 0))
    if model.grid {
      let p = NSBezierPath()
      var x = floor(a.x / step) * step
      var guardCount = 0
      while x <= b.x && guardCount < 1000 {
        p.move(to: screen(Point(x, a.y)))
        p.line(to: screen(Point(x, b.y)))
        x += step
        guardCount += 1
      }
      var y = floor(a.y / step) * step
      guardCount = 0
      while y <= b.y && guardCount < 1000 {
        p.move(to: screen(Point(a.x, y)))
        p.line(to: screen(Point(b.x, y)))
        y += step
        guardCount += 1
      }
      NSColor.white.withAlphaComponent(0.065).setStroke()
      p.lineWidth = 0.5
      p.stroke()
    }
    let origin = screen(Point(0, 0))
    let axes = NSBezierPath()
    axes.move(to: CGPoint(x: origin.x, y: 24))
    axes.line(to: CGPoint(x: origin.x, y: bounds.maxY - 26))
    axes.move(to: CGPoint(x: 36, y: origin.y))
    axes.line(to: CGPoint(x: bounds.maxX, y: origin.y))
    NSColor(red: 0.56, green: 0.70, blue: 0.79, alpha: 0.2).setStroke()
    axes.lineWidth = 0.75
    axes.stroke()
  }
  func drawRulers(_ model: Workspace) {
    let attrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular),
      .foregroundColor: NSColor.white.withAlphaComponent(0.45),
    ]
    let step = gridSpacing()
    let a = physical(CGPoint(x: 0, y: bounds.maxY))
    let b = physical(CGPoint(x: bounds.maxX, y: 0))
    NSColor(red: 0.065, green: 0.085, blue: 0.11, alpha: 0.96).setFill()
    NSRect(x: 0, y: bounds.maxY - 23, width: bounds.width, height: 23).fill()
    NSRect(x: 0, y: 0, width: 34, height: bounds.height).fill()
    var x = ceil(a.x / step) * step
    while x <= b.x {
      let s = number(x / model.project.machining.units.factor, abs(step) < 1 ? 2 : 1)
      (s as NSString).draw(
        at: CGPoint(x: screen(Point(x, 0)).x - 10, y: bounds.maxY - 16), withAttributes: attrs)
      x += step
    }
    var y = ceil(a.y / step) * step
    while y <= b.y {
      let s = number(y / model.project.machining.units.factor, abs(step) < 1 ? 2 : 1)
      (s as NSString).draw(at: CGPoint(x: 3, y: screen(Point(0, y)).y - 5), withAttributes: attrs)
      y += step
    }
  }
  override func mouseMoved(with event: NSEvent) {
    guard let model else { return }
    model.cursor = physical(
      convert(event.locationInWindow, from: nil), snap: anchor != nil || model.tool == .drill)
    if anchor != nil { needsDisplay = true }
  }
  override func mouseDown(with event: NSEvent) {
    guard let model, !model.busy else { return }
    window?.makeFirstResponder(self)
    let q = convert(event.locationInWindow, from: nil)
    let p = physical(q, snap: model.tool != .select && model.tool != .pan)
    model.cursor = p
    if model.tool == .pan {
      lastDrag = q
      NSCursor.closedHand.push()
      return
    }
    if model.tool == .select {
      anchor = nil
      let tolerance = 5 / scale
      for l in model.visibleLayers.reversed() {
        if l.kind == .drill
          && l.drills.contains(where: { $0.position.distance(to: p) < $0.diameter / 2 + tolerance })
        {
          model.selected = l.id
          return
        }
        if l.kind == .copper && Geometry.contains(p, in: l.contours) {
          model.selected = l.id
          return
        }
        for c in l.contours {
          let pts = c.points + (c.closed ? Array(c.points.prefix(1)) : [])
          if zip(pts, pts.dropFirst()).contains(where: { a, b in
            let dx = b.x - a.x
            let dy = b.y - a.y
            let den = dx * dx + dy * dy
            let t = den == 0 ? 0 : max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / den))
            return p.distance(to: Point(a.x + t * dx, a.y + t * dy)) < tolerance
          }) {
            model.selected = l.id
            return
          }
        }
      }
      return
    }
    if model.tool == .drill {
      model.appendDrill(p)
      return
    }
    guard let a = anchor else {
      anchor = p
      needsDisplay = true
      return
    }
    anchor = nil
    guard a.distance(to: p) > 0.00001 else { return }
    switch model.tool {
    case .measure:
      model.measurement =
        "Distance \(number(a.distance(to:p),3)) mm  ·  ΔX \(number(p.x-a.x,3))  ΔY \(number(p.y-a.y,3))"
      model.log(model.measurement!)
    case .rectangle:
      model.appendShape(
        Bounds(minX: min(a.x, p.x), minY: min(a.y, p.y), maxX: max(a.x, p.x), maxY: max(a.y, p.y))
          .polygon)
    case .circle: model.appendShape(.circle(center: a, radius: a.distance(to: p)))
    case .line: model.appendShape(Contour([a, p], closed: false))
    default: break
    }
    needsDisplay = true
  }
  override func mouseDragged(with event: NSEvent) {
    guard let model else { return }
    if model.tool == .pan, let previous = lastDrag {
      let q = convert(event.locationInWindow, from: nil)
      model.pan.x += q.x - previous.x
      model.pan.y += q.y - previous.y
      lastDrag = q
      needsDisplay = true
    } else {
      mouseMoved(with: event)
    }
  }
  override func mouseUp(with event: NSEvent) {
    if lastDrag != nil { NSCursor.pop() }
    lastDrag = nil
  }
  override func scrollWheel(with event: NSEvent) {
    guard let model else { return }
    let q = convert(event.locationInWindow, from: nil)
    if event.modifierFlags.contains(.shift) {
      model.pan.x -= event.scrollingDeltaY
      model.pan.y += event.scrollingDeltaX
    } else {
      let before = physical(q)
      model.zoom = max(0.02, min(200, model.zoom * exp(Double(event.scrollingDeltaY) * 0.02)))
      let after = screen(before)
      model.pan.x += q.x - after.x
      model.pan.y += q.y - after.y
    }
    needsDisplay = true
  }
  override func magnify(with event: NSEvent) {
    guard let model else { return }
    model.zoom = max(0.02, min(200, model.zoom * (1 + event.magnification)))
    needsDisplay = true
  }
  override func keyDown(with event: NSEvent) {
    if event.keyCode == 53 {
      anchor = nil
      model?.tool = .select
      needsDisplay = true
    } else if event.charactersIgnoringModifiers == "f" {
      model?.fit()
    } else if event.keyCode == 51 {
      model?.delete()
    } else {
      super.keyDown(with: event)
    }
  }
  override func accessibilityLabel() -> String? {
    "PCB work area. Use the layers list and inspector for accessible controls."
  }
}
