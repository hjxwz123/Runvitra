import AppKit
import SwiftUI
import RunvitraCore
import RunvitraMac

// MARK: - 底部汇总面板

/// 进程页底部的汇总（随透镜变化）。
struct LensSummary: View {
    let lens: ProcessLens
    @ObservedObject var performance: PerformanceStore
    let thermal: ThermalStore
    var height: CGFloat = 150
    @State private var diskShowsData = true
    @State private var networkShowsData = true

    var body: some View {
        let _ = RenderCounter.hit("LensSummary")
        // 窄的时候（例如打开检查器、窗口缩小）去掉图表，只留数字；还放不下就横向滚动，不把卡片撑出窗口。
        ViewThatFits(in: .horizontal) {
            panel.environment(\.summaryChartsHidden, false)
            panel.environment(\.summaryChartsHidden, true)
            FadingHScroll { panel.environment(\.summaryChartsHidden, true) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(height: height)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.raised.opacity(0.5))
    }

    private var panel: some View {
        HStack(alignment: .top, spacing: 22) {
            switch lens {
            case .overview, .cpu: cpuPanel
            case .memory: memoryPanel
            case .energy: energyPanel
            case .disk: diskPanel
            case .network: networkPanel
            case .gpu: gpuPanel
            }
        }
    }

    private var s: SystemMetrics { performance.system }

    // CPU：系统 / 用户 / 空闲，CPU 负载图，线程与进程数。
    @ViewBuilder private var cpuPanel: some View {
        SummaryColumn(rows: [
            (L("系统"), Format.measured(s.cpu) { Format.percent($0.system * 100) }, Theme.netSend),
            (L("用户"), Format.measured(s.cpu) { Format.percent(($0.user + $0.nice) * 100) }, Theme.cpu),
            (L("空闲"), Format.measured(s.cpu) { Format.percent($0.idle * 100) }, nil),
        ])
        SummaryChart(title: L("CPU 负载"), series: [
            ChartSeries(id: "user", name: L("用户"), color: Theme.cpu, values: performance.cpuUser.values),
            ChartSeries(id: "system", name: L("系统"), color: Theme.netSend, values: performance.cpuSystem.values),
        ], interval: performance.interval, yMax: 100) { Format.percent($0, digits: 0) }
        SummaryColumn(rows: [
            (L("线程"), partial(performance.threadTotal) { String($0) }, nil),
            (L("进程"), String(performance.processCount), nil),
            (L("平均负载"), s.loadAverage.map { $0.map { Format.fixed($0, 2) }.joined(separator: "  ") } ?? L("读取失败"), nil),
        ])
    }

    @ViewBuilder private var memoryPanel: some View {
        let m = s.memory.value
        SummaryChart(title: L("内存压力") + (m?.pressure.value.map { L("：") + $0.label } ?? ""), series: [
            ChartSeries(id: "pressure", name: L("已用"), color: pressureColor(m?.pressure.value), values: performance.memoryPressure.values),
        ], interval: performance.interval, yMax: 100) { Format.percent($0, digits: 0) }
        SummaryColumn(rows: [
            (L("物理内存"), m.map { Format.bytes($0.totalBytes) } ?? "—", nil),
            (L("已使用内存"), m.map { Format.bytes($0.usedBytes) } ?? "—", nil),
            (L("已缓存文件"), m.map { Format.bytes($0.cachedFilesBytes) } ?? "—", nil),
            (L("已使用的交换"), m.map { Format.measured($0.swapUsedBytes) { Format.bytes($0) } } ?? "—", nil),
        ])
        SummaryColumn(rows: [
            (L("App 内存"), m.map { Format.bytes($0.appBytes) } ?? "—", .orange),
            (L("联动内存"), m.map { Format.bytes($0.wiredBytes) } ?? "—", .red),
            (L("被压缩"), m.map { Format.bytes($0.compressedBytes) } ?? "—", .purple),
        ])
    }

    @ViewBuilder private var energyPanel: some View {
        SummaryChart(title: L("CPU 功耗"), series: [
            ChartSeries(id: "power", name: L("功耗"), color: Theme.energy, values: performance.processPower.values),
        ], interval: performance.interval, yMax: nil) { Format.power(milliwatts: $0) }
        SummaryColumn(rows: [
            (L("合计"), partial(performance.powerTotal) { Format.power(milliwatts: $0) }, nil),
        ])
        if let b = s.battery.value {
            SummaryColumn(rows: [
                (L("剩余电量"), Format.percent(b.chargePercent, digits: 0), BatteryGlyph.color(for: b)),
                (b.isCharging ? L("充满所需") : L("剩余时间"), Format.measured(b.timeRemaining) { Format.duration($0) }, nil),
                (L("状态"), b.stateTitle, nil),
                (L("电池功率"), b.power.map { Format.signedWatts($0) } ?? L("未报告"), nil),
            ])
            BatterySummaryColumn(battery: b, health: performance.batteryHealth, thermal: thermal)
                .onAppear { performance.batteryHealth.refreshIfNeeded() }
                .onReceive(performance.objectWillChange) { performance.batteryHealth.refreshIfNeeded() }
        } else {
            SummaryColumn(rows: [(L("电池"), s.battery.status == .unsupported ? L("无") : s.battery.status.shortLabel, nil)])
        }
    }

    @ViewBuilder private var diskPanel: some View {
        let t = s.diskTotals
        SummaryColumn(rows: [
            (L("读取次数"), Format.count(t.readOps), Theme.diskRead),
            (L("写入次数"), Format.count(t.writeOps), Theme.diskWrite),
            (L("每秒读取次数"), Format.measured(s.totalDiskReadOpsRate) { Format.fixed($0, 0) }, nil),
            (L("每秒写入次数"), Format.measured(s.totalDiskWriteOpsRate) { Format.fixed($0, 0) }, nil),
        ])
        ChartWithPicker(showsData: $diskShowsData) {
            if diskShowsData {
                SummaryChart(title: nil, series: [
                    ChartSeries(id: "r", name: L("读取"), color: Theme.diskRead, values: performance.diskReadTotal.values),
                    ChartSeries(id: "w", name: L("写入"), color: Theme.diskWrite, values: performance.diskWriteTotal.values),
                ], interval: performance.interval, yMax: nil) { Format.byteRate($0) }
            } else {
                SummaryChart(title: nil, series: [
                    ChartSeries(id: "r", name: L("读取"), color: Theme.diskRead, values: performance.diskReadOps.values),
                    ChartSeries(id: "w", name: L("写入"), color: Theme.diskWrite, values: performance.diskWriteOps.values),
                ], interval: performance.interval, yMax: nil) { Format.fixed($0, 0) + L("/秒") }
            }
        }
        SummaryColumn(rows: [
            (L("读取的数据"), Format.bytes(t.bytesRead), Theme.diskRead),
            (L("写入的数据"), Format.bytes(t.bytesWritten), Theme.diskWrite),
            (L("每秒读取数据"), Format.measured(s.totalDiskReadRate) { Format.byteRate($0) }, nil),
            (L("每秒写入数据"), Format.measured(s.totalDiskWriteRate) { Format.byteRate($0) }, nil),
        ])
    }

    @ViewBuilder private var networkPanel: some View {
        let t = s.networkTotals
        SummaryColumn(rows: [
            (L("接收的包"), Format.count(t.packetsIn), Theme.netReceive),
            (L("发送的包"), Format.count(t.packetsOut), Theme.netSend),
            (L("每秒接收包"), Format.measured(s.totalReceivePacketRate) { Format.fixed($0, 0) }, nil),
            (L("每秒发送包"), Format.measured(s.totalSendPacketRate) { Format.fixed($0, 0) }, nil),
        ])
        ChartWithPicker(showsData: $networkShowsData, otherTitle: L("包")) {
            if networkShowsData {
                SummaryChart(title: nil, series: [
                    ChartSeries(id: "in", name: L("接收"), color: Theme.netReceive, values: performance.netReceiveTotal.values),
                    ChartSeries(id: "out", name: L("发送"), color: Theme.netSend, values: performance.netSendTotal.values),
                ], interval: performance.interval, yMax: nil) { Format.byteRate($0) }
            } else {
                SummaryChart(title: nil, series: [
                    ChartSeries(id: "in", name: L("接收"), color: Theme.netReceive, values: performance.netPacketsIn.values),
                    ChartSeries(id: "out", name: L("发送"), color: Theme.netSend, values: performance.netPacketsOut.values),
                ], interval: performance.interval, yMax: nil) { Format.fixed($0, 0) + L("/秒") }
            }
        }
        SummaryColumn(rows: [
            (L("接收的数据"), Format.bytes(t.bytesIn), Theme.netReceive),
            (L("发送的数据"), Format.bytes(t.bytesOut), Theme.netSend),
            (L("每秒接收数据"), Format.measured(s.totalReceiveRate) { Format.byteRate($0) }, nil),
            (L("每秒发送数据"), Format.measured(s.totalSendRate) { Format.byteRate($0) }, nil),
        ])
    }

    @ViewBuilder private var gpuPanel: some View {
        if let gpu = s.gpus.first {
            SummaryChart(title: gpu.name, series: [
                ChartSeries(id: gpu.id, name: L("利用率"), color: Theme.gpu, values: performance.gpuUtilization[gpu.id]?.values ?? []),
            ], interval: performance.interval, yMax: 100) { Format.percent($0, digits: 0) }
            SummaryColumn(rows: [
                (L("利用率"), Format.measured(gpu.utilization) { Format.percent($0, digits: 0) }, nil),
                (L("渲染器"), Format.measured(gpu.rendererUtilization) { Format.percent($0, digits: 0) }, nil),
                (L("拼贴器"), Format.measured(gpu.tilerUtilization) { Format.percent($0, digits: 0) }, nil),
                (L("使用中的内存"), Format.measured(gpu.memoryInUse) { Format.bytes($0) }, nil),
            ])
        } else {
            Text(L("没有检测到 GPU。")).foregroundStyle(.secondary)
        }
    }

    private func partial<V: AdditiveArithmetic & Equatable>(_ sum: MeasuredSum<V>, _ format: (V) -> String) -> String {
        guard let v = sum.total.value else { return sum.total.status.shortLabel }
        return format(v) + (sum.missingCount > 0 ? "*" : "")
    }

    private func pressureColor(_ p: MemoryPressure?) -> Color {
        switch p {
        case .warning: return .yellow
        case .critical: return .red
        default: return .green
        }
    }
}

private struct BatterySummaryColumn: View {
    let battery: BatteryStatus
    @ObservedObject var health: BatteryHealthStore
    @ObservedObject var thermal: ThermalStore

