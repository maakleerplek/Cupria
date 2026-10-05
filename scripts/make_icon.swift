import AppKit
let output=CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath:output,withIntermediateDirectories:true)
for size in [16,32,64,128,256,512,1024] {
    let image=NSImage(size:NSSize(width:size,height:size));image.lockFocus()
    let s=Double(size),rect=NSRect(x:s*0.03,y:s*0.03,width:s*0.94,height:s*0.94)
    let path=NSBezierPath(roundedRect:rect,xRadius:s*0.22,yRadius:s*0.22)
    NSGradient(starting:NSColor(red:0.15,green:0.20,blue:0.25,alpha:1),ending:NSColor(red:0.035,green:0.055,blue:0.08,alpha:1))!.draw(in:path,angle:-90)
    let copper=NSColor(red:0.9,green:0.60,blue:0.34,alpha:1);copper.setStroke();copper.setFill()
    let chip=NSBezierPath(roundedRect:NSRect(x:s*0.31,y:s*0.31,width:s*0.38,height:s*0.38),xRadius:s*0.07,yRadius:s*0.07);chip.lineWidth=s*0.025;chip.stroke()
    for i in 0..<3 {let p=s*(0.39+Double(i)*0.11);let trace=NSBezierPath();trace.lineWidth=s*0.025;trace.lineCapStyle = .round;trace.move(to:NSPoint(x:s*0.17,y:p));trace.line(to:NSPoint(x:s*0.31,y:p));trace.move(to:NSPoint(x:s*0.69,y:p));trace.line(to:NSPoint(x:s*0.83,y:p));trace.move(to:NSPoint(x:p,y:s*0.17));trace.line(to:NSPoint(x:p,y:s*0.31));trace.move(to:NSPoint(x:p,y:s*0.69));trace.line(to:NSPoint(x:p,y:s*0.83));trace.stroke()}
    let c=NSBezierPath();c.appendArc(withCenter:NSPoint(x:s*0.5,y:s*0.5),radius:s*0.10,startAngle:40,endAngle:320,clockwise:false);c.lineWidth=s*0.034;c.lineCapStyle = .round;c.stroke()
    image.unlockFocus();let rep=NSBitmapImageRep(data:image.tiffRepresentation!)!;let data=rep.representation(using:.png,properties:[:])!
    let names:size_t=0
    _=names
    if size<=512 {try data.write(to:URL(fileURLWithPath:output+"/icon_\(size)x\(size).png"))}
    if size>=32 {let half=size/2;try data.write(to:URL(fileURLWithPath:output+"/icon_\(half)x\(half)@2x.png"))}
}
