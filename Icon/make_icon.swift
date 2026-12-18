// Desenha o ícone do Mosaico e grava os PNGs de um .iconset.
// Uso: swift make_icon.swift <pasta.iconset>
import AppKit

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px) / 1024
    func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: x * s, y: y * s, width: w * s, height: h * s)
    }
    // Base: quadrado arredondado no padrão dos ícones do macOS.
    let base = NSBezierPath(roundedRect: r(100, 100, 824, 824), xRadius: 186 * s, yRadius: 186 * s)
    NSGradient(colors: [NSColor(red: 0.07, green: 0.08, blue: 0.13, alpha: 1),
                        NSColor(red: 0.16, green: 0.18, blue: 0.28, alpha: 1)])!.draw(in: base, angle: 90)
    // Três janelas: uma grande à esquerda e duas empilhadas à direita.
    let tiles: [(CGRect, NSColor, NSColor)] = [
        (r(196, 196, 340, 632), NSColor(red: 0.30, green: 0.62, blue: 1.00, alpha: 1), NSColor(red: 0.16, green: 0.42, blue: 0.96, alpha: 1)),
        (r(560, 524, 268, 304), NSColor(red: 0.62, green: 0.52, blue: 1.00, alpha: 1), NSColor(red: 0.45, green: 0.33, blue: 0.95, alpha: 1)),
        (r(560, 196, 268, 304), NSColor(red: 0.36, green: 0.86, blue: 0.78, alpha: 1), NSColor(red: 0.13, green: 0.68, blue: 0.66, alpha: 1)),
    ]
    for (rect, top, bottom) in tiles {
        let p = NSBezierPath(roundedRect: rect, xRadius: 44 * s, yRadius: 44 * s)
        NSGradient(colors: [bottom, top])!.draw(in: p, angle: 90)
    }
    // A alça da divisória, entre a janela grande e as outras.
    NSColor(white: 1, alpha: 0.85).setFill()
    NSBezierPath(roundedRect: r(542, 462, 12, 100), xRadius: 6 * s, yRadius: 6 * s).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let dir = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                   ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try render(px).write(to: dir.appendingPathComponent("icon_\(name).png"))
}
