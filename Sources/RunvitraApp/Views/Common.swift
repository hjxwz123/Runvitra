import AppKit
import Charts
import SwiftUI
import RunvitraCore
import UniformTypeIdentifiers

// MARK: - 指标显示

/// 预先格式化好的单元格内容，避免表格滚动时重复计算。
struct MetricDisplay: Equatable {
    var text: String
    var status: MeasurementStatus
    /// 0...1，用于热度底色；没有值时为 0。
    var heat: Double
    var help: String
    var accessibility: String

    static let empty = MetricDisplay(text: "", status: .measured, heat: 0, help: "", accessibility: "")

    static func make<V>(_ title: String, _ m: Measured<V>, partialMissing: Int = 0, heat: Double = 0, format: (V) -> String) -> MetricDisplay {
        if let v = m.value {
            let text = format(v) + (partialMissing > 0 ? "*" : "")
            let note = partialMissing > 0 ? "（另有 \(partialMissing) 个子进程无法读取，未计入）" : ""
            return MetricDisplay(text: text, status: .measured, heat: min(1, max(0, heat)), help: "\(title)：\(format(v))\(note)", accessibility: "\(title) \(format(v))\(note)")
        }
        let s = m.status
        return MetricDisplay(text: s.shortLabel, status: s, heat: 0, help: "\(title)：\(s.explanation)", accessibility: "\(title)：\(s.explanation)")
    }

    static func make<V: AdditiveArithmetic & Equatable>(_ title: String, _ sum: MeasuredSum<V>, heat: Double = 0, format: (V) -> String) -> MetricDisplay {
        make(title, sum.total, partialMissing: sum.isPartial ? sum.missingCount : 0, heat: heat, format: format)
    }
}

/// 「端口」列的显示内容。没有监听端口时是空白（悬停提示写明「没有正在监听的端口」），
/// 与「无权限」「等待采样」区分开。
struct PortsDisplay: Equatable {
    var ports: ProcessPorts?
    var status: MeasurementStatus
    /// 应用组里读不到端口的成员数。
    var missing: Int

    static let empty = PortsDisplay(ports: ProcessPorts.empty, status: .measured, missing: 0)

    init(ports: ProcessPorts?, status: MeasurementStatus, missing: Int) {
        self.ports = ports
        self.status = status
        self.missing = missing
    }

    init(_ m: Measured<ProcessPorts>, missing: Int = 0) {
        self.init(ports: m.value, status: m.status, missing: missing)
    }

    var help: String {
        guard let ports else { return "端口：\(status.explanation)" }
        var text = "端口\n" + ports.detail
        if missing > 0 { text += "\n另有 \(missing) 个成员进程属于其他用户，无法读取，未计入" }
        return text
    }

    var accessibility: String {
        guard let ports else { return "端口：\(status.shortLabel)" }
        return ports.isEmpty ? "没有监听端口" : "监听端口 \(ports.summary)"
    }

    var copyText: String { ports?.summary ?? "" }
}

struct PortsCell: View {
    let display: PortsDisplay

    var body: some View {
        content
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(display.help)
            .accessibilityLabel(display.accessibility)
    }

    private var content: Text {
        guard let ports = display.ports else {
            return Text(display.status.shortLabel).font(.caption).foregroundStyle(.secondary)
        }
        var text = Text("")
        var first = true
        for transport in ListeningPort.Transport.allCases {
            let list = ports.ports(transport)
            guard !list.isEmpty else { continue }
            if !first { text = text + Text("  ") }
            first = false
            text = text
                + Text(transport.label + " ").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                + Text(list.map { String($0) }.joined(separator: ", ")).monospacedDigit()
        }
        if display.missing > 0 && !first { text = text + Text("*").foregroundStyle(.secondary) }
        return text
    }
}

struct MetricCell: View {
    let metric: MetricDisplay
    var heatEnabled = true
    /// 用量条的颜色（与侧栏和图表里这类指标的颜色一致）。
    var tint: Color = Theme.cpu

    var body: some View {
        Text(metric.text)
            .font(metric.status == .measured ? Font.body.monospacedDigit() : Font.caption)
            .foregroundStyle(metric.status == .measured ? Color.primary : Color.secondary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.horizontal, 4)
            .background(alignment: .trailing) {
                // 数据条：从右往左按用量占比铺一条浅色底，比整格着色安静，也不会盖住数字。
                if heatEnabled && metric.heat > 0.01 {
                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(tint.opacity(0.10 + metric.heat * 0.22))
                            .frame(width: max(4, geo.size.width * metric.heat))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                    }
                    .padding(.vertical, 1)
                }
            }
            .help(metric.help)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(metric.accessibility)
    }
}

