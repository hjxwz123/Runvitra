import SwiftUI
import TaskScopeCore
import TaskScopeMac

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

    // 以下属性只用来标识「按哪一列排序」，实际排序由 TaskScopeCore 完成。
    var sortName: String { name }
    var sortPID: Int { 0 }
    var sortUser: String { user }
    var sortStatus: String { status }
    var sortCPU: Double { 0 }
    var sortMemory: Double { 0 }
    var sortDiskRead: Double { 0 }
    var sortDiskWrite: Double { 0 }
    var sortThreads: Double { 0 }
    var sortNetwork: Double { 0 }
    var sortGPU: Double { 0 }
    var sortArchitecture: String { architecture }
    var sortPath: String { path }
    var sortCPUTime: Double { 0 }
    var sortStart: Double { 0 }

    static let sortKeys: [PartialKeyPath<ProcessRow>: ProcessSortKey] = [
        \ProcessRow.sortName: .name,
        \ProcessRow.sortPID: .pid,
        \ProcessRow.sortUser: .user,
        \ProcessRow.sortStatus: .status,
        \ProcessRow.sortCPU: .cpu,
        \ProcessRow.sortMemory: .memory,
        \ProcessRow.sortDiskRead: .diskRead,
        \ProcessRow.sortDiskWrite: .diskWrite,
        \ProcessRow.sortThreads: .threads,
        \ProcessRow.sortNetwork: .cpu,
        \ProcessRow.sortGPU: .cpu,
        \ProcessRow.sortArchitecture: .architecture,
        \ProcessRow.sortPath: .path,
        \ProcessRow.sortCPUTime: .cpuTime,
        \ProcessRow.sortStart: .startTime,
    ]

    static func sort(from order: [KeyPathComparator<ProcessRow>]) -> ProcessSort {
        guard let first = order.first, let key = sortKeys[first.keyPath] else { return .default }
        return ProcessSort(key: key, ascending: first.order == .forward)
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
            user: record.userName,
            status: record.runState.label,
            cpu: .make("CPU", record.cpuCorePercent, heat: record.cpuCorePercent.value.map(cpuHeat) ?? 0, format: cpuText),
            memory: .make("内存", record.memoryFootprint, heat: record.memoryFootprint.value.map(memoryHeat) ?? 0) { Format.bytes($0) },
            diskRead: .make("磁盘读取", record.diskReadRate) { Format.byteRate($0) },
            diskWrite: .make("磁盘写入", record.diskWriteRate) { Format.byteRate($0) },
            threads: .make("线程", record.threadCount) { String($0) },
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
            user: first?.userName ?? "",
            status: first?.runState.label ?? "",
            cpu: .make("CPU", group.cpu, heat: group.cpu.total.value.map(cpuHeat) ?? 0, format: cpuText),
            memory: .make("内存", group.memory, heat: group.memory.total.value.map(memoryHeat) ?? 0) { Format.bytes($0) },
            diskRead: .make("磁盘读取", group.diskRead) { Format.byteRate($0) },
            diskWrite: .make("磁盘写入", group.diskWrite) { Format.byteRate($0) },
            threads: .make("线程", group.threads) { String($0) },
            network: .make("网络", Measured<Double>.unsupported) { Format.bitRate($0) },
            gpu: .make("GPU", Measured<Double>.unsupported) { Format.percent($0) },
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
            subtitle: nil, iconPath: nil, pid: "", user: "", status: "",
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

    @State private var sortOrder: [KeyPathComparator<ProcessRow>] = [KeyPathComparator(\ProcessRow.sortCPU, order: .reverse)]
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
            if store.result == nil {
                ProgressView("正在进行首次采样…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                table(rows: rows, heat: heat)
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
                TableColumn("名称", value: \ProcessRow.sortName) { row in
                    NameCell(row: row)
                }
                .width(min: 180, ideal: 280)
                .customizationID("name")
                .disabledCustomizationBehavior(.visibility)

                TableColumn("PID", value: \ProcessRow.sortPID) { row in
                    Text(row.pid).monospacedDigit().foregroundStyle(.secondary)
                }
                .width(min: 44, ideal: 60, max: 90)
                .customizationID("pid")

                TableColumn("用户", value: \ProcessRow.sortUser) { row in
                    Text(row.user).lineLimit(1)
                }
                .width(min: 60, ideal: 90, max: 160)
                .customizationID("user")

                TableColumn("状态", value: \ProcessRow.sortStatus) { row in
                    Text(row.status).foregroundStyle(.secondary)
                }
                .width(min: 50, ideal: 70, max: 110)
                .customizationID("status")
                .defaultVisibility(.hidden)

                TableColumn("CPU", value: \ProcessRow.sortCPU) { row in
                    MetricCell(metric: row.cpu, heatEnabled: heat)
                }
                .width(min: 56, ideal: 72, max: 110)
                .customizationID("cpu")

                TableColumn("内存", value: \ProcessRow.sortMemory) { row in
                    MetricCell(metric: row.memory, heatEnabled: heat)
                }
                .width(min: 64, ideal: 86, max: 130)
                .customizationID("memory")

                TableColumn("磁盘读取", value: \ProcessRow.sortDiskRead) { row in
                    MetricCell(metric: row.diskRead, heatEnabled: false)
                }
                .width(min: 64, ideal: 86, max: 130)
                .customizationID("diskRead")

                TableColumn("磁盘写入", value: \ProcessRow.sortDiskWrite) { row in
                    MetricCell(metric: row.diskWrite, heatEnabled: false)
                }
                .width(min: 64, ideal: 86, max: 130)
                .customizationID("diskWrite")
            }
            Group {
                TableColumn("线程", value: \ProcessRow.sortThreads) { row in
                    MetricCell(metric: row.threads, heatEnabled: false)
                }
                .width(min: 44, ideal: 56, max: 90)
                .customizationID("threads")
                .defaultVisibility(.hidden)

                TableColumn("网络", value: \ProcessRow.sortNetwork) { row in
                    MetricCell(metric: row.network, heatEnabled: false)
                }
                .width(min: 50, ideal: 64, max: 100)
                .customizationID("network")
                .defaultVisibility(.hidden)

                TableColumn("GPU", value: \ProcessRow.sortGPU) { row in
                    MetricCell(metric: row.gpu, heatEnabled: false)
                }
                .width(min: 50, ideal: 64, max: 100)
                .customizationID("gpu")
                .defaultVisibility(.hidden)

                TableColumn("架构", value: \ProcessRow.sortArchitecture) { row in
                    Text(row.architecture).foregroundStyle(.secondary)
                }
                .width(min: 50, ideal: 80, max: 130)
                .customizationID("arch")
                .defaultVisibility(.hidden)

                TableColumn("CPU 时间", value: \ProcessRow.sortCPUTime) { row in
                    Text(row.cpuTime).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 60, ideal: 80, max: 120)
                .customizationID("cpuTime")
                .defaultVisibility(.hidden)

                TableColumn("启动时间", value: \ProcessRow.sortStart) { row in
                    Text(row.startTime).monospacedDigit().foregroundStyle(.secondary)
                }
                .width(min: 90, ideal: 140, max: 200)
                .customizationID("start")
                .defaultVisibility(.hidden)

                TableColumn("路径", value: \ProcessRow.sortPath) { row in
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
        Button("结束任务") { model.requestTermination(kind: .quit, rowIDs: ids) }
            .disabled(!usable)
        Button("强制结束…") { model.requestTermination(kind: .forceKill, rowIDs: ids) }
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
        if denied > 0 {
            Text("\(denied) 个进程属于其他用户，CPU/内存显示为「无权限」")
                .help("macOS 只允许普通用户读取自己进程的资源用量。TaskScope 不提权，因此不显示为 0。")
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
