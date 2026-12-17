// Dessine l'icône de Lucarne (une lucarne éclairée sur un toit, la nuit) dans App/Assets.xcassets.
// Usage : swift scripts/make-icon.swift
import AppKit

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let folder = root.appendingPathComponent("App/Assets.xcassets/AppIcon.appiconset")

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil)!
}

/// Dessin sur une grille de 1024 points (repère AppKit : origine en bas à gauche).
func draw(in ctx: CGContext) {
    // Gabarit des icônes macOS : un carré arrondi de 824 points, centré, avec une ombre légère.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0x000000, 0.35))
    ctx.addPath(shape)
    ctx.setFillColor(color(0x1B2747))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()

    // Ciel de nuit.
    ctx.drawLinearGradient(gradient([color(0x16213F), color(0x2F4C7E)]),
                           start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 380), options: [])

    // Étoiles.
    for (x, y, r) in [(250.0, 800.0, 7.0), (380, 860, 4.5), (690, 830, 6), (800, 740, 4), (560, 880, 3.5), (205, 660, 3.5)] {
        ctx.setFillColor(color(0xFFF6D8, 0.9))
        ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }

    // Toit : un grand pan incliné, en ardoise.
    let roof = CGMutablePath()
    roof.move(to: CGPoint(x: 60, y: 540))
    roof.addLine(to: CGPoint(x: 1000, y: 300))
    roof.addLine(to: CGPoint(x: 1000, y: 60))
    roof.addLine(to: CGPoint(x: 60, y: 60))
    roof.closeSubpath()
    ctx.addPath(roof)
    ctx.saveGState()
    ctx.clip()
    ctx.drawLinearGradient(gradient([color(0x45516B), color(0x262E40)]),
                           start: CGPoint(x: 300, y: 540), end: CGPoint(x: 700, y: 100), options: [])
    // Rangées d'ardoises.
    ctx.setStrokeColor(color(0x000000, 0.18))
    ctx.setLineWidth(6)
    for offset in stride(from: 0.0, through: 600, by: 70) {
        ctx.move(to: CGPoint(x: 60, y: 540 - offset))
        ctx.addLine(to: CGPoint(x: 1000, y: 300 - offset))
    }
    ctx.strokePath()
    ctx.restoreGState()

    // Lucarne : petite façade à fronton, posée sur le toit.
    let dormer = CGMutablePath()
    dormer.move(to: CGPoint(x: 330, y: 300))
    dormer.addLine(to: CGPoint(x: 330, y: 560))
    dormer.addLine(to: CGPoint(x: 490, y: 700))
    dormer.addLine(to: CGPoint(x: 650, y: 560))
    dormer.addLine(to: CGPoint(x: 650, y: 300))
    dormer.closeSubpath()
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 8, height: -10), blur: 18, color: color(0x000000, 0.35))
    ctx.addPath(dormer)
    ctx.setFillColor(color(0xE9E2D3))
    ctx.fillPath()
    ctx.restoreGState()

    // Petit toit de la lucarne.
    let cap = CGMutablePath()
    cap.move(to: CGPoint(x: 300, y: 548))
    cap.addLine(to: CGPoint(x: 490, y: 718))
    cap.addLine(to: CGPoint(x: 680, y: 548))
    ctx.addPath(cap)
    ctx.setStrokeColor(color(0x1F2636))
    ctx.setLineWidth(34)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()

    // Fenêtre éclairée, avec halo.
    let window = CGRect(x: 395, y: 340, width: 190, height: 220)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 70, color: color(0xFFC452, 0.85))
    let pane = CGPath(roundedRect: window, cornerWidth: 18, cornerHeight: 18, transform: nil)
    ctx.addPath(pane)
    ctx.setFillColor(color(0xFFC452))
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(pane)
    ctx.clip()
    ctx.drawLinearGradient(gradient([color(0xFFE29A), color(0xFFAE3B)]),
                           start: CGPoint(x: 490, y: 560), end: CGPoint(x: 490, y: 340), options: [])
    ctx.restoreGState()
    // Croisillons.
    ctx.setStrokeColor(color(0x6B4A1E, 0.85))
    ctx.setLineWidth(14)
    ctx.setLineCap(.butt)
    ctx.move(to: CGPoint(x: window.midX, y: window.minY))
    ctx.addLine(to: CGPoint(x: window.midX, y: window.maxY))
    ctx.move(to: CGPoint(x: window.minX, y: window.midY + 10))
    ctx.addLine(to: CGPoint(x: window.maxX, y: window.midY + 10))
    ctx.strokePath()
    ctx.addPath(pane)
    ctx.setStrokeColor(color(0x1F2636))
    ctx.setLineWidth(16)
    ctx.strokePath()

    ctx.restoreGState()
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        draw(in: ctx)
        let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try! rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}
print("Icône écrite dans \(folder.path)")
