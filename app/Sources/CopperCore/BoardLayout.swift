import Foundation

public enum BoardLayout {
  public static func panel(_ layers:[Layer], boundary:Bounds, columns:Int, rows:Int, gap:Double) throws -> [Layer] {
    guard !layers.isEmpty,columns>0,rows>0,columns<=100,rows<=100,columns*rows<=1000,gap.isFinite,gap>=0,boundary.width.isFinite,boundary.height.isFinite,boundary.width>0,boundary.height>0 else {throw CAMError.invalid("Invalid shared board boundary or panel dimensions.")}
    guard layers.reduce(0,{$0+$1.contours.reduce(0,{$0+$1.points.count})+$1.follow.reduce(0,{$0+$1.points.count})+$1.drills.count*96}) * columns * rows <= 2_000_000 else {throw CAMError.invalid("Panel exceeds the geometry limit.")}
    return try layers.map { layer in
      var out=layer;out.id=UUID();out.name += " · \(columns)×\(rows) panel";out.contours=[];out.follow=[];out.drills=[];out.gcode=nil;out.pads=[];if out.kind == .cnc {out.kind = layer.editedKind;if out.kind == .drill {out.toolDiameter=nil}}
      for y in 0..<rows {for x in 0..<columns {
        let c=layer.transformed{Point($0.x+Double(x)*(boundary.width+gap),$0.y+Double(y)*(boundary.height+gap))}
        out.contours += c.contours;out.follow += c.follow;out.drills += c.drills;out.pads! += c.pads ?? []
      }}
      try Geometry.validate(out.contours+out.follow);return out
    }
  }
  public static func align(_ layer:Layer, sourceA:Point,sourceB:Point,targetA:Point,targetB:Point,tolerance:Double=0.02) throws -> Layer {
    try Geometry.validate([Contour([sourceA,sourceB,targetA,targetB])])
    let u=sourceB-sourceA,v=targetB-targetA
    guard tolerance.isFinite,tolerance>=0,u.distance(to:Point(0,0))>0.0001,abs(sourceA.distance(to:sourceB)-targetA.distance(to:targetB))<=tolerance else {throw CAMError.invalid("Registration point spacing differs. Check points/units; rigid alignment never silently scales a board.")}
    let angle=atan2(v.y,v.x)-atan2(u.y,u.x)
    var out=layer.transformed{p in let q=p-sourceA;return Point(targetA.x+q.x*cos(angle)-q.y*sin(angle),targetA.y+q.x*sin(angle)+q.y*cos(angle))}
    out.id=UUID();out.name += " · Registered";return out
  }
  public static func flip(_ layers:[Layer], axisX:Double) throws -> [Layer] {
    guard axisX.isFinite else {throw CAMError.invalid("Invalid flip axis.")}
    return try layers.map {l in
      var out=l.transformed{Point(2*axisX-$0.x,$0.y)};out.id=UUID();out.name += " · Bottom view"
      out.contours=out.contours.map{Contour(Array($0.points.reversed()),closed:$0.closed)}
      try Geometry.validate(out.contours+out.follow);return out
    }
  }
  public static func registrationHoles(center:Point,spacing:Double,diameter:Double) throws -> Layer {
    guard [center.x,center.y,spacing,diameter].allSatisfy(\.isFinite),diameter>0,spacing>diameter else {throw CAMError.invalid("Registration hole spacing must exceed their diameter.")}
    return Layer(name:"Registration holes",kind:.drill,drills:[Drill(Point(center.x-spacing/2,center.y),diameter:diameter),Drill(Point(center.x+spacing/2,center.y),diameter:diameter)])
  }
}
