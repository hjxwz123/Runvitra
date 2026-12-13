import AppKit
import SwiftUI
import RunvitraCore
import RunvitraMac

struct ServiceTableRow: Identifiable {
    let service: LaunchdService
    var id: String { service.id }
    var label: String { service.label }
    var pid: Int { Int(service.status.pid ?? 0) }
    var state: String { service.stateTitle }
    var lastExit: String {
        guard let s = service.status.lastExitStatus else { return "—" }
        return s < 0 ? L("信号 \(-s)") : "\(s)"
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
        let listedAt = store.loadedAt
        let rows = store.services
            .map(ServiceTableRow.init)
            .filter { !runningOnly || $0.service.status.isRunning }
            .filter { search.isEmpty || $0.label.lowercased().contains(search) || $0.program.lowercased().contains(search) || $0.plist.lowercased().contains(search) }
            .sorted(using: sortOrder)

        VStack(spacing: 0) {
            CardToolbar {
                SegmentedPills(options: LaunchdService.Domain.allCases, selection: $store.domain, title: { $0.title })
                SegmentedPills(options: [false, true], selection: $runningOnly, title: { $0 ? L("运行中") : L("全部") })
                Spacer(minLength: 8)
                if store.isLoading { ProgressView().controlSize(.small) }
                Text(L("\(rows.count) 项")).font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit()
                Button {
                    store.refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(IconButtonStyle())
                .help(store.loadedAt.map { L("刷新（读取于 \(DateText.string($0))）") } ?? L("刷新"))
                .accessibilityLabel(L("刷新"))
            }

            if let error = store.error {
                VStack(spacing: 8) {
                    Image(systemName: "lock").font(.system(size: 20)).foregroundStyle(.tertiary)
                    Text(error).font(.system(size: 12)).foregroundStyle(.secondary).textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(rows, selection: $selection, sortOrder: $sortOrder) {
                    TableColumn(L("标签"), value: \ServiceTableRow.label) { row in
                        Text(row.label).lineLimit(1).truncationMode(.middle).help(row.label)
                    }
                    .width(min: 200, ideal: 272)
                    TableColumn("PID", value: \ServiceTableRow.pid) { row in
                        Text(row.pid > 0 ? String(row.pid) : "—").monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .width(min: 44, ideal: 51, max: 90)
                    TableColumn(L("状态"), value: \ServiceTableRow.state) { row in
                        Text(row.state).foregroundStyle(row.service.status.isRunning ? Color.primary : Color.secondary)
                    }
                    .width(min: 60, ideal: 94)
                    TableColumn(L("上次退出"), value: \ServiceTableRow.lastExit) { row in
                        Text(row.lastExit).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .width(min: 50, ideal: 60, max: 100)
                    TableColumn(L("程序"), value: \ServiceTableRow.program) { row in
                        Text(row.program.isEmpty ? "—" : row.program).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(row.program)
                    }
                    .width(min: 120, ideal: 204)
                    TableColumn(L("定义文件"), value: \ServiceTableRow.plist) { row in
                        Text(row.plist.isEmpty ? "—" : row.plist).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(row.plist)
                    }
                    .width(min: 120, ideal: 204)
                }
                // 仅跨越首次加载时切换表格，后续刷新保留列宽、滚动位置和选择。
                .id(listedAt != nil)
                .contextMenu(forSelectionType: String.self) { ids in
                    let selected = rows.filter { ids.contains($0.id) }
                    Button(L("拷贝标签")) { model.copyToPasteboard(selected.map(\.label).joined(separator: "\n")) }
                    Button(L("在访达中显示定义文件")) {
                        NSWorkspace.shared.activateFileViewerSelecting(selected.compactMap { $0.plist.isEmpty ? nil : URL(fileURLWithPath: $0.plist) })
                    }
                    .disabled(selected.allSatisfy { $0.plist.isEmpty })
                    Button(L("检查进程")) {
                        if let pid = selected.first?.service.status.pid {
                            model.inspectService(pid: pid, listedAt: listedAt)
                        }
                    }
                    .disabled(selected.count != 1 || selected.first?.service.status.pid == nil)
                }
            }

        }
        .onAppear { store.loadIfNeeded() }
    }
}
