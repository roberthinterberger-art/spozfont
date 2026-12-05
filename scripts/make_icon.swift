import AppKit
import CoreImage
let src = CIImage(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))!
let hue = src.applyingFilter("CIHueAdjust", parameters: [kCIInputAngleKey: 2.75])
let ctx = CIContext()
let cg = ctx.createCGImage(hue, from: src.extent)!
let size = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current!.cgContext.draw(cg, in: CGRect(x: 0, y: 0, width: size, height: size))
let font = NSFont(name: "NewYork-Bold", size: 220) ?? NSFont(name: "Georgia-Bold", size: 220)!
let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.25); shadow.shadowOffset = NSSize(width: 0, height: -6); shadow.shadowBlurRadius = 12
let s = NSAttributedString(string: "Aa", attributes: [.font: font, .foregroundColor: NSColor.white, .shadow: shadow])
s.draw(at: NSPoint(x: 560, y: 650))
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
