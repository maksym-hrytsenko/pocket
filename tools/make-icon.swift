// Renders the Pocket app icon (honeycomb on a honey gradient) as a 1024x1024 PNG.
// Usage: swift tools/make-icon.swift App/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png
import AppKit

let output = CommandLine.arguments.dropFirst().first ?? "AppIcon.png"
let size: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

// Background: warm honey gradient (icons must be opaque, iOS applies the mask).
let colors = [NSColor(red: 1.00, green: 0.78, blue: 0.20, alpha: 1).cgColor,
              NSColor(red: 0.93, green: 0.49, blue: 0.05, alpha: 1).cgColor] as CFArray
let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size), end: CGPoint(x: size, y: 0), options: [])

func hexagon(center: CGPoint, radius: CGFloat) -> CGPath {
    let path = CGMutablePath()
    for i in 0..<6 {
        let angle = CGFloat(i) * .pi / 3 + .pi / 6
        let point = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
        i == 0 ? path.move(to: point) : path.addLine(to: point)
    }
    path.closeSubpath()
    return path
}

// Seven cells: one center + six around it; the center one is "filled with honey".
let r: CGFloat = 150
let step = r * sqrt(3) + 26
let center = CGPoint(x: size / 2, y: size / 2)
var cells = [center]
for i in 0..<6 {
    let angle = CGFloat(i) * .pi / 3
    cells.append(CGPoint(x: center.x + step * cos(angle), y: center.y + step * sin(angle)))
}
for (index, cell) in cells.enumerated() {
    let path = hexagon(center: cell, radius: r)
    ctx.addPath(path)
    if index == 0 {
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillPath()
    } else {
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.22).cgColor)
        ctx.fillPath()
        ctx.addPath(path)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.9).cgColor)
        ctx.setLineWidth(22)
        ctx.strokePath()
    }
}

NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
print("Wrote \(output)")
