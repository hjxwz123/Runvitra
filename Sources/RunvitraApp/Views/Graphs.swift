import SwiftUI
import RunvitraCore

// 折线图。用 Canvas 直接画路径和刻度文字：比 Swift Charts 轻得多（内存与 CPU），
// 也方便做成 Runvitra 自己的样式。

struct ChartSeries: Identifiable {
    let id: String
    let name: String
    let color: Color
    let values: [Double?]
}

enum GraphMath {
    static func niceCeiling(_ value: Double) -> Double {
        guard value > 0, value.isFinite else { return 1 }
        let exponent = pow(10, floor(log10(value)))
        for step in [1.0, 2.0, 2.5, 5.0, 10.0] where step * exponent >= value {
            return step * exponent
        }
        return 10 * exponent
    }

    /// 一条曲线的路径（nil 断开）。最新的点贴在右边缘。
    static func path(_ values: [Double?], in rect: CGRect, capacity: Int, top: Double) -> (line: Path, area: Path) {
        var line = Path()
        var area = Path()
        let n = values.count
        guard n > 0, top > 0 else { return (line, area) }
        let step = rect.width / CGFloat(max(1, capacity - 1))
        var runStart: CGPoint?
        var last: CGPoint?
        func closeRun() {
            if let s = runStart, let l = last {
                area.addLine(to: CGPoint(x: l.x, y: rect.maxY))
                area.addLine(to: CGPoint(x: s.x, y: rect.maxY))
                area.closeSubpath()
            }
            runStart = nil
            last = nil
        }
        for (i, v) in values.enumerated() {
            guard let v, v.isFinite else { closeRun(); continue }
            let x = rect.maxX - CGFloat(n - 1 - i) * step
            let y = rect.maxY - rect.height * CGFloat(min(1, max(0, v / top)))
            let p = CGPoint(x: x, y: y)
            if runStart == nil {
                line.move(to: p)
                area.move(to: CGPoint(x: x, y: rect.maxY))
                area.addLine(to: p)
                runStart = p
            } else {
                line.addLine(to: p)
                area.addLine(to: p)
            }
            last = p
        }
        closeRun()
        return (line, area)
    }
}

/// 最近 N 次采样的折线图：右侧纵轴刻度，底部「N 秒前」。
struct UsageChart: View {
    let series: [ChartSeries]
    let interval: TimeInterval
    /// 固定纵轴上限（百分比用 100）；nil 时按数据自动取整。
    var yMax: Double?
    var capacity = PerformanceStore.capacity
    var accessibilityTitle: String
    let format: (Double) -> String
    var showAxes = true

    private var top: Double {
        if let yMax { return yMax }
        return GraphMath.niceCeiling(series.flatMap { $0.values.compactMap { $0 } }.max() ?? 0)
    }

    var body: some View {
        let top = self.top
        Canvas { context, size in
            let right: CGFloat = showAxes ? 44 : 0
            let bottom: CGFloat = showAxes ? 15 : 0
            let plot = CGRect(x: 0, y: 4, width: max(1, size.width - right), height: max(1, size.height - bottom - 4))
            let grid = GraphicsContext.Shading.color(.primary.opacity(0.07))
            for f in [0.0, 0.5, 1.0] {
                var p = Path()
                let y = plot.maxY - plot.height * f
                p.move(to: CGPoint(x: plot.minX, y: y))
                p.addLine(to: CGPoint(x: plot.maxX, y: y))
                context.stroke(p, with: grid, style: StrokeStyle(lineWidth: 1, dash: f == 0 ? [] : [2, 3]))
                if showAxes {
                    context.draw(Text(format(top * f)).font(.system(size: 9.5)).foregroundStyle(.secondary),
                                 at: CGPoint(x: plot.maxX + 6, y: y), anchor: .leading)
                }
            }
            if showAxes {
                let span = Double(capacity - 1) * interval
                for f in [1.0 / 3, 2.0 / 3] {
                    let x = plot.minX + plot.width * f
                    var p = Path()
                    p.move(to: CGPoint(x: x, y: plot.minY))
                    p.addLine(to: CGPoint(x: x, y: plot.maxY))
                    context.stroke(p, with: grid, style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    let seconds = Int((span * (1 - f)).rounded())
                    context.draw(Text(L("\(seconds) 秒前")).font(.system(size: 9.5)).foregroundStyle(.secondary),
                                 at: CGPoint(x: x, y: plot.maxY + 3), anchor: .top)
                }
            }
            for (index, s) in series.enumerated() {
                let paths = GraphMath.path(s.values, in: plot, capacity: capacity, top: top)
                if index == 0 {
                    context.fill(paths.area, with: .linearGradient(
                        Gradient(colors: [s.color.opacity(0.24), s.color.opacity(0.02)]),
                        startPoint: CGPoint(x: 0, y: plot.minY), endPoint: CGPoint(x: 0, y: plot.maxY)))
                }
                context.stroke(paths.line, with: .color(s.color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(series.map { s in
            "\(s.name) " + (s.values.last.flatMap { $0 }.map(format) ?? L("无数据"))
        }.joined(separator: L("，")))
    }
}

/// 迷你折线（无坐标轴），只作视觉提示；辅助功能读取旁边的文字。
struct Sparkline: View {
    let values: [Double?]
    let color: Color
    var yMax: Double?
    var capacity = PerformanceStore.capacity
    var lineWidth: CGFloat = 1.2

    var body: some View {
        Canvas { context, size in
            let top = yMax ?? GraphMath.niceCeiling(values.compactMap { $0 }.max() ?? 0)
            let rect = CGRect(x: 0, y: 1, width: size.width, height: max(1, size.height - 1))
            let paths = GraphMath.path(Array(values.suffix(capacity)), in: rect, capacity: capacity, top: top)
            context.fill(paths.area, with: .linearGradient(
                Gradient(colors: [color.opacity(0.28), color.opacity(0.03)]),
                startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(paths.line, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

/// 表格里的逐进程 CPU 趋势（0...100，按整机容量换算）。
struct TrendCell: View {
    let values: [UInt8]
    var color: Color = Theme.cpu

    var body: some View {
        Canvas { context, size in
            guard values.count > 1 else { return }
            let peak = max(10, Double(values.max() ?? 0))
            let top = min(100, GraphMath.niceCeiling(peak))
            let rect = CGRect(x: 0, y: 2, width: size.width, height: size.height - 4)
            let paths = GraphMath.path(values.map { Double($0) }, in: rect, capacity: ProcessStore.trendCapacity, top: top)
            context.fill(paths.area, with: .color(color.opacity(0.16)))
            context.stroke(paths.line, with: .color(color.opacity(0.9)), style: StrokeStyle(lineWidth: 1, lineJoin: .round))
        }
        .frame(height: 16)
        .accessibilityHidden(true)
    }
}

struct LegendDot: View {
    let color: Color
    let title: String

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }
}
