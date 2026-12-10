// 生成 TaskScope 的应用图标（.iconset）。在 macOS 上运行：
//   swift scripts/make-icon.swift build/AppIcon.iconset && iconutil -c icns build/AppIcon.iconset
// 图标完全由代码绘制，不依赖任何第三方素材。
import AppKit
import Foundation

let args = CommandLine.arguments
guard args.count > 1 else {
    FileHandle.standardError.write("usage: make-icon.swift <output.iconset>\n".data(using: .utf8)!)
    exit(1)
}
let output = URL(fileURLWithPath: args[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func render(size: Int) -> Data? {
    let s = CGFloat(size)
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    // macOS 图标网格：1024 画布中 824 的圆角方形，边距 100。
    let inset = s * 100 / 1024
    let body = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = body.width * 0.225
    let path = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // 阴影
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    ctx.addPath(path)
    ctx.setFillColor(NSColor(calibratedRed: 0.09, green: 0.10, blue: 0.12, alpha: 1).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // 背景渐变
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let colors = [
        NSColor(calibratedRed: 0.13, green: 0.15, blue: 0.18, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.06, green: 0.07, blue: 0.09, alpha: 1).cgColor,
    ] as CFArray
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: body.midX, y: body.maxY), end: CGPoint(x: body.midX, y: body.minY), options: [])

    // 网格线
    let plot = body.insetBy(dx: body.width * 0.14, dy: body.height * 0.2)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.07).cgColor)
    ctx.setLineWidth(max(1, s * 0.004))
    for i in 0...4 {
        let y = plot.minY + plot.height * CGFloat(i) / 4
        ctx.move(to: CGPoint(x: plot.minX, y: y))
        ctx.addLine(to: CGPoint(x: plot.maxX, y: y))
    }
    for i in 0...6 {
        let x = plot.minX + plot.width * CGFloat(i) / 6
        ctx.move(to: CGPoint(x: x, y: plot.minY))
        ctx.addLine(to: CGPoint(x: x, y: plot.maxY))
    }
    ctx.strokePath()

    // 折线（CPU 曲线）
    let samples: [CGFloat] = [0.18, 0.22, 0.2, 0.35, 0.3, 0.62, 0.55, 0.4, 0.46, 0.78, 0.7, 0.5, 0.56, 0.42, 0.48]
    let line = CGMutablePath()
    for (i, v) in samples.enumerated() {
        let p = CGPoint(x: plot.minX + plot.width * CGFloat(i) / CGFloat(samples.count - 1), y: plot.minY + plot.height * v)
        if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
    }
    let area = line.mutableCopy()!
    area.addLine(to: CGPoint(x: plot.maxX, y: plot.minY))
    area.addLine(to: CGPoint(x: plot.minX, y: plot.minY))
    area.closeSubpath()
    let accent = NSColor(calibratedRed: 0.27, green: 0.83, blue: 0.70, alpha: 1)
    ctx.addPath(area)
    ctx.setFillColor(accent.withAlphaComponent(0.16).cgColor)
    ctx.fillPath()
    ctx.addPath(line)
    ctx.setStrokeColor(accent.cgColor)
    ctx.setLineWidth(max(1.2, s * 0.018))
    ctx.setLineJoin(.round)
    ctx.setLineCap(.round)
    ctx.strokePath()
    ctx.restoreGState()

    // 细边框
    ctx.addPath(path)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.08).cgColor)
    ctx.setLineWidth(max(1, s * 0.003))
    ctx.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let sizes: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, size) in sizes {
    guard let data = render(size: size) else { exit(1) }
    try data.write(to: output.appendingPathComponent(name + ".png"))
}
print("wrote \(sizes.count) images to \(output.path)")
