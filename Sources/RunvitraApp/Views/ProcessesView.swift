import AppKit
import SwiftUI
import RunvitraCore
import RunvitraMac

// 进程页：一张进程表，三种排列（分组 / 平铺 / 进程树），七个透镜（概览、CPU、内存、能耗、磁盘、网络、GPU）。
// 透镜换列、换默认排序、换底部汇总；右侧是检查器。

typealias ProcSort = ColumnSort<ProcRow>

struct ProcRowContext {
    let cpuMode: CPUPercentMode
    let cores: Int
    let totalMemory: UInt64
    let parentNames: [Int32: String]
    let trends: [ProcessIdentity: [UInt8]]
}

/// 表格的一行：分段标题、应用组或单个进程。
struct ProcRow: Identifiable {
    enum Kind {
        case section(ProcessCategory, Int)
        case group(ProcessGroup)
        case process(ProcessRecord)
    }

    let id: String
    let kind: Kind
    let depth: Int
    let childCount: Int
    let isExpanded: Bool
    /// 不符合筛选、为显示层级而保留的进程。
    let isContext: Bool
    let ctx: ProcRowContext

    var isSection: Bool {
        if case .section = kind { return true }
        return false
    }

    var records: [ProcessRecord] {
        switch kind {
        case .section: return []
        case .group(let g): return g.members
        case .process(let r): return [r]
        }
    }

    /// 非汇总列（PID、用户、路径……）使用的进程：应用组取主进程。
    var primary: ProcessRecord? {
        switch kind {
        case .section: return nil
        case .group(let g): return g.main ?? g.helpers.first
        case .process(let r): return r
        }
    }

    var name: String {
        switch kind {
        case .section(let c, let n): return "\(c.title) · \(n)"
        case .group(let g): return g.app.name
        case .process(let r): return r.name
        }
    }

    var iconPath: String? {
        switch kind {
        case .section: return nil
        case .group(let g): return g.app.bundlePath ?? g.app.executablePath
        case .process(let r): return r.executablePath
        }
    }

    var pidText: String { primary.map { String($0.pid) } ?? "" }
    var user: String { primary?.userName ?? "" }
    var kindText: String { primary?.architecture.label ?? "" }
    var statusText: String { primary?.runState.label ?? "" }
    var path: String {
        if case .group(let g) = kind { return g.app.bundlePath ?? g.app.executablePath ?? "" }
        return primary?.executablePath ?? ""
    }
    var parentText: String {
        guard let r = primary else { return "" }
        return "\(ctx.parentNames[r.parentPID] ?? "—") (\(String(r.parentPID)))"
    }
    var trend: [UInt8] {
        guard case .process(let r) = kind else { return [] }
        return ctx.trends[r.identity] ?? []
    }

    // MARK: 指标

    private func m<V: AdditiveArithmetic & Equatable>(_ title: String, _ kp: KeyPath<ProcessRecord, Measured<V>>,
                                                      heat: (V) -> Double = { _ in 0 }, _ format: (V) -> String) -> MetricDisplay {
        switch kind {
        case .section:
            return .empty
        case .process(let r):
            let v = r[keyPath: kp]
            return .make(title, v, heat: v.value.map(heat) ?? 0, format: format)
        case .group(let g):
            let s = MeasuredSum.sum(g.members.map { $0[keyPath: kp] })
            return .make(title, s, heat: s.total.value.map(heat) ?? 0, format: format)
        }
    }

    private func flag(_ title: String, _ kp: KeyPath<ProcessRecord, Measured<Bool>>, yes: String, no: String) -> MetricDisplay {
        let values = records.map { $0[keyPath: kp] }
        guard !values.isEmpty else { return .empty }
        if values.contains(where: { $0.value == true }) { return .make(title, Measured<Bool>.value(true)) { _ in yes } }
        if let first = values.first(where: { $0.value == nil }), values.allSatisfy({ $0.value == nil }) {
            return .make(title, first) { _ in no }
        }
        return .make(title, Measured<Bool>.value(false)) { _ in no }
    }

