import CImage
import CQRCode
import Foundation
#if canImport(CoreGraphics)
  import CoreGraphics
  import ImageIO
#endif

public enum Artwork {
  public static func thieving(_ copper:Layer,margin:Double,clearance:Double,diameter:Double,pitch:Double) throws -> Layer {
    guard copper.kind == .copper,[margin,clearance,diameter,pitch].allSatisfy(\.isFinite),margin>0,clearance>=0,diameter>0,pitch>diameter else{throw CAMError.invalid("Thieving: positive margin/diameter and pitch greater than diameter are required.")}
    let b=copper.bounds.expanded(margin)
    let cols=Int(floor(b.width/pitch)),rows=Int(floor(b.height/pitch))
    guard cols>0,rows>0,cols*rows<=5000 else{throw CAMError.invalid("Thieving grid needs 1–5,000 candidate dots.")}
    let allowed=try Geometry.boolean([b.polygon],Geometry.offset(copper.contours,by:clearance),operation:3)
    var dots:[Contour]=[]
    for y in 0..<rows {for x in 0..<cols {
      let c=Contour.circle(center:Point(b.minX+(Double(x)+0.5)*pitch,b.minY+(Double(y)+0.5)*pitch),radius:diameter/2,segments:24)
      if try Geometry.boolean([c],allowed,operation:3).isEmpty {dots.append(c)}
    }}
    return Layer(name:copper.name+" · Copper thieving",kind:.copper,contours:dots)
  }
  public static func markers(bounds:Bounds,size:Double,width:Double,margin:Double) throws -> Layer {
    guard [size,width,margin].allSatisfy(\.isFinite),size>0,width>0,width<size,margin>=0 else{throw CAMError.invalid("Invalid marker size/width.")}
    let b=bounds.expanded(margin);var shapes:[Contour]=[]
    for c in [Point(b.minX,b.minY),Point(b.maxX,b.minY),Point(b.minX,b.maxY),Point(b.maxX,b.maxY)] {
      shapes += [Bounds(minX:c.x-size/2,minY:c.y-width/2,maxX:c.x+size/2,maxY:c.y+width/2).polygon,Bounds(minX:c.x-width/2,minY:c.y-size/2,maxX:c.x+width/2,maxY:c.y+size/2).polygon]
    };return Layer(name:"Registration crosses",kind:.geometry,contours:try Geometry.boolean(shapes))
  }
  public static func mask(_ pads:Layer,expansion:Double) throws -> Layer {
    guard expansion.isFinite,abs(expansion)<=10 else{throw CAMError.invalid("Invalid mask expansion.")}
    return Layer(name:pads.name+" · Mask openings",kind:.geometry,contours:try Geometry.offset(pads.contours,by:expansion))
  }
  public static func extractDrills(_ copper:Layer,diameter:Double) throws -> Layer {
    guard let pads=copper.pads,!pads.isEmpty,diameter.isFinite,diameter>0,pads.allSatisfy({$0.diameter>diameter}) else{throw CAMError.invalid("Import Gerber with standard flashed pads and choose a drill smaller than every pad.")}
    return Layer(name:copper.name+" · Extracted drills",kind:.drill,drills:pads.map{Drill($0.position,diameter:diameter)},notes:["Derived from standard aperture flashes; verify pad selection and annular rings."])
  }
  public static func qr(_ text:String,width:Double) throws -> Layer {
    let bytes=Array(text.utf8)
    guard !bytes.isEmpty,bytes.count<=1000,width.isFinite,width>0,width<1000 else{throw CAMError.invalid("QR text must contain 1–1,000 UTF-8 bytes and a positive width.")}
    // Byte mode at level M; the encoder picks the smallest version and the best mask.
    let length=Int(cqr_buffer_len_max)
    var data=bytes+[UInt8](repeating:0,count:length-bytes.count)
    var code=[UInt8](repeating:0,count:length)
    guard qrcodegen_encodeBinary(&data,bytes.count,&code,qrcodegen_Ecc_MEDIUM,qrcodegen_VERSION_MIN,qrcodegen_VERSION_MAX,qrcodegen_Mask_AUTO,false) else{throw CAMError.invalid("QR generation failed.")}
    let n=Int(qrcodegen_getSize(code))
    // Four modules of quiet zone on every side are part of the requested physical width.
    let module=width/Double(n+8),offset=4*module
    var runs:[Contour]=[]
    for row in 0..<n {
      // Row 0 is the top of the symbol; board coordinates are y-up.
      let minY=offset+Double(n-1-row)*module
      var x=0
      while x<n {
        guard qrcodegen_getModule(code,Int32(x),Int32(row)) else{x+=1;continue}
        let start=x;while x<n && qrcodegen_getModule(code,Int32(x),Int32(row)){x+=1}
        runs.append(Bounds(minX:offset+Double(start)*module,minY:minY,maxX:offset+Double(x)*module,maxY:minY+module).polygon)
      }
    }
    var out=Layer(name:"QR · "+String(text.prefix(32)),kind:.copper,contours:try Geometry.boolean(runs),notes:["Quiet zone: four modules. Requested width includes quiet zone; no copper may enter it. Verify scanability after fabrication."])
    out.minimumExportMargin=offset
    return out
  }
  public static func raster(_ data:Data,widthMM:Double,threshold:Double=0.5) throws -> Layer {
    guard data.count<50_000_000 else{throw CAMError.invalid("Cannot decode raster image.")}
    // PNG, JPEG, BMP and GIF decode the same way on every platform, so their output matches.
    if let bitmap=decode(data,maxPixels:256) {return try vectorize(bitmap,widthMM:widthMM,threshold:threshold)}
    #if canImport(CoreGraphics)
      // Other formats macOS reads (TIFF, HEIC, …) keep working through ImageIO.
      guard let src=CGImageSourceCreateWithData(data as CFData,nil),let image=CGImageSourceCreateImageAtIndex(src,0,nil) else{throw CAMError.invalid("Cannot decode raster image.")}
      return try vectorize(render(image,maxPixels:256),widthMM:widthMM,threshold:threshold)
    #else
      throw CAMError.invalid("Cannot decode raster image. Use PNG, JPEG, BMP or GIF.")
    #endif
  }
  /// 8-bit RGBA pixels composited over white, row 0 at the top.
  struct Bitmap {var width:Int;var height:Int;var rgba:[UInt8]}
  /// Decodes with stb_image and scales down (nearest neighbour) so the long side is at most
  /// `maxPixels`; nil when the data is not PNG, JPEG, BMP or GIF.
  static func decode(_ data:Data,maxPixels:Int) -> Bitmap? {
    guard !data.isEmpty,data.count<=Int(Int32.max) else{return nil}
    var sw:Int32=0,sh:Int32=0
    let decoded=data.withUnsafeBytes{buf in cimage_decode_rgba(buf.bindMemory(to:UInt8.self).baseAddress,Int32(buf.count),&sw,&sh)}
    guard let decoded else{return nil}
    defer{cimage_free(decoded)}
    guard sw>0,sh>0 else{return nil}
    let srcW=Int(sw),srcH=Int(sh)
    let ratio=min(1,Double(maxPixels)/Double(max(srcW,srcH)))
    let w=max(1,Int(Double(srcW)*ratio)),h=max(1,Int(Double(srcH)*ratio))
    var rgba=[UInt8](repeating:255,count:w*h*4)
    for y in 0..<h {
      let sy=min(srcH-1,Int((Double(y)+0.5)*Double(srcH)/Double(h)))
      for x in 0..<w {
        let sx=min(srcW-1,Int((Double(x)+0.5)*Double(srcW)/Double(w)))
        let s=(sy*srcW+sx)*4,d=(y*w+x)*4,alpha=Int(decoded[s+3])
        for c in 0..<3 {rgba[d+c]=UInt8((Int(decoded[s+c])*alpha+255*(255-alpha)+127)/255)}
      }
    }
    return Bitmap(width:w,height:h,rgba:rgba)
  }
  static func vectorize(_ bitmap:Bitmap,widthMM:Double,threshold:Double) throws -> Layer {
    guard widthMM.isFinite,widthMM>0,widthMM<=10000,threshold.isFinite,threshold>0,threshold<1 else{throw CAMError.invalid("Invalid image width/threshold.")}
    let w=bitmap.width,h=bitmap.height,pixels=bitmap.rgba
    // Bitmap row 0 is the top of the image; board coordinates are y-up.
    let mm=widthMM/Double(w);var runs:[Contour]=[]
    for y in 0..<h {
      var x=0
      func dark(_ col:Int)->Bool{let i=(y*w+col)*4;return (Double(pixels[i])+Double(pixels[i+1])+Double(pixels[i+2]))/765 < threshold}
      while x<w {if !dark(x){x+=1;continue};let start=x;while x<w && dark(x){x+=1};runs.append(Bounds(minX:Double(start)*mm,minY:Double(h-1-y)*mm,maxX:Double(x)*mm,maxY:Double(h-y)*mm).polygon)}
    }
    return Layer(name:"Raster artwork",kind:.geometry,contours:try Geometry.boolean(runs),notes:["Threshold vectorization at \(w)×\(h) pixels. Pixel size \(number(mm,4)) mm; review fine details."])
  }
  #if canImport(CoreGraphics)
    /// Draws `image` over white into an RGBA bitmap no larger than `maxPixels` on its long side.
    static func render(_ image:CGImage,maxPixels:Int) throws -> Bitmap {
      let ratio=min(1,Double(maxPixels)/Double(max(image.width,image.height)))
      let w=max(1,Int(Double(image.width)*ratio)),h=max(1,Int(Double(image.height)*ratio))
      var pixels=[UInt8](repeating:255,count:w*h*4)
      let ok=pixels.withUnsafeMutableBytes {buf->Bool in
        guard let ctx=CGContext(data:buf.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return false}
        ctx.setFillColor(CGColor(gray:1,alpha:1));ctx.fill(CGRect(x:0,y:0,width:w,height:h));ctx.interpolationQuality = .none;ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h));return true
      };guard ok else{throw CAMError.invalid("Image renderer unavailable.")}
      return Bitmap(width:w,height:h,rgba:pixels)
    }
    public static func pdf(_ data:Data) throws -> Layer {
      guard data.count<50_000_000,let provider=CGDataProvider(data:data as CFData),let doc=CGPDFDocument(provider),let page=doc.page(at:1) else{throw CAMError.invalid("Cannot read PDF page 1.")}
      let box=page.getBoxRect(.mediaBox);guard box.width>0,box.height>0 else{throw CAMError.invalid("Invalid PDF page size.")}
      // getDrawingTransform never scales up, so map the page 1:1 in points and scale the context separately.
      let size=page.rotationAngle % 180 == 0 ? box.size:CGSize(width:box.height,height:box.width)
      let scale=256/max(size.width,size.height);let w=max(1,Int(size.width*scale)),h=max(1,Int(size.height*scale))
      guard let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{throw CAMError.invalid("PDF rasterizer unavailable.")}
      ctx.setFillColor(CGColor(gray:1,alpha:1));ctx.fill(CGRect(x:0,y:0,width:w,height:h));ctx.scaleBy(x:CGFloat(w)/size.width,y:CGFloat(h)/size.height);ctx.concatenate(page.getDrawingTransform(.mediaBox,rect:CGRect(origin:.zero,size:size),rotate:0,preserveAspectRatio:true));ctx.drawPDFPage(page)
      guard let image=ctx.makeImage() else{throw CAMError.invalid("PDF rendering failed.")}
      var l=try vectorize(render(image,maxPixels:256),widthMM:size.width/72*25.4,threshold:0.5);l.name="PDF page 1";l.notes.append("Rasterized first page at media-box scale; not lossless PDF vector import.");return l
    }
  #else
    /// Linux: page 1 is measured with `pdfinfo` and rasterized with `pdftoppm` (poppler-utils), run
    /// as separate programs so Cupria does not link GPL code.
    public static func pdf(_ data:Data) throws -> Layer {
      guard data.count<50_000_000 else{throw CAMError.invalid("Cannot read PDF page 1.")}
      guard let pdfinfo=tool("pdfinfo"),let pdftoppm=tool("pdftoppm") else{
        throw CAMError.invalid("PDF import on Linux needs pdftoppm and pdfinfo. Install poppler-utils (for example: sudo dnf install poppler-utils, or sudo apt install poppler-utils).")
      }
      let fm=FileManager.default
      let folder=fm.temporaryDirectory.appendingPathComponent("cupria-pdf-\(UUID().uuidString)")
      try fm.createDirectory(at:folder,withIntermediateDirectories:true)
      defer{try? fm.removeItem(at:folder)}
      let input=folder.appendingPathComponent("page.pdf")
      try data.write(to:input)
      let info=try run(pdfinfo,["-f","1","-l","1",input.path])
      guard let dims=info.captures("Page +1 size: *([0-9.]+) x ([0-9.]+)").first,var width=Double(dims[1]),var height=Double(dims[2]),width>0,height>0 else{throw CAMError.invalid("Invalid PDF page size.")}
      let rotation=info.captures("Page +1 rot: *(-?[0-9]+)").first.flatMap{Int($0[1])} ?? 0
      if rotation % 180 != 0 {swap(&width,&height)}
      // Long side at 256 pixels, as on macOS.
      let dpi=256*72/max(width,height)
      _=try run(pdftoppm,["-f","1","-l","1","-r",number(dpi,4),"-png","-singlefile",input.path,folder.appendingPathComponent("page").path])
      guard let bitmap=decode(try Data(contentsOf:folder.appendingPathComponent("page.png")),maxPixels:256) else{throw CAMError.invalid("PDF rendering failed.")}
      var l=try vectorize(bitmap,widthMM:width/72*25.4,threshold:0.5);l.name="PDF page 1";l.notes.append("Rasterized first page at media-box scale; not lossless PDF vector import.");return l
    }
    /// The first executable `name` on PATH, or in the usual system folders.
    static func tool(_ name:String) -> String? {
      let path=ProcessInfo.processInfo.environment["PATH"]?.split(separator:":").map(String.init) ?? []
      return (path+["/usr/bin","/bin","/usr/local/bin"]).map{$0+"/"+name}.first{FileManager.default.isExecutableFile(atPath:$0)}
    }
    static func run(_ tool:String,_ arguments:[String]) throws -> String {
      let process=Process()
      process.executableURL=URL(fileURLWithPath:tool)
      process.arguments=arguments
      let output=Pipe()
      process.standardInput=FileHandle.nullDevice
      process.standardOutput=output
      process.standardError=FileHandle.nullDevice
      try process.run()
      let text=output.fileHandleForReading.readDataToEndOfFile()
      process.waitUntilExit()
      guard process.terminationStatus==0 else{throw CAMError.invalid("Cannot read PDF page 1.")}
      return String(decoding:text,as:UTF8.self)
    }
  #endif
  /// A one-page PDF at true size: filled closed contours (nonzero winding), positive or negative.
  /// Written by hand so the bytes are the same on every platform.
  public static func filmPDF(_ layer:Layer,margin:Double=2,negative:Bool=false) throws -> Data {
    guard !layer.contours.isEmpty,layer.contours.allSatisfy(\.closed),margin.isFinite,margin>=0 else{throw CAMError.invalid("Film export needs closed geometry.")}
    let b=layer.bounds.expanded(max(margin,layer.minimumExportMargin ?? 0));let factor=72/25.4
    let pageWidth=number(b.width*factor),pageHeight=number(b.height*factor)
    var ops=["\(negative ? 0:1) g","0 0 \(pageWidth) \(pageHeight) re f",
      "\(number(factor,6)) 0 0 \(number(factor,6)) \(number(-b.minX*factor)) \(number(-b.minY*factor)) cm","\(negative ? 1:0) g"]
    var drawn=false
    for c in layer.contours {
      guard let p=c.points.first else{continue}
      ops.append("\(number(p.x)) \(number(p.y)) m")
      for q in c.points.dropFirst(){ops.append("\(number(q.x)) \(number(q.y)) l")}
      ops.append("h");drawn=true
    }
    if drawn {ops.append("f")}
    let content=ops.joined(separator:"\n")
    let objects=[
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 \(pageWidth) \(pageHeight)] /Resources << >> /Contents 4 0 R >>",
      "<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream",
    ]
    var pdf="%PDF-1.4\n";var offsets:[Int]=[]
    for (i,body) in objects.enumerated() {offsets.append(pdf.utf8.count);pdf+="\(i+1) 0 obj\n\(body)\nendobj\n"}
    let xref=pdf.utf8.count
    pdf+="xref\n0 \(objects.count+1)\n0000000000 65535 f \n"
    for o in offsets {pdf+=String(repeating:"0",count:10-String(o).count)+String(o)+" 00000 n \n"}
    pdf+="trailer\n<< /Size \(objects.count+1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
    return Data(pdf.utf8)
  }
}