    var body: some View {
        let info = health.report
        let status = battery.health ?? info?.condition
        let temperature = battery.temperature ?? thermal.snapshot?.batteryTemperature
        let column = SummaryColumn(rows: [
            (L("电池状况"), status.map(BatteryHealthReport.localizedCondition) ?? L("未报告"), nil),
            (L("最大容量"), info?.maximumCapacity.map { String($0) + "%" } ?? L("未报告"), nil),
            (L("循环次数"), (battery.cycleCount ?? info?.cycles).map(String.init) ?? L("未报告"), nil),
            (L("电池温度"), temperature.map { Format.fixed($0, 1) + " °C" } ?? L("未报告"), nil),
        ])
        if battery.temperature == nil && temperature != nil {
            column.help(L("电池温度来自可用的 SMC 电池传感器（TB1T、TB2T）平均值。"))
        } else { column }
    }
}

private struct SummaryColumn: View {
    let rows: [(String, String, Color?)]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    HStack(spacing: 5) {
                        if let color = row.2 {
                            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
                        }
                        Text(row.0).foregroundStyle(.secondary)
                    }
                    Text(row.1)
                        .monospacedDigit()
                        .lineLimit(2)
                        .gridColumnAlignment(.trailing)
                        .textSelection(.enabled)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.system(size: 12))
        .frame(minWidth: 160, alignment: .leading)
    }
}

