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
                DetailTable(rows: rows, sortOrder: $sortOrder, selection: $selection, columns: [
                    .init(L("标签"), .init(\.label), 200, 272) { .text($0.label, path: true) },
                    .init("PID", .init(\.pid), 44, 51, max: 90, numeric: true) { .number($0.pid > 0 ? String($0.pid) : "—") },
                    .init(L("状态"), .init(\.state), 60, 94) { .text($0.state, secondary: !$0.service.status.isRunning) },
                    .init(L("上次退出"), .init(\.lastExit), 50, 60, max: 100, numeric: true) { .number($0.lastExit) },
                    .init(L("程序"), .init(\.program), 120, 204) { .text($0.program.isEmpty ? "—" : $0.program, secondary: true, path: true) },
                    .init(L("定义文件"), .init(\.plist), 120, 204) { .text($0.plist.isEmpty ? "—" : $0.plist, secondary: true, path: true) }
                ]) { selected in
                    let plists = selected.compactMap { $0.plist.isEmpty ? nil : URL(fileURLWithPath: $0.plist) }
                    let pid = selected.count == 1 ? selected.first?.service.status.pid : nil
                    return [
                        ActionMenuItem(L("拷贝标签")) { model.copyToPasteboard(selected.map(\.label).joined(separator: "\n")) },
                        ActionMenuItem(L("在访达中显示定义文件"), enabled: !plists.isEmpty) {
                            NSWorkspace.shared.activateFileViewerSelecting(plists)
                        },
                        ActionMenuItem(L("检查进程"), enabled: pid != nil) {
                            if let pid { model.inspectService(pid: pid, listedAt: listedAt) }
                        }
                    ]
                }
            }

        }
        .onAppear { store.loadIfNeeded() }
    }
}