    var cpu: MetricDisplay {
        let cores = Double(max(1, ctx.cores))
        return m("CPU", \.cpuCorePercent, heat: { min(1, $0 / cores / 100 * 2) }) {
            Format.percent(ctx.cpuMode.convert(corePercent: $0, logicalCores: ctx.cores))
        }
    }
    var cpuTime: MetricDisplay { m(L("CPU 时间"), \.cpuTimeTotal) { Format.cpuTime($0) } }
    var threads: MetricDisplay { m(L("线程"), \.threadCount) { String($0) } }
    var memory: MetricDisplay {
        let total = Double(max(1, ctx.totalMemory))
        return m(L("内存"), \.memoryFootprint, heat: { min(1, Double($0) / total * 6) }) { Format.bytes($0) }
    }
    var compressed: MetricDisplay { m(L("被压缩内存"), \.activity.compressedMemory) { Format.bytes($0) } }
    var purgeable: MetricDisplay { m(L("可清除内存"), \.activity.purgeableMemory) { Format.bytes($0) } }
    var machPorts: MetricDisplay { m(L("Mach 端口"), \.activity.machPorts) { String($0) } }
    var realMemory: MetricDisplay { m(L("实际内存"), \.residentMemory) { Format.bytes($0) } }
    var peakMemory: MetricDisplay { m(L("峰值内存"), \.activity.peakFootprint) { Format.bytes($0) } }
    var runningThreads: MetricDisplay { m(L("运行中线程"), \.activity.runningThreads) { String($0) } }
    var wakeups: MetricDisplay { m(L("空闲唤醒"), \.activity.idleWakeupsRate) { Format.fixed($0, $0 < 10 ? 1 : 0) } }
    var gpu: MetricDisplay { m("GPU", \.activity.gpuPercent) { Format.percent($0) } }
    var gpuTime: MetricDisplay { m(L("GPU 时间"), \.activity.gpuTimeTotal) { Format.cpuTime($0) } }
    var powerScore: MetricDisplay { m(L("能耗分数"), \.activity.powerScore) { Format.fixed($0, 1) } }
    var power: MetricDisplay { m(L("CPU 功耗"), \.activity.cpuPowerMilliwatts) { Format.power(milliwatts: $0) } }
    var energy: MetricDisplay { m(L("累计能耗"), \.activity.energyTotalJoules) { Format.energy(joules: $0) } }
    var sleep: MetricDisplay { flag(L("阻止睡眠"), \.activity.preventsSleep, yes: L("是"), no: L("否")) }
    var sandbox: MetricDisplay { flag(L("沙盒"), \.activity.sandboxed, yes: L("是"), no: L("否")) }
    var windowed: MetricDisplay { flag(L("窗口"), \.activity.hasWindows, yes: L("有"), no: L("无")) }
    var readRate: MetricDisplay { m(L("读取速率"), \.diskReadRate, heat: { min(1, $0 / 50_000_000) }) { Format.byteRate($0) } }
    var writeRate: MetricDisplay { m(L("写入速率"), \.diskWriteRate, heat: { min(1, $0 / 50_000_000) }) { Format.byteRate($0) } }
    var diskRate: MetricDisplay { m(L("磁盘"), \.diskTotalRate, heat: { min(1, $0 / 50_000_000) }) { Format.byteRate($0) } }
    var readTotal: MetricDisplay { m(L("读取的字节"), \.diskReadTotal) { Format.bytes($0) } }
    var writeTotal: MetricDisplay { m(L("写入的字节"), \.diskWriteTotal) { Format.bytes($0) } }
    var netRate: MetricDisplay { m(L("网络"), \.networkRate, heat: { min(1, $0 / 5_000_000) }) { Format.bitRate($0) } }
    var sentTotal: MetricDisplay { m(L("发送的字节"), \.activity.networkSentTotal) { Format.bytes($0) } }
    var recvTotal: MetricDisplay { m(L("接收的字节"), \.activity.networkReceivedTotal) { Format.bytes($0) } }
    var packetsOut: MetricDisplay { m(L("发送的包"), \.activity.networkPacketsOutTotal) { Format.count($0) } }
    var packetsIn: MetricDisplay { m(L("接收的包"), \.activity.networkPacketsInTotal) { Format.count($0) } }
    var sendRate: MetricDisplay { m(L("发送速率"), \.activity.networkSendRate) { Format.byteRate($0) } }
    var recvRate: MetricDisplay { m(L("接收速率"), \.activity.networkReceiveRate) { Format.byteRate($0) } }

    var ports: PortsDisplay {
        switch kind {
        case .section: return .empty
        case .group(let g):
            let p = g.ports
            return PortsDisplay(p.ports, missing: p.missing)
        case .process(let r): return PortsDisplay(r.activity.ports)
        }
    }
}

extension ProcessRecord {
    /// 读取与写入速率之和（Windows「磁盘」列）。
    var diskTotalRate: Measured<Double> {
        switch (diskReadRate.value, diskWriteRate.value) {
        case (let r?, let w?): return .value(r + w)
        default: return diskReadRate.value == nil ? diskReadRate : diskWriteRate
        }
    }
}

// MARK: - 列

