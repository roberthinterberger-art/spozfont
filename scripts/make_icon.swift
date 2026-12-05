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
// Schrift für „Aa“: Source Serif 4 (SIL Open Font License), als Datei im 3. Argument.
// Laden: https://github.com/google/fonts/tree/main/ofl/sourceserif4 (SourceSerif4[opsz,wght].ttf)
// Keine Apple-Systemschrift verwenden (Lizenz).
let fontURL = URL(fileURLWithPath: CommandLine.arguments[3])
var regErr: Unmanaged<CFError>?
CTFontManagerRegisterFontsForURL(fontURL as CFURL, .process, &regErr)
let baseDesc = (CTFontManagerCreateFontDescriptorsFromURL(fontURL as CFURL) as! [CTFontDescriptor])[0]
let wght: UInt32 = 0x77676874, opsz: UInt32 = 0x6F70737A   // 'wght', 'opsz'
let axes: [NSNumber: NSNumber] = [NSNumber(value: wght): 900, NSNumber(value: opsz): 24]   // Black, kräftige Haarstriche
let varDesc = CTFontDescriptorCreateCopyWithAttributes(baseDesc, [kCTFontVariationAttribute: axes] as CFDictionary)
let font = CTFontCreateWithFontDescriptor(varDesc, 290, nil) as NSFont
let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.25); shadow.shadowOffset = NSSize(width: 0, height: -6); shadow.shadowBlurRadius = 12
let s = NSAttributedString(string: "Aa", attributes: [.font: font, .foregroundColor: NSColor.white, .shadow: shadow])
s.draw(at: NSPoint(x: 520, y: 625))
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
