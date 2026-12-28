import AppKit

// Finder displays the two image representations in points.
let destination=URL(fileURLWithPath:CommandLine.arguments[1])
for scale in [1,2] {
    let size=NSSize(width:600,height:330)
    let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:600*scale,pixelsHigh:330*scale,
        bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,
        bytesPerRow:0,bitsPerPixel:0)!
    bitmap.size=size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:bitmap)
    let ink=NSColor(srgbRed:0.045,green:0.18,blue:0.23,alpha:1)
    let teal=NSColor(srgbRed:0.03,green:0.46,blue:0.47,alpha:1)
    NSGradient(colors:[NSColor(srgbRed:0.79,green:0.95,blue:0.92,alpha:1),
                       NSColor(srgbRed:0.96,green:0.98,blue:0.99,alpha:1),
                       NSColor(srgbRed:0.84,green:0.92,blue:0.99,alpha:1)])!
        .draw(in:NSRect(origin:.zero,size:size),angle:155)
    func label(_ text:String,_ y:CGFloat,_ font:NSFont,_ color:NSColor){
        let attrs:[NSAttributedString.Key:Any]=[.font:font,.foregroundColor:color]
        let x=(size.width-text.size(withAttributes:attrs).width)*0.5
        text.draw(at:NSPoint(x:x,y:y),withAttributes:attrs)
    }
    label("Pairtone",252,.systemFont(ofSize:32,weight:.bold),ink)
    label("Drag Pairtone to Applications",221,.systemFont(ofSize:16,weight:.medium),ink)
    let path=NSBezierPath()
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    path.lineWidth=4
    path.move(to:NSPoint(x:268,y:142))
    path.line(to:NSPoint(x:332,y:142))
    path.move(to:NSPoint(x:319,y:155))
    path.line(to:NSPoint(x:332,y:142))
    path.line(to:NSPoint(x:319,y:129))
    teal.setStroke()
    path.stroke()
    NSGraphicsContext.restoreGraphicsState()
    let file=destination.appendingPathComponent(scale==1 ? "install.png":"install@2x.png")
    try bitmap.representation(using:.png,properties:[:])!.write(to:file)
}
