import SwiftUI
import RunvitraCore
import RunvitraMac

/// 进程表的一行：分段标题、应用组或单个进程。
struct ProcessRow: Identifiable {
    enum Kind {
        case section(ProcessCategory, Int)
        case group(ProcessGroup)
        case process(ProcessRecord)
    }

    let id: String
    let kind: Kind
    var children: [ProcessRow]?
    let name: String
    let subtitle: String?
    let iconPath: String?
    let pid: String
    let ports: PortsDisplay
    let user: String
    let status: String
    let cpu: MetricDisplay
    let memory: MetricDisplay
    let diskRead: MetricDisplay
    let diskWrite: MetricDisplay
    let threads: MetricDisplay
    let network: MetricDisplay
    let gpu: MetricDisplay
    let architecture: String
    let path: String
    let cpuTime: String
    let startTime: String

    var isSection: Bool {
        if case .section = kind { return true }
        return false
    }

    static func sort(from order: [ColumnSort<ProcessRow>]) -> ProcessSort {
        order.first?.processSort ?? .default
    }
}

/// 把分组后的进程转换成表格行。
struct ProcessRowBuilder {
    let cpuMode: CPUPercentMode
    let logicalCores: Int
    let totalMemory: UInt64

    static let startFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .medium
        return f
    }()

    func cpuText(_ corePercent: Double) -> String {
        Format.percent(cpuMode.convert(corePercent: corePercent, logicalCores: logicalCores))
    }

    func cpuHeat(_ corePercent: Double) -> Double {
        corePercent / Double(max(1, logicalCores)) / 100 * 2.5
    }

    func memoryHeat(_ bytes: UInt64) -> Double {
        totalMemory > 0 ? Double(bytes) / Double(totalMemory) * 8 : 0
    }

    func row(for record: ProcessRecord) -> ProcessRow {
        ProcessRow(
            id: AppModel.rowID(for: record.identity),
            kind: .process(record),
            children: nil,
            name: record.name,
            subtitle: nil,
            iconPath: record.executablePath,
            pid: String(record.pid),
            ports: PortsDisplay(record.activity.ports),
            user: record.userName,
            status: record.runState.label,
            cpu: MetricDisplay.make("CPU", record.cpuCorePercent, heat: record.cpuCorePercent.value.map(cpuHeat) ?? 0, format: cpuText)
                .sourcedFromTop(record.topFilledFields.contains(.cpu)),
            memory: MetricDisplay.make("内存", record.memoryFootprint, heat: record.memoryFootprint.value.map(memoryHeat) ?? 0) { Format.bytes($0) }
                .sourcedFromTop(record.topFilledFields.contains(.memory)),
            diskRead: .make("磁盘读取", record.diskReadRate) { Format.byteRate($0) },
            diskWrite: .make("磁盘写入", record.diskWriteRate) { Format.byteRate($0) },
            threads: MetricDisplay.make("线程", record.threadCount) { String($0) }
                .sourcedFromTop(record.topFilledFields.contains(.threads)),
            network: .make("网络", record.networkRate) { Format.bitRate($0) },
            gpu: .make("GPU", record.gpuPercent) { Format.percent($0) },
            architecture: record.architecture.label,
            path: record.executablePath ?? "无权限读取",
            cpuTime: Format.measured(record.cpuTimeTotal) { Format.duration($0) },
            startTime: Self.startFormatter.string(from: record.startDate)
        )
    }

    func row(for group: ProcessGroup) -> ProcessRow {
        let first = group.main ?? group.helpers.first
        let count = group.members.count
        return ProcessRow(
            id: group.id,
            kind: .group(group),
            children: group.visibleMembers.map(row(for:)),
            name: group.app.name,
            subtitle: count > 1 ? "(\(count))" : nil,
            iconPath: group.app.bundlePath ?? group.app.executablePath,
            pid: String(group.app.pid),
            ports: PortsDisplay(group.ports.ports, missing: group.ports.missing),
            user: first?.userName ?? "",
            status: first?.runState.label ?? "",
            cpu: .make("CPU", group.cpu, heat: group.cpu.total.value.map(cpuHeat) ?? 0, format: cpuText),
            memory: .make("内存", group.memory, heat: group.memory.total.value.map(memoryHeat) ?? 0) { Format.bytes($0) },
            diskRead: .make("磁盘读取", group.diskRead) { Format.byteRate($0) },
            diskWrite: .make("磁盘写入", group.diskWrite) { Format.byteRate($0) },
            threads: .make("线程", group.threads) { String($0) },
            network: .make("网络", group.network) { Format.bitRate($0) },
            gpu: .make("GPU", group.gpu) { Format.percent($0) },
            architecture: first?.architecture.label ?? "",
            path: group.app.bundlePath ?? group.app.executablePath ?? "",
            cpuTime: "",
            startTime: first.map { Self.startFormatter.string(from: $0.startDate) } ?? ""
        )
    }

    func row(for item: ProcessItem) -> ProcessRow {
        switch item {
        case .group(let g): return row(for: g)
        case .single(let r): return row(for: r)
        }
    }

    func header(_ category: ProcessCategory, count: Int) -> ProcessRow {
        ProcessRow(
            id: "section:" + category.rawValue,
            kind: .section(category, count),
            children: nil,
            name: "\(category.title)（\(count)）",
            subtitle: nil, iconPath: nil, pid: "", ports: .empty, user: "", status: "",
            cpu: .empty, memory: .empty, diskRead: .empty, diskWrite: .empty, threads: .empty, network: .empty, gpu: .empty,
            architecture: "", path: "", cpuTime: "", startTime: ""
        )
    }

    /// 按类型分段时，分段标题是独立的一行，后面跟着该段的项；否则所有项合在一起排序。
    func rows(sections: [ProcessSection], sort: ProcessSort, grouped: Bool) -> [ProcessRow] {
        if grouped {
            var result: [ProcessRow] = []
            for section in sort.sort(sections) {
                result.append(header(section.category, count: section.processCount))
                result.append(contentsOf: section.items.map(row(for:)))
            }
            return result
        }
        return sort.flatten(sections).map(row(for:))
    }
}

