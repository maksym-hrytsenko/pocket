// Renders the Pocket hub app icon: an iOS-folder-style square with mini icons of
// the embedded apps. Called by `tools/pocket.py icon`; do not edit the result by hand.
//
// Usage: swift tools/make-icon.swift <output.png> <tile>...
//   tile = "image=<path to a square PNG>"      the module's own app icon
//        | "symbol=<SF Symbol name>,<#RRGGBB>"  symbol on a tinted square
// Layout: 1 tile large in the middle, 2 tiles side by side, 3–9 tiles in a
// 3-column grid (rows centered vertically, empty cells stay empty).
import AppKit

let size = 1024
let canvas = CGFloat(size)
let arguments = Array(CommandLine.arguments.dropFirst())
guard let output = arguments.first else {
    FileHandle.standardError.write(Data("usage: make-icon.swift <output.png> <tile>...\n".utf8))
    exit(2)
}
let tiles = Array(arguments.dropFirst().prefix(9))

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
// Opaque bitmap: iOS app icons must not have an alpha channel.
let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
context.interpolationQuality = .high

func color(_ hex: String) -> CGColor {
    var value: UInt64 = 0
    Scanner(string: hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))).scanHexInt64(&value)
    return CGColor(colorSpace: colorSpace, components: [
        CGFloat((value >> 16) & 0xFF) / 255, CGFloat((value >> 8) & 0xFF) / 255, CGFloat(value & 0xFF) / 255, 1,
    ])!
}

func linearGradient(_ top: CGColor, _ bottom: CGColor, in rect: CGRect) {
    let gradient = CGGradient(colorsSpace: colorSpace, colors: [top, bottom] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: rect.midX, y: rect.maxY),
                               end: CGPoint(x: rect.midX, y: rect.minY), options: [])
}

func roundedRect(_ rect: CGRect) -> CGPath {
    let radius = rect.width * 0.225
    return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

// Folder backdrop: frosted slate, like an iOS folder over a dark wallpaper.
linearGradient(color("#727887"), color("#3B3F49"), in: CGRect(x: 0, y: 0, width: canvas, height: canvas))
let glow = CGGradient(colorsSpace: colorSpace,
                      colors: [CGColor(gray: 1, alpha: 0.16), CGColor(gray: 1, alpha: 0)] as CFArray,
                      locations: [0, 1])!
context.drawRadialGradient(glow, startCenter: CGPoint(x: canvas * 0.3, y: canvas * 0.95), startRadius: 0,
                           endCenter: CGPoint(x: canvas * 0.3, y: canvas * 0.95), endRadius: canvas * 0.8, options: [])

/// Tile frames in top-left-origin coordinates (converted when drawing).
func layout(count: Int) -> [CGRect] {
    switch count {
    case 0:
        return []
    case 1:
        let side = canvas * 0.54
        return [CGRect(x: (canvas - side) / 2, y: (canvas - side) / 2, width: side, height: side)]
    case 2:
        let side = canvas * 0.36, gap = canvas * 0.07
        let left = (canvas - 2 * side - gap) / 2, top = (canvas - side) / 2
        return [CGRect(x: left, y: top, width: side, height: side),
                CGRect(x: left + side + gap, y: top, width: side, height: side)]
    default:
        let margin = canvas * 0.15, gap = canvas * 0.05
        let side = (canvas - 2 * margin - 2 * gap) / 3
        let rows = (count + 2) / 3
        let top = (canvas - CGFloat(rows) * side - CGFloat(rows - 1) * gap) / 2
        return (0..<count).map { index in
            CGRect(x: margin + CGFloat(index % 3) * (side + gap),
                   y: top + CGFloat(index / 3) * (side + gap), width: side, height: side)
        }
    }
}

func loadImage(_ path: String) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(source, 0, nil)
}

func drawSymbol(_ name: String, tint: CGColor, in rect: CGRect) {
    // Tinted square with a slightly darker bottom, like the hub's symbol icons.
    linearGradient(tint, tint, in: rect)
    let shade = CGGradient(colorsSpace: colorSpace,
                           colors: [CGColor(gray: 1, alpha: 0.18), CGColor(gray: 0, alpha: 0.12)] as CFArray,
                           locations: [0, 1])!
    context.drawLinearGradient(shade, start: CGPoint(x: rect.midX, y: rect.maxY),
                               end: CGPoint(x: rect.midX, y: rect.minY), options: [])
    let configuration = NSImage.SymbolConfiguration(pointSize: rect.width * 0.48, weight: .semibold)
        .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
    guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(configuration),
        let image = symbol.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
    let scale = min(rect.width * 0.56 / CGFloat(image.width), rect.height * 0.56 / CGFloat(image.height))
    let width = CGFloat(image.width) * scale, height = CGFloat(image.height) * scale
    context.draw(image, in: CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height))
}

for (tile, frame) in zip(tiles, layout(count: tiles.count)) {
    // CoreGraphics has a bottom-left origin.
    let rect = CGRect(x: frame.minX, y: canvas - frame.maxY, width: frame.width, height: frame.height)
    let path = roundedRect(rect)

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -rect.width * 0.03), blur: rect.width * 0.08,
                      color: CGColor(gray: 0, alpha: 0.35))
    context.addPath(path)
    context.setFillColor(CGColor(gray: 0.2, alpha: 1))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(path)
    context.clip()
    if tile.hasPrefix("image="), let image = loadImage(String(tile.dropFirst("image=".count))) {
        context.draw(image, in: rect)
    } else if tile.hasPrefix("symbol=") {
        let parts = tile.dropFirst("symbol=".count).split(separator: ",", maxSplits: 1).map(String.init)
        drawSymbol(parts[0], tint: color(parts.count > 1 ? parts[1] : "#5856D6"), in: rect)
    } else {
        drawSymbol("app.dashed", tint: color("#8E8E93"), in: rect)
    }
    context.restoreGState()
}

let url = URL(fileURLWithPath: output)
try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
guard let image = context.makeImage(),
      let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { exit(1) }
CGImageDestinationAddImage(destination, image, nil)
exit(CGImageDestinationFinalize(destination) ? 0 : 1)
