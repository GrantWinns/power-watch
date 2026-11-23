import AppKit

// Renders the disk image window background (560 x 380 points) at 1x or 2x:
//   makedmgbg out.png [scale]
// Icon centers (set in package.sh): app (140, 150), Applications (420, 150), "How to open.txt" (280, 280).
let out = CommandLine.arguments[1]
let scale = CommandLine.arguments.count > 2 ? CGFloat(Double(CommandLine.arguments[2]) ?? 1) : 1
let W: CGFloat = 560, H: CGFloat = 380

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: W, height: H)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

// Background: soft light gradient with a hint of the app's green.
NSGradient(colors: [
    NSColor(srgbRed: 0.97, green: 0.98, blue: 0.97, alpha: 1),
    NSColor(srgbRed: 0.90, green: 0.95, blue: 0.92, alpha: 1),
])!.draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: -90)

// Flipped y helper: top-left coordinates like Finder.
func y(_ top: CGFloat) -> CGFloat { H - top }

// Arrow from the app icon to Applications.
let green = NSColor(srgbRed: 0.05, green: 0.60, blue: 0.42, alpha: 0.85)
green.setStroke()
green.setFill()
let shaft = NSBezierPath()
shaft.move(to: NSPoint(x: 222, y: y(150)))
shaft.line(to: NSPoint(x: 326, y: y(150)))
shaft.lineWidth = 6
shaft.lineCapStyle = .round
shaft.stroke()
let head = NSBezierPath()
head.move(to: NSPoint(x: 342, y: y(150)))
head.line(to: NSPoint(x: 322, y: y(136)))
head.line(to: NSPoint(x: 322, y: y(164)))
head.close()
head.fill()

func draw(_ text: String, top: CGFloat, size: CGFloat, weight: NSFont.Weight, color: NSColor) {
    let p = NSMutableParagraphStyle()
    p.alignment = .center
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: color,
        .paragraphStyle: p,
    ]
    let s = NSAttributedString(string: text, attributes: attrs)
    let h = s.size().height
    s.draw(in: NSRect(x: 0, y: y(top) - h, width: W, height: h))
}

draw("Drag Power Watch to Applications", top: 26, size: 17, weight: .semibold,
     color: NSColor(white: 0.15, alpha: 1))
draw("First start: read “How to open” below", top: 52, size: 12, weight: .regular,
     color: NSColor(white: 0.40, alpha: 1))

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
