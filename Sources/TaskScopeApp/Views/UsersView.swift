import SwiftUI
import TaskScopeCore
import TaskScopeMac

struct UserTableRow: Identifiable {
    let summary: UserSummary
    let cpu: MetricDisplay
    let memory: MetricDisplay
    let disk: MetricDisplay

    var id: UInt32 { summary.uid }
    var name: String { summary.name }
    var kind: String { summary.kind.label }
    var sessionsCount: Int { summary.sessions.count }
    var processCount: Int { summary.processCount }
    var cpuValue: Double { summary.cpuCorePercent.total.value ?? -1 }
    var memoryValue: Double { summary.memory.total.value.map(Double.init) ?? -1 }
    var diskValue: Double { (summary.diskRead.total.value ?? 0) + (summary.diskWrite.total.value ?? 0) }
}

struct UsersView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var store: ProcessStore
    @State private var selection: UInt32?
    @State private var sortOrder: [KeyPathComparator<UserTableRow>] = []

    var body: some View {
        let summaries = UserAggregator.summarize(
            records: store.result?.processes ?? [],
            sessions: model.sessions,
            consoleUID: model.consoleUID,
            uidForName: { UserDirectory.shared.uid(for: $0) },
            fullName: { UserDirectory.shared.fullName(for: $0) }
        )
        let search = model.searchText.trimmingCharacters(in: .whitespaces).lowercased()
        let rows = summaries
            .filter { search.isEmpty || $0.name.lowercased().contains(search) || ($0.fullName?.lowercased().contains(search) ?? false) }
            .map(makeRow)
        let sorted = sortOrder.isEmpty ? rows : rows.sorted(using: sortOrder)
        let selected = summaries.first { $0.uid == selection }

        VSplitView {
            Table(sorted, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("用户", value: \UserTableRow.name) { row in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(row.name)
                        if let full = row.summary.fullName, full != row.name {
                            Text(full).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .width(min: 120, ideal: 180)
                TableColumn("类型", value: \UserTableRow.kind) { row in
                    Text(row.kind).foregroundStyle(row.summary.kind.isLoggedIn ? Color.primary : Color.secondary)
                }
                .width(min: 120, ideal: 170)
                TableColumn("会话", value: \UserTableRow.sessionsCount) { row in
                    Text(row.sessionsCount == 0 ? "—" : "\(row.sessionsCount)").monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 40, ideal: 50)
                TableColumn("进程", value: \UserTableRow.processCount) { row in
                    Text("\(row.processCount)").monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 40, ideal: 56)
                TableColumn("CPU", value: \UserTableRow.cpuValue) { row in
                    MetricCell(metric: row.cpu, heatEnabled: settings.heatColoring)
                }
                .width(min: 60, ideal: 80)
                TableColumn("内存", value: \UserTableRow.memoryValue) { row in
                    MetricCell(metric: row.memory, heatEnabled: false)
                }
                .width(min: 70, ideal: 90)
                TableColumn("磁盘", value: \UserTableRow.diskValue) { row in
                    MetricCell(metric: row.disk, heatEnabled: false)
                }
                .width(min: 70, ideal: 90)
            }
            .frame(minHeight: 200)

            SessionsPanel(summary: selected)
                .frame(minHeight: 120, idealHeight: 180)
        }
    }

    private func makeRow(_ s: UserSummary) -> UserTableRow {
        let cores = store.logicalCores
        let mode = settings.cpuMode
        let diskSum = MeasuredSum<Double>.sum([s.diskRead.total, s.diskWrite.total])
        let missing = s.cpuCorePercent.missingCount
        return UserTableRow(
            summary: s,
            cpu: .make("CPU", s.cpuCorePercent.total, partialMissing: s.cpuCorePercent.isPartial ? missing : 0) { Format.percent(mode.convert(corePercent: $0, logicalCores: cores)) },
            memory: .make("内存", s.memory) { Format.bytes($0) },
            disk: .make("磁盘", diskSum.total, partialMissing: s.diskRead.isPartial ? s.diskRead.missingCount : 0) { Format.byteRate($0) }
        )
    }
}

private struct SessionsPanel: View {
    let summary: UserSummary?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let s = summary {
                Text("\(s.name) 的登录会话").font(.headline)
                if s.sessions.isEmpty {
                    Text(s.kind == .systemAccount
                         ? "这是系统账号，没有登录会话，只运行后台进程。"
                         : "没有登录会话。这些进程由 launchd 或其他进程以该用户身份启动。")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    ForEach(s.sessions) { session in
                        HStack(spacing: 16) {
                            Text(session.kindLabel).frame(width: 140, alignment: .leading)
                            Text(session.terminal).monospaced().foregroundStyle(.secondary).frame(width: 90, alignment: .leading)
                            Text("登录于 \(DateText.string(session.loginTime))").foregroundStyle(.secondary)
                        }
                        .font(.callout)
                        .accessibilityElement(children: .combine)
                    }
                }
                if s.deniedProcessCount > 0 {
                    Text("其中 \(s.deniedProcessCount) 个进程的资源用量无权限读取，合计值只包含可读取的进程（标 * 的数值为部分合计）。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("选择一个用户以查看登录会话。").foregroundStyle(.secondary)
                Text("会话来自系统的登录记录（utmpx）：图形登录显示为 console，终端窗口和 SSH 显示为 ttys。快速用户切换后在后台的图形会话也会列出。")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}
