import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let version = CommandLine.arguments[2]
let architecture = CommandLine.arguments.count > 3 ? CommandLine.arguments[3] : "arm64"
let appPath = CommandLine.arguments.count > 4 ? CommandLine.arguments[4] : ""
let platform = architecture == "arm64" ? "Apple Silicon" : architecture == "x86_64" ? "Intel" : architecture

let width: CGFloat = 720
let height: CGFloat = 460
let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: 1440, pixelsHigh: 920,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
)!
bitmap.size = NSSize(width: width, height: height)

let context = NSGraphicsContext(bitmapImageRep: bitmap)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context
context.imageInterpolation = .high

func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
    NSRect(x: x, y: height - y - h, width: w, height: h)
}

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
}

func text(_ value: String, x: CGFloat, y: CGFloat, w: CGFloat, size: CGFloat,
          weight: NSFont.Weight = .regular, tint: NSColor,
          alignment: NSTextAlignment = .left, monospaced: Bool = false) {
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = alignment
    let font = monospaced
        ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
        : NSFont.systemFont(ofSize: size, weight: weight)
    (value as NSString).draw(in: rect(x, y, w, size * 1.6), withAttributes: [
        .font: font,
        .foregroundColor: tint,
        .paragraphStyle: paragraph
    ])
}

func gradientText(_ value: String, x: CGFloat, y: CGFloat, size: CGFloat,
                  weight: NSFont.Weight = .semibold, colors: [NSColor]) {
    let font = NSFont.systemFont(ofSize: size, weight: weight)
    let attrStr = NSAttributedString(string: value, attributes: [.font: font, .foregroundColor: NSColor.white])
    let textSize = attrStr.size()
    let w = ceil(textSize.width)
    let h = ceil(textSize.height)

    let layerBitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(w) * 2, pixelsHigh: Int(h) * 2,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    layerBitmap.size = NSSize(width: w, height: h)

    let layerContext = NSGraphicsContext(bitmapImageRep: layerBitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = layerContext
    attrStr.draw(at: .zero)

    layerContext.cgContext.setBlendMode(.sourceIn)
    if let gradient = NSGradient(colors: colors) {
        gradient.draw(in: NSRect(x: 0, y: 0, width: w, height: h), angle: 0)
    }
    NSGraphicsContext.restoreGraphicsState()

    let renderedImage = NSImage(size: NSSize(width: w, height: h))
    renderedImage.addRepresentation(layerBitmap)
    renderedImage.draw(in: rect(x, y, w, h), from: .zero, operation: .sourceOver, fraction: 1.0)
}

func radialGlow(center: NSPoint, radius: CGFloat, innerColor: NSColor) {
    guard let ctx = NSGraphicsContext.current?.cgContext,
          let gradient = CGGradient(
              colorsSpace: CGColorSpaceCreateDeviceRGB(),
              colors: [
                  innerColor.cgColor,
                  innerColor.withAlphaComponent(innerColor.alphaComponent * 0.45).cgColor,
                  innerColor.withAlphaComponent(0).cgColor
              ] as CFArray,
              locations: [0.0, 0.48, 1.0]
          ) else { return }
    ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
}

let canvas = NSRect(x: 0, y: 0, width: width, height: height)
if let bgGradient = NSGradient(colorsAndLocations:
    (color(0.08, 0.14, 0.16), 0.00),
    (color(0.14, 0.28, 0.31), 0.28),
    (color(0.45, 0.62, 0.65), 0.56),
    (color(0.84, 0.90, 0.91), 0.82),
    (color(0.94, 0.96, 0.97), 1.00)
) {
    bgGradient.draw(in: canvas, angle: -28)
}

radialGlow(center: NSPoint(x: 180, y: height - 220), radius: 220, innerColor: color(0.14, 0.68, 0.66, 0.20))
radialGlow(center: NSPoint(x: 540, y: height - 220), radius: 240, innerColor: color(0.55, 0.86, 0.85, 0.24))

if let bottomFade = NSGradient(colorsAndLocations:
    (color(0.94, 0.96, 0.97, 0.00), 0.00),
    (color(0.94, 0.96, 0.97, 0.55), 0.45),
    (color(0.96, 0.97, 0.98, 0.90), 0.82),
    (color(0.97, 0.98, 0.99, 0.97), 1.00)
) {
    bottomFade.draw(in: rect(0, 255, width, 205), angle: -90)
}

let headerRect = rect(0, 0, width, 118)
if let headerGradient = NSGradient(colorsAndLocations:
    (color(0.06, 0.11, 0.13, 0.48), 0.00),
    (color(0.12, 0.22, 0.25, 0.28), 0.50),
    (color(0.95, 0.98, 0.99, 0.12), 1.00)
) {
    headerGradient.draw(in: headerRect, angle: 0)
}

if let dividerGradient = NSGradient(colorsAndLocations:
    (color(0.85, 0.96, 0.96, 0.18), 0.0),
    (color(0.85, 0.96, 0.96, 0.28), 0.5),
    (color(0.10, 0.20, 0.22, 0.08), 1.0)
) {
    dividerGradient.draw(in: rect(0, 118, width, 1), angle: 0)
}

let icnsFile = (appPath as NSString).appendingPathComponent("Contents/Resources/AppIcon.icns")
if let appIcon = NSImage(contentsOfFile: icnsFile) ?? Bundle(path: appPath)?.image(forResource: "AppIcon") {
    appIcon.draw(in: rect(38, 26, 66, 66), from: .zero, operation: .sourceOver, fraction: 1.0)
}

gradientText("iTor", x: 120, y: 28, size: 30, weight: .semibold, colors: [
    color(0.16, 0.78, 0.74), color(0.66, 0.92, 0.90), color(1.00, 1.00, 1.00)
])
gradientText("Native BitTorrent Client for macOS", x: 121, y: 71, size: 12.5, weight: .regular, colors: [
    color(0.32, 0.84, 0.80), color(0.75, 0.94, 0.93), color(1.00, 1.00, 1.00)
])

let indicatorColors = [color(0.14, 0.72, 0.68), color(0.26, 0.52, 0.68), color(0.22, 0.72, 0.46)]
for (index, dotColor) in indicatorColors.enumerated() {
    let dotX = 540 + CGFloat(index) * 14
    dotColor.withAlphaComponent(0.24).setFill()
    NSBezierPath(ovalIn: rect(dotX - 3, 52, 12, 12)).fill()
    dotColor.setFill()
    NSBezierPath(ovalIn: rect(dotX, 55, 6, 6)).fill()
}

let versionBadge = NSBezierPath(roundedRect: rect(596, 44, 84, 28), xRadius: 8, yRadius: 8)
color(1.0, 1.0, 1.0, 0.45).setFill()
versionBadge.fill()
color(0.12, 0.26, 0.28, 0.20).setStroke()
versionBadge.lineWidth = 1
versionBadge.stroke()
text("v" + version, x: 596, y: 50, w: 84, size: 12, weight: .semibold,
     tint: color(0.10, 0.22, 0.24), alignment: .center, monospaced: true)

for x in [CGFloat(104), CGFloat(464)] {
    let card = NSBezierPath(roundedRect: rect(x, 152, 152, 156), xRadius: 22, yRadius: 22)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(0.08, 0.16, 0.18, 0.16)
    shadow.shadowBlurRadius = 20
    shadow.shadowOffset = NSSize(width: 0, height: -6)
    shadow.set()
    color(0.95, 0.98, 0.98, 0.76).setFill()
    card.fill()
    NSGraphicsContext.restoreGraphicsState()
    color(1.0, 1.0, 1.0, 0.72).setStroke()
    card.lineWidth = 1
    card.stroke()
}

if let ctx = NSGraphicsContext.current?.cgContext {
    ctx.saveGState()
    let arrowY = height - 230
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 312, y: arrowY))
    arrow.line(to: NSPoint(x: 408, y: arrowY))
    arrow.move(to: NSPoint(x: 398, y: arrowY + 7.5))
    arrow.line(to: NSPoint(x: 408, y: arrowY))
    arrow.line(to: NSPoint(x: 398, y: arrowY - 7.5))
    color(0.14, 0.28, 0.30, 0.55).setStroke()
    arrow.lineWidth = 2.2
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.stroke()
    ctx.restoreGState()
}

text("Drag iTor into Applications", x: 40, y: 332, w: 640, size: 17,
     weight: .semibold, tint: color(0.10, 0.18, 0.20), alignment: .center)
text("Перетащите iTor в папку «Программы»", x: 40, y: 359, w: 640, size: 12,
     tint: color(0.28, 0.38, 0.40), alignment: .center)

color(0.12, 0.24, 0.26, 0.14).setFill()
rect(40, 396, 640, 1).fill()

text("Mamontov & iTG", x: 40, y: 408, w: 280, size: 10.5, tint: color(0.28, 0.38, 0.40), alignment: .left)
text("macOS 15+  ·  " + platform, x: 400, y: 408, w: 280, size: 10.5, tint: color(0.28, 0.38, 0.40), alignment: .right, monospaced: true)

NSGraphicsContext.restoreGraphicsState()
try bitmap.representation(using: .tiff, properties: [:])!.write(to: output)
