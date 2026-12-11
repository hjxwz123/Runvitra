import AppKit
import SwiftUI
import RunvitraCore
import RunvitraMac
import UniformTypeIdentifiers

struct DetailRow: Identifiable {
    let record: ProcessRecord
    let cpu: MetricDisplay
    let memory: MetricDisplay
    let threads: MetricDisplay
    let ports: PortsDisplay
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
}

/// 以 PID 为中心的平铺进程列表（对应 Windows 的「详细信息」），右侧为所选进程的检查器。
struct DetailsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var store: ProcessStore

    @State private var sortOrder: [ColumnSort<DetailRow>] = [ColumnSort(.pid)]
    @State private var columnCustomization = TableColumnCustomization<DetailRow>()
    @State private var didLoadColumns = false
    @State private var showInspector = true

    var body: some View {
        let rows = buildRows()
        let heat = settings.heatColoring
        VStack(spacing: 0) {
            Table(rows, selection: $model.detailsSelection, sortOrder: $sortOrder, columnCustomization: $columnCustomization) {
                Group {
                    TableColumn("名称", sortUsing: ColumnSort<DetailRow>(.name)) { row in
                        HStack(spacing: 6) {
                            FileIcon(path: row.record.executablePath)
                            Text(row.name).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    .width(min: 160, ideal: 220)
                    .customizationID("name")
                    .disabledCustomizationBehavior(.visibility)
                    TableColumn("PID", sortUsing: ColumnSort<DetailRow>(.pid)) { row in
                        Text(String(row.pid)).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .width(min: 44, ideal: 60, max: 90)
                    .customizationID("pid")
                    TableColumn("端口", sortUsing: ColumnSort<DetailRow>(.ports)) { row in
                        PortsCell(display: row.ports)
                    }
                    .width(min: 60, ideal: 110, max: 260)
                    .customizationID("ports")
                    TableColumn("状态", sortUsing: ColumnSort<DetailRow>(.status)) { row in
                        Text(row.status).foregroundStyle(.secondary)
                    }
                    .width(min: 50, ideal: 64, max: 100)
                    .customizationID("status")
                    TableColumn("用户", sortUsing: ColumnSort<DetailRow>(.user)) { row in
                        Text(row.user).lineLimit(1)
                    }
                    .width(min: 60, ideal: 90, max: 160)
                    .customizationID("user")
                    TableColumn("CPU", sortUsing: ColumnSort<DetailRow>(.cpu)) { row in
                        MetricCell(metric: row.cpu, heatEnabled: heat)
                    }
                    .width(min: 56, ideal: 70, max: 110)
                    .customizationID("cpu")
                    TableColumn("内存", sortUsing: ColumnSort<DetailRow>(.memory)) { row in
                        MetricCell(metric: row.memory, heatEnabled: heat, tint: Theme.memory)
                    }
                    .width(min: 64, ideal: 86, max: 130)
                    .customizationID("memory")
                }
                Group {
                    TableColumn("线程", sortUsing: ColumnSort<DetailRow>(.threads)) { row in
                        MetricCell(metric: row.threads, heatEnabled: false)
                    }
                    .width(min: 44, ideal: 56, max: 90)
                    .customizationID("threads")
                    TableColumn("架构", sortUsing: ColumnSort<DetailRow>(.architecture)) { row in
                        Text(row.arch).foregroundStyle(.secondary)
                    }
                    .width(min: 50, ideal: 76, max: 120)
                    .customizationID("arch")
                    TableColumn("父进程", sortUsing: ColumnSort<DetailRow>(.parentPID)) { row in
                        Text("\(row.parentName) (\(String(row.ppid)))").lineLimit(1).foregroundStyle(.secondary)
                    }
                    .width(min: 80, ideal: 140, max: 220)
                    .customizationID("parent")
                    .defaultVisibility(.hidden)
                    TableColumn("nice", sortUsing: ColumnSort<DetailRow>(.nice)) { row in
                        Text(row.record.nice.map(String.init) ?? "—").monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .width(min: 36, ideal: 44, max: 70)
                    .customizationID("nice")
                    .defaultVisibility(.hidden)
                    TableColumn("启动时间", sortUsing: ColumnSort<DetailRow>(.startTime)) { row in
                        Text(DateText.string(row.record.startDate)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .width(min: 90, ideal: 140, max: 200)
                    .customizationID("start")
                    .defaultVisibility(.hidden)
                    TableColumn("路径", sortUsing: ColumnSort<DetailRow>(.path)) { row in
                        Text(row.path.isEmpty ? "无权限读取" : row.path).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(row.path)
                    }
                    .width(min: 120, ideal: 260)
                    .customizationID("path")
                }
            }
            .contextMenu(forSelectionType: ProcessIdentity.self) { ids in
                let records = ids.compactMap { store.recordsByIdentity[$0] }
                Button("退出") { model.requestTermination(kind: .quit, rowIDs: Set(ids.map(AppModel.rowID(for:)))) }
                    .disabled(records.isEmpty)
                Button("强制退出…") { model.requestTermination(kind: .forceKill, rowIDs: Set(ids.map(AppModel.rowID(for:)))) }
                    .disabled(records.isEmpty)
                Divider()
                Button("在访达中显示") { model.revealInFinder(records) }
                    .disabled(records.isEmpty)
                Button("拷贝 PID") { model.copyToPasteboard(records.map { String($0.pid) }.joined(separator: "\n")) }
                    .disabled(records.isEmpty)
                Button("拷贝端口") {
                    model.copyToPasteboard(records.compactMap { r in r.activity.ports.value.flatMap { $0.isEmpty ? nil : "\(r.name) (\(r.pid))：\($0.summary)" } }.joined(separator: "\n"))
                }
                .disabled(records.allSatisfy { $0.activity.ports.value?.isEmpty ?? true })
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
        let sort = sortOrder.first?.processSort ?? ProcessSort(key: .pid, ascending: true)
        let sorted = records.sorted(by: sort.areInIncreasingOrder)
        let mode = settings.cpuMode
        let cores = store.logicalCores
        return sorted.map { r in
            DetailRow(
                record: r,
                cpu: .make("CPU", r.cpuCorePercent) { Format.percent(mode.convert(corePercent: $0, logicalCores: cores)) },
                memory: .make("内存", r.memoryFootprint) { Format.bytes($0) },
                threads: .make("线程", r.threadCount) { String($0) },
                ports: PortsDisplay(r.activity.ports),
                parentName: store.parentName(of: r) ?? "—"
            )
        }
    }
}