struct ProcessesView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var store: ProcessStore
    @ObservedObject var performance: PerformanceStore

    @State private var sortOrder: [ColumnSort<ProcessRow>] = [ColumnSort(.cpu, order: .reverse)]
    @State private var columnCustomization = TableColumnCustomization<ProcessRow>()
    @State private var didLoadColumns = false

    var body: some View {
        let builder = ProcessRowBuilder(
            cpuMode: settings.cpuMode,
            logicalCores: store.logicalCores,
            totalMemory: performance.system.memory.value?.totalBytes ?? 0
        )
        let filtered = ProcessSearch(model.searchText).filter(store.sections)
        let rows = builder.rows(sections: filtered, sort: ProcessRow.sort(from: sortOrder), grouped: settings.groupByType)
        let heat = settings.heatColoring

        VStack(spacing: 0) {
            OverviewStrip(performance: performance)
            Divider()
            if store.result == nil {
                ProgressView("正在进行首次采样…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                table(rows: rows, heat: heat)
                    .overlay {
                        if rows.isEmpty && !model.searchText.isEmpty {
                            ContentUnavailableView.search(text: model.searchText)
                        }
                    }
            }
            FooterBar {
                ProcessesFooter(store: store, performance: performance)
            }
        }
        .onAppear(perform: loadColumns)
        .onChange(of: columnCustomization) { _, newValue in
            if didLoadColumns { settings.save(newValue, key: SettingsKeys.processColumns) }
        }
    }

    private func loadColumns() {
        if !didLoadColumns {
            if let saved = settings.load(TableColumnCustomization<ProcessRow>.self, key: SettingsKeys.processColumns) {
                columnCustomization = saved
            }
            didLoadColumns = true
        }
    }

    @ViewBuilder
    private func table(rows: [ProcessRow], heat: Bool) -> some View {
        Table(rows, children: \.children, selection: $model.processSelection, sortOrder: $sortOrder, columnCustomization: $columnCustomization) {
            Group {
                TableColumn("名称", sortUsing: ColumnSort<ProcessRow>(.name)) { row in
                    NameCell(row: row)
                }
                .width(min: 180, ideal: 280)
                .customizationID("name")
                .disabledCustomizationBehavior(.visibility)

                TableColumn("PID", sortUsing: ColumnSort<ProcessRow>(.pid)) { row in
                    Text(row.pid).monospacedDigit().foregroundStyle(.secondary)
                }
                .width(min: 44, ideal: 60, max: 90)
                .customizationID("pid")

                TableColumn("端口", sortUsing: ColumnSort<ProcessRow>(.ports)) { row in
                    PortsCell(display: row.ports)
                }
                .width(min: 60, ideal: 110, max: 260)
                .customizationID("ports")

                TableColumn("用户", sortUsing: ColumnSort<ProcessRow>(.user)) { row in
                    Text(row.user).lineLimit(1)
                }
                .width(min: 60, ideal: 90, max: 160)
                .customizationID("user")

                TableColumn("状态", sortUsing: ColumnSort<ProcessRow>(.status)) { row in
                    Text(row.status).foregroundStyle(.secondary)
                }
                .width(min: 50, ideal: 70, max: 110)
                .customizationID("status")
                .defaultVisibility(.hidden)

                TableColumn("CPU", sortUsing: ColumnSort<ProcessRow>(.cpu)) { row in
                    MetricCell(metric: row.cpu, heatEnabled: heat)
                }
                .width(min: 56, ideal: 72, max: 110)
                .customizationID("cpu")

                TableColumn("内存", sortUsing: ColumnSort<ProcessRow>(.memory)) { row in
                    MetricCell(metric: row.memory, heatEnabled: heat, tint: Theme.memory)
                }
                .width(min: 64, ideal: 86, max: 130)
                .customizationID("memory")

                TableColumn("磁盘读取", sortUsing: ColumnSort<ProcessRow>(.diskRead)) { row in
                    MetricCell(metric: row.diskRead, heatEnabled: false, tint: Theme.diskRead)
                }
                .width(min: 64, ideal: 86, max: 130)
                .customizationID("diskRead")

                TableColumn("磁盘写入", sortUsing: ColumnSort<ProcessRow>(.diskWrite)) { row in
                    MetricCell(metric: row.diskWrite, heatEnabled: false, tint: Theme.diskWrite)
                }
                .width(min: 64, ideal: 86, max: 130)
                .customizationID("diskWrite")
            }
            Group {
                TableColumn("线程", sortUsing: ColumnSort<ProcessRow>(.threads)) { row in
                    MetricCell(metric: row.threads, heatEnabled: false)
                }
                .width(min: 44, ideal: 56, max: 90)
                .customizationID("threads")
                .defaultVisibility(.hidden)

                TableColumn("网络", sortUsing: ColumnSort<ProcessRow>(.network)) { row in
                    MetricCell(metric: row.network, heatEnabled: false)
                }
                .width(min: 50, ideal: 64, max: 100)
                .customizationID("network")
                .defaultVisibility(.hidden)

                TableColumn("GPU", sortUsing: ColumnSort<ProcessRow>(.gpu)) { row in
                    MetricCell(metric: row.gpu, heatEnabled: false)
                }
                .width(min: 50, ideal: 64, max: 100)
                .customizationID("gpu")
                .defaultVisibility(.hidden)

                TableColumn("架构", sortUsing: ColumnSort<ProcessRow>(.architecture)) { row in
                    Text(row.architecture).foregroundStyle(.secondary)
                }
                .width(min: 50, ideal: 80, max: 130)
                .customizationID("arch")
                .defaultVisibility(.hidden)

                TableColumn("CPU 时间", sortUsing: ColumnSort<ProcessRow>(.cpuTime)) { row in
                    Text(row.cpuTime).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 60, ideal: 80, max: 120)
                .customizationID("cpuTime")
                .defaultVisibility(.hidden)

                TableColumn("启动时间", sortUsing: ColumnSort<ProcessRow>(.startTime)) { row in
                    Text(row.startTime).monospacedDigit().foregroundStyle(.secondary)
                }
                .width(min: 90, ideal: 140, max: 200)
                .customizationID("start")
                .defaultVisibility(.hidden)

                TableColumn("路径", sortUsing: ColumnSort<ProcessRow>(.path)) { row in
                    Text(row.path).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(row.path)
                }
                .width(min: 120, ideal: 260)
                .customizationID("path")
                .defaultVisibility(.hidden)
            }
        }
        .contextMenu(forSelectionType: String.self) { ids in
            ProcessContextMenu(model: model, ids: ids)
        } primaryAction: { ids in
            if let record = model.records(forRowIDs: ids).first { model.showDetails(for: record) }
        }
        .onDeleteCommand {
            model.requestTermination(kind: .quit)
        }
        .accessibilityLabel("进程列表")
    }
}

