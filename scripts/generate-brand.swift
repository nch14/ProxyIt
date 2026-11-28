import AppKit
import CoreGraphics
import Foundation

// The same paths produce the SVG masters, PNGs, menu-bar PDF, and all .icns sizes.
enum Segment {
    case move(CGFloat, CGFloat), line(CGFloat, CGFloat)
    case curve(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)
    case close

    func add(to path: CGMutablePath) {
        switch self {
        case let .move(x, y): path.move(to: CGPoint(x: x, y: y))
        case let .line(x, y): path.addLine(to: CGPoint(x: x, y: y))
        case let .curve(x1, y1, x2, y2, x, y):
            path.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: x1, y: y1), control2: CGPoint(x: x2, y: y2))
        case .close: path.closeSubpath()
        }
    }

    var svg: String {
        func n(_ value: CGFloat) -> String { String(Int(value)) }
        switch self {
        case let .move(x, y): return "M\(n(x)) \(n(y))"
        case let .line(x, y): return "L\(n(x)) \(n(y))"
        case let .curve(x1, y1, x2, y2, x, y): return "C\(n(x1)) \(n(y1)) \(n(x2)) \(n(y2)) \(n(x)) \(n(y))"
        case .close: return "Z"
        }
    }
}

// Two asymmetric floating forms. No letters, arrows, or networking pictograms.
let upper: [Segment] = [
    .move(306, 622), .curve(251, 585, 249, 515, 286, 462), .line(460, 288),
    .curve(504, 244, 575, 242, 621, 283), .curve(664, 324, 662, 380, 617, 429),
    .line(434, 609), .curve(393, 651, 345, 654, 306, 622), .close
]
let lower: [Segment] = [
    .move(480, 754), .curve(441, 723, 439, 670, 475, 630), .line(633, 465),
    .curve(666, 430, 716, 427, 753, 456), .curve(791, 487, 794, 536, 760, 574),
    .line(598, 746), .curve(563, 786, 518, 786, 480, 754), .close
]

func color(_ rgb: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}

func drawMark(_ context: CGContext, monochrome: Bool = false) {
    for (segments, top, bottom) in [(upper, color(0xC0FFE9), color(0x45DDB4)),
                                    (lower, color(0xBBD9FF), color(0x7E8FF1))] {
        let path = CGMutablePath()
        segments.forEach { $0.add(to: path) }
        context.addPath(path)
        if monochrome {
            context.setFillColor(color(0))
            context.fillPath()
        } else {
            context.saveGState()
            context.clip()
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [top, bottom] as CFArray, locations: [0, 1])!
            context.drawLinearGradient(gradient, start: CGPoint(x: 350, y: 260), end: CGPoint(x: 620, y: 760), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            context.restoreGState()
        }
    }
}

func drawIcon(_ context: CGContext) {
    let bounds = CGRect(x: 96, y: 80, width: 832, height: 832)
    let plate = CGPath(roundedRect: bounds, cornerWidth: 184, cornerHeight: 184, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: color(0x030A19, alpha: 0.28))
    context.setFillColor(color(0x101B30))
    context.addPath(plate)
    context.fillPath()
    context.restoreGState()
    context.saveGState()
    context.addPath(plate)
    context.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                              colors: [color(0x2A4162), color(0x101C33), color(0x0C1425)] as CFArray,
                              locations: [0, 0.55, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 150, y: 80), end: CGPoint(x: 800, y: 912), options: [])
    context.restoreGState()
    let inset = CGPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 182.5, cornerHeight: 182.5, transform: nil)
    context.addPath(inset)
    context.setStrokeColor(color(0xFFFFFF, alpha: 0.13))
    context.setLineWidth(3)
    context.strokePath()
    drawMark(context)
}

func png(size: Int, drawing: (CGContext) -> Void) throws -> Data {
    guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw NSError(domain: "ProxyItBrand", code: 1, userInfo: [NSLocalizedDescriptionKey: "Cannot create image context"])
    }
    context.translateBy(x: 0, y: CGFloat(size))
    context.scaleBy(x: CGFloat(size) / 1024, y: -CGFloat(size) / 1024)
    drawing(context)
    guard let image = context.makeImage(), let result = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        throw NSError(domain: "ProxyItBrand", code: 2, userInfo: [NSLocalizedDescriptionKey: "Cannot encode PNG"])
    }
    return result
}

