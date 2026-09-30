// Erzeugt das App-Icon (hell, dunkel, getönt) mit CoreGraphics.
// Motiv: eine Traube, aus der einzelne goldene Beeren ausgelesen sind – wie bei einer Wein-Auslese.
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

func gradient(_ hexes: [UInt32]) -> CGGradient {
    let locations = hexes.indices.map { CGFloat($0) / CGFloat(max(hexes.count - 1, 1)) }
    return CGGradient(colorsSpace: space, colors: hexes.map { color($0) } as CFArray, locations: locations)!
}

struct Style {
    var background: [UInt32]
    var berry: [UInt32]
    var gold: [UInt32]
    var stem: CGColor
    var leaf: CGColor
    var vein: CGColor
    var shine: Bool
}

/// Beere mit Verlauf, Lichtpunkt oben links.
func drawBerry(_ ctx: CGContext, center c: CGPoint, radius r: CGFloat, colors: [UInt32], shine: Bool) {
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
    ctx.clip()
    let light = CGPoint(x: c.x - r * 0.35, y: c.y + r * 0.4)
    ctx.drawRadialGradient(gradient(colors), startCenter: light, startRadius: 0, endCenter: c, endRadius: r * 1.25, options: [.drawsAfterEndLocation])
    if shine {
        ctx.setFillColor(color(0xFFFFFF, 0.55))
        ctx.addEllipse(in: CGRect(x: light.x - r * 0.16, y: light.y - r * 0.1, width: r * 0.3, height: r * 0.22))
        ctx.fillPath()
    }
    ctx.restoreGState()
}

/// Blatt als Linse zwischen zwei Punkten.
func leafPath(from a: CGPoint, to b: CGPoint, bulge: CGFloat) -> CGPath {
    let path = CGMutablePath()
    let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
    let normal = CGPoint(x: -(b.y - a.y), y: b.x - a.x)
    path.move(to: a)
    path.addQuadCurve(to: b, control: CGPoint(x: mid.x + normal.x * bulge, y: mid.y + normal.y * bulge))
    path.addQuadCurve(to: a, control: CGPoint(x: mid.x - normal.x * bulge, y: mid.y - normal.y * bulge))
    return path
}

func render(_ style: Style, to path: String) {
    let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    // Hintergrund: diagonaler Verlauf (CG-Koordinaten: y wächst nach oben)
    ctx.drawLinearGradient(gradient(style.background), start: CGPoint(x: 0, y: size), end: CGPoint(x: size, y: 0), options: [])

    let radius = 70.0, dx = 132.0, dy = 114.0, top = 616.0

    // Stiel und Blatt
    ctx.setStrokeColor(style.stem)
    ctx.setLineWidth(28)
    ctx.setLineCap(.round)
    ctx.move(to: CGPoint(x: 512, y: top + 40))
    ctx.addQuadCurve(to: CGPoint(x: 548, y: 820), control: CGPoint(x: 506, y: 770))
    ctx.strokePath()
    let leafFrom = CGPoint(x: 528, y: 752), leafTo = CGPoint(x: 740, y: 812)
    ctx.addPath(leafPath(from: leafFrom, to: leafTo, bulge: 0.3))
    ctx.setFillColor(style.leaf)
    ctx.fillPath()
    ctx.setStrokeColor(style.vein)
    ctx.setLineWidth(8)
    ctx.move(to: leafFrom)
    ctx.addQuadCurve(to: leafTo, control: CGPoint(x: 640, y: 792))
    ctx.strokePath()

    // Die Traube: 4-3-2-1 Beeren, drei davon golden – das Ausgelesene
    let selected: Set<[Int]> = [[0, 2], [1, 0], [2, 1]]
    for (row, count) in [4, 3, 2, 1].enumerated() {
        for i in 0..<count {
            let center = CGPoint(x: 512 + (Double(i) - Double(count - 1) / 2) * dx, y: top - Double(row) * dy)
            let isGold = selected.contains([row, i])
            drawBerry(ctx, center: center, radius: radius, colors: isGold ? style.gold : style.berry, shine: style.shine && isGold)
        }
    }

    let image = ctx.makeImage()!
    let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}

let out = CommandLine.arguments[1]
render(Style(background: [0x6B1D45, 0x3E0F2C], berry: [0x9A4A77, 0x6E2A55], gold: [0xFFF1B8, 0xF2C14E, 0xC98A1B],
             stem: color(0xE9C98A), leaf: color(0x8DB36A), vein: color(0x3E0F2C, 0.35), shine: true), to: "\(out)/AppIcon.png")
render(Style(background: [0x1E0B18, 0x120710], berry: [0x5A2A48, 0x3D1932], gold: [0xFFE9A8, 0xE8B443, 0xB47A14],
             stem: color(0xC8A870), leaf: color(0x5F7F45), vein: color(0x120710, 0.35), shine: true), to: "\(out)/AppIcon-Dark.png")
render(Style(background: [0x000000, 0x000000], berry: [0x555555, 0x444444], gold: [0xFFFFFF, 0xFFFFFF],
             stem: color(0xBBBBBB), leaf: color(0x888888), vein: color(0x000000, 0.35), shine: false), to: "\(out)/AppIcon-Tinted.png")
