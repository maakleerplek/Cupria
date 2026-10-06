import Foundation
import CoreGraphics
import CoreImage
import ImageIO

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
    guard !text.isEmpty,text.utf8.count<=1000,width.isFinite,width>0,width<1000,
      let filter=CIFilter(name:"CIQRCodeGenerator") else{throw CAMError.invalid("QR text must contain 1–1,000 UTF-8 bytes and a positive width.")}
    filter.setValue(Data(text.utf8),forKey:"inputMessage");filter.setValue("M",forKey:"inputCorrectionLevel")
    guard let image=filter.outputImage,let cg=CIContext().createCGImage(image,from:image.extent) else{throw CAMError.invalid("QR generation failed.")}
    // Four modules of quiet zone on every side are part of the requested physical width.
    let data=try vectorize(cg,widthMM:width*Double(cg.width)/Double(cg.width+8),threshold:0.5,maxPixels:512)
    let offset=width*4/Double(cg.width+8)
    var out=data.transformed{Point($0.x+offset,$0.y+offset)};out.minimumExportMargin=offset;out.kind = .copper;out.name="QR · "+String(text.prefix(32));out.notes=["Quiet zone: four modules. Requested width includes quiet zone; no copper may enter it. Verify scanability after fabrication."];return out
  }
  public static func raster(_ data:Data,widthMM:Double,threshold:Double=0.5) throws -> Layer {
    guard data.count<50_000_000,let src=CGImageSourceCreateWithData(data as CFData,nil),let image=CGImageSourceCreateImageAtIndex(src,0,nil) else{throw CAMError.invalid("Cannot decode raster image.")}
    return try vectorize(image,widthMM:widthMM,threshold:threshold,maxPixels:256)
  }
  static func vectorize(_ image:CGImage,widthMM:Double,threshold:Double,maxPixels:Int) throws -> Layer {
    guard widthMM.isFinite,widthMM>0,widthMM<=10000,threshold.isFinite,threshold>0,threshold<1 else{throw CAMError.invalid("Invalid image width/threshold.")}
    let ratio=min(1,Double(maxPixels)/Double(max(image.width,image.height)))
    let w=max(1,Int(Double(image.width)*ratio)),h=max(1,Int(Double(image.height)*ratio))
    var pixels=[UInt8](repeating:255,count:w*h*4)
    let ok=pixels.withUnsafeMutableBytes {buf->Bool in
      guard let ctx=CGContext(data:buf.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return false}
      ctx.setFillColor(CGColor(gray:1,alpha:1));ctx.fill(CGRect(x:0,y:0,width:w,height:h));ctx.interpolationQuality = .none;ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h));return true
    };guard ok else{throw CAMError.invalid("Image renderer unavailable.")}
    // Bitmap row 0 is the top of the image; board coordinates are y-up.
    let mm=widthMM/Double(w);var runs:[Contour]=[]
    for y in 0..<h {
      var x=0
      func dark(_ col:Int)->Bool{let i=(y*w+col)*4;return (Double(pixels[i])+Double(pixels[i+1])+Double(pixels[i+2]))/765 < threshold}
      while x<w {if !dark(x){x+=1;continue};let start=x;while x<w && dark(x){x+=1};runs.append(Bounds(minX:Double(start)*mm,minY:Double(h-1-y)*mm,maxX:Double(x)*mm,maxY:Double(h-y)*mm).polygon)}
    }
    return Layer(name:"Raster artwork",kind:.geometry,contours:try Geometry.boolean(runs),notes:["Threshold vectorization at \(w)×\(h) pixels. Pixel size \(number(mm,4)) mm; review fine details."])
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
    var l=try vectorize(image,widthMM:size.width/72*25.4,threshold:0.5,maxPixels:256);l.name="PDF page 1";l.notes.append("Rasterized first page at media-box scale; not lossless PDF vector import.");return l
  }
  public static func filmPDF(_ layer:Layer,margin:Double=2,negative:Bool=false) throws -> Data {
    guard !layer.contours.isEmpty,layer.contours.allSatisfy(\.closed),margin.isFinite,margin>=0 else{throw CAMError.invalid("Film export needs closed geometry.")}
    let b=layer.bounds.expanded(max(margin,layer.minimumExportMargin ?? 0));let factor=72/25.4
    let data=NSMutableData();guard let consumer=CGDataConsumer(data:data),let ctx=CGContext(consumer:consumer,mediaBox:nil,nil) else{throw CAMError.invalid("PDF writer unavailable.")}
    var media=CGRect(x:0,y:0,width:b.width*factor,height:b.height*factor)
    let box=Data(bytes:&media,count:MemoryLayout<CGRect>.size)
    ctx.beginPDFPage([kCGPDFContextMediaBox:box] as CFDictionary)
    ctx.setFillColor(CGColor(gray:negative ? 0:1,alpha:1));ctx.fill(media)
    ctx.scaleBy(x:factor,y:factor);ctx.translateBy(x:-b.minX,y:-b.minY);ctx.setFillColor(CGColor(gray:negative ? 1:0,alpha:1))
    for c in layer.contours {guard let p=c.points.first else{continue};ctx.move(to:CGPoint(x:p.x,y:p.y));for q in c.points.dropFirst(){ctx.addLine(to:CGPoint(x:q.x,y:q.y))};ctx.closePath()};ctx.drawPath(using:.fill);ctx.endPDFPage();ctx.closePDF();return data as Data
  }
}