let root = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? FileManager.default.currentDirectoryPath)
let brand = root.appendingPathComponent("Resources/Brand")
let assets = root.appendingPathComponent("Sources/ProxyIt/Assets")
let iconset = root.appendingPathComponent(".build/brand/AppIcon.iconset")
for directory in [brand, assets, iconset] {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
}

let upperSVG = upper.map(\.svg).joined(separator: " ")
let lowerSVG = lower.map(\.svg).joined(separator: " ")
func paths(primary: String, accent: String) -> String {
    """
    <g>
      <path d="\(upperSVG)" fill="\(primary)"/>
      <path d="\(lowerSVG)" fill="\(accent)"/>
    </g>
    """
}
let svg = """
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" role="img" aria-labelledby="title desc">
  <title id="title">ProxyIt</title>
  <desc id="desc">Two floating mint and periwinkle forms on a dark indigo macOS app tile.</desc>
  <defs>
    <linearGradient id="plate" x1="0" y1="0" x2="1" y2="1">
      <stop stop-color="#2A4162"/><stop offset=".55" stop-color="#101C33"/><stop offset="1" stop-color="#0C1425"/>
    </linearGradient>
    <linearGradient id="mint" gradientUnits="userSpaceOnUse" x1="350" y1="260" x2="620" y2="760">
      <stop stop-color="#C0FFE9"/><stop offset="1" stop-color="#45DDB4"/>
    </linearGradient>
    <linearGradient id="periwinkle" gradientUnits="userSpaceOnUse" x1="350" y1="260" x2="620" y2="760">
      <stop stop-color="#BBD9FF"/><stop offset="1" stop-color="#7E8FF1"/>
    </linearGradient>
    <filter id="shadow" x="-20%" y="-20%" width="140%" height="150%">
      <feDropShadow dx="0" dy="14" stdDeviation="15" flood-color="#030A19" flood-opacity=".28"/>
    </filter>
  </defs>
  <rect x="96" y="80" width="832" height="832" rx="184" fill="url(#plate)" filter="url(#shadow)"/>
  <rect x="97.5" y="81.5" width="829" height="829" rx="182.5" fill="none" stroke="#FFF" stroke-opacity=".13" stroke-width="3"/>
  \(paths(primary: "url(#mint)", accent: "url(#periwinkle)"))
</svg>
"""
try Data(svg.utf8).write(to: brand.appendingPathComponent("logo.svg"))
let markSVG = """
<svg xmlns="http://www.w3.org/2000/svg" viewBox="220 220 580 580" role="img" aria-label="ProxyIt">
  \(paths(primary: "currentColor", accent: "currentColor"))
</svg>
"""
try Data(markSVG.utf8).write(to: brand.appendingPathComponent("mark.svg"))
try png(size: 1024, drawing: drawIcon).write(to: brand.appendingPathComponent("AppIcon-1024.png"))
try png(size: 256, drawing: drawIcon).write(to: assets.appendingPathComponent("AppIcon.png"))

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let filename = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        let data = try png(size: points * scale, drawing: drawIcon)
        try data.write(to: iconset.appendingPathComponent(filename))
    }
}

// A true vector PDF is used as a template image: macOS supplies the light/dark ink.
let pdf = NSMutableData()
var mediaBox = CGRect(x: 0, y: 0, width: 18, height: 18)
guard let consumer = CGDataConsumer(data: pdf as CFMutableData), let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
    fatalError("Cannot create menu-bar PDF")
}
context.beginPDFPage(nil)
context.translateBy(x: 0, y: 18)
context.scaleBy(x: 1, y: -1)
let scale: CGFloat = 16 / 580
context.translateBy(x: 1, y: 1)
context.scaleBy(x: scale, y: scale)
context.translateBy(x: -220, y: -220)
drawMark(context, monochrome: true)
context.endPDFPage()
context.closePDF()
try (pdf as Data).write(to: assets.appendingPathComponent("MenuBarIcon.pdf"))
print("Generated SVG masters, app PNGs, 10 icon sizes, and menu-bar PDF.")
