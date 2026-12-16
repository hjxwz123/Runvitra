import AppKit
import RunvitraCore

/// Dock 图标实时显示（对应活动监视器「显示 › Dock 图标」）。用 AppKit 直接绘制，
/// 每次采样后刷新；选择「应用图标」时恢复普通图标。
@MainActor
final class DockTileController {
    private var view: DockTileView?
    private var showing = false
    private var appliedIcon: AppIconChoice?

    func update(model: AppModel, refreshIcon: Bool = false) {
        let mode = model.settings.dockIconMode
        let tile = NSApp.dockTile
        guard mode != .appIcon else {
            if showing {
                tile.contentView = nil
                tile.badgeLabel = nil
                showing = false
                appliedIcon = nil
            }
            let choice = model.settings.appIcon
            if refreshIcon || appliedIcon != choice {
                NSApp.applicationIconImage = choice == .wave ? nil : choice.load()
                appliedIcon = choice
                tile.display()
            }
            return
        }
        let v = view ?? DockTileView(frame: NSRect(origin: .zero, size: tile.size))
        view = v
        v.content = DockTileView.Content.make(mode: mode, performance: model.performance)
        if !showing {
            tile.contentView = v
            showing = true
        }
        v.needsDisplay = true
        tile.display()
    }
}

final class DockTileView: NSView {
    struct Content {
        enum Kind { case bars, area, twoLines }
        var kind: Kind
        /// 0...1 的值。bars：每个逻辑核心一个值；area：一条曲线；twoLines：两条曲线。
        var primary: [Double]
        var secondary: [Double]
        var caption: String
        var primaryColor: NSColor
        var secondaryColor: NSColor

        static let empty = Content(kind: .area, primary: [], secondary: [], caption: "", primaryColor: .systemGreen, secondaryColor: .systemRed)

        @MainActor
        static func make(mode: DockIconMode, performance: PerformanceStore) -> Content {
            let s = performance.system
            func normalized(_ values: [Double?], max top: Double?) -> [Double] {
                let v = values.map { $0 ?? 0 }
                let m = top ?? Swift.max(1, v.max() ?? 1)
                return v.map { Swift.min(1, Swift.max(0, $0 / m)) }
            }
            switch mode {
            case .appIcon:
                return .empty
            case .cpuUsage:
                let cores = s.perCore.map { $0.busy }
                return Content(kind: .bars, primary: cores, secondary: [], caption: s.cpu.value.map { Format.percent($0.busy * 100, digits: 0) } ?? "", primaryColor: .systemGreen, secondaryColor: .systemRed)
            case .cpuHistory:
                return Content(kind: .area, primary: normalized(performance.cpu.values, max: 100), secondary: normalized(performance.cpuSystem.values, max: 100), caption: s.cpu.value.map { Format.percent($0.busy * 100, digits: 0) } ?? "", primaryColor: .systemGreen, secondaryColor: .systemRed)
            case .memory:
                return Content(kind: .area, primary: normalized(performance.memory.values, max: 100), secondary: [], caption: s.memory.value.map { Format.percent($0.usedFraction * 100, digits: 0) } ?? "", primaryColor: .systemPurple, secondaryColor: .clear)
            case .network:
                let top = Swift.max(1, (performance.netReceiveTotal.values + performance.netSendTotal.values).compactMap { $0 }.max() ?? 1)
                return Content(kind: .twoLines, primary: normalized(performance.netReceiveTotal.values, max: top), secondary: normalized(performance.netSendTotal.values, max: top), caption: s.totalReceiveRate.value.map { "↓" + Format.bitRate($0) } ?? "", primaryColor: .systemBlue, secondaryColor: .systemRed)
            case .disk:
                let top = Swift.max(1, (performance.diskReadTotal.values + performance.diskWriteTotal.values).compactMap { $0 }.max() ?? 1)
                return Content(kind: .twoLines, primary: normalized(performance.diskReadTotal.values, max: top), secondary: normalized(performance.diskWriteTotal.values, max: top), caption: s.totalDiskReadRate.value.map { L("读") + Format.byteRate($0) } ?? "", primaryColor: .systemBlue, secondaryColor: .systemRed)
            }
        }
    }