/// 带「数据 / IO（包）」切换的汇总图表；图表被隐藏时切换也一起隐藏。
private struct ChartWithPicker<Content: View>: View {
    @Binding var showsData: Bool
    var otherTitle = "IO"
    @ViewBuilder let content: Content
    @Environment(\.summaryChartsHidden) private var hidden

    var body: some View {
        if !hidden {
            VStack(alignment: .leading, spacing: 4) {
                SegmentedPills(options: [true, false], selection: $showsData, title: { $0 ? L("数据") : otherTitle })
                content
            }
        }
    }
}

private struct SummaryChartsHiddenKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// 汇总面板太窄时隐藏图表。
    var summaryChartsHidden: Bool {
        get { self[SummaryChartsHiddenKey.self] }
        set { self[SummaryChartsHiddenKey.self] = newValue }
    }
}

private struct SummaryChart: View {
    let title: String?
    let series: [ChartSeries]
    let interval: TimeInterval
    let yMax: Double?
    let format: (Double) -> String
    @Environment(\.summaryChartsHidden) private var hidden

    var body: some View {
        if !hidden { chart }
    }

    private var chart: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title {
                Text(title).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            UsageChart(series: series, interval: interval, yMax: yMax, accessibilityTitle: title ?? series.map(\.name).joined(separator: L("、")), format: format)
                .frame(minWidth: 180, maxWidth: .infinity)
                .overlay {
                    if series.allSatisfy({ $0.values.allSatisfy { $0 == nil } }) {
                        Text(L("无数据")).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - 缓存标签

/// 内容缓存（Content Caching）的状态。只读，按需读取。
struct ContentCachePanel: View {
    @State private var entries: [(String, String)] = []
    @State private var error: String?
    @State private var loading = false
    @State private var loadedAt: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("内容缓存")).font(.system(size: 15, weight: .semibold))
                Spacer()
                Button(loading ? L("正在读取…") : L("读取状态")) { load() }
                    .buttonStyle(SoftButtonStyle(prominent: true))
                    .disabled(loading)
                Button(L("共享设置")) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Sharing-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            }
            if !entries.isEmpty {
                Table(entries.map { CacheEntry(key: $0.0, value: $0.1) }) {
                    TableColumn(L("项目"), value: \.key)
                    TableColumn(L("值"), value: \.value)
                }
                .scrollContentBackground(.hidden)
            } else if error == nil {
                Text(loadedAt == nil ? L("尚未读取") : L("没有返回任何状态"))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private struct CacheEntry: Identifiable {
        var id: String { key }
        let key: String
        let value: String
    }

    private func load() {
        loading = true
        Task.detached(priority: .userInitiated) {
            let result = ContentCacheStatus.read()
            await MainActor.run {
                loading = false
                loadedAt = Date()
                switch result {
                case .success(let dict):
                    error = nil
                    entries = dict.keys.sorted().map { key in (key, Self.describe(dict[key] as Any)) }
                    if (dict["Activated"] as? Bool) == false {
                        error = L("内容缓存未开启")
                    }
                case .failure(let e):
                    entries = []
                    error = e.localizedDescription
                }
            }
        }
    }

    private static func describe(_ value: Any) -> String {
        switch value {
        case let b as Bool: return b ? L("是") : L("否")
        case let n as NSNumber: return n.stringValue
        case let s as String: return s
        case let a as [Any]: return a.isEmpty ? L("（无）") : a.map { describe($0) }.joined(separator: L("，"))
        case let d as [String: Any]: return d.keys.sorted().map { "\($0)=\(describe(d[$0] as Any))" }.joined(separator: L("，"))
        default: return String(describing: value)
        }
    }
}


// MARK: - 过去 12 小时内已退出的应用

/// 「过去 12 小时内的应用」视图下方：Runvitra 记录到、现在已经退出的应用。
/// 正在运行的应用在上面的表格里；这里只列已退出的，并注明 Runvitra 实际记录了多久。
struct RecentQuitAppsStrip: View {
    @ObservedObject var history: HistoryController
    @ObservedObject var store: ProcessStore

    var body: some View {
        let info = history.recentQuitApps(running: store.result?.apps ?? [])
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L("已退出 · \(info.apps.count)"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(coverageText(info.covered))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                Spacer()
                if !history.state.isRecording {
                    Pill(text: history.state.title, color: .orange, systemImage: "pause.circle")
                }
            }
            if info.apps.isEmpty {
                Text(L("无"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                FadingHScroll {
                    HStack(spacing: 8) {
                        ForEach(info.apps) { app in
                            chip(app, usage: info.usage[app.key])
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("过去 12 小时内已退出的应用"))
    }

    private func chip(_ app: RecentAppRecord, usage: HistoryUsage?) -> some View {
        HStack(spacing: 8) {
            FileIcon(path: app.bundlePath, size: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name).font(.callout).lineLimit(1)
                Text(detail(app, usage: usage))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .help(L("\(app.name)\n最后运行：\(DateText.string(app.lastSeen))\n启动次数：\(app.launches)"))
        .accessibilityElement(children: .combine)
    }

    private func detail(_ app: RecentAppRecord, usage: HistoryUsage?) -> String {
        var parts = [L("\(Self.relative.localizedString(for: app.lastSeen, relativeTo: Date()))退出")]
        if let usage, usage.cpuNanos > 0 {
            parts.append("CPU \(Format.cpuTime(usage.cpuSeconds))")
        }
        if let nj = usage?.energyNanojoules, nj > 0 {
            parts.append(Format.energy(joules: Double(nj) / 1_000_000_000))
        }
        return parts.joined(separator: " · ")
    }

    private func coverageText(_ covered: TimeInterval) -> String {
        let window = HistoryDatabase.recentAppsWindow
        if covered >= window - 60 { return L("已记录完整 12 小时") }
        return L("已记录 \(Format.duration(covered))")
    }

    private static var relative: RelativeDateTimeFormatter {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        f.locale = Localization.locale
        return f
    }
}
