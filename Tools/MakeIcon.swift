import AppKit

// Renders a 1024x1024 app icon: rounded square, green gradient, white bolt.
let out = CommandLine.arguments[1]
let size: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

let inset: CGFloat = 100
let rect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let path = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)

let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
shadow.shadowOffset = NSSize(width: 0, height: -12)
shadow.shadowBlurRadius = 28
NSGraphicsContext.saveGraphicsState()
shadow.set()
NSColor.black.setFill()
path.fill()
NSGraphicsContext.restoreGraphicsState()

let gradient = NSGradient(colors: [
    NSColor(srgbRed: 0.10, green: 0.78, blue: 0.47, alpha: 1),
    NSColor(srgbRed: 0.02, green: 0.42, blue: 0.36, alpha: 1),
])!
gradient.draw(in: path, angle: -90)

let config = NSImage.SymbolConfiguration(pointSize: 470, weight: .bold)
    .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
if let bolt = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: nil)?
    .withSymbolConfiguration(config) {
    let s = bolt.size
    bolt.draw(in: NSRect(x: (size - s.width) / 2, y: (size - s.height) / 2, width: s.width, height: s.height))
}

NSGraphicsContext.restoreGraphicsState()
// Pack PNG chunks directly so headless builds don't need iconutil or an
// installed copy of the app. Each size has a distinct 1x and 2x ICNS tag.
func chunk(_ tag: String, _ payload: Data) -> Data {
    var length = UInt32(payload.count + 8).bigEndian
    return Data(tag.utf8) + withUnsafeBytes(of: &length) { Data($0) } + payload
}

let source = rep.cgImage!
let sizes = [(16, "icp4", "ic11"), (32, "icp5", "ic12"), (128, "ic07", "ic13"),
             (256, "ic08", "ic14"), (512, "ic09", "ic10")]
var images = Data()
for (points, regular, retina) in sizes {
    for (pixels, tag) in [(points, regular), (points * 2, retina)] {
        let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        let bitmap = NSBitmapImageRep(cgImage: context.makeImage()!)
        images.append(chunk(tag, bitmap.representation(using: .png, properties: [:])!))
    }
}
let icon = chunk("icns", images)
guard let reader = CGImageSourceCreateWithData(icon as CFData, nil),
      CGImageSourceGetCount(reader) == sizes.count * 2 else { fatalError("Invalid app icon") }
try icon.write(to: URL(fileURLWithPath: out))