struct NameCell: View {
    let row: ProcessRow

    var body: some View {
        HStack(spacing: 6) {
            if row.isSection {
                Text(row.name)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
            } else {
                FileIcon(path: row.iconPath)
                Text(row.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let subtitle = row.subtitle {
                    Text(subtitle)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
        .help(row.path)
    }
}

struct ProcessContextMenu: View {
    let model: AppModel
    let ids: Set<String>

    var body: some View {
        let records = model.records(forRowIDs: ids)
        let usable = !records.isEmpty
        Button("退出") { model.requestTermination(kind: .quit, rowIDs: ids) }
            .disabled(!usable)
        Button("强制退出…") { model.requestTermination(kind: .forceKill, rowIDs: ids) }
            .disabled(!usable)
        Divider()
        Button("在访达中显示") { model.revealInFinder(records) }
            .disabled(!usable)
        Button("转到详细信息") {
            if let r = records.first { model.showDetails(for: r) }
        }
        .disabled(records.count != 1)
        Divider()
        Button("拷贝名称") { model.copyToPasteboard(records.map(\.name).joined(separator: "\n")) }
            .disabled(!usable)
        Button("拷贝 PID") { model.copyToPasteboard(records.map { String($0.pid) }.joined(separator: "\n")) }
            .disabled(!usable)
        Button("拷贝路径") { model.copyToPasteboard(records.compactMap(\.executablePath).joined(separator: "\n")) }
            .disabled(records.allSatisfy { $0.executablePath == nil })
        Button("拷贝端口") {
            model.copyToPasteboard(records.compactMap { r in r.activity.ports.value.flatMap { $0.isEmpty ? nil : "\(r.name) (\(r.pid))：\($0.summary)" } }.joined(separator: "\n"))
        }
        .disabled(records.allSatisfy { $0.activity.ports.value?.isEmpty ?? true })
    }
}

struct ProcessesFooter: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var store: ProcessStore
    @ObservedObject var performance: PerformanceStore

    var body: some View {
        Text("进程 \(store.processCount)")
        if let cpu = performance.system.cpu.value {
            Text("CPU \(Format.percent(cpu.busy * 100))")
        }
        if let mem = performance.system.memory.value {
            Text("内存 \(Format.percent(mem.usedFraction * 100, digits: 0))")
        }
        let denied = store.deniedCount
        let fromTop = store.topFilledCount
        if denied > 0 {
            Text("\(denied) 个进程属于其他用户，CPU/内存显示为「无权限」")
                .help("macOS 只允许普通用户读取自己进程的资源用量。Runvitra 不提权，因此不显示为 0。")
        } else if fromTop > 0 {
            Text("\(fromTop) 个其他用户的进程由系统 top 工具提供数据")
                .help("Runvitra 不能直接读取其他用户的进程；系统自带的 top 工具有系统授予的读取权限，这些进程的 CPU、内存、线程数来自 top 的实测值。磁盘速率等其余项仍显示「无权限」。")
        }
        Spacer()
        Text(settings.cpuMode == .totalCapacity ? "CPU：全部核心 = 100%" : "CPU：单核 = 100%")
        if settings.updateSpeed == .paused {
            Label("更新已暂停", systemImage: "pause.circle")
        } else {
            Text(settings.updateSpeed.title)
        }
    }
}


/// 进程页顶部的整机概览：CPU、内存、磁盘、网络各一格，数值加一条细用量条。
struct OverviewStrip: View {
    @ObservedObject var performance: PerformanceStore

    var body: some View {
        let s = performance.system
        HStack(spacing: 0) {
            cell("CPU", color: Theme.cpu,
                 value: Format.measured(s.cpu) { Format.percent($0.busy * 100, digits: 0) },
                 fraction: s.cpu.value?.busy)
            Divider().frame(height: 28)
            cell("内存", color: Theme.memory,
                 value: Format.measured(s.memory) { "\(Format.percent($0.usedFraction * 100, digits: 0)) · \(Format.bytes($0.usedBytes))" },
                 fraction: s.memory.value?.usedFraction)
            Divider().frame(height: 28)
            cell("磁盘", color: Theme.diskRead,
                 value: "读 " + Format.measured(s.totalDiskReadRate) { Format.byteRate($0) } + "  写 " + Format.measured(s.totalDiskWriteRate) { Format.byteRate($0) },
                 fraction: nil)
            Divider().frame(height: 28)
            cell("网络", color: Theme.netReceive,
                 value: "↓ " + Format.measured(s.totalReceiveRate) { Format.bitRate($0) } + "  ↑ " + Format.measured(s.totalSendRate) { Format.bitRate($0) },
                 fraction: nil)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("整机概览")
    }

    private func cell(_ title: String, color: Color, value: String, fraction: Double?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
            Text(value)
                .font(.callout.weight(.medium))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if let fraction {
                UsageBar(fraction: fraction, color: color, height: 3)
            } else {
                Color.clear.frame(height: 3)
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
