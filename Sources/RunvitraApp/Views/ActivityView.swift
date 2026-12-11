import AppKit
import Charts
import SwiftUI
import RunvitraCore
import RunvitraMac

// 活动监视器（Activity Monitor）风格的页面：CPU / 内存 / 能耗 / 磁盘 / 网络 / GPU / 缓存
// 七个标签，「显示」菜单筛选（含分层显示），每个标签有自己的列与底部汇总面板。

typealias ActivitySort = ColumnSort<ActivityRow>

struct ActivityRowContext {
    let cpuMode: CPUPercentMode
    let cores: Int
    let parentNames: [Int32: String]
}

struct ActivityRow: Identifiable {
    let record: ProcessRecord
    let isContext: Bool
    let ctx: ActivityRowContext
    /// 分层显示时的层级信息；平铺时为 nil。
    var tree: TreeInfo?

    struct TreeInfo {
        let depth: Int
        let childCount: Int
        let isExpanded: Bool
    }

    var id: ProcessIdentity { record.identity }

    var name: String { record.name }
    var pid: Int { Int(record.pid) }
    var user: String { record.userName }
    var kind: String { record.architecture.label }
    var status: String { record.runState.label }
    var path: String { record.executablePath ?? "" }

    // MARK: 显示

    private var a: ProcessActivity { record.activity }

    func metric<V>(_ title: String, _ m: Measured<V>, heat: Double = 0, _ format: (V) -> String) -> MetricDisplay {
        MetricDisplay.make(title, m, heat: heat, format: format)
    }

    var cpu: MetricDisplay {
        metric("CPU", record.cpuCorePercent, heat: (record.cpuCorePercent.value ?? 0) / Double(max(1, ctx.cores)) / 100) {
            Format.percent(ctx.cpuMode.convert(corePercent: $0, logicalCores: ctx.cores))
        }
        .sourcedFromTop(record.topFilledFields.contains(.cpu))
    }
    var cpuTime: MetricDisplay { metric("CPU 时间", record.cpuTimeTotal) { Format.cpuTime($0) }.sourcedFromTop(record.topFilledFields.contains(.cpuTime)) }
    var threads: MetricDisplay { metric("线程", record.threadCount) { String($0) }.sourcedFromTop(record.topFilledFields.contains(.threads)) }
    var compressed: MetricDisplay { metric("被压缩内存", a.compressedMemory) { Format.bytes($0) }.sourcedFromTop(true) }
    var purgeable: MetricDisplay { metric("可清除内存", a.purgeableMemory) { Format.bytes($0) }.sourcedFromTop(true) }
    var machPorts: MetricDisplay { metric("Mach 端口", a.machPorts) { String($0) }.sourcedFromTop(true) }
    var powerScore: MetricDisplay {
        var m = metric("能耗分数", a.powerScore) { Format.fixed($0, 1) }
        if m.status == .measured {
            m.help += "\n系统 top 工具报告的 POWER 分数（相对值，没有单位）。Apple 没有公开它与活动监视器「能耗影响」的计算关系。"
        }
        return m
    }
    var packetsOut: MetricDisplay { metric("发送的包", a.networkPacketsOutTotal) { Format.count($0) } }
    var packetsIn: MetricDisplay { metric("接收的包", a.networkPacketsInTotal) { Format.count($0) } }
    var wakeups: MetricDisplay { metric("空闲唤醒", a.idleWakeupsRate) { Format.fixed($0, $0 < 10 ? 1 : 0) } }
    var gpu: MetricDisplay { metric("GPU", a.gpuPercent) { Format.percent($0) } }
    var gpuTime: MetricDisplay { metric("GPU 时间", a.gpuTimeTotal) { Format.cpuTime($0) } }
    var memory: MetricDisplay {
        metric("内存", record.memoryFootprint, heat: Double(record.memoryFootprint.value ?? 0) / 4_294_967_296) { Format.bytes($0) }
            .sourcedFromTop(record.topFilledFields.contains(.memory))
    }
    var realMemory: MetricDisplay { metric("实际内存", record.residentMemory) { Format.bytes($0) } }
    var virtualMemory: MetricDisplay { metric("虚拟内存", a.virtualSize) { Format.bytes($0) } }
    var peakMemory: MetricDisplay { metric("峰值内存", a.peakFootprint) { Format.bytes($0) } }
    var runningThreads: MetricDisplay { metric("运行中线程", a.runningThreads) { String($0) } }
    var power: MetricDisplay { metric("CPU 功耗", a.cpuPowerMilliwatts) { Format.power(milliwatts: $0) } }
    var energy: MetricDisplay { metric("累计能耗", a.energyTotalJoules) { Format.energy(joules: $0) } }
    var sleep: MetricDisplay { metric("阻止睡眠", a.preventsSleep) { $0 ? "是" : "否" } }
    var sandbox: MetricDisplay { metric("沙盒", a.sandboxed) { $0 ? "是" : "否" } }
    var windowed: MetricDisplay { metric("窗口", a.hasWindows) { $0 ? "有" : "无" } }
    var writeTotal: MetricDisplay { metric("写入的字节", record.diskWriteTotal) { Format.bytes($0) } }
    var readTotal: MetricDisplay { metric("读取的字节", record.diskReadTotal) { Format.bytes($0) } }
    var writeRate: MetricDisplay { metric("写入速率", record.diskWriteRate) { Format.byteRate($0) } }
    var readRate: MetricDisplay { metric("读取速率", record.diskReadRate) { Format.byteRate($0) } }
    var sentTotal: MetricDisplay { metric("发送的字节", a.networkSentTotal) { Format.bytes($0) } }
    var recvTotal: MetricDisplay { metric("接收的字节", a.networkReceivedTotal) { Format.bytes($0) } }
    var sendRate: MetricDisplay { metric("发送速率", a.networkSendRate) { Format.byteRate($0) } }
    var recvRate: MetricDisplay { metric("接收速率", a.networkReceiveRate) { Format.byteRate($0) } }
    var ports: PortsDisplay { PortsDisplay(a.ports) }
    var parentText: String { "\(ctx.parentNames[record.parentPID] ?? "—") (\(String(record.parentPID)))" }
}

