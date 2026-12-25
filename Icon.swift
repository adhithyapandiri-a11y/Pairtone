import Cocoa
let icon = NSImage(size:NSSize(width:1024,height:1024))
icon.lockFocus()
let face = NSBezierPath(roundedRect:NSRect(x:82,y:82,width:860,height:860),xRadius:193,yRadius:193)
NSGradient(starting:NSColor(srgbRed:0.16,green:0.25,blue:0.30,alpha:1),ending:NSColor(srgbRed:0.035,green:0.06,blue:0.09,alpha:1))!.draw(in:face,angle:-75)
for (i,h) in [148,328,526,292,456,320,148].enumerated(){
    let x=212+i*91
    (i<3 ? NSColor.white:NSColor(srgbRed:0.45,green:0.94,blue:0.80,alpha:1)).setFill()
    NSBezierPath(roundedRect:NSRect(x:x,y:512-h/2,width:54,height:h),xRadius:27,yRadius:27).fill()
}
icon.unlockFocus()
let rep = NSBitmapImageRep(data:icon.tiffRepresentation!)!
try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
