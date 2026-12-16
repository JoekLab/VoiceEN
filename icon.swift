import AppKit
let dir = URL(fileURLWithPath:"work/voice/VoiceEN.iconset")
try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
for n in [16,32,128,256,512] {
 for s in [1,2] {
    let p=n*s
    let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:p,pixelsHigh:p,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    let gc=NSGraphicsContext(bitmapImageRep:bitmap)!
    NSGraphicsContext.current=gc
    gc.cgContext.scaleBy(x:CGFloat(p)/1024,y:CGFloat(p)/1024)
    let bounds=NSRect(x:68,y:68,width:888,height:888)
    let path=NSBezierPath(roundedRect:bounds,xRadius:211,yRadius:211)
    NSGradient(starting:NSColor(srgbRed:0.14,green:0.23,blue:0.42,alpha:1),ending:NSColor(srgbRed:0.035,green:0.062,blue:0.143,alpha:1))!.draw(in:path,angle:-75)
    NSColor(srgbRed:0.37,green:0.92,blue:0.76,alpha:1).setFill()
    for (i,h) in [106.0,237.0,174.0,314.0,160.0,98.0].enumerated(){
        NSBezierPath(roundedRect:NSRect(x:237+CGFloat(i)*103,y:626-h/2,width:49,height:h),xRadius:24,yRadius:24).fill()
    }
    let t="EN" as NSString
    let attrs:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:246,weight:.heavy),.foregroundColor:NSColor.white,.kern:7.0]
    t.draw(at:NSPoint(x:(1024-t.size(withAttributes:attrs).width)/2,y:175),withAttributes:attrs)
    NSGraphicsContext.current=nil
    let suffix=s==2 ? "@2x" : ""
    try bitmap.representation(using:.png,properties:[:])!.write(to:dir.appendingPathComponent("icon_\(n)x\(n)\(suffix).png"))
 }
}
