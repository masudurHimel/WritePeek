// Draws WritePeek's app icon, a white pen nib on a red-orange rounded square, as a
// 1024 px PNG at the path given. Used by make-icon.sh.
import AppKit

let side = 1024
guard CommandLine.arguments.count > 1,
      let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
      let context = NSGraphicsContext(bitmapImageRep: bitmap) else { fatalError("Give a path for the PNG") }
NSGraphicsContext.current = context

let square = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
NSGradient(starting: NSColor(srgbRed: 0.87, green: 0.33, blue: 0.19, alpha: 1), ending: NSColor(srgbRed: 0.72, green: 0.20, blue: 0.09, alpha: 1))?.draw(in: square, angle: -90)

// The nib on its 24-unit grid, y down.
let nib = NSBezierPath()
nib.move(to: NSPoint(x: 4, y: 20))
for point in [(7, 10), (14, 6), (18, 10), (14, 17)] { nib.line(to: NSPoint(x: point.0, y: point.1)) }
nib.close()
nib.move(to: NSPoint(x: 4, y: 20)); nib.line(to: NSPoint(x: 11, y: 13))
nib.move(to: NSPoint(x: 14, y: 6))
for point in [(16, 4), (20, 8), (18, 10)] { nib.line(to: NSPoint(x: point.0, y: point.1)) }
let scale: CGFloat = 27
nib.transform(using: AffineTransform(m11: scale, m12: 0, m21: 0, m22: -scale, tX: 512 - 12 * scale, tY: 512 + 12 * scale))
nib.lineWidth = 2 * scale
nib.lineJoinStyle = .round
nib.lineCapStyle = .round
NSColor.white.setStroke()
nib.stroke()

guard let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("No PNG") }
try png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
