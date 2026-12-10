import AppKit
import SwiftUI
import TaskScopeCore
import TaskScopeMac

struct ServiceTableRow: Identifiable {
    let service: LaunchdService
    var id: String { service.id }
    var label: String { service.label }
    var pid: Int { Int(service.status.pid ?? 0) }
    var state: String { service.stateTitle }
    var lastExit: String {
        guard let s = service.status.lastExitStatus else { return "—" }
        return s < 0 ? "信号 \(-s)" : "\(s)"
    }
    var program: String { service.plist?.job.executablePath ?? "" }
    var plist: String { service.plist?.path ?? "" }
}

/// launchd 服务（对应 Windows「服务」）。只读：没有受支持且安全的方式控制任意服务，因此不提供启停按钮。
struct ServicesView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var store: ServicesStore
    @State private var selection = Set<String>()
    @State private var sortOrder = [KeyPathComparator(\ServiceTableRow.label)]
    @State private var runningOnly = false

    var body: some View {
        let search = model.searchText.trimmingCharacters(in: .whitespaces).lowercased()
        let rows = store.services
            .map(ServiceTableRow.init)
            .filter { !runningOnly || $0.service.status.isRunning }
            .filter { search.isEmpty || $0.label.lowercased().contains(search) || $0.program.lowercased().contains(search) || $0.plist.lowercased().contains(search) }
            .sorted(using: sortOrder)

        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("范围", selection: $store.domain) {
                    ForEach(LaunchdService.Domain.allCases, id: \.self) { d in
                        Text(d.title).tag(d)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 200)
                Toggle("仅显示运行中", isOn: $runningOnly).toggleStyle(.checkbox)
                Button {
                    store.refresh()
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                Spacer()
                if store.isLoading { ProgressView().controlSize(.small) }
                if let loaded = store.loadedAt {
                    Text("读取于 \(DateText.string(loaded))").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()

            if let error = store.error {
                VStack(spacing: 8) {
                    Image(systemName: "lock").font(.title2).foregroundStyle(.secondary)
                    Text("无法读取\(store.domain.title)域的服务").font(.headline)
                    Text(error).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(rows, selection: $selection, sortOrder: $sortOrder) {
                    TableColumn("名称（标签）", value: \ServiceTableRow.label) { row in
                        Text(row.label).lineLimit(1).truncationMode(.middle).help(row.label)
                    }
                    .width(min: 200, ideal: 320)
                    TableColumn("PID", value: \ServiceTableRow.pid) { row in
                        Text(row.pid > 0 ? String(row.pid) : "—").monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .width(min: 44, ideal: 60, max: 90)
                    TableColumn("状态", value: \ServiceTableRow.state) { row in
                        Text(row.state).foregroundStyle(row.service.status.isRunning ? Color.primary : Color.secondary)
                    }
                    .width(min: 60, ideal: 110)
                    TableColumn("上次退出", value: \ServiceTableRow.lastExit) { row in
                        Text(row.lastExit).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .width(min: 50, ideal: 70, max: 100)
                    TableColumn("程序", value: \ServiceTableRow.program) { row in
                        Text(row.program.isEmpty ? "—" : row.program).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(row.program)
                    }
                    .width(min: 120, ideal: 240)
                    TableColumn("定义文件", value: \ServiceTableRow.plist) { row in
                        Text(row.plist.isEmpty ? "—" : row.plist).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(row.plist)
                    }
                    .width(min: 120, ideal: 240)
                }
                .contextMenu(forSelectionType: String.self) { ids in
                    let selected = rows.filter { ids.contains($0.id) }
                    Button("拷贝标签") { model.copyToPasteboard(selected.map(\.label).joined(separator: "\n")) }
                    Button("在访达中显示定义文件") {
                        NSWorkspace.shared.activateFileViewerSelecting(selected.compactMap { $0.plist.isEmpty ? nil : URL(fileURLWithPath: $0.plist) })
                    }
                    .disabled(selected.allSatisfy { $0.plist.isEmpty })
                    Button("转到详细信息") {
                        if let pid = selected.first?.service.status.pid, let record = model.store.recordsByPID[pid] {
                            model.showDetails(for: record)
                        }
                    }
                    .disabled(selected.count != 1 || selected.first?.service.status.pid == nil)
                }
            }

            FooterBar {
                Text("\(rows.count) 项 · 只读")
                Text("TaskScope 不提供启动、停止或禁用服务的按钮：没有对任意服务受支持且安全的控制方式，且系统服务需要管理员权限。")
                    .lineLimit(2)
            }
        }
        .onAppear { store.loadIfNeeded() }
    }
}
