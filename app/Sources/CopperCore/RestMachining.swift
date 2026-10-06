import Foundation

public struct RestResult: Sendable {public var paths:[Layer];public var residual:Layer;public var removedArea:Double}
public enum RestMachining {
  public static func swept(_ paths:[Contour],diameter:Double) throws -> [Contour] {
    guard diameter.isFinite,diameter>0 else {throw CAMError.invalid("Invalid swept diameter.")}
    let lines=paths.map{Contour($0.points+($0.closed && !$0.points.isEmpty ? [$0.points[0]]:[]),closed:false)}
    return try Geometry.boolean(Geometry.offset(lines,by:diameter/2,open:true))
  }
  public static func clear(_ target:Layer,diameters:[Double],settings:Machining) throws -> RestResult {
    guard !target.contours.isEmpty,target.contours.allSatisfy(\.closed),!diameters.isEmpty,diameters.count<=10,diameters.allSatisfy({$0.isFinite && $0>0 && $0<=100}),Set(diameters).count==diameters.count else {throw CAMError.invalid("Rest machining needs closed target geometry and 1–10 distinct positive cutter diameters.")}
    let initial=try Geometry.boolean(target.contours)
    var remaining=initial;var output:[Layer]=[]
    for d in diameters.sorted(by:>) {
      var s=settings;s.diameter=d;try s.validate()
      if remaining.isEmpty {break}
      // A smaller cutter reaches leftovers from the original region inset by d/2, not from the
      // leftover's own (too small) inset: pocket the original region near the leftover (slivers
      // dropped). Its d/2 inset is the original inset within ~d/2 of the leftover, so it cannot gouge.
      let tol=min(0.01,d/20)
      let reach=output.isEmpty ? initial:try Geometry.boolean(initial,Geometry.offset(Geometry.offset(remaining,by:-tol),by:d+2*tol),operation:1)
      if reach.isEmpty {continue}
      let area=Layer(name:target.name,kind:.geometry,contours:reach)
      var toolpaths=try CAM.pocket(area,settings:s,clearCopper:false)
      if toolpaths.contours.isEmpty {continue}
      guard toolpaths.contours.reduce(0,{$0+$1.points.count})<100000 else {throw CAMError.invalid("Rest pass is too large; use fewer passes or a larger cutter.")}
      let swept=try self.swept(toolpaths.contours,diameter:d)
      remaining=try Geometry.boolean(remaining,swept,operation:3)
      toolpaths.name="\(target.name) · Rest Ø\(number(d,3))";output.append(toolpaths)
    }
    let residual=Layer(name:target.name+" · Unreachable material",kind:.geometry,contours:remaining,notes:["Residual material remains visible. Empty toolpaths never imply complete clearing."])
    let before=abs(initial.reduce(0){$0+$1.signedArea})
    return RestResult(paths:output,residual:residual,removedArea:max(0,before-residual.area))
  }
}