// MARK: - 图标

@MainActor
final class IconCache {
    static let shared = IconCache()
    private var cache: [String: NSImage] = [:]

    /// 应用包内的辅助进程显示所属应用的图标；其他可执行文件显示通用图标。
    func icon(forPath path: String?) -> NSImage {
        let key = path ?? ""
        if let cached = cache[key] { return cached }
        let image: NSImage
        if let path, !path.isEmpty {
            image = NSWorkspace.shared.icon(forFile: BundlePath.outermostAppBundle(of: path) ?? path)
        } else {
            image = NSWorkspace.shared.icon(for: .unixExecutable)
        }
        if cache.count > 2000 { cache.removeAll() }
        cache[key] = image
        return image
    }
}

struct FileIcon: View {
    let path: String?
    var size: CGFloat = 16

    var body: some View {
        Image(nsImage: IconCache.shared.icon(forPath: path))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

// MARK: - 窗口

/// 取得承载当前视图的 NSWindow。
struct WindowAccessor: NSViewRepresentable {
    let onWindow: @MainActor (NSWindow) -> Void

    final class ProbeView: NSView {
        var onWindow: (@MainActor (NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { onWindow?(window) }
        }
    }

    func makeNSView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: ProbeView, context: Context) {
        nsView.onWindow = onWindow
        if let window = nsView.window { onWindow(window) }
    }
}

// MARK: - 提示条

struct ToastView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let toast = model.toast {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(toast.isError ? Color.orange : Color.green)
                Text(toast.text)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    model.toast = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("关闭提示")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: 560)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.1)))
            .padding(.bottom, 34)
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - 统计网格

struct StatItem: Identifiable {
    let id = UUID()
    let title: String
    let value: String
    var note: String? = nil
    var isUnavailable = false
}

/// 性能页下方的紧凑统计网格（小字，不用大卡片）。
struct StatGrid: View {
    let items: [StatItem]
    var columns = 3
    /// 放在圆角分组容器里（性能页）。
    var card = false

    var body: some View {
        if card {
            grid
                .padding(14)
                .background(Theme.groupFill, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
        } else {
            grid
        }
    }

    private var grid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 120), spacing: 16, alignment: .topLeading), count: columns), alignment: .leading, spacing: 10) {
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(item.value)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(item.isUnavailable ? Color.secondary : Color.primary)
                        .textSelection(.enabled)
                    if let note = item.note {
                        Text(note)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
                .help(item.note ?? "")
            }
        }
    }
}

extension StatItem {
    static func measured<V>(_ title: String, _ m: Measured<V>, note: String? = nil, format: (V) -> String) -> StatItem {
        if let v = m.value { return StatItem(title: title, value: format(v), note: note) }
        return StatItem(title: title, value: m.status.shortLabel, note: note ?? m.status.explanation, isUnavailable: true)
    }
}

// MARK: - 折线图

struct ChartSeries: Identifiable {
    let id: String
    let name: String
    let color: Color
    let values: [Double?]
}

struct ChartPoint: Identifiable {
    let id: Int
    let x: Double
    let y: Double
}

/// 最近 N 次采样的折线图。横轴为「距现在的秒数」。
struct UsageChart: View {
    let series: [ChartSeries]
    let interval: TimeInterval
    /// 固定纵轴上限（百分比用 100）；nil 时按数据自动取整。
    var yMax: Double?
    var capacity = PerformanceStore.capacity
    var accessibilityTitle: String
    let format: (Double) -> String

    private var domainMax: Double {
        if let yMax { return yMax }
        let m = series.flatMap { $0.values.compactMap { $0 } }.max() ?? 0
        return Self.niceCeiling(m)
    }

    private var xMin: Double { -Double(capacity - 1) * interval }

    static func niceCeiling(_ value: Double) -> Double {
        guard value > 0 else { return 1 }
        let exponent = pow(10, floor(log10(value)))
        for step in [1.0, 2.0, 2.5, 5.0, 10.0] where step * exponent >= value {
            return step * exponent
        }
        return 10 * exponent
    }

