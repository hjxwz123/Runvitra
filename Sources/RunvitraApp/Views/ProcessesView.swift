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
    let recordIndex: ProcessRecordIndex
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
    var serviceLabel: String? = nil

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

    /// 操作只从实际展示的行取目标，不通过应用 PID 恢复整组。
    var item: ProcessItem? {
        switch kind {
        case .section: return nil
        case .group(let g): return .group(g)
        case .process(let r): return .single(r)
        }
    }

    /// 非汇总列和检查器使用同一可见进程。
    var primary: ProcessRecord? {
        switch kind {
        case .section: return nil
        case .group(let g): return g.primary
        case .process(let r): return r
        }
    }

    var name: String {
        switch kind {
        case .section(let c, let n): return "\(c.title) · \(n)"
        case .group(let g): return g.app.name
        case .process(let r): return serviceLabel ?? r.name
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
        if case .group(let g) = kind, let main = g.main, main.identity == g.primary?.identity {
            return g.app.bundlePath ?? g.app.executablePath ?? main.executablePath ?? ""
        }
        return primary?.executablePath ?? ""
    }
    var parentText: String {
        guard let r = primary else { return "" }
        return "\(ctx.recordIndex.parent(of: r)?.name ?? "—") (\(String(r.parentPID)))"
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
        // 「否」留空：整列重复的「否」只是噪音，悬停和辅助功能仍读出「否」。
        var display = MetricDisplay.make(title, Measured<Bool>.value(false)) { _ in no }
        display.text = ""
        return display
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
}

// MARK: - 页面

struct ProcessesView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var store: ProcessStore
    let performance: PerformanceStore

    @State private var userSort: (lens: ProcessLens, order: ProcSort)?
    // 切换透镜时第一次布局就采用该页默认排序，不按上一列重排两次。
    private var activeSort: ProcSort {
        if let userSort, userSort.lens == model.processLens { return userSort.order }
        return ProcSort(model.processLens.defaultSort, order: .reverse)
    }
    @State private var pageLayout = PageLayout(size: .zero)
    @State private var rowCache = RowCache()

    final class RowCache {
        struct Key: Equatable {
            let sequence: Int
            let search: String
            let filter: ProcessViewFilter
            let frozenSelection: Set<ProcessIdentity>
            let layout: ProcessLayout
            let expandedGroups: Set<String>
            let collapsedTree: Set<ProcessIdentity>
            let sort: ProcessSort
            let cpuMode: CPUPercentMode
            let totalMemory: UInt64
        }

        var revision = UUID()
        var sectionOrders: [ProcessCategory: ProcessItemOrder] = [:]
        var key: Key?
        var rows: [ProcRow] = [] { didSet { cachedSelection = nil } }

        // 表格、检查器和命令共用选中行下标。只在行版本或选择变化时扫描，不建立第二份全表索引。
        private var cachedSelection: Set<String>?
        private var indexes = IndexSet()

        func selectedIndexes(for ids: Set<String>) -> IndexSet {
            if cachedSelection != ids {
                cachedSelection = ids
                indexes = []
                if !ids.isEmpty {
                    for i in rows.indices where ids.contains(rows[i].id) && !rows[i].isSection {
                        indexes.insert(i)
                        if indexes.count == ids.count { break }
                    }
                }
            }
            return indexes
        }

        func items(for ids: Set<String>) -> [ProcessItem] {
            selectedIndexes(for: ids).compactMap { rows[$0].item }
        }
    }

    private struct PageLayout: Equatable {
        let compactWidth: Bool
        let summaryHeight: CGFloat?

        init(size: CGSize) {
            compactWidth = size.width > 0 && size.width < 860
            // 窗口较矮时汇总区先变矮，再隐藏（「显示汇总」仍保持开启）。
            if size.height > 0 && size.height < 600 {
                summaryHeight = nil
            } else {
                summaryHeight = size.height >= 600 && size.height < 700 ? 118 : 150
            }
        }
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
                    if model.showSummary && model.processLens != .overview, let height = pageLayout.summaryHeight {
                        Rectangle().fill(Theme.hairline).frame(height: 1)
                        LensSummary(lens: model.processLens, performance: performance, thermal: model.thermal, height: height)
                    }
                }
                .cardContainer()
                if model.showInspector {
                    ProcessInspector(store: store, identity: model.inspectedIdentity)
                        .frame(width: pageLayout.compactWidth ? 290 : 330)
                        .cardContainer()
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
        .padding(.horizontal, Theme.pagePadding)
        .padding(.bottom, Theme.panelInset)
        // 侧栏动画逐帧改变页面宽度。只在跨过布局阈值时更新状态，避免每帧重排进程数据。
        .onGeometryChange(for: PageLayout.self) { proxy in
            PageLayout(size: proxy.size)
        } action: { layout in
            pageLayout = layout
        }
        .confirmationDialog(stopTitle, isPresented: $model.showStopDialog, titleVisibility: .visible, presenting: model.stopSelection) { items in
            Button(L("退出")) { model.requestTermination(kind: .quit, items: items, confirmed: true) }
            Button(L("强制退出"), role: .destructive) { model.requestTermination(kind: .forceKill, items: items, confirmed: true) }
            Button(L("取消"), role: .cancel) {}
        } message: { items in
            Text(stopMessage(items))
        }
        .onChange(of: model.processLens) { _, _ in if userSort != nil { userSort = nil } }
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
        if RenderCounter.hideProcessTable {
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.result == nil {
            VStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(L("正在采样…")).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let rows = currentRows()
            ProcessTable(rows: rows, rowRevision: rowCache.revision, model: model, lens: model.processLens, layout: model.processLayout,
                         heat: settings.heatColoring, resetToken: model.columnsResetToken,
                         selection: model.processSelection, selectedIndexes: rowCache.selectedIndexes(for: model.processSelection), sort: Binding(
                            get: { activeSort }, set: { userSort = (model.processLens, $0) }))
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

    // MARK: 行

    private func currentRows() -> [ProcRow] {
        guard let result = store.result else { return [] }
        let key = RowCache.Key(
            sequence: result.sequence, search: model.searchText, filter: model.processFilter,
            frozenSelection: model.frozenSelection, layout: model.processLayout,
            expandedGroups: model.expandedGroups, collapsedTree: model.collapsedTree,
            sort: activeSort.processSort, cpuMode: settings.cpuMode,
            totalMemory: result.system.memory.value?.totalBytes ?? 0
        )
        if rowCache.key != key {
            rowCache.rows = RenderCounter.measure("buildRows") { buildRows(result, key: key) }
            rowCache.key = key
            rowCache.revision = UUID()
        }
        if model.processRows !== rowCache { model.processRows = rowCache }
        return rowCache.rows
    }

    private func buildRows(_ result: SamplingResult, key: RowCache.Key) -> [ProcRow] {
        let records = result.processes
        let search = ProcessSearch(key.search)
        let searching = !key.search.trimmingCharacters(in: .whitespaces).isEmpty
        let filter = key.filter
        let selected = key.frozenSelection
        let uid = getuid()
        let sort = key.sort
        let ctx = ProcRowContext(
            cpuMode: key.cpuMode,
            cores: store.logicalCores,
            totalMemory: key.totalMemory,
            recordIndex: store.recordIndex,
            trends: store.trends
        )
        let appPIDs: Set<Int32> = filter == .recentApps ? Set(result.apps.filter(\.isRegular).map(\.pid)) : []
        let passes: (ProcessRecord) -> Bool = { filter.includes($0, currentUID: uid, selected: selected, appPIDs: appPIDs) }

        switch key.layout {
        case .flat:
            return records.filter { passes($0) && search.matches($0) }.sorted(by: sort.areInIncreasingOrder).map {
                ProcRow(id: AppModel.rowID(for: $0.identity), kind: .process($0), depth: 0, childCount: 0, isExpanded: false, isContext: false, ctx: ctx)
            }

        case .tree:
            var out: [ProcRow] = []
            let collapsed = key.collapsedTree
            func visit(_ n: ProcessTreeNode, depth: Int) {
                let expanded = !collapsed.contains(n.record.identity)
                out.append(ProcRow(id: AppModel.rowID(for: n.record.identity), kind: .process(n.record), depth: depth,
                                   childCount: n.children.count, isExpanded: expanded, isContext: n.isContextOnly, ctx: ctx))
                if expanded { for child in n.children { visit(child, depth: depth + 1) } }
            }
            for root in ProcessTree.build(records, sort: sort, include: { passes($0) && search.matches($0) }) { visit(root, depth: 0) }
            return out

        case .grouped:
            var sections = filter == .all ? store.sections : ProcessGrouper.filter(store.sections, including: passes)
            if searching { sections = search.filter(sections) }
            var out: [ProcRow] = []
            for section in sections where !section.items.isEmpty {
                out.append(ProcRow(id: "section:" + section.category.rawValue, kind: .section(section.category, section.processCount),
                                   depth: 0, childCount: 0, isExpanded: false, isContext: false, ctx: ctx))
                let indices = rowCache.sectionOrders[section.category, default: ProcessItemOrder()].indices(for: section.items, sort: sort)
                for index in indices {
                    let item = section.items[index]
                    switch item {
                    case .single(let r):
                        out.append(ProcRow(id: AppModel.rowID(for: r.identity), kind: .process(r), depth: 0, childCount: 0, isExpanded: false, isContext: false, ctx: ctx))
                    case .group(let g):
                        let id = g.id
                        let expanded = searching || (!key.expandedGroups.isEmpty && key.expandedGroups.contains(g.expansionID))
                        out.append(ProcRow(id: id, kind: .group(g), depth: 0, childCount: g.visibleMembers.count, isExpanded: expanded, isContext: false, ctx: ctx))
                        if expanded {
                            for r in g.visibleMembers.sorted(by: sort.areInIncreasingOrder) {
                                out.append(ProcRow(id: AppModel.rowID(for: r.identity), kind: .process(r), depth: 1,
                                                   childCount: 0, isExpanded: false, isContext: false, ctx: ctx,
                                                   serviceLabel: g.attributedServices[r.identity]))
                            }
                        }
                    }
                }
            }
            return out
        }
    }

    // MARK: 停止

    private var stopTitle: String {
        guard let items = model.stopSelection else { return "" }
        let records = items.compactMap(\.primary)
        if records.count == 1 { return L("要退出「\(records[0].name)」吗？") }
        return L("要退出 \(records.count) 个进程吗？")
    }

    private func stopMessage(_ items: [ProcessItem]) -> String {
        var lines = [L("强制退出会丢失未保存的数据。")]
        var seen = Set<ProcessIdentity>()
        let targets = items.flatMap { $0.terminationRecords(for: .forceKill, in: store.recordIndex) }
            .filter { seen.insert($0.identity).inserted }
        lines += targets.prefix(6).map { L("· \($0.name)（PID \($0.pid)）") }
        if targets.count > 6 { lines.append(L("· 以及另外 \(targets.count - 6) 个进程")) }
        for r in targets {
            if case .critical(let warning) = TerminationGuard.protection(pid: r.pid, name: r.name, ownPID: ProcessControl.ownPID) {
                lines.append("⚠️ " + warning)
            }
        }
        return lines.joined(separator: "\n")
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
                         axis: performance.axis, values: info.values, yMax: info.yMax, selected: model.processLens == lens,
                         battery: lens == .energy ? performance.system.battery.value : nil) {
                    if model.processLens != lens { model.processLens = lens }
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
    let axis: SampleTimeline.Axis
    var values: [Double?] = []
    var yMax: Double? = nil
    let selected: Bool
    var large = false
    /// 性能页一行放得下时铺满整行，否则（横向滚动时）保持固定宽度。
    var fill = false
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
                Sparkline(values: values, color: color, yMax: yMax, axis: axis)
                    .frame(height: large ? 24 : 14)
                    .opacity(values.isEmpty ? 0 : 1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, large ? 9 : 7)
            .frame(minWidth: large ? 150 : 84, maxWidth: large && !fill ? 176 : .infinity, alignment: .leading)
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
