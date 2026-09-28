// Erzeugt das App-Icon „Lebendig“ (hell, dunkel, getönt) mit CoreGraphics.
// Aufruf: swift Tools/make-vivid-icon.swift App/Resources/Assets.xcassets/AppIcon-Vivid.appiconset

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024.0
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, alpha])!
}

struct Style {
    var background: [UInt32]
    var card: CGColor
    var headline: [UInt32]
    var lines: CGColor
    var spark: [UInt32]
    var shine: Bool
}

func roundedRect(_ rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func sparkPath(center: CGPoint, radius: CGFloat) -> CGPath {
    // Vierzackiger Funke mit eingezogenen Flanken
    let path = CGMutablePath()
    let inner = radius * 0.28
    for i in 0..<8 {
        let angle = Double(i) * .pi / 4 + .pi / 2
        let r = i.isMultiple(of: 2) ? radius : inner
        let point = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
        if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
    }
    path.closeSubpath()
    return path
}

func gradient(_ hexes: [UInt32]) -> CGGradient {
    let locations = hexes.indices.map { CGFloat($0) / CGFloat(max(hexes.count - 1, 1)) }
    return CGGradient(colorsSpace: space, colors: hexes.map { color($0) } as CFArray, locations: locations)!
}

func render(_ style: Style, to path: String) {
    let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    // Hintergrund: diagonaler Verlauf von oben links nach unten rechts (y wächst nach oben)
    ctx.drawLinearGradient(gradient(style.background), start: CGPoint(x: 0, y: size), end: CGPoint(x: size, y: 0), options: [])
    if style.shine {
        let glow = CGGradient(colorsSpace: space, colors: [color(0xFFFFFF, 0.35), color(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 260, y: 820), startRadius: 0, endCenter: CGPoint(x: 260, y: 820), endRadius: 560, options: [])
    }

    // Die Karte – leicht gedreht, mit weichem Schatten
    let card = CGRect(x: 250, y: 250, width: 500, height: 560)
    ctx.saveGState()
    ctx.translateBy(x: card.midX, y: card.midY)
    ctx.rotate(by: 7 * .pi / 180)
    ctx.translateBy(x: -card.midX, y: -card.midY)
    ctx.setShadow(offset: CGSize(width: 0, height: -24), blur: 60, color: color(0x3A0A4A, 0.35))
    ctx.setFillColor(style.card)
    ctx.addPath(roundedRect(card, radius: 72))
    ctx.fillPath()
    ctx.setShadow(offset: .zero, blur: 0, color: nil)

    // Schlagzeile als Verlaufsbalken, darunter ruhigere Zeilen
    let headline = CGRect(x: card.minX + 64, y: card.maxY - 170, width: card.width - 128, height: 70)
    ctx.saveGState()
    ctx.addPath(roundedRect(headline, radius: 35))
    ctx.clip()
    ctx.drawLinearGradient(gradient(style.headline), start: CGPoint(x: headline.minX, y: 0), end: CGPoint(x: headline.maxX, y: 0), options: [])
    ctx.restoreGState()
    ctx.setFillColor(style.lines)
    for (i, width) in [372.0, 300.0, 336.0, 220.0].enumerated() {
        let rect = CGRect(x: card.minX + 64, y: headline.minY - 78 - Double(i) * 70, width: width, height: 34)
        ctx.addPath(roundedRect(rect, radius: 17))
    }
    ctx.fillPath()
    ctx.restoreGState()

    // Der Funke: das Ausgelesene
    let sparkCenter = CGPoint(x: 752, y: 790)
    ctx.saveGState()
    ctx.addPath(sparkPath(center: sparkCenter, radius: 132))
    ctx.clip()
    ctx.drawLinearGradient(gradient(style.spark), start: CGPoint(x: sparkCenter.x, y: sparkCenter.y + 132), end: CGPoint(x: sparkCenter.x, y: sparkCenter.y - 132), options: [])
    ctx.restoreGState()
    ctx.addPath(sparkPath(center: CGPoint(x: 862, y: 640), radius: 52))
    ctx.setFillColor(color(style.spark.last!, 0.9))
    ctx.fillPath()

    let image = ctx.makeImage()!
    let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}

let out = CommandLine.arguments[1]
render(Style(background: [0xFF9A3C, 0xFF4F6E, 0x7B4DFF], card: color(0xFFFFFF), headline: [0xFF8A3D, 0xFF3D77],
             lines: color(0xE4DDEB), spark: [0xFFFFFF, 0xFFE58A], shine: true), to: "\(out)/AppIcon.png")
render(Style(background: [0x2A1433, 0x1B1030, 0x120B24], card: color(0x2C2238), headline: [0xFF8A3D, 0xFF3D77],
             lines: color(0x5A4B68), spark: [0xFFD27A, 0xFF7A59], shine: false), to: "\(out)/AppIcon-Dark.png")
render(Style(background: [0x000000, 0x000000], card: color(0x3A3A3A), headline: [0xFFFFFF, 0xFFFFFF],
             lines: color(0x8A8A8A), spark: [0xFFFFFF, 0xFFFFFF], shine: false), to: "\(out)/AppIcon-Tinted.png")
