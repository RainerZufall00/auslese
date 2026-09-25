// Erzeugt das App-Icon (hell, dunkel, getönt) mit CoreGraphics.
// Aufruf: swift Tools/make-app-icon.swift App/Resources/Assets.xcassets/AppIcon.appiconset

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024.0
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, alpha])!
}

struct Style { var top: UInt32; var bottom: UInt32; var glyph: CGColor; var lines: CGColor; var glow: CGColor? }

func render(_ style: Style, to path: String) {
    let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    // Hintergrund: sanfter Verlauf (CG-Koordinaten: y wächst nach oben)
    let gradient = CGGradient(colorsSpace: space, colors: [color(style.top), color(style.bottom)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size), end: CGPoint(x: 0, y: 0), options: [])

    let center = CGPoint(x: size / 2, y: 548)   // Horizont
    let radius = 176.0

    if let glow = style.glow {
        let g = CGGradient(colorsSpace: space, colors: [glow, glow.copy(alpha: 0)!] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius * 2.4, options: [.drawsBeforeStartLocation])
    }

    // Sonne: Halbkreis über dem Horizont
    ctx.setFillColor(style.glyph)
    ctx.move(to: CGPoint(x: center.x - radius, y: center.y))
    ctx.addArc(center: center, radius: radius, startAngle: .pi, endAngle: 0, clockwise: true)
    ctx.closePath()
    ctx.fillPath()

    // Strahlen
    ctx.setStrokeColor(style.glyph)
    ctx.setLineCap(.round)
    ctx.setLineWidth(44)
    for angle in [150.0, 115.0, 90.0, 65.0, 30.0] {
        let a = angle * .pi / 180
        let inner = radius + 58, outer = radius + 128
        ctx.move(to: CGPoint(x: center.x + cos(a) * inner, y: center.y + sin(a) * inner))
        ctx.addLine(to: CGPoint(x: center.x + cos(a) * outer, y: center.y + sin(a) * outer))
    }
    ctx.strokePath()

    // Horizont
    ctx.setLineWidth(40)
    ctx.move(to: CGPoint(x: 212, y: center.y - 20)); ctx.addLine(to: CGPoint(x: size - 212, y: center.y - 20))
    ctx.strokePath()

    // Drei ruhige „Zeilen“ – das Briefing
    ctx.setStrokeColor(style.lines)
    ctx.setLineWidth(30)
    for (i, width) in [460.0, 380.0, 280.0].enumerated() {
        let y = center.y - 124 - Double(i) * 76
        ctx.move(to: CGPoint(x: size / 2 - width / 2, y: y)); ctx.addLine(to: CGPoint(x: size / 2 + width / 2, y: y))
    }
    ctx.strokePath()

    let image = ctx.makeImage()!
    let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}

let out = CommandLine.arguments[1]
render(Style(top: 0x2F6B8F, bottom: 0x6FA8C8, glyph: color(0xFFFFFF), lines: color(0xFFFFFF, 0.55), glow: color(0xFFE9B8, 0.35)), to: "\(out)/AppIcon.png")
render(Style(top: 0x0E1B24, bottom: 0x1B3342, glyph: color(0x9FCBE3), lines: color(0x9FCBE3, 0.45), glow: color(0x9FCBE3, 0.18)), to: "\(out)/AppIcon-Dark.png")
render(Style(top: 0x000000, bottom: 0x000000, glyph: color(0xFFFFFF), lines: color(0xFFFFFF, 0.55), glow: nil), to: "\(out)/AppIcon-Tinted.png")
