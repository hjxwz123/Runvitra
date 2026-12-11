import AppKit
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
            let note = partialMissing > 0 ? L("（另有 \(partialMissing) 个子进程无法读取，未计入）") : ""
            return MetricDisplay(text: text, status: .measured, heat: min(1, max(0, heat)), help: L("\(title)：\(format(v))\(note)"), accessibility: "\(title) \(format(v))\(note)")
        }
        let s = m.status
        return MetricDisplay(text: s.shortLabel, status: s, heat: 0, help: L("\(title)：\(s.explanation)"), accessibility: L("\(title)：\(s.explanation)"))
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
        guard let ports else { return L("端口：\(status.explanation)") }
        var text = L("端口\n") + ports.detail
        if missing > 0 { text += L("\n另有 \(missing) 个成员进程属于其他用户，无法读取，未计入") }
        return text
    }

    var accessibility: String {
        guard let ports else { return L("端口：\(status.shortLabel)") }
        return ports.isEmpty ? L("没有监听端口") : L("监听端口 \(ports.summary)")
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
    /// 数据条颜色（与这类指标在图表里的颜色一致）。
    var tint: Color = Theme.cpu

    var body: some View {
        let measured = metric.status == .measured
        // 只有没有实测值的单元格才需要悬停说明：每个 .help 都会为单元格装一个提示，表格每次刷新都要重建。
        if measured {
            cell(measured: true)
        } else {
            cell(measured: false).help(metric.help)
        }
    }

    private func cell(measured: Bool) -> some View {
        Text(metric.text)
            .font(measured ? Font.system(size: 12.5).monospacedDigit() : Font.system(size: 11))
            .foregroundStyle(measured ? Color.primary : Color.secondary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.horizontal, 4)
            .background {
                // 数据条：从右往左按用量占比铺一条浅色底。
                if heatEnabled && metric.heat > 0.01 {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(tint.opacity(0.10 + metric.heat * 0.22))
                        .scaleEffect(x: max(0.04, metric.heat), y: 1, anchor: .trailing)
                        .padding(.vertical, 1)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(metric.accessibility)
    }
}

// MARK: - 图标

/// 图标缓存。NSWorkspace 返回的图标带有多种尺寸的表示，直接缓存很占内存；
/// 这里按显示尺寸画成小位图再缓存。不在 .app 包里的可执行文件共用一个通用图标。
@MainActor
final class IconCache {
    static let shared = IconCache()
    private var cache: [String: NSImage] = [:]

    /// 主窗口关闭时清空（后台运行时不需要图标）。
    func removeAll() { cache.removeAll() }

    func icon(forPath path: String?, size: CGFloat = 16) -> NSImage {
        let pixels = size <= 16 ? 32 : (size <= 24 ? 48 : 64)
        let bundle = path.flatMap { BundlePath.outermostAppBundle(of: $0) }
        let target = bundle ?? (path.map { ($0 as NSString).pathExtension.isEmpty ? nil : $0 } ?? nil)
        let key = "\(pixels):" + (target ?? "exec")
        if let cached = cache[key] { return cached }
        let source = target.map { NSWorkspace.shared.icon(forFile: $0) } ?? NSWorkspace.shared.icon(for: .unixExecutable)
        let image = Self.downscale(source, pixels: pixels, points: size)
        if cache.count > 600 { cache.removeAll(keepingCapacity: true) }
        cache[key] = image
        return image
    }

    private static func downscale(_ source: NSImage, pixels: Int, points: CGFloat) -> NSImage {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return source }
        rep.size = NSSize(width: points, height: points)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        source.draw(in: NSRect(x: 0, y: 0, width: points, height: points), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: NSSize(width: points, height: points))
        image.addRepresentation(rep)
        return image
    }
}

struct FileIcon: View {
    let path: String?
    var size: CGFloat = 16

    var body: some View {
        Image(nsImage: IconCache.shared.icon(forPath: path, size: size))
            .resizable()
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
                .accessibilityLabel(L("关闭提示"))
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
            grid.card(padding: 14)
        } else {
            grid
        }
    }

    private var grid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 120), spacing: 16, alignment: .topLeading), count: columns), alignment: .leading, spacing: 10) {
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Text(item.value)
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .foregroundStyle(item.isUnavailable ? Color.secondary : Color.primary)
                        .textSelection(.enabled)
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

/// 日期时间文字：按界面语言的区域格式化（界面语言可以和系统语言不同）。
enum DateText {
    nonisolated(unsafe) private static var cached: (language: AppLanguage, formatter: DateFormatter)?

    static func string(_ date: Date) -> String {
        let language = Localization.language
        if let cached, cached.language == language { return cached.formatter.string(from: date) }
        let f = DateFormatter()
        f.locale = Localization.locale
        f.dateStyle = .short
        f.timeStyle = .medium
        cached = (language, f)
        return f.string(from: date)
    }
}

// MARK: - 表格排序

/// 表格列的排序标识：只记录「按哪个键、什么方向」，真正的排序由 RunvitraCore 完成。
///
/// 不能用「返回常量的计算属性」的 key path 当列标识：release 优化会把函数体相同的 getter
/// 合并成一个，不同列的 key path 因而相等（曾导致字典字面量出现重复键而在启动时崩溃）。
struct ColumnSort<Row>: SortComparator, Hashable {
    var key: ProcessSortKey
    var order: SortOrder
    /// 两列共用一个排序键时（「趋势」按 CPU 排序）用来区分列，表头只在被点按的那一列显示排序箭头。
    var column = ""

    init(_ key: ProcessSortKey, order: SortOrder = .forward, column: String = "") {
        self.key = key
        self.order = order
        self.column = column
    }

    func compare(_ lhs: Row, _ rhs: Row) -> ComparisonResult { .orderedSame }

    var processSort: ProcessSort { ProcessSort(key: key, ascending: order == .forward) }

    static func == (a: ColumnSort, b: ColumnSort) -> Bool { a.key == b.key && a.order == b.order && a.column == b.column }
    func hash(into h: inout Hasher) {
        h.combine(key)
        h.combine(order == .forward)
        h.combine(column)
    }
}

extension ColumnSort: @unchecked Sendable {}

// MARK: - 电池图标

/// 自绘的电池图标：按实际电量填充，按电量和充电状态着色。充电时左侧带闪电，接着电源但没有充电时带插头
/// （标记放在电池外面，电量多少都看得清）。
struct BatteryGlyph: View {
    let battery: BatteryStatus
    var height: CGFloat = 11

    var body: some View {
        let width = (height * 2.15).rounded()
        HStack(spacing: max(2, height * 0.18)) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: height * 0.86, weight: .semibold))
                    .foregroundStyle(symbolColor)
                    .frame(width: height * 0.85)
            }
            HStack(spacing: max(1, height * 0.08)) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: height * 0.3, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.42), lineWidth: 1)
                    RoundedRectangle(cornerRadius: height * 0.17, style: .continuous)
                        .fill(Self.color(for: battery))
                        .frame(width: max(height * 0.2, (width - 4) * fraction))
                        .padding(2)
                }
                .frame(width: width, height: height)
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(Color.primary.opacity(0.42))
                    .frame(width: max(1.5, height * 0.14), height: height * 0.42)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(L("电池"))
        .accessibilityValue(Text(verbatim: "\(Format.percent(battery.chargePercent, digits: 0)), \(battery.stateTitle)"))
        .help(Text(verbatim: "\(Format.percent(battery.chargePercent, digits: 0)) · \(battery.stateTitle)"))
    }

    private var symbolColor: Color {
        battery.chargeState == .notCharging ? Color.secondary : Color(nsColor: .systemGreen)
    }

    private var fraction: CGFloat { CGFloat(min(100, max(0, battery.chargePercent)) / 100) }

    private var symbol: String? {
        switch battery.chargeState {
        case .charging: return "bolt.fill"
        case .notCharging, .charged: return "powerplug.fill"
        case .discharging: return nil
        }
    }

    /// 充电或接着电源：绿色；使用电池：电量高绿色、一半以下黄色、低于 20% 橙色、低于 10% 红色；低电量模式黄色。
    static func color(for battery: BatteryStatus) -> Color {
        if battery.isOnExternalPower { return Color(nsColor: .systemGreen) }
        if battery.lowPowerMode && battery.level != .critical { return Color(nsColor: .systemYellow) }
        switch battery.level {
        case .critical: return Color(nsColor: .systemRed)
        case .low: return Color(nsColor: .systemOrange)
        case .medium: return Color(nsColor: .systemYellow)
        case .high: return Color(nsColor: .systemGreen)
        }
    }
}

// MARK: - 自检用的重绘计数

/// 自检时统计主要视图的 body 求值次数，用来找出每次采样都被重绘、但其实不需要重绘的视图。
/// 只在自检模式下计数。
@MainActor
enum RenderCounter {
    static var enabled = false
    private(set) static var counts: [String: Int] = [:]

    private(set) static var seconds: [String: Double] = [:]
    /// 自检时让进程页不显示表格，用来测量表格本身的开销。
    static var hideProcessTable = false

    static func hit(_ name: String) {
        guard enabled else { return }
        counts[name, default: 0] += 1
    }

    /// 自检时累计一段代码的耗时。
    static func measure<T>(_ name: String, _ body: () -> T) -> T {
        guard enabled else { return body() }
        let start = ProcessInfo.processInfo.systemUptime
        defer { seconds[name, default: 0] += ProcessInfo.processInfo.systemUptime - start }
        return body()
    }
}
