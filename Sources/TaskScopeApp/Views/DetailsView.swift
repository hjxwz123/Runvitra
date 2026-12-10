import AppKit
import SwiftUI
import TaskScopeCore
import TaskScopeMac
import UniformTypeIdentifiers

struct DetailRow: Identifiable {
    let record: ProcessRecord
    let cpu: MetricDisplay
    let memory: MetricDisplay
    let threads: MetricDisplay
    let parentName: String

    var id: ProcessIdentity { record.identity }
    var name: String { record.name }
    var pid: Int { Int(record.pid) }
    var ppid: Int { Int(record.parentPID) }
    var user: String { record.userName }
    var status: String { record.runState.label }
    var arch: String { record.architecture.label }
    var path: String { record.executablePath ?? "" }
    var nice: Int { Int(record.nice ?? 0) }
    var start: Double { Double(record.identity.startMicroseconds) }
    var cpuKey: Double { 0 }
    var memoryKey: Double { 0 }
    var threadsKey: Double { 0 }

    static let sortKeys: [PartialKeyPath<DetailRow>: ProcessSortKey] = [
        \DetailRow.name: .name,
        \DetailRow.pid: .pid,
        \DetailRow.ppid: .pid,
        \DetailRow.user: .user,
        \DetailRow.status: .status,
        \DetailRow.arch: .architecture,
        \DetailRow.path: .path,
        \DetailRow.start: .startTime,
        \DetailRow.cpuKey: .cpu,
        \DetailRow.memoryKey: .memory,
        \DetailRow.threadsKey: .threads,
        \DetailRow.nice: .pid,
    ]
}

