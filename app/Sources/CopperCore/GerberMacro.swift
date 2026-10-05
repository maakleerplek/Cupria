import Foundation

struct MacroExpression {
  var chars:[Character];var index=0;var vars:[Int:Double];var depth=0
  init(_ text:String,vars:[Int:Double]) {chars=Array(text.filter{!$0.isWhitespace});self.vars=vars}
  mutating func evaluate() throws -> Double {guard chars.count<=1000 else{throw CAMError.invalid("Macro expression too long.")};let v=try sum();guard index==chars.count,v.isFinite,abs(v)<1e9 else {throw CAMError.invalid("Invalid macro expression.")};return v}
  mutating func sum() throws -> Double {var a=try product();while index<chars.count && (chars[index]=="+" || chars[index]=="-") {let op=chars[index];index+=1;let b=try product();a=op=="+" ? a+b:a-b};return a}
  mutating func product() throws -> Double {var a=try atom();while index<chars.count && "xX/".contains(chars[index]) {let op=chars[index];index+=1;let b=try atom();guard op != "/" || b != 0 else{throw CAMError.invalid("Macro division by zero.")};a=op=="/" ? a/b:a*b};return a}
  mutating func atom() throws -> Double {
    depth+=1;defer{depth-=1};guard depth<32,index<chars.count else{throw CAMError.invalid("Incomplete/nested macro expression.")}
    if chars[index]=="+" {index+=1;return try atom()};if chars[index]=="-" {index+=1;return -(try atom())}
    if chars[index]=="(" {index+=1;let v=try sum();guard index<chars.count,chars[index]==")" else{throw CAMError.invalid("Missing macro parenthesis.")};index+=1;return v}
    let variable=chars[index]=="$";if variable{index+=1};let start=index
    while index<chars.count && (chars[index].isNumber || (!variable && chars[index]==".")){index+=1}
    guard index>start else{throw CAMError.invalid("Invalid macro token.")};let text=String(chars[start..<index])
    if variable {guard let n=Int(text),n>0,n<=10000 else{throw CAMError.invalid("Invalid macro variable.")};return vars[n] ?? 0}
    guard let n=Double(text) else{throw CAMError.invalid("Invalid macro number.")};return n
  }
}
enum GerberMacro {
  static func render(_ body:String,parameters:[Double],unit:Double) throws -> [Contour] {
    var vars=Dictionary(uniqueKeysWithValues:parameters.enumerated().map{($0.offset+1,$0.element)})
    var output:[Contour]=[]
    let records=body.split(separator:"*").map{String($0).trimmingCharacters(in:.whitespacesAndNewlines)}
    guard records.count<10000 else{throw CAMError.invalid("Too many macro primitives.")}
    for row in records {
      if row.isEmpty || row.hasPrefix("0 ") || row=="0" {continue}
      if row.hasPrefix("$") {
        let parts=row.split(separator:"=",maxSplits:1);guard parts.count==2,let n=Int(parts[0].dropFirst()),n>0,n<=10000 else{throw CAMError.invalid("Invalid macro assignment.")};var expression=MacroExpression(String(parts[1]),vars:vars);vars[n]=try expression.evaluate();continue
      }
      let fields=row.split(separator:",",omittingEmptySubsequences:false)
      let v=try fields.map {t -> Double in var e=MacroExpression(String(t),vars:vars);return try e.evaluate()}
      guard let code=v.first,code.rounded()==code else{throw CAMError.invalid("Invalid primitive code.")}
      var paths:[Contour]=[];var exposure=1.0;var rotation=0.0
      func need(_ count:Int) throws {guard v.count==count else{throw CAMError.invalid("Wrong parameter count in macro primitive \(Int(code)).")}}
      func rect(_ w:Double,_ h:Double,_ x:Double,_ y:Double) throws -> Contour {guard w>=0,h>=0 else{throw CAMError.invalid("Negative macro size.")};return Bounds(minX:x-w/2,minY:y-h/2,maxX:x+w/2,maxY:y+h/2).polygon}
      switch Int(code) {
      case 1:
        guard v.count==5 || v.count==6,v[2]>=0 else{throw CAMError.invalid("Invalid circle primitive.")};exposure=v[1];paths=[.circle(center:Point(v[3],v[4]),radius:v[2]/2)];rotation=v.count==6 ? v[5]:0
      case 20,2:
        try need(8);exposure=v[1];guard v[2]>=0 else{throw CAMError.invalid("Negative vector width.")};let a=Point(v[3],v[4]),b=Point(v[5],v[6]);let length=a.distance(to:b);guard length>0 else{throw CAMError.invalid("Zero vector primitive.")};let dx = -(b.y-a.y)/length*v[2]/2,dy=(b.x-a.x)/length*v[2]/2;paths=[Contour([Point(a.x+dx,a.y+dy),Point(a.x-dx,a.y-dy),Point(b.x-dx,b.y-dy),Point(b.x+dx,b.y+dy)])];rotation=v[7]
      case 21,22:
        try need(7);exposure=v[1];paths=[try rect(v[2],v[3],v[4]+(code==22 ? v[2]/2:0),v[5]+(code==22 ? v[3]/2:0))];rotation=v[6]
      case 4:
        guard v.count>=10,v[2].rounded()==v[2],v[2]>=3,v[2]<=5000,v.count==2*Int(v[2])+6 else{throw CAMError.invalid("Invalid outline primitive.")};exposure=v[1];let n=Int(v[2]);let pts=(0...n).map{Point(v[3+2*$0],v[4+2*$0])};guard pts[0].distance(to:pts.last!)<1e-8 else{throw CAMError.invalid("Unclosed macro outline.")};paths=[Contour(Array(pts.dropLast()))];rotation=v.last!
      case 5:
        try need(7);guard v[2].rounded()==v[2],v[2]>=3,v[2]<=12,v[5]>=0 else{throw CAMError.invalid("Invalid polygon primitive.")};exposure=v[1];let n=Int(v[2]);paths=[Contour((0..<n).map{let a=Double($0)*2*Double.pi/Double(n);return Point(v[3]+cos(a)*v[5]/2,v[4]+sin(a)*v[5]/2)})];rotation=v[6]
      case 7:
        try need(7);guard v[3]>v[4],v[4]>=0,v[5]>=0 else{throw CAMError.invalid("Invalid thermal primitive.")};let c=Point(v[1],v[2]);paths=try Geometry.boolean([.circle(center:c,radius:v[3]/2)],[.circle(center:c,radius:v[4]/2)],operation:3);paths=try Geometry.boolean(paths,[try rect(v[3],v[5],c.x,c.y),try rect(v[5],v[3],c.x,c.y)],operation:3);rotation=v[6]
      case 6:
        try need(10);guard v[3]>=0,v[4]>0,v[5]>=0,v[6]>=0,v[6]<=1000,v[6].rounded()==v[6],v[7]>=0,v[8]>=0 else{throw CAMError.invalid("Invalid moire primitive.")};let c=Point(v[1],v[2]);var r=v[3]/2
        for _ in 0..<Int(v[6]) {if r<=0{break};paths += try Geometry.boolean([.circle(center:c,radius:r)],r>v[4] ? [.circle(center:c,radius:r-v[4])]:[],operation:3);r-=v[4]+v[5]}
        if v[7]>0 && v[8]>0 {paths += [try rect(v[8],v[7],c.x,c.y),try rect(v[7],v[8],c.x,c.y)]};rotation=v[9]
      default:throw CAMError.unsupported("Unsupported macro primitive \(Int(code)).")
      }
      guard exposure==0 || exposure==1 else{throw CAMError.invalid("Macro exposure must be 0 or 1.")}
      // Primitive contours are positive except boolean-generated holes.
      if [1,2,20,21,22,4,5].contains(Int(code)) {paths=paths.map{$0.signedArea<0 ? Contour(Array($0.points.reversed())):$0}}
      let a=rotation * .pi/180
      paths=paths.map{$0.map{Point(($0.x*cos(a)-$0.y*sin(a))*unit,($0.x*sin(a)+$0.y*cos(a))*unit)}}
      output=try Geometry.boolean(output,paths,operation:exposure==1 ? 2:3)
    }
    return output
  }
}