    var content: Content = .empty

    override func draw(_ dirtyRect: NSRect) {
        let bounds = self.bounds.insetBy(dx: bounds.width * 0.08, dy: bounds.height * 0.08)
        let radius = bounds.width * 0.2
        let background = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        NSColor(calibratedWhite: 0.1, alpha: 1).setFill()
        background.fill()
        NSColor(calibratedWhite: 1, alpha: 0.12).setStroke()
        background.lineWidth = 2
        background.stroke()

        NSGraphicsContext.saveGraphicsState()
        background.addClip()
        let plot = bounds.insetBy(dx: bounds.width * 0.1, dy: bounds.height * 0.1)
        let chart = NSRect(x: plot.minX, y: plot.minY + plot.height * 0.22, width: plot.width, height: plot.height * 0.78)

        // 网格
        NSColor(calibratedWhite: 1, alpha: 0.08).setStroke()
        let grid = NSBezierPath()
        for i in 1..<4 {
            let y = chart.minY + chart.height * CGFloat(i) / 4
            grid.move(to: NSPoint(x: chart.minX, y: y))
            grid.line(to: NSPoint(x: chart.maxX, y: y))
        }
        grid.lineWidth = 1
        grid.stroke()

        switch content.kind {
        case .bars:
            drawBars(content.primary, in: chart)
        case .area:
            drawArea(content.primary, in: chart, color: content.primaryColor, fill: true)
            if !content.secondary.isEmpty { drawArea(content.secondary, in: chart, color: content.secondaryColor, fill: true) }
        case .twoLines:
            drawArea(content.primary, in: chart, color: content.primaryColor, fill: false)
            drawArea(content.secondary, in: chart, color: content.secondaryColor, fill: false)
        }

        if !content.caption.isEmpty {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: bounds.height * 0.15, weight: .semibold),
                .foregroundColor: NSColor.white,
            ]
            let text = NSAttributedString(string: content.caption, attributes: attributes)
            let size = text.size()
            text.draw(at: NSPoint(x: plot.midX - size.width / 2, y: plot.minY - size.height * 0.1))
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawBars(_ values: [Double], in rect: NSRect) {
        guard !values.isEmpty else { return }
        let gap: CGFloat = values.count > 12 ? 1 : 2
        let width = (rect.width - gap * CGFloat(values.count - 1)) / CGFloat(values.count)
        for (i, v) in values.enumerated() {
            let x = rect.minX + CGFloat(i) * (width + gap)
            let h = max(1, rect.height * CGFloat(v))
            let bar = NSRect(x: x, y: rect.minY, width: width, height: h)
            (v > 0.85 ? NSColor.systemRed : (v > 0.5 ? NSColor.systemYellow : NSColor.systemGreen)).setFill()
            NSBezierPath(roundedRect: bar, xRadius: min(2, width / 3), yRadius: min(2, width / 3)).fill()
        }
    }

    private func drawArea(_ values: [Double], in rect: NSRect, color: NSColor, fill: Bool) {
        guard values.count > 1 else { return }
        let step = rect.width / CGFloat(PerformanceStore.capacity - 1)
        let start = rect.maxX - step * CGFloat(values.count - 1)
        let line = NSBezierPath()
        for (i, v) in values.enumerated() {
            let p = NSPoint(x: start + CGFloat(i) * step, y: rect.minY + rect.height * CGFloat(v))
            if i == 0 { line.move(to: p) } else { line.line(to: p) }
        }
        if fill, let area = line.copy() as? NSBezierPath {
            area.line(to: NSPoint(x: rect.maxX, y: rect.minY))
            area.line(to: NSPoint(x: start, y: rect.minY))
            area.close()
            color.withAlphaComponent(0.35).setFill()
            area.fill()
        }
        color.setStroke()
        line.lineWidth = 2.5
        line.lineJoinStyle = .round
        line.stroke()
    }
}