enum ProcColumns {
    static let all = ["name", "trend", "cpu", "cpuTime", "threads", "wakeups", "memory", "compressed", "realMemory", "peakMemory",
                      "purgeable", "machPorts", "runningThreads", "powerScore", "power", "energy", "sleep", "sandbox", "windowed", "diskRate",
                      "readRate", "writeRate", "readTotal", "writeTotal", "netRate", "sendRate", "recvRate", "sentTotal", "recvTotal", "packetsOut",
                      "packetsIn", "gpu", "gpuTime", "kind", "ports", "pid", "user", "ppid", "pgid", "nice",
                      "status", "start", "path"]

    static func customization(for lens: ProcessLens) -> TableColumnCustomization<ProcRow> {
        var c = TableColumnCustomization<ProcRow>()
        let visible = lens.defaultColumns
        for id in all { c[visibility: id] = visible.contains(id) ? .visible : .hidden }
        return c
    }
}

// MARK: - 页面

struct ProcessesView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var store: ProcessStore
    @ObservedObject var performance: PerformanceStore

    @State private var sortOrder: [ProcSort] = [ProcSort(.cpu, order: .reverse)]
    @State private var columns = ProcColumns.customization(for: .overview)
    @State private var loadedLens: ProcessLens?
    /// 页面可用大小：窗口小时收窄检查器、压矮汇总面板。
    @State private var pageSize: CGSize = .zero

    private var compactWidth: Bool { pageSize.width > 0 && pageSize.width < 860 }
    private var summaryHeight: CGFloat? {
        guard pageSize.height > 0 else { return 150 }
        // 窗口较矮时把空间留给进程表：汇总区先变矮，再隐藏（「显示汇总」仍保持开启）。
        if pageSize.height < 600 { return nil }
        return pageSize.height < 700 ? 118 : 150
    }

    var body: some View {
        let _ = RenderCounter.hit("ProcessesView")
        VStack(spacing: 12) {
            LensBar(performance: performance, store: store)
            HStack(spacing: 12) {
                VStack(spacing: 0) {
                    toolbar
                    tableArea
                    if model.processFilter == .recentApps {
                        Rectangle().fill(Theme.hairline).frame(height: 1)
                        RecentQuitAppsStrip(history: model.history, store: store)
                    }
                    if model.showSummary && model.processLens != .overview, let height = summaryHeight {
                        Rectangle().fill(Theme.hairline).frame(height: 1)
                        LensSummary(lens: model.processLens, performance: performance, store: store, height: height)
                    }
                }
                .cardContainer()
                if model.showInspector {
                    ProcessInspector(store: store, identity: model.inspectedIdentity)
                        .frame(width: compactWidth ? 290 : 330)
                        .cardContainer()
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
        .padding(.horizontal, Theme.pagePadding)
        .padding(.bottom, Theme.pagePadding)
        .background(GeometryReader { geo in
            Color.clear
                .onAppear { pageSize = geo.size }
                .onChange(of: geo.size) { _, size in pageSize = size }
        })
        .confirmationDialog(stopTitle, isPresented: $model.showStopDialog, titleVisibility: .visible) {
            Button(L("退出")) { model.requestTermination(kind: .quit, confirmed: true) }
            Button(L("强制退出"), role: .destructive) { model.requestTermination(kind: .forceKill, confirmed: true) }
            Button(L("取消"), role: .cancel) {}
        } message: {
            Text(stopMessage)
        }
        .onAppear { switchLens(to: model.processLens) }
        .onChange(of: model.processLens) { _, lens in switchLens(to: lens) }
        .onChange(of: model.columnsResetToken) { _, _ in columns = ProcColumns.customization(for: model.processLens) }
        .onChange(of: columns) { _, value in
            if let loadedLens { settings.save(value, key: SettingsKeys.lensColumnsPrefix + loadedLens.rawValue) }
        }
    }

    // MARK: 工具条

    private var toolbar: some View {
        CardToolbar {
            Menu {
                Picker(L("显示"), selection: $model.processFilter) {
                    ForEach(ProcessViewFilter.allCases.filter { $0 != .hierarchical }) { f in
                        Text(f.title).tag(f)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Label(model.processFilter.title, systemImage: "line.3.horizontal.decrease")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(L("筛选进程"))

            SegmentedPills(options: ProcessLayout.allCases, selection: $model.processLayout, title: { $0.title }, symbol: { $0.symbol }, iconOnly: true)

            Spacer(minLength: 8)

            Text(countText)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .monospacedDigit()

            if model.processLens != .overview {
                Button {
                    model.showSummary.toggle()
                } label: {
                    Image(systemName: "rectangle.bottomhalf.inset.filled")
                }
                .buttonStyle(IconButtonStyle(active: model.showSummary, tint: model.processLens.color))
                .help(model.showSummary ? L("隐藏汇总") : L("显示汇总"))
                .accessibilityLabel(L("汇总"))
            }
            Button {
                withAnimation(.easeOut(duration: 0.18)) { model.showInspector.toggle() }
            } label: {
                Image(systemName: "sidebar.right")
            }
            .buttonStyle(IconButtonStyle(active: model.showInspector))
            .help(L("检查器（⌘I）"))
            .accessibilityLabel(L("检查器"))
        }
    }

    private var countText: String {
        let total = store.processCount
        guard store.result != nil else { return "" }
        return L("\(total) 个进程")
    }

    // MARK: 表格

    @ViewBuilder
    private var tableArea: some View {
        let rows = RenderCounter.measure("buildRows") { buildRows() }
        if RenderCounter.hideProcessTable {
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.result == nil {
            VStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(L("正在采样…")).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            table(rows)
                .overlay {
                    if rows.isEmpty {
                        if model.searchText.isEmpty {
                            Text(L("没有符合条件的进程")).font(.system(size: 12)).foregroundStyle(.secondary)
                        } else {
                            ContentUnavailableView.search(text: model.searchText)
                        }
                    }
                }
        }
    }

    private func table(_ rows: [ProcRow]) -> some View {
        let heat = settings.heatColoring
        return Table(rows, selection: $model.processSelection, sortOrder: $sortOrder, columnCustomization: $columns) {
            Group {
                TableColumn(L("名称"), sortUsing: ProcSort(.name)) { row in nameCell(row) }
                    .width(min: 150, ideal: 190)
                    .customizationID("name")
                    .disabledCustomizationBehavior(.visibility)
                TableColumn(L("趋势"), sortUsing: ProcSort(.cpu, order: .reverse, column: "trend")) { row in TrendCell(values: row.trend) }
                    .width(min: 44, ideal: 53, max: 90).customizationID("trend")
                TableColumn("CPU", sortUsing: ProcSort(.cpu)) { MetricCell(metric: $0.cpu, heatEnabled: heat) }
                    .width(min: 54, ideal: 60, max: 100).customizationID("cpu")
                TableColumn(L("CPU 时间"), sortUsing: ProcSort(.cpuTime)) { MetricCell(metric: $0.cpuTime, heatEnabled: false) }
                    .width(min: 64, ideal: 70, max: 120).customizationID("cpuTime")
                TableColumn(L("线程"), sortUsing: ProcSort(.threads)) { MetricCell(metric: $0.threads, heatEnabled: false) }
                    .width(min: 40, ideal: 46, max: 80).customizationID("threads")
                TableColumn(L("空闲唤醒"), sortUsing: ProcSort(.idleWakeups)) { MetricCell(metric: $0.wakeups, heatEnabled: false) }
                    .width(min: 54, ideal: 62, max: 100).customizationID("wakeups")
                TableColumn(L("内存"), sortUsing: ProcSort(.memory)) { MetricCell(metric: $0.memory, heatEnabled: heat, tint: Theme.memory) }
                    .width(min: 64, ideal: 76, max: 130).customizationID("memory")
                TableColumn(L("被压缩"), sortUsing: ProcSort(.compressedMemory)) { MetricCell(metric: $0.compressed, heatEnabled: false) }
                    .width(min: 60, ideal: 70, max: 130).customizationID("compressed")
                TableColumn(L("实际内存"), sortUsing: ProcSort(.realMemory)) { MetricCell(metric: $0.realMemory, heatEnabled: false) }
                    .width(min: 64, ideal: 76, max: 130).customizationID("realMemory")
                TableColumn(L("峰值内存"), sortUsing: ProcSort(.peakMemory)) { MetricCell(metric: $0.peakMemory, heatEnabled: false) }
                    .width(min: 64, ideal: 76, max: 130).customizationID("peakMemory")
            }
            Group {
                TableColumn(L("可清除"), sortUsing: ProcSort(.purgeableMemory)) { MetricCell(metric: $0.purgeable, heatEnabled: false) }
                    .width(min: 56, ideal: 67, max: 130).customizationID("purgeable")
                TableColumn(L("Mach 端口"), sortUsing: ProcSort(.machPorts)) { MetricCell(metric: $0.machPorts, heatEnabled: false) }
                    .width(min: 50, ideal: 63, max: 100).customizationID("machPorts")
                TableColumn(L("运行中线程"), sortUsing: ProcSort(.runningThreads)) { MetricCell(metric: $0.runningThreads, heatEnabled: false) }
                    .width(min: 56, ideal: 67, max: 110).customizationID("runningThreads")
                TableColumn(L("能耗分数"), sortUsing: ProcSort(.powerScore)) { MetricCell(metric: $0.powerScore, heatEnabled: false) }
                    .width(min: 56, ideal: 63, max: 110).customizationID("powerScore")
                TableColumn(L("CPU 功耗"), sortUsing: ProcSort(.power)) { MetricCell(metric: $0.power, heatEnabled: false) }
                    .width(min: 78, ideal: 84, max: 130).customizationID("power")
                TableColumn(L("累计能耗"), sortUsing: ProcSort(.energy)) { MetricCell(metric: $0.energy, heatEnabled: false) }
                    .width(min: 64, ideal: 74, max: 120).customizationID("energy")
                TableColumn(L("阻止睡眠"), sortUsing: ProcSort(.preventingSleep)) { MetricCell(metric: $0.sleep, heatEnabled: false) }
                    .width(min: 56, ideal: 62, max: 100).customizationID("sleep")
                TableColumn(L("沙盒"), sortUsing: ProcSort(.sandbox)) { MetricCell(metric: $0.sandbox, heatEnabled: false) }
                    .width(min: 40, ideal: 46, max: 80).customizationID("sandbox")
                TableColumn(L("窗口"), sortUsing: ProcSort(.windowed)) { MetricCell(metric: $0.windowed, heatEnabled: false) }
                    .width(min: 40, ideal: 46, max: 80).customizationID("windowed")
                TableColumn(L("磁盘"), sortUsing: ProcSort(.disk)) { MetricCell(metric: $0.diskRate, heatEnabled: heat, tint: Theme.diskRead) }
                    .width(min: 64, ideal: 76, max: 130).customizationID("diskRate")
            }
            Group {
                TableColumn(L("读取速率"), sortUsing: ProcSort(.diskRead)) { MetricCell(metric: $0.readRate, heatEnabled: heat, tint: Theme.diskRead) }
                    .width(min: 70, ideal: 79, max: 130).customizationID("readRate")
                TableColumn(L("写入速率"), sortUsing: ProcSort(.diskWrite)) { MetricCell(metric: $0.writeRate, heatEnabled: heat, tint: Theme.diskWrite) }
                    .width(min: 70, ideal: 79, max: 130).customizationID("writeRate")
                TableColumn(L("读取的字节"), sortUsing: ProcSort(.diskReadTotal)) { MetricCell(metric: $0.readTotal, heatEnabled: false) }
                    .width(min: 76, ideal: 84, max: 140).customizationID("readTotal")
                TableColumn(L("写入的字节"), sortUsing: ProcSort(.diskWriteTotal)) { MetricCell(metric: $0.writeTotal, heatEnabled: false) }
                    .width(min: 76, ideal: 84, max: 140).customizationID("writeTotal")
                TableColumn(L("网络"), sortUsing: ProcSort(.network)) { MetricCell(metric: $0.netRate, heatEnabled: heat, tint: Theme.netReceive) }
                    .width(min: 64, ideal: 74, max: 130).customizationID("netRate")
                TableColumn(L("发送速率"), sortUsing: ProcSort(.networkSend)) { MetricCell(metric: $0.sendRate, heatEnabled: false) }
                    .width(min: 70, ideal: 79, max: 130).customizationID("sendRate")
                TableColumn(L("接收速率"), sortUsing: ProcSort(.networkReceive)) { MetricCell(metric: $0.recvRate, heatEnabled: false) }
                    .width(min: 70, ideal: 79, max: 130).customizationID("recvRate")
                TableColumn(L("发送的字节"), sortUsing: ProcSort(.networkSentTotal)) { MetricCell(metric: $0.sentTotal, heatEnabled: false) }
                    .width(min: 76, ideal: 84, max: 140).customizationID("sentTotal")
                TableColumn(L("接收的字节"), sortUsing: ProcSort(.networkReceivedTotal)) { MetricCell(metric: $0.recvTotal, heatEnabled: false) }
                    .width(min: 76, ideal: 84, max: 140).customizationID("recvTotal")
                TableColumn(L("发送的包"), sortUsing: ProcSort(.packetsOut)) { MetricCell(metric: $0.packetsOut, heatEnabled: false) }
                    .width(min: 64, ideal: 70, max: 130).customizationID("packetsOut")
            }
            Group {
                TableColumn(L("接收的包"), sortUsing: ProcSort(.packetsIn)) { MetricCell(metric: $0.packetsIn, heatEnabled: false) }
                    .width(min: 64, ideal: 70, max: 130).customizationID("packetsIn")
                TableColumn("GPU", sortUsing: ProcSort(.gpu)) { MetricCell(metric: $0.gpu, heatEnabled: false) }
                    .width(min: 50, ideal: 55, max: 100).customizationID("gpu")
                TableColumn(L("GPU 时间"), sortUsing: ProcSort(.gpuTime)) { MetricCell(metric: $0.gpuTime, heatEnabled: false) }
                    .width(min: 60, ideal: 67, max: 120).customizationID("gpuTime")
                TableColumn(L("种类"), sortUsing: ProcSort(.architecture)) { row in Text(row.kindText).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
                    .width(min: 50, ideal: 62, max: 120).customizationID("kind")
                TableColumn(L("端口"), sortUsing: ProcSort(.ports)) { PortsCell(display: $0.ports) }
                    .width(min: 60, ideal: 97, max: 260).customizationID("ports")
                TableColumn("PID", sortUsing: ProcSort(.pid)) { row in
                    Text(row.pidText).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 44, ideal: 51, max: 90).customizationID("pid")
                TableColumn(L("用户"), sortUsing: ProcSort(.user)) { row in Text(row.user).font(.system(size: 12)).lineLimit(1) }
                    .width(min: 60, ideal: 77, max: 160).customizationID("user")
                TableColumn(L("父进程"), sortUsing: ProcSort(.parentPID)) { row in Text(row.parentText).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
                    .width(min: 80, ideal: 123, max: 220).customizationID("ppid")
                TableColumn(L("进程组"), sortUsing: ProcSort(.processGroup)) { row in
                    Text(row.primary?.activity.processGroupID.map { String($0) } ?? "").font(.system(size: 12).monospacedDigit()).frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 44, ideal: 53, max: 90).customizationID("pgid")
                TableColumn("nice", sortUsing: ProcSort(.nice)) { row in
                    Text(row.primary?.nice.map { String($0) } ?? "").font(.system(size: 12).monospacedDigit()).frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 36, ideal: 39, max: 70).customizationID("nice")
            }
            Group {
                TableColumn(L("状态"), sortUsing: ProcSort(.status)) { row in Text(row.statusText).font(.system(size: 12)).foregroundStyle(.secondary) }
                    .width(min: 50, ideal: 56, max: 100).customizationID("status")
                TableColumn(L("启动时间"), sortUsing: ProcSort(.startTime)) { row in
                    Text(row.primary.map { DateText.string($0.startDate) } ?? "").font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                }
                .width(min: 90, ideal: 123, max: 200).customizationID("start")
                TableColumn(L("路径"), sortUsing: ProcSort(.path)) { row in
                    Text(row.isSection ? "" : (row.path.isEmpty ? L("无权限") : row.path))
                        .font(.system(size: 12)).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                }
                .width(min: 120, ideal: 229).customizationID("path")
            }
        }
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: String.self) { ids in
            ProcessContextMenu(model: model, ids: ids)
        } primaryAction: { ids in
            if let r = model.records(forRowIDs: ids).first { model.inspect(r.identity) }
        }
        .onDeleteCommand { if model.canTerminateSelection { model.showStopDialog = true } }
        .accessibilityLabel(L("进程列表，\(model.processLens.title)"))
    }

    private func nameCell(_ row: ProcRow) -> some View {
        HStack(spacing: 5) {
            if row.isSection {
                Text(row.name)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
                    .accessibilityAddTraits(.isHeader)
            } else {
                if row.depth > 0 {
                    Color.clear.frame(width: CGFloat(row.depth) * 14, height: 1)
                }
                if row.childCount > 0 {
                    Button {
                        toggle(row)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .rotationEffect(.degrees(row.isExpanded ? 90 : 0))
                            .frame(width: 12, height: 14)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(row.isExpanded ? L("收起") : L("展开"))
                } else if model.processLayout != .flat {
                    Color.clear.frame(width: 12, height: 1)
                }
                FileIcon(path: row.iconPath)
                Text(row.name)
                    .font(.system(size: 12.5))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(row.isContext ? HierarchicalShapeStyle.secondary : HierarchicalShapeStyle.primary)
                if case .group(let g) = row.kind, g.members.count > 1 {
                    Text("\(g.members.count)")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Theme.groupFill, in: Capsule())
                }
            }
        }
    }

    private func toggle(_ row: ProcRow) {
        switch row.kind {
        case .group(let g):
            if model.expandedGroups.contains(g.id) { model.expandedGroups.remove(g.id) } else { model.expandedGroups.insert(g.id) }
        case .process(let r):
            if model.collapsedTree.contains(r.identity) { model.collapsedTree.remove(r.identity) } else { model.collapsedTree.insert(r.identity) }
        case .section:
            break
        }
    }

    // MARK: 行

    private func buildRows() -> [ProcRow] {
        guard let result = store.result else { return [] }
        let records = result.processes
        let search = ProcessSearch(model.searchText)
        let searching = !model.searchText.trimmingCharacters(in: .whitespaces).isEmpty
        let filter = model.processFilter
        let selected = model.frozenSelection
        let uid = getuid()
        let sort = sortOrder.first?.processSort ?? ProcessSort.default
        let ctx = ProcRowContext(
            cpuMode: settings.cpuMode,
            cores: store.logicalCores,
            totalMemory: performance.system.memory.value?.totalBytes ?? 0,
            parentNames: model.processLayout == .flat ? store.parentNames : [:],
            trends: store.trends
        )
        let appPIDs = Set(result.apps.filter(\.isRegular).map(\.pid))
        let passes: (ProcessRecord) -> Bool = { filter.includes($0, currentUID: uid, selected: selected, appPIDs: appPIDs) }

        switch model.processLayout {
        case .flat:
            return records.filter { passes($0) && search.matches($0) }.sorted(by: sort.areInIncreasingOrder).map {
                ProcRow(id: AppModel.rowID(for: $0.identity), kind: .process($0), depth: 0, childCount: 0, isExpanded: false, isContext: false, ctx: ctx)
            }

        case .tree:
            var out: [ProcRow] = []
            let collapsed = model.collapsedTree
            func visit(_ n: ProcessTreeNode, depth: Int) {
                let expanded = !collapsed.contains(n.record.identity)
                out.append(ProcRow(id: AppModel.rowID(for: n.record.identity), kind: .process(n.record), depth: depth,
                                   childCount: n.children.count, isExpanded: expanded, isContext: n.isContextOnly, ctx: ctx))
                if expanded { for child in n.children { visit(child, depth: depth + 1) } }
            }
            for root in ProcessTree.build(records, sort: sort, include: { passes($0) && search.matches($0) }) { visit(root, depth: 0) }
            return out

        case .grouped:
            var sections = filter == .all ? store.sections : ProcessGrouper.group(records: records.filter(passes), apps: result.apps)
            if searching { sections = search.filter(sections) }
            var out: [ProcRow] = []
            for section in sort.sort(sections) where !section.items.isEmpty {
                out.append(ProcRow(id: "section:" + section.category.rawValue, kind: .section(section.category, section.processCount),
                                   depth: 0, childCount: 0, isExpanded: false, isContext: false, ctx: ctx))
                for item in section.items {
                    switch item {
                    case .single(let r):
                        out.append(ProcRow(id: AppModel.rowID(for: r.identity), kind: .process(r), depth: 0, childCount: 0, isExpanded: false, isContext: false, ctx: ctx))
                    case .group(let g):
                        let members = g.visibleMembers.sorted(by: sort.areInIncreasingOrder)
                        let expanded = searching || model.expandedGroups.contains(g.id)
                        out.append(ProcRow(id: g.id, kind: .group(g), depth: 0, childCount: members.count, isExpanded: expanded, isContext: false, ctx: ctx))
                        if expanded {
                            for r in members {
                                out.append(ProcRow(id: AppModel.rowID(for: r.identity), kind: .process(r), depth: 1, childCount: 0, isExpanded: false, isContext: false, ctx: ctx))
                            }
                        }
                    }
                }
            }
            return out
        }
    }

    private func switchLens(to lens: ProcessLens) {
        guard loadedLens != lens else { return }
        loadedLens = nil
        columns = settings.load(TableColumnCustomization<ProcRow>.self, key: SettingsKeys.lensColumnsPrefix + lens.rawValue)
            ?? ProcColumns.customization(for: lens)
        sortOrder = [ProcSort(lens.defaultSort, order: .reverse)]
        loadedLens = lens
    }

    // MARK: 停止

    private var stopTitle: String {
        let records = model.selectedRecords
        if records.count == 1 { return L("要退出「\(records[0].name)」吗？") }
        return L("要退出 \(records.count) 个进程吗？")
    }

    private var stopMessage: String {
        var lines = [L("「退出」让进程正常退出，应用可以先保存；「强制退出」立即结束，未保存的数据会丢失。")]
        for r in model.selectedRecords {
            if case .critical(let warning) = TerminationGuard.protection(pid: r.pid, name: r.name, ownPID: ProcessControl.ownPID) {
                lines.append("⚠️ " + warning)
            }
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - 右键菜单

struct ProcessContextMenu: View {
    let model: AppModel
    let ids: Set<String>

    var body: some View {
        let records = model.records(forRowIDs: ids)
        let usable = !records.isEmpty
        Button(L("检查")) { if let r = records.first { model.inspect(r.identity) } }
            .disabled(records.count != 1)
        Divider()
        Button(L("退出")) { model.requestTermination(kind: .quit, rowIDs: ids) }
            .disabled(!usable)
        Button(L("强制退出…")) { model.requestTermination(kind: .forceKill, rowIDs: ids) }
            .disabled(!usable)
        Menu(L("发送信号")) {
            ForEach(ProcessSignal.menuOrder) { s in
                Button(s.title) { model.requestSignal(s, identities: Set(records.map(\.identity))) }
            }
        }
        .disabled(!usable)
        Divider()
        Button(L("在访达中显示")) { model.revealInFinder(records) }
            .disabled(!usable)
        Button(L("只显示所选进程")) {
            model.processSelection = ids
            model.processFilter = .selected
        }
        .disabled(!usable)
        Divider()
        Button(L("拷贝名称")) { model.copyToPasteboard(records.map(\.name).joined(separator: "\n")) }
            .disabled(!usable)
        Button(L("拷贝 PID")) { model.copyToPasteboard(records.map { String($0.pid) }.joined(separator: "\n")) }
            .disabled(!usable)
        Button(L("拷贝路径")) { model.copyToPasteboard(records.compactMap(\.executablePath).joined(separator: "\n")) }
            .disabled(records.allSatisfy { $0.executablePath == nil })
        Button(L("拷贝端口")) {
            model.copyToPasteboard(records.compactMap { r in r.activity.ports.value.flatMap { $0.isEmpty ? nil : L("\(r.name) (\(r.pid))：\($0.summary)") } }.joined(separator: "\n"))
        }
        .disabled(records.allSatisfy { $0.activity.ports.value?.isEmpty ?? true })
    }
}

// MARK: - 透镜条

/// 顶部一排实时磁贴，兼作透镜切换：每块显示该资源的整机数值和最近一分钟的曲线。
struct LensBar: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var performance: PerformanceStore
    @ObservedObject var store: ProcessStore

    var body: some View {
        let _ = RenderCounter.hit("LensBar")
        HStack(spacing: 8) {
            ForEach(ProcessLens.allCases) { lens in
                let info = summary(lens)
                LiveTile(title: lens.title, symbol: lens.symbol, color: lens.color, value: info.value,
                         values: info.values, yMax: info.yMax, selected: model.processLens == lens,
                         battery: lens == .energy ? performance.system.battery.value : nil) {
                    model.processLens = lens
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("透镜"))
    }

    private func summary(_ lens: ProcessLens) -> (value: String, values: [Double?], yMax: Double?) {
        let s = performance.system
        switch lens {
        case .overview:
            return (store.result == nil ? "—" : L("\(store.processCount) 进程"), [], nil)
        case .cpu:
            return (Format.measured(s.cpu) { Format.percent($0.busy * 100, digits: 0) }, performance.cpu.values, 100)
        case .memory:
            return (Format.measured(s.memory) { Format.bytes($0.usedBytes) }, performance.memory.values, 100)
        case .energy:
            if let b = s.battery.value { return (Format.percent(b.chargePercent, digits: 0), performance.batteryCharge.values, 100) }
            return (performance.powerTotal.total.value.map { Format.power(milliwatts: $0) } ?? "—", performance.processPower.values, nil)
        case .disk:
            let v = Format.measured(s.totalDiskReadRate) { Format.byteRate($0) }
            return (v, PerformanceStore.sum(performance.diskReadTotal.values, performance.diskWriteTotal.values), nil)
        case .network:
            return ("↓" + Format.measured(s.totalReceiveRate) { Format.bitRate($0) }, performance.netReceiveTotal.values, nil)
        case .gpu:
            let g = s.gpus.first
            return (g.map { Format.measured($0.utilization) { Format.percent($0, digits: 0) } } ?? "—",
                    g.flatMap { performance.gpuUtilization[$0.id]?.values } ?? [], 100)
        }
    }
}

/// 实时磁贴：标题、当前值、迷你曲线。透镜条和性能页的设备列表共用。
struct LiveTile: View {
    let title: String
    let symbol: String
    let color: Color
    let value: String
    var detail: String? = nil
    var values: [Double?] = []
    var yMax: Double? = nil
    let selected: Bool
    var large = false
    /// 能耗磁贴：数值旁显示电池图标。
    var battery: BatteryStatus? = nil
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: large ? 5 : 3) {
                HStack(spacing: 5) {
                    Image(systemName: symbol)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(color)
                    Text(title)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                HStack(spacing: 6) {
                    Text(value)
                        .font(.system(size: large ? 16 : 13.5, weight: .semibold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    if let battery {
                        BatteryGlyph(battery: battery, height: large ? 12 : 10)
                    }
                }
                if let detail {
                    Text(detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                Sparkline(values: values, color: color, yMax: yMax)
                    .frame(height: large ? 24 : 14)
                    .opacity(values.isEmpty ? 0 : 1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, large ? 9 : 7)
            .frame(minWidth: large ? 150 : 84, maxWidth: large ? 176 : .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .fill(selected ? color.opacity(0.11) : (hovering ? Theme.raised : Theme.surface))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .strokeBorder(selected ? color.opacity(0.6) : Theme.hairline, lineWidth: selected ? 1.3 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
            .onHover { hovering = $0 }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue([value, detail].compactMap { $0 }.joined(separator: L("，")))
        .accessibilityAddTraits(selected ? AccessibilityTraits([.isButton, .isSelected]) : AccessibilityTraits.isButton)
    }
}