/// 以 PID 为中心的平铺进程列表（对应 Windows 的「详细信息」），右侧为所选进程的检查器。
struct DetailsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var store: ProcessStore

    @State private var sortOrder: [KeyPathComparator<DetailRow>] = [KeyPathComparator(\DetailRow.pid)]
    @State private var columnCustomization = TableColumnCustomization<DetailRow>()
    @State private var didLoadColumns = false
    @State private var showInspector = true

    var body: some View {
        let rows = buildRows()
        let heat = settings.heatColoring
        VStack(spacing: 0) {
            Table(rows, selection: $model.detailsSelection, sortOrder: $sortOrder, columnCustomization: $columnCustomization) {
                Group {
                    TableColumn("名称", value: \DetailRow.name) { row in
                        HStack(spacing: 6) {
                            FileIcon(path: row.record.executablePath)
                            Text(row.name).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    .width(min: 160, ideal: 220)
                    .customizationID("name")
                    .disabledCustomizationBehavior(.visibility)
                    TableColumn("PID", value: \DetailRow.pid) { row in
                        Text(String(row.pid)).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .width(min: 44, ideal: 60, max: 90)
                    .customizationID("pid")
                    TableColumn("状态", value: \DetailRow.status) { row in
                        Text(row.status).foregroundStyle(.secondary)
                    }
                    .width(min: 50, ideal: 64, max: 100)
                    .customizationID("status")
                    TableColumn("用户", value: \DetailRow.user) { row in
                        Text(row.user).lineLimit(1)
                    }
                    .width(min: 60, ideal: 90, max: 160)
                    .customizationID("user")
                    TableColumn("CPU", value: \DetailRow.cpuKey) { row in
                        MetricCell(metric: row.cpu, heatEnabled: heat)
                    }
                    .width(min: 56, ideal: 70, max: 110)
                    .customizationID("cpu")
                    TableColumn("内存", value: \DetailRow.memoryKey) { row in
                        MetricCell(metric: row.memory, heatEnabled: heat)
                    }
                    .width(min: 64, ideal: 86, max: 130)
                    .customizationID("memory")
                }
                Group {
                    TableColumn("线程", value: \DetailRow.threadsKey) { row in
                        MetricCell(metric: row.threads, heatEnabled: false)
                    }
                    .width(min: 44, ideal: 56, max: 90)
                    .customizationID("threads")
                    TableColumn("架构", value: \DetailRow.arch) { row in
                        Text(row.arch).foregroundStyle(.secondary)
                    }
                    .width(min: 50, ideal: 76, max: 120)
                    .customizationID("arch")
                    TableColumn("父进程", value: \DetailRow.ppid) { row in
                        Text("\(row.parentName) (\(row.ppid))").lineLimit(1).foregroundStyle(.secondary)
                    }
                    .width(min: 80, ideal: 140, max: 220)
                    .customizationID("parent")
                    .defaultVisibility(.hidden)
                    TableColumn("nice", value: \DetailRow.nice) { row in
                        Text(row.record.nice.map(String.init) ?? "—").monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .width(min: 36, ideal: 44, max: 70)
                    .customizationID("nice")
                    .defaultVisibility(.hidden)
                    TableColumn("启动时间", value: \DetailRow.start) { row in
                        Text(DateText.string(row.record.startDate)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .width(min: 90, ideal: 140, max: 200)
                    .customizationID("start")
                    .defaultVisibility(.hidden)
                    TableColumn("路径", value: \DetailRow.path) { row in
                        Text(row.path.isEmpty ? "无权限读取" : row.path).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(row.path)
                    }
                    .width(min: 120, ideal: 260)
                    .customizationID("path")
                }
            }
            .contextMenu(forSelectionType: ProcessIdentity.self) { ids in
                let records = ids.compactMap { store.recordsByIdentity[$0] }
                Button("结束任务") { model.requestTermination(kind: .quit, rowIDs: Set(ids.map(AppModel.rowID(for:)))) }
                    .disabled(records.isEmpty)
                Button("强制结束…") { model.requestTermination(kind: .forceKill, rowIDs: Set(ids.map(AppModel.rowID(for:)))) }
                    .disabled(records.isEmpty)
                Divider()
                Button("在访达中显示") { model.revealInFinder(records) }
                    .disabled(records.isEmpty)
                Button("拷贝 PID") { model.copyToPasteboard(records.map { String($0.pid) }.joined(separator: "\n")) }
                    .disabled(records.isEmpty)
            }
            .onDeleteCommand {
                model.requestTermination(kind: .quit)
            }
            .accessibilityLabel("详细信息进程列表")

            FooterBar {
                Text("\(rows.count) 个进程")
                Spacer()
                Text("双击或选中后在右侧检查器查看完整信息")
            }
        }
        .inspector(isPresented: $showInspector) {
            ProcessInspector(store: store, identity: model.detailsSelection.count == 1 ? model.detailsSelection.first : nil)
                .inspectorColumnWidth(min: 280, ideal: 320, max: 460)
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button {
                    showInspector.toggle()
                } label: {
                    Label("检查器", systemImage: "sidebar.trailing")
                }
                .help("显示或隐藏进程检查器")
            }
        }
        .onAppear {
            if !didLoadColumns {
                if let saved = settings.load(TableColumnCustomization<DetailRow>.self, key: SettingsKeys.detailColumns) {
                    columnCustomization = saved
                }
                didLoadColumns = true
            }
        }
        .onChange(of: columnCustomization) { _, newValue in
            if didLoadColumns { settings.save(newValue, key: SettingsKeys.detailColumns) }
        }
    }

    private func buildRows() -> [DetailRow] {
        let records = (store.result?.processes ?? []).filter(ProcessSearch(model.searchText).matches)
        let sort: ProcessSort = {
            guard let first = sortOrder.first, let key = DetailRow.sortKeys[first.keyPath] else { return ProcessSort(key: .pid, ascending: true) }
            if first.keyPath == \DetailRow.ppid as PartialKeyPath<DetailRow> {
                return ProcessSort(key: .pid, ascending: first.order == .forward)
            }
            return ProcessSort(key: key, ascending: first.order == .forward)
        }()
        let sorted: [ProcessRecord]
        if let first = sortOrder.first, first.keyPath == \DetailRow.ppid as PartialKeyPath<DetailRow> {
            sorted = records.sorted { a, b in
                a.parentPID == b.parentPID ? a.pid < b.pid : ((a.parentPID < b.parentPID) == (first.order == .forward))
            }
        } else if let first = sortOrder.first, first.keyPath == \DetailRow.nice as PartialKeyPath<DetailRow> {
            sorted = records.sorted { a, b in
                let x = a.nice ?? 0, y = b.nice ?? 0
                return x == y ? a.pid < b.pid : ((x < y) == (first.order == .forward))
            }
        } else {
            sorted = records.sorted(by: sort.areInIncreasingOrder)
        }
        let mode = settings.cpuMode
        let cores = store.logicalCores
        return sorted.map { r in
            DetailRow(
                record: r,
                cpu: .make("CPU", r.cpuCorePercent) { Format.percent(mode.convert(corePercent: $0, logicalCores: cores)) },
                memory: .make("内存", r.memoryFootprint) { Format.bytes($0) },
                threads: .make("线程", r.threadCount) { String($0) },
                parentName: store.parentName(of: r) ?? "—"
            )
        }
    }
}

/// 所选进程的完整信息与高级操作。
struct ProcessInspector: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var store: ProcessStore
    let identity: ProcessIdentity?

    @State private var signature: CodeSignatureInfo?
    @State private var signaturePath: String?
    @State private var priority: PriorityLevel = .normal
    @State private var sampling = false

    var body: some View {
        ScrollView {
            if let identity, let r = store.recordsByIdentity[identity] {
                content(r)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .task(id: r.executablePath) { await loadSignature(path: r.executablePath) }
                    .onAppear { priority = PriorityLevel.nearest(toNice: r.nice ?? 0) }
                    .onChange(of: identity) { _, _ in priority = PriorityLevel.nearest(toNice: r.nice ?? 0) }
            } else if let identity {
                VStack(alignment: .leading, spacing: 8) {
                    Text("PID \(identity.pid) 已退出").font(.headline)
                    Text("所选进程已经不在运行。").foregroundStyle(.secondary)
                }
                .padding(14)
            } else {
                Text("在列表中选择一个进程。")
                    .foregroundStyle(.secondary)
                    .padding(14)
            }
        }
    }

    @ViewBuilder
    private func content(_ r: ProcessRecord) -> some View {
        let mode = settings.cpuMode
        let cores = store.logicalCores
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                FileIcon(path: r.executablePath, size: 28)
                VStack(alignment: .leading, spacing: 0) {
                    Text(r.name).font(.headline).lineLimit(2)
                    Text("PID \(r.pid)").font(.caption).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)

            GroupBox("基本信息") {
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent("父进程") {
                        Button("\(store.parentName(of: r) ?? "—")（\(r.parentPID)）") {
                            if let parent = store.recordsByPID[r.parentPID] {
                                model.detailsSelection = [parent.identity]
                            }
                        }
                        .buttonStyle(.link)
                        .disabled(store.recordsByPID[r.parentPID] == nil)
                    }
                    LabeledContent("用户", value: "\(r.userName)（uid \(r.uid)）")
                    LabeledContent("状态", value: r.runState.label)
                    LabeledContent("架构", value: r.architecture.label)
                    LabeledContent("启动时间", value: DateText.string(r.startDate))
                    LabeledContent("已运行", value: Format.duration(Date().timeIntervalSince(r.startDate)))
                    LabeledContent("nice", value: r.nice.map(String.init) ?? "—")
                    LabeledContent("发布者", value: signatureText)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("路径").foregroundStyle(.secondary)
                        Text(r.executablePath ?? "无权限读取（属于其他用户）")
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GroupBox("资源（逐进程）") {
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent("CPU", value: Format.measured(r.cpuCorePercent) { Format.percent(mode.convert(corePercent: $0, logicalCores: cores)) })
                    LabeledContent("CPU 时间", value: Format.measured(r.cpuTimeTotal) { Format.duration($0) })
                    LabeledContent("内存（占用）", value: Format.measured(r.memoryFootprint) { Format.bytes($0) })
                    LabeledContent("常驻内存", value: Format.measured(r.residentMemory) { Format.bytes($0) })
                    LabeledContent("线程", value: Format.measured(r.threadCount) { String($0) })
                    LabeledContent("磁盘读取速率", value: Format.measured(r.diskReadRate) { Format.byteRate($0) })
                    LabeledContent("磁盘写入速率", value: Format.measured(r.diskWriteRate) { Format.byteRate($0) })
                    LabeledContent("累计读取", value: Format.measured(r.diskReadTotal) { Format.bytes($0) })
                    LabeledContent("累计写入", value: Format.measured(r.diskWriteTotal) { Format.bytes($0) })
                    LabeledContent("网络", value: "不支持")
                    LabeledContent("GPU", value: "不支持")
                    if r.hasDeniedMetrics {
                        Text("该进程属于其他用户。macOS 只允许普通用户读取自己进程的资源用量，TaskScope 不提权，因此显示为「无权限」而不是 0。")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GroupBox("操作") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Button("结束任务") { model.requestTermination(kind: .quit, rowIDs: [AppModel.rowID(for: r.identity)]) }
                        Button("强制结束…") { model.requestTermination(kind: .forceKill, rowIDs: [AppModel.rowID(for: r.identity)]) }
                    }
                    Button("在访达中显示") { model.revealInFinder([r]) }
                        .disabled(r.executablePath == nil)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GroupBox("高级（与 Windows 行为不同）") {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Picker("优先级", selection: $priority) {
                            ForEach(PriorityLevel.allCases, id: \.self) { level in
                                Text(level.title).tag(level)
                            }
                        }
                        Button("应用优先级") { applyPriority(r) }
                        Text("macOS 使用 nice 值，只影响调度权重，和 Windows 的优先级类不同。普通用户只能降低自己进程的优先级，提高需要管理员权限，TaskScope 不提权。")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 4) {
                        Button(sampling ? "正在采样…" : "采样调用栈（3 秒）…") { sample(r) }
                            .disabled(sampling)
                        Text("替代 Windows 的「创建转储文件」：调用系统的 /usr/bin/sample 生成调用栈采样报告。这不是内存转储。其他用户或启用了强化运行时的进程通常会被系统拒绝。")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 4) {
                        Text("分析等待链：不支持").font(.callout)
                        Text("macOS 没有公开的等待链接口（spindump 需要管理员权限）。")
                            .font(.caption).foregroundStyle(.secondary)
                        Text("效率模式：不支持").font(.callout).padding(.top, 4)
                        Text("macOS 的 App Nap 与后台 QoS 由系统自动管理，没有对任意进程开关「效率模式」的公开接口。")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var signatureText: String {
        guard let signature else { return signaturePath == nil ? "—" : "正在读取…" }
        if let team = signature.teamIdentifier { return "\(signature.publisher)（\(team)）" }
        return signature.publisher
    }

    private func loadSignature(path: String?) async {
        signaturePath = path
        signature = nil
        guard let path else { return }
        let target = BundlePath.outermostAppBundle(of: path) ?? path
        let info = await Task.detached(priority: .utility) { CodeSignature.info(forPath: target) }.value
        if signaturePath == path { signature = info }
    }

    private func applyPriority(_ r: ProcessRecord) {
        let outcome = ProcessControl.setPriority(r.identity, name: r.name, currentNice: ProcessControl.currentNice(pid: r.pid) ?? r.nice, processUID: r.uid, level: priority)
        model.show(outcome.message, isError: !outcome.isSuccess)
        model.refreshNow()
    }

    private func sample(_ r: ProcessRecord) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(r.name)-\(r.pid)-sample.txt"
        panel.allowedContentTypes = [.plainText]
        panel.message = "调用栈采样报告（文本）"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        sampling = true
        ProcessControl.sampleCallStacks(r.identity, name: r.name, seconds: 3, output: url) { outcome in
            Task { @MainActor in
                sampling = false
                model.show(outcome.message, isError: !outcome.isSuccess)
                if outcome.isSuccess { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        }
    }
}