    static func points(_ values: [Double?], interval: TimeInterval) -> [ChartPoint] {
        let n = values.count
        return values.enumerated().compactMap { i, v in
            guard let v else { return nil }
            return ChartPoint(id: i, x: -Double(n - 1 - i) * interval, y: v)
        }
    }

    var body: some View {
        if series.count == 1, let only = series.first {
            decorate(Chart(Self.points(only.values, interval: interval)) { p in
                AreaMark(x: .value("时间", p.x), y: .value(only.name, p.y))
                    .foregroundStyle(only.color.opacity(0.18))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("时间", p.x), y: .value(only.name, p.y))
                    .foregroundStyle(only.color)
                    .lineStyle(StrokeStyle(lineWidth: 1.3))
                    .interpolationMethod(.monotone)
            })
        } else {
            decorate(Chart {
                ForEach(series) { s in
                    ForEach(Self.points(s.values, interval: interval)) { p in
                        LineMark(
                            x: .value("时间", p.x),
                            y: .value("数值", p.y),
                            series: .value("系列", s.name)
                        )
                        .foregroundStyle(s.color)
                        .lineStyle(StrokeStyle(lineWidth: 1.3))
                        .interpolationMethod(.monotone)
                    }
                }
            })
        }
    }

    private func decorate<C: View>(_ chart: C) -> some View {
        chart
            .chartXScale(domain: xMin...0)
            .chartYScale(domain: 0...domainMax)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text(v == 0 ? "现在" : "\(Int(-v)) 秒前")
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text(format(v))
                        }
                    }
                }
            }
            .chartLegend(.hidden)
            .accessibilityLabel(accessibilityTitle)
            .accessibilityValue(series.map { s in
                "\(s.name) " + (s.values.last.flatMap { $0 }.map(format) ?? "无数据")
            }.joined(separator: "，"))
    }
}

/// 侧栏里的迷你折线（无坐标轴），只作视觉提示，辅助功能读取旁边的文字。
struct Sparkline: View {
    let values: [Double?]
    let color: Color
    var yMax: Double?
    var capacity = PerformanceStore.capacity

    var body: some View {
        let points = UsageChart.points(values, interval: 1)
        let top = yMax ?? UsageChart.niceCeiling(points.map(\.y).max() ?? 0)
        Chart(points) { p in
            AreaMark(x: .value("t", p.x), y: .value("v", p.y))
                .foregroundStyle(color.opacity(0.2))
            LineMark(x: .value("t", p.x), y: .value("v", p.y))
                .foregroundStyle(color)
                .lineStyle(StrokeStyle(lineWidth: 1))
        }
        .chartXScale(domain: -Double(capacity - 1)...0)
        .chartYScale(domain: 0...top)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .accessibilityHidden(true)
    }
}

struct LegendDot: View {
    let color: Color
    let title: String

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// 页面底部的说明 / 状态栏。
struct FooterBar<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 14) {
            content
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
    }
}

extension View {
    /// 页面顶部一行说明（小字）。
    func pageNote(_ text: String) -> some View {
        VStack(spacing: 0) {
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            Divider()
            self
        }
    }
}

enum DateText {
    static let dateTime: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .medium
        return f
    }()

    static func string(_ date: Date) -> String { dateTime.string(from: date) }
}

// MARK: - 表格排序

/// 表格列的排序标识：只记录「按哪个键、什么方向」，真正的排序由 RunvitraCore 完成。
///
/// 不能用「返回常量的计算属性」的 key path 当列标识：release 优化会把函数体相同的 getter
/// 合并成一个，不同列的 key path 因而相等（曾导致字典字面量出现重复键而在启动时崩溃）。
struct ColumnSort<Row>: SortComparator, Hashable {
    var key: ProcessSortKey
    var order: SortOrder

    init(_ key: ProcessSortKey, order: SortOrder = .forward) {
        self.key = key
        self.order = order
    }

    func compare(_ lhs: Row, _ rhs: Row) -> ComparisonResult { .orderedSame }

    var processSort: ProcessSort { ProcessSort(key: key, ascending: order == .forward) }

    static func == (a: ColumnSort, b: ColumnSort) -> Bool { a.key == b.key && a.order == b.order }
    func hash(into h: inout Hasher) {
        h.combine(key)
        h.combine(order == .forward)
    }
}

extension ColumnSort: @unchecked Sendable {}