// MARK: - 列配置

enum ActivityColumns {
    static let all = ["name", "cpu", "cpuTime", "threads", "wakeups", "gpu", "gpuTime", "memory", "realMemory", "virtualMemory", "peakMemory", "runningThreads", "power", "energy", "sleep", "sandbox", "windowed", "writeTotal", "readTotal", "writeRate", "readRate", "sentTotal", "recvTotal", "sendRate", "recvRate", "ports", "kind", "pid", "user", "ppid", "pgid", "nice", "status", "start", "path", "compressed", "purgeable", "machPorts", "powerScore", "packetsOut", "packetsIn"]

    static func defaults(for tab: ActivityTab) -> Set<String> {
        switch tab {
        case .cpu: return ["name", "cpu", "cpuTime", "threads", "wakeups", "kind", "gpu", "gpuTime", "pid", "user"]
        case .memory: return ["name", "memory", "compressed", "threads", "machPorts", "realMemory", "pid", "user"]
        case .energy: return ["name", "powerScore", "power", "energy", "sleep", "sandbox", "kind", "pid", "user"]
        case .disk: return ["name", "writeTotal", "readTotal", "writeRate", "readRate", "kind", "pid", "user"]
        case .network: return ["name", "sentTotal", "recvTotal", "packetsOut", "packetsIn", "sendRate", "recvRate", "ports", "pid", "user"]
        case .gpu, .cache: return ["name", "gpu", "gpuTime", "kind", "pid", "user"]
        }
    }

    static func defaultSort(for tab: ActivityTab) -> (ProcessSortKey, Bool) {
        switch tab {
        case .cpu: return (.cpu, false)
        case .memory: return (.memory, false)
        case .energy: return (.power, false)
        case .disk: return (.diskWriteTotal, false)
        case .network: return (.networkSentTotal, false)
        case .gpu, .cache: return (.gpu, false)
        }
    }

    static func customization(for tab: ActivityTab) -> TableColumnCustomization<ActivityRow> {
        var c = TableColumnCustomization<ActivityRow>()
        let visible = defaults(for: tab)
        for id in all { c[visibility: id] = visible.contains(id) ? .visible : .hidden }
        return c
    }
}

// MARK: - 页面

