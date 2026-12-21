import AppKit

let srcURL = URL(fileURLWithPath: CommandLine.arguments[1])
let dstURL = URL(fileURLWithPath: CommandLine.arguments[2])

guard let src = NSImage(contentsOf: srcURL),
      let cgSrc = src.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fputs("failed to load source image\n", stderr); exit(1)
}

// Tight crop of the "戦刃 ALESTE" banner, above the red control box
let cropRect = CGRect(x: 92, y: 120, width: 656, height: 222)
guard let logoCG = cgSrc.cropping(to: cropRect) else {
    fputs("failed to crop logo\n", stderr); exit(1)
}

let size: CGFloat = 1024
let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
)!
NSGraphicsContext.saveGraphicsState()
let ctx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = ctx
let cg = ctx.cgContext

let iconRect = CGRect(x: 92, y: 92, width: size - 184, height: size - 184)
let path = NSBezierPath(roundedRect: iconRect, xRadius: 185, yRadius: 185)

cg.saveGState()
cg.setShadow(offset: CGSize(width: 0, height: -18), blur: 36, color: NSColor(white: 0, alpha: 0.45).cgColor)
NSColor(calibratedRed: 0.01, green: 0.12, blue: 0.30, alpha: 1.0).setFill()
path.fill()
cg.restoreGState()

cg.saveGState()
path.addClip()

// Base gradient matching the sky inside the logo banner
let grad = NSGradient(colors: [
    NSColor(calibratedRed: 0.01, green: 0.11, blue: 0.28, alpha: 1.0),
    NSColor(calibratedRed: 0.03, green: 0.29, blue: 0.59, alpha: 1.0),
    NSColor(calibratedRed: 0.02, green: 0.19, blue: 0.45, alpha: 1.0),
    NSColor(calibratedRed: 0.01, green: 0.09, blue: 0.22, alpha: 1.0),
])!
grad.draw(in: iconRect, angle: -90)

// Draw the logo banner centered, slightly inset inside a clean masked band with feathered alpha edges
let drawW = iconRect.width * 1.00
let drawH = drawW * (CGFloat(logoCG.height) / CGFloat(logoCG.width))
let drawRect = CGRect(x: iconRect.midX - drawW / 2, y: iconRect.midY - drawH / 2 + 12, width: drawW, height: drawH)

// Render logo to temp image with vertical alpha feather so it dissolves seamlessly into the squircle sky
let bandRep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
)!
let bandCtx = NSGraphicsContext(bitmapImageRep: bandRep)!
NSGraphicsContext.current = bandCtx
let bcg = bandCtx.cgContext
bcg.draw(logoCG, in: drawRect)

// Feather top and bottom with destination-in gradient mask
bcg.setBlendMode(.destinationIn)
let maskColors = [
    NSColor(white: 1, alpha: 0.0).cgColor,
    NSColor(white: 1, alpha: 1.0).cgColor,
    NSColor(white: 1, alpha: 1.0).cgColor,
    NSColor(white: 1, alpha: 0.0).cgColor,
] as CFArray
let maskLocs: [CGFloat] = [0.0, 0.16, 0.84, 1.0]
let maskGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: maskColors, locations: maskLocs)!
bcg.drawLinearGradient(
    maskGrad,
    start: CGPoint(x: 0, y: drawRect.minY),
    end: CGPoint(x: 0, y: drawRect.maxY),
    options: []
)

NSGraphicsContext.current = ctx
cg.draw(bandRep.cgImage!, in: CGRect(x: 0, y: 0, width: size, height: size))

// Crisp glossy inner rim
let rim = NSBezierPath(roundedRect: iconRect.insetBy(dx: 2, dy: 2), xRadius: 183, yRadius: 183)
rim.lineWidth = 4
NSColor(white: 1.0, alpha: 0.24).setStroke()
rim.stroke()
cg.restoreGState()

NSGraphicsContext.restoreGraphicsState()

let png = rep.representation(using: .png, properties: [:])!
try png.write(to: dstURL)
print("Wrote feathered icon:", dstURL.path, png.count, "bytes")