struct ActivityView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var store: ProcessStore
    @ObservedObject var performance: PerformanceStore

    @State private var sortOrder: [ActivitySort] = [ActivitySort(.cpu, order: .reverse)]
    @State private var columns = ActivityColumns.customization(for: .cpu)
    @State private var loadedTab: ActivityTab?
    @State private var showStopDialog = false
    /// 分层显示中被折叠的进程。
    @State private var collapsed: Set<ProcessIdentity> = []
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if model.activityTab == .cache {
                ContentCachePanel()
            } else {
                table
                if model.activityFilter == .recentApps {
                    Divider()
                    RecentQuitAppsStrip(history: model.history, store: store)
                }
                Divider()
                ActivitySummary(tab: model.activityTab, performance: performance, store: store)
            }
        }
        .inspector(isPresented: $model.showActivityInspector) {
            ProcessInspector(store: store, identity: model.activitySelection.count == 1 ? model.activitySelection.first : nil)
                .inspectorColumnWidth(min: 300, ideal: 340, max: 480)
        }
        .confirmationDialog(stopTitle, isPresented: $showStopDialog, titleVisibility: .visible) {
            Button("退出") { model.requestTermination(kind: .quit, rowIDs: selectedRowIDs, confirmed: true) }
            Button("强制退出", role: .destructive) { model.requestTermination(kind: .forceKill, rowIDs: selectedRowIDs, confirmed: true) }
            Button("取消", role: .cancel) {}
        } message: {
            Text(stopMessage)
        }
        .onAppear { switchTab(to: model.activityTab) }
        .onChange(of: model.activityTab) { _, tab in switchTab(to: tab) }
        .onChange(of: columns) { _, value in
            if let loadedTab { settings.save(value, key: SettingsKeys.activityColumnsPrefix + loadedTab.rawValue) }
        }
    }

    // MARK: 顶部

    private var header: some View {
        HStack(spacing: 10) {
            Picker("类别", selection: $model.activityTab) {
                ForEach(ActivityTab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 520)
            .accessibilityLabel("活动监视器类别")

            Spacer(minLength: 8)

            if model.activityTab != .cache {
                Menu {
                    Picker("显示", selection: $model.activityFilter) {
                        ForEach(ProcessViewFilter.allCases) { f in
                            Text(f.title).tag(f)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label(model.activityFilter.title, systemImage: "line.3.horizontal.decrease.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(model.activityFilter.explanation)

                Button {
                    model.showActivityInspector.toggle()
                } label: {
                    Label("检查", systemImage: "info.circle")
                        .labelStyle(.iconOnly)
                }
                .help("检查所选进程（⌘I）")

                Button {
                    showStopDialog = true
                } label: {
                    Label("停止", systemImage: "xmark.octagon")
                        .labelStyle(.iconOnly)
                }
                .help("退出或强制退出所选进程")
                .disabled(model.activitySelection.isEmpty)

                Menu {
                    Menu("向进程发送信号") {
                        ForEach(ProcessSignal.menuOrder) { s in
                            Button(s.title) { model.requestSignal(s) }
                        }
                    }
                    .disabled(model.activitySelection.isEmpty)
                    Button("在检查器中采样进程…") { model.showActivityInspector = true }
                        .disabled(model.activitySelection.count != 1)
                    Section("需要管理员权限") {
                        Button("对所选进程运行 Spindump…") {
                            if let id = model.activitySelection.first, let r = store.recordsByIdentity[id] {
                                model.diagnostics.spindump(target: r, model: model)
                            }
                        }
                        .disabled(model.activitySelection.count != 1 || model.diagnostics.isBusy)
                        Button("对所有进程运行 Spindump…") { model.diagnostics.spindump(target: nil, model: model) }
                            .disabled(model.diagnostics.isBusy)
                        Button("收集系统诊断…") { model.diagnostics.sysdiagnose(model: model) }
                            .disabled(model.diagnostics.isBusy)
                    }
                    Divider()
                    if model.activityFilter == .hierarchical {
                        Button("全部展开") { collapsed.removeAll() }
                        Button("全部折叠") {
                            collapsed = Set((store.result?.processes ?? []).map(\.identity))
                        }
                        Divider()
                    }
                    Button("清除 CPU 历史记录") { performance.clearCPUHistory() }
                    Divider()
                    Button("CPU 使用率窗口") { openWindow(id: FloatingWindowID.cpuUsage) }
                    Button("CPU 历史记录窗口") { openWindow(id: FloatingWindowID.cpuHistory) }
                    Button("GPU 历史记录窗口") { openWindow(id: FloatingWindowID.gpuHistory) }
                    Divider()
                    Button("恢复此标签的默认列") {
                        columns = ActivityColumns.customization(for: model.activityTab)
                    }
                } label: {
                    Label("更多", systemImage: "ellipsis.circle")
                        .labelStyle(.iconOnly)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("更多操作")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: 表格

    @ViewBuilder
    private var table: some View {
        let rows = buildRows()
        let heat = settings.heatColoring
        // 分层与平铺共用一个平铺表格：分层时由名称列自己画缩进和展开箭头（默认全部展开，与活动监视器一致）。
        Table(rows, selection: $model.activitySelection, sortOrder: $sortOrder, columnCustomization: $columns) {
            Group {
                TableColumn("进程名称", sortUsing: ActivitySort(.name)) { row in
                    nameCell(row)
                }
                .width(min: 170, ideal: 240)
                .customizationID("name")
                .disabledCustomizationBehavior(.visibility)
                TableColumn("% CPU", sortUsing: ActivitySort(.cpu)) { MetricCell(metric: $0.cpu, heatEnabled: heat) }
                    .width(min: 54, ideal: 66, max: 100).customizationID("cpu")
                TableColumn("CPU 时间", sortUsing: ActivitySort(.cpuTime)) { MetricCell(metric: $0.cpuTime, heatEnabled: false) }
                    .width(min: 64, ideal: 80, max: 120).customizationID("cpuTime")
                TableColumn("线程", sortUsing: ActivitySort(.threads)) { MetricCell(metric: $0.threads, heatEnabled: false) }
                    .width(min: 40, ideal: 52, max: 80).customizationID("threads")
                TableColumn("空闲唤醒", sortUsing: ActivitySort(.idleWakeups)) { MetricCell(metric: $0.wakeups, heatEnabled: false) }
                    .width(min: 54, ideal: 70, max: 100).customizationID("wakeups")
                TableColumn("% GPU", sortUsing: ActivitySort(.gpu)) { MetricCell(metric: $0.gpu, heatEnabled: false) }
                    .width(min: 50, ideal: 62, max: 100).customizationID("gpu")
                TableColumn("GPU 时间", sortUsing: ActivitySort(.gpuTime)) { MetricCell(metric: $0.gpuTime, heatEnabled: false) }
                    .width(min: 60, ideal: 76, max: 120).customizationID("gpuTime")
                TableColumn("内存", sortUsing: ActivitySort(.memory)) { MetricCell(metric: $0.memory, heatEnabled: heat, tint: Theme.memory) }
                    .width(min: 64, ideal: 86, max: 130).customizationID("memory")
                TableColumn("实际内存", sortUsing: ActivitySort(.realMemory)) { MetricCell(metric: $0.realMemory, heatEnabled: false) }
                    .width(min: 64, ideal: 86, max: 130).customizationID("realMemory")
                TableColumn("虚拟内存", sortUsing: ActivitySort(.virtualMemory)) { MetricCell(metric: $0.virtualMemory, heatEnabled: false) }
                    .width(min: 64, ideal: 86, max: 130).customizationID("virtualMemory")
            }
            Group {
                TableColumn("峰值内存", sortUsing: ActivitySort(.peakMemory)) { MetricCell(metric: $0.peakMemory, heatEnabled: false) }
                    .width(min: 64, ideal: 86, max: 130).customizationID("peakMemory")
                TableColumn("运行中线程", sortUsing: ActivitySort(.runningThreads)) { MetricCell(metric: $0.runningThreads, heatEnabled: false) }
                    .width(min: 56, ideal: 76, max: 110).customizationID("runningThreads")
                TableColumn("CPU 功耗", sortUsing: ActivitySort(.power)) { MetricCell(metric: $0.power, heatEnabled: false) }
                    .width(min: 64, ideal: 84, max: 120).customizationID("power")
                TableColumn("累计能耗", sortUsing: ActivitySort(.energy)) { MetricCell(metric: $0.energy, heatEnabled: false) }
                    .width(min: 64, ideal: 84, max: 120).customizationID("energy")
                TableColumn("阻止睡眠", sortUsing: ActivitySort(.preventingSleep)) { MetricCell(metric: $0.sleep, heatEnabled: false) }
                    .width(min: 56, ideal: 70, max: 100).customizationID("sleep")
                TableColumn("沙盒", sortUsing: ActivitySort(.sandbox)) { MetricCell(metric: $0.sandbox, heatEnabled: false) }
                    .width(min: 40, ideal: 52, max: 80).customizationID("sandbox")
                TableColumn("窗口", sortUsing: ActivitySort(.windowed)) { MetricCell(metric: $0.windowed, heatEnabled: false) }
                    .width(min: 40, ideal: 52, max: 80).customizationID("windowed")
                TableColumn("写入的字节", sortUsing: ActivitySort(.diskWriteTotal)) { MetricCell(metric: $0.writeTotal, heatEnabled: false) }
                    .width(min: 76, ideal: 100, max: 140).customizationID("writeTotal")
                TableColumn("读取的字节", sortUsing: ActivitySort(.diskReadTotal)) { MetricCell(metric: $0.readTotal, heatEnabled: false) }
                    .width(min: 76, ideal: 100, max: 140).customizationID("readTotal")
                TableColumn("写入速率", sortUsing: ActivitySort(.diskWrite)) { MetricCell(metric: $0.writeRate, heatEnabled: false) }
                    .width(min: 70, ideal: 92, max: 130).customizationID("writeRate")
            }
            Group {
                TableColumn("读取速率", sortUsing: ActivitySort(.diskRead)) { MetricCell(metric: $0.readRate, heatEnabled: false) }
                    .width(min: 70, ideal: 92, max: 130).customizationID("readRate")
                TableColumn("发送的字节", sortUsing: ActivitySort(.networkSentTotal)) { MetricCell(metric: $0.sentTotal, heatEnabled: false) }
                    .width(min: 76, ideal: 100, max: 140).customizationID("sentTotal")
                TableColumn("接收的字节", sortUsing: ActivitySort(.networkReceivedTotal)) { MetricCell(metric: $0.recvTotal, heatEnabled: false) }
                    .width(min: 76, ideal: 100, max: 140).customizationID("recvTotal")
                TableColumn("发送速率", sortUsing: ActivitySort(.networkSend)) { MetricCell(metric: $0.sendRate, heatEnabled: false) }
                    .width(min: 70, ideal: 92, max: 130).customizationID("sendRate")
                TableColumn("接收速率", sortUsing: ActivitySort(.networkReceive)) { MetricCell(metric: $0.recvRate, heatEnabled: false) }
                    .width(min: 70, ideal: 92, max: 130).customizationID("recvRate")
                TableColumn("端口", sortUsing: ActivitySort(.ports)) { PortsCell(display: $0.ports) }
                    .width(min: 60, ideal: 120, max: 260).customizationID("ports")
                TableColumn("种类", sortUsing: ActivitySort(.architecture)) { row in Text(row.kind).foregroundStyle(.secondary).lineLimit(1) }
                    .width(min: 50, ideal: 76, max: 120).customizationID("kind")
                TableColumn("PID", sortUsing: ActivitySort(.pid)) { row in Text(String(row.pid)).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing) }
                    .width(min: 44, ideal: 60, max: 90).customizationID("pid")
                TableColumn("用户", sortUsing: ActivitySort(.user)) { row in Text(row.user).lineLimit(1) }
                    .width(min: 60, ideal: 92, max: 160).customizationID("user")
            }
            Group {
                TableColumn("父进程", sortUsing: ActivitySort(.parentPID)) { row in Text(row.parentText).foregroundStyle(.secondary).lineLimit(1) }
                    .width(min: 80, ideal: 140, max: 220).customizationID("ppid")
                TableColumn("进程组", sortUsing: ActivitySort(.processGroup)) { row in Text(row.record.activity.processGroupID.map { String($0) } ?? "—").monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing) }
                    .width(min: 44, ideal: 60, max: 90).customizationID("pgid")
                TableColumn("nice", sortUsing: ActivitySort(.nice)) { row in Text(row.record.nice.map { String($0) } ?? "—").monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing) }
                    .width(min: 36, ideal: 44, max: 70).customizationID("nice")
                TableColumn("状态", sortUsing: ActivitySort(.status)) { row in Text(row.status).foregroundStyle(.secondary) }
                    .width(min: 50, ideal: 64, max: 100).customizationID("status")
                TableColumn("启动时间", sortUsing: ActivitySort(.startTime)) { row in Text(DateText.string(row.record.startDate)).monospacedDigit().foregroundStyle(.secondary) }
                    .width(min: 90, ideal: 140, max: 200).customizationID("start")
                TableColumn("路径", sortUsing: ActivitySort(.path)) { row in Text(row.path.isEmpty ? "无权限读取" : row.path).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(row.path) }
                    .width(min: 120, ideal: 260).customizationID("path")
            }
            Group {
                TableColumn("被压缩内存", sortUsing: ActivitySort(.compressedMemory)) { MetricCell(metric: $0.compressed, heatEnabled: false) }
                    .width(min: 64, ideal: 90, max: 130).customizationID("compressed")
                TableColumn("可清除内存", sortUsing: ActivitySort(.purgeableMemory)) { MetricCell(metric: $0.purgeable, heatEnabled: false) }
                    .width(min: 64, ideal: 90, max: 130).customizationID("purgeable")
                TableColumn("Mach 端口", sortUsing: ActivitySort(.machPorts)) { MetricCell(metric: $0.machPorts, heatEnabled: false) }
                    .width(min: 50, ideal: 70, max: 100).customizationID("machPorts")
                TableColumn("能耗分数", sortUsing: ActivitySort(.powerScore)) { MetricCell(metric: $0.powerScore, heatEnabled: false) }
                    .width(min: 56, ideal: 72, max: 110).customizationID("powerScore")
                TableColumn("发送的包", sortUsing: ActivitySort(.packetsOut)) { MetricCell(metric: $0.packetsOut, heatEnabled: false) }
                    .width(min: 64, ideal: 84, max: 130).customizationID("packetsOut")
                TableColumn("接收的包", sortUsing: ActivitySort(.packetsIn)) { MetricCell(metric: $0.packetsIn, heatEnabled: false) }
                    .width(min: 64, ideal: 84, max: 130).customizationID("packetsIn")
            }
        }
        .contextMenu(forSelectionType: ProcessIdentity.self) { ids in
            contextMenu(ids)
        } primaryAction: { ids in
            if let first = ids.first { model.inspect(first) }
        }
        .onDeleteCommand { showStopDialog = !model.activitySelection.isEmpty }
        .accessibilityLabel("活动监视器进程列表，\(model.activityTab.title)")
        .overlay(alignment: .bottomLeading) {
            footerNote(count: rows.count)
        }
    }

    private func nameCell(_ row: ActivityRow) -> some View {
        HStack(spacing: 5) {
            if let tree = row.tree {
                Color.clear.frame(width: CGFloat(tree.depth) * 14, height: 1)
                if tree.childCount > 0 {
                    Button {
                        if tree.isExpanded { collapsed.insert(row.id) } else { collapsed.remove(row.id) }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .rotationEffect(.degrees(tree.isExpanded ? 90 : 0))
                            .frame(width: 12, height: 14)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help(tree.isExpanded ? "折叠 \(tree.childCount) 个子进程" : "展开 \(tree.childCount) 个子进程")
                    .accessibilityLabel(tree.isExpanded ? "折叠" : "展开")
                } else {
                    Color.clear.frame(width: 12, height: 1)
                }
            }
            FileIcon(path: row.record.executablePath)
            Text(row.name)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(row.isContext ? HierarchicalShapeStyle.secondary : HierarchicalShapeStyle.primary)
        }
        .help(row.isContext ? "不符合当前筛选，为显示层级关系而保留" : row.path)
    }

    @ViewBuilder
    private func contextMenu(_ ids: Set<ProcessIdentity>) -> some View {
        let records = ids.compactMap { store.recordsByIdentity[$0] }
        Button("检查") { if let first = ids.first { model.inspect(first) } }
            .disabled(ids.count != 1)
        Divider()
        Button("退出") { model.requestTermination(kind: .quit, rowIDs: Set(ids.map(AppModel.rowID(for:)))) }
            .disabled(records.isEmpty)
        Button("强制退出…") { model.requestTermination(kind: .forceKill, rowIDs: Set(ids.map(AppModel.rowID(for:)))) }
            .disabled(records.isEmpty)
        Menu("向进程发送信号") {
            ForEach(ProcessSignal.menuOrder) { s in
                Button(s.title) { model.requestSignal(s, identities: ids) }
            }
        }
        .disabled(records.isEmpty)
        Divider()
        Button("在访达中显示") { model.revealInFinder(records) }
            .disabled(records.isEmpty)
        Button("拷贝 PID") { model.copyToPasteboard(records.map { String($0.pid) }.joined(separator: "\n")) }
            .disabled(records.isEmpty)
        Button("只显示所选进程") {
            model.activitySelection = ids
            model.activityFilter = .selected
        }
        .disabled(records.isEmpty)
    }

    @ViewBuilder
    private func footerNote(count: Int) -> some View {
        let undecidable = model.activityFilter.undecidableCount(store.result?.processes ?? [])
        if count == 0 {
            VStack(spacing: 4) {
                Text(store.result == nil ? "等待首次采样…" : "没有符合条件的进程")
                    .foregroundStyle(.secondary)
                if undecidable > 0 {
                    Text("另有 \(undecidable) 个进程无法判断（属于其他用户，读不到数据）。")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
        }
    }

    // MARK: 行

    private func buildRows() -> [ActivityRow] {
        let records = store.result?.processes ?? []
        let search = ProcessSearch(model.searchText)
        let filter = model.activityFilter
        let selected = model.frozenSelection
        let uid = getuid()
        let sort = sortOrder.first?.processSort ?? ProcessSort.default
        let ctx = ActivityRowContext(
            cpuMode: settings.cpuMode,
            cores: store.logicalCores,
            parentNames: Dictionary(records.map { ($0.pid, $0.name) }, uniquingKeysWith: { a, _ in a })
        )
        let appPIDs = Set((store.result?.apps ?? []).filter(\.isRegular).map(\.pid))
        let include: (ProcessRecord) -> Bool = { r in
            filter.includes(r, currentUID: uid, selected: selected, appPIDs: appPIDs) && search.matches(r)
        }
        if filter == .hierarchical {
            var out: [ActivityRow] = []
            func visit(_ n: ProcessTreeNode, depth: Int) {
                let expanded = !collapsed.contains(n.record.identity)
                out.append(ActivityRow(record: n.record, isContext: n.isContextOnly, ctx: ctx,
                                       tree: .init(depth: depth, childCount: n.children.count, isExpanded: expanded)))
                if expanded {
                    for child in n.children { visit(child, depth: depth + 1) }
                }
            }
            for root in ProcessTree.build(records, sort: sort, include: include) { visit(root, depth: 0) }
            return out
        }
        return records.filter(include).sorted(by: sort.areInIncreasingOrder).map {
            ActivityRow(record: $0, isContext: false, ctx: ctx)
        }
    }

    private func switchTab(to tab: ActivityTab) {
        guard loadedTab != tab else { return }
        loadedTab = nil
        columns = settings.load(TableColumnCustomization<ActivityRow>.self, key: SettingsKeys.activityColumnsPrefix + tab.rawValue)
            ?? ActivityColumns.customization(for: tab)
        let (key, ascending) = ActivityColumns.defaultSort(for: tab)
        sortOrder = [ActivitySort(key, order: ascending ? .forward : .reverse)]
        loadedTab = tab
    }

    // MARK: 停止

    private var selectedRowIDs: Set<String> { Set(model.activitySelection.map(AppModel.rowID(for:))) }

    private var stopTitle: String {
        let records = model.activitySelection.compactMap { store.recordsByIdentity[$0] }
        if records.count == 1 { return "确定要退出「\(records[0].name)」吗？" }
        return "确定要退出 \(records.count) 个进程吗？"
    }

    private var stopMessage: String {
        let records = model.activitySelection.compactMap { store.recordsByIdentity[$0] }
        var lines = ["「退出」会请求进程正常退出，应用可以先保存数据；「强制退出」会立即结束进程，未保存的数据会丢失。"]
        for r in records {
            if case .critical(let warning) = TerminationGuard.protection(pid: r.pid, name: r.name, ownPID: ProcessControl.ownPID) {
                lines.append("⚠️ " + warning)
            }
        }
        lines.append("执行前会再次核对 PID 与启动时间。")
        return lines.joined(separator: "\n")
    }
}

// MARK: - 底部汇总面板

struct ActivitySummary: View {
    let tab: ActivityTab
    @ObservedObject var performance: PerformanceStore
    @ObservedObject var store: ProcessStore
    @State private var diskShowsData = true
    @State private var networkShowsData = true

    var body: some View {
        HStack(alignment: .top, spacing: 22) {
            switch tab {
            case .cpu: cpuPanel
            case .memory: memoryPanel
            case .energy: energyPanel
            case .disk: diskPanel
            case .network: networkPanel
            case .gpu, .cache: gpuPanel
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(height: 158)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
    }

    private var s: SystemMetrics { performance.system }

    // CPU：系统 / 用户 / 空闲，CPU 负载图，线程与进程数。
    @ViewBuilder private var cpuPanel: some View {
        SummaryColumn(rows: [
            ("系统", Format.measured(s.cpu) { Format.percent($0.system * 100) }, .red),
            ("用户", Format.measured(s.cpu) { Format.percent(($0.user + $0.nice) * 100) }, .blue),
            ("空闲", Format.measured(s.cpu) { Format.percent($0.idle * 100) }, nil),
        ])
        SummaryChart(title: "CPU 负载", series: [
            ChartSeries(id: "user", name: "用户", color: .blue, values: performance.cpuUser.values),
            ChartSeries(id: "system", name: "系统", color: .red, values: performance.cpuSystem.values),
        ], interval: performance.interval, yMax: 100) { Format.percent($0, digits: 0) }
        SummaryColumn(rows: [
            ("线程", partial(performance.threadTotal) { String($0) }, nil),
            ("进程", String(performance.processCount), nil),
            ("平均负载", s.loadAverage.map { $0.map { Format.fixed($0, 2) }.joined(separator: "  ") } ?? "读取失败", nil),
        ])
    }

    @ViewBuilder private var memoryPanel: some View {
        let m = s.memory.value
        SummaryChart(title: "内存压力" + (m?.pressure.value.map { "：" + $0.label } ?? ""), series: [
            ChartSeries(id: "pressure", name: "已用", color: pressureColor(m?.pressure.value), values: performance.memoryPressure.values),
        ], interval: performance.interval, yMax: 100) { Format.percent($0, digits: 0) }
        SummaryColumn(rows: [
            ("物理内存", m.map { Format.bytes($0.totalBytes) } ?? "—", nil),
            ("已使用内存", m.map { Format.bytes($0.usedBytes) } ?? "—", nil),
            ("已缓存文件", m.map { Format.bytes($0.cachedFilesBytes) } ?? "—", nil),
            ("已使用的交换", m.map { Format.measured($0.swapUsedBytes) { Format.bytes($0) } } ?? "—", nil),
        ])
        SummaryColumn(rows: [
            ("App 内存", m.map { Format.bytes($0.appBytes) } ?? "—", .orange),
            ("联动内存", m.map { Format.bytes($0.wiredBytes) } ?? "—", .red),
            ("被压缩", m.map { Format.bytes($0.compressedBytes) } ?? "—", .purple),
        ])
    }

    @ViewBuilder private var energyPanel: some View {
        SummaryChart(title: "CPU 功耗（可读取的进程合计）", series: [
            ChartSeries(id: "power", name: "功耗", color: .green, values: performance.processPower.values),
        ], interval: performance.interval, yMax: nil) { Format.power(milliwatts: $0) }
        SummaryColumn(rows: [
            ("合计", partial(performance.powerTotal) { Format.power(milliwatts: $0) }, nil),
            ("说明", "内核统计的 CPU 能耗，不是活动监视器的「能耗影响」", nil),
        ])
        if let b = s.battery.value {
            SummaryColumn(rows: [
                ("剩余电量", Format.percent(b.chargePercent, digits: 0), nil),
                (b.isCharging ? "充满所需" : "剩余时间", Format.measured(b.timeRemaining) { Format.duration($0) }, nil),
                ("电源", b.powerSource.title + "，" + b.stateTitle, nil),
                ("电池状况", b.health ?? "未报告", nil),
            ])
        } else {
            SummaryColumn(rows: [("电池", s.battery.status == .unsupported ? "这台 Mac 没有电池" : s.battery.status.shortLabel, nil)])
        }
    }

    @ViewBuilder private var diskPanel: some View {
        let t = s.diskTotals
        SummaryColumn(rows: [
            ("读取次数", Format.count(t.readOps), .blue),
            ("写入次数", Format.count(t.writeOps), .red),
            ("每秒读取次数", Format.measured(s.totalDiskReadOpsRate) { Format.fixed($0, 0) }, nil),
            ("每秒写入次数", Format.measured(s.totalDiskWriteOpsRate) { Format.fixed($0, 0) }, nil),
        ])
        VStack(alignment: .leading, spacing: 4) {
            Picker("", selection: $diskShowsData) {
                Text("数据").tag(true)
                Text("IO").tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 120)
            .controlSize(.small)
            if diskShowsData {
                SummaryChart(title: nil, series: [
                    ChartSeries(id: "r", name: "读取", color: .blue, values: performance.diskReadTotal.values),
                    ChartSeries(id: "w", name: "写入", color: .red, values: performance.diskWriteTotal.values),
                ], interval: performance.interval, yMax: nil) { Format.byteRate($0) }
            } else {
                SummaryChart(title: nil, series: [
                    ChartSeries(id: "r", name: "读取", color: .blue, values: performance.diskReadOps.values),
                    ChartSeries(id: "w", name: "写入", color: .red, values: performance.diskWriteOps.values),
                ], interval: performance.interval, yMax: nil) { Format.fixed($0, 0) + "/秒" }
            }
        }
        SummaryColumn(rows: [
            ("读取的数据", Format.bytes(t.bytesRead), .blue),
            ("写入的数据", Format.bytes(t.bytesWritten), .red),
            ("每秒读取数据", Format.measured(s.totalDiskReadRate) { Format.byteRate($0) }, nil),
            ("每秒写入数据", Format.measured(s.totalDiskWriteRate) { Format.byteRate($0) }, nil),
        ])
    }

    @ViewBuilder private var networkPanel: some View {
        let t = s.networkTotals
        SummaryColumn(rows: [
            ("接收的包", Format.count(t.packetsIn), .blue),
            ("发送的包", Format.count(t.packetsOut), .red),
            ("每秒接收包", Format.measured(s.totalReceivePacketRate) { Format.fixed($0, 0) }, nil),
            ("每秒发送包", Format.measured(s.totalSendPacketRate) { Format.fixed($0, 0) }, nil),
        ])
        VStack(alignment: .leading, spacing: 4) {
            Picker("", selection: $networkShowsData) {
                Text("数据").tag(true)
                Text("包").tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 120)
            .controlSize(.small)
            if networkShowsData {
                SummaryChart(title: nil, series: [
                    ChartSeries(id: "in", name: "接收", color: .blue, values: performance.netReceiveTotal.values),
                    ChartSeries(id: "out", name: "发送", color: .red, values: performance.netSendTotal.values),
                ], interval: performance.interval, yMax: nil) { Format.byteRate($0) }
            } else {
                SummaryChart(title: nil, series: [
                    ChartSeries(id: "in", name: "接收", color: .blue, values: performance.netPacketsIn.values),
                    ChartSeries(id: "out", name: "发送", color: .red, values: performance.netPacketsOut.values),
                ], interval: performance.interval, yMax: nil) { Format.fixed($0, 0) + "/秒" }
            }
        }
        SummaryColumn(rows: [
            ("接收的数据", Format.bytes(t.bytesIn), .blue),
            ("发送的数据", Format.bytes(t.bytesOut), .red),
            ("每秒接收数据", Format.measured(s.totalReceiveRate) { Format.byteRate($0) }, nil),
            ("每秒发送数据", Format.measured(s.totalSendRate) { Format.byteRate($0) }, nil),
        ])
    }

    @ViewBuilder private var gpuPanel: some View {
        if let gpu = s.gpus.first {
            SummaryChart(title: gpu.name, series: [
                ChartSeries(id: gpu.id, name: "利用率", color: .cyan, values: performance.gpuUtilization[gpu.id]?.values ?? []),
            ], interval: performance.interval, yMax: 100) { Format.percent($0, digits: 0) }
            SummaryColumn(rows: [
                ("利用率", Format.measured(gpu.utilization) { Format.percent($0, digits: 0) }, nil),
                ("渲染器", Format.measured(gpu.rendererUtilization) { Format.percent($0, digits: 0) }, nil),
                ("拼贴器", Format.measured(gpu.tilerUtilization) { Format.percent($0, digits: 0) }, nil),
                ("使用中的内存", Format.measured(gpu.memoryInUse) { Format.bytes($0) }, nil),
            ])
        } else {
            Text("没有检测到 GPU。").foregroundStyle(.secondary)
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
        .font(.callout)
        .frame(minWidth: 170, alignment: .leading)
    }
}

private struct SummaryChart: View {
    let title: String?
    let series: [ChartSeries]
    let interval: TimeInterval
    let yMax: Double?
    let format: (Double) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title {
                Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            UsageChart(series: series, interval: interval, yMax: yMax, accessibilityTitle: title ?? series.map(\.name).joined(separator: "、"), format: format)
                .frame(minWidth: 220, maxWidth: .infinity)
                .padding(6)
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 6))
                .overlay {
                    if series.allSatisfy({ $0.values.allSatisfy { $0 == nil } }) {
                        Text("没有数据：本机不提供，或只能读取到无权限的进程")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(6)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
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
                VStack(alignment: .leading, spacing: 2) {
                    Text("内容缓存").font(.headline)
                    Text("内容缓存在本机保存 Apple 软件更新和 iCloud 数据的副本，供局域网内的其他设备使用。活动监视器只在开启内容缓存时显示此标签；Runvitra 通过系统的 AssetCacheManagerUtil 只读查询状态。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
                Spacer()
                Button(loading ? "正在读取…" : "读取状态") { load() }
                    .disabled(loading)
                Button("打开共享设置") {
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
                    TableColumn("项目", value: \.key)
                    TableColumn("值", value: \.value)
                }
            } else if error == nil {
                Text(loadedAt == nil ? "点按「读取状态」查询。" : "没有返回任何状态。")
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
                        error = "内容缓存没有开启（系统设置 › 通用 › 共享 › 内容缓存）。"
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
        case let b as Bool: return b ? "是" : "否"
        case let n as NSNumber: return n.stringValue
        case let s as String: return s
        case let a as [Any]: return a.isEmpty ? "（无）" : a.map { describe($0) }.joined(separator: "，")
        case let d as [String: Any]: return d.keys.sorted().map { "\($0)=\(describe(d[$0] as Any))" }.joined(separator: "，")
        default: return String(describing: value)
        }
    }
}


// MARK: - 过去 12 小时内已退出的应用

/// 「过去 12 小时内的应用」视图下方：Runvitra 记录到、现在已经退出的应用。
/// 正在运行的应用在上面的表格里；这里只列已退出的，并注明 Runvitra 实际记录了多久。
private struct RecentQuitAppsStrip: View {
    @ObservedObject var history: HistoryController
    @ObservedObject var store: ProcessStore

    var body: some View {
        let info = history.recentQuitApps(running: store.result?.apps ?? [])
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("已退出（\(info.apps.count)）")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(coverageText(info.covered))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Spacer()
                if !history.state.isRecording {
                    Pill(text: history.state.title, color: .orange, systemImage: "pause.circle")
                }
            }
            if info.apps.isEmpty {
                Text("过去 12 小时内没有记录到已退出的应用。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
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
        .accessibilityLabel("过去 12 小时内已退出的应用")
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
        .background(Theme.groupFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .help("\(app.name)\n最后运行：\(DateText.string(app.lastSeen))\nRunvitra 看到的启动次数：\(app.launches)" + (app.bundlePath.map { "\n\($0)" } ?? ""))
        .accessibilityElement(children: .combine)
    }

    private func detail(_ app: RecentAppRecord, usage: HistoryUsage?) -> String {
        var parts = ["\(Self.relative.localizedString(for: app.lastSeen, relativeTo: Date()))退出"]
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
        if covered >= window - 60 { return "Runvitra 在过去 12 小时内一直在记录" }
        return "Runvitra 在过去 12 小时内记录了 \(Format.duration(covered))；未记录的时段里运行过的应用不在这里"
    }

    private static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f
    }()
}
