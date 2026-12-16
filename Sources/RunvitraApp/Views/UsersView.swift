import SwiftUI
import RunvitraCore
import RunvitraMac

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
        let selected = sorted.first { $0.id == selection }?.summary

        VStack(spacing: 0) {
            DetailTable(rows: sorted, sortOrder: $sortOrder,
                        selection: Binding(get: { selection.map { [$0] } ?? [] }, set: { selection = $0.first }),
                        singleSelection: true, rowHeight: 36, columns: [
                .init(L("用户"), .init(\.name), 120, 180) { .user($0.name, fullName: $0.summary.fullName) },
                .init(L("类型"), .init(\.kind), 120, 170) { .text($0.kind, secondary: !$0.summary.kind.isLoggedIn) },
                .init(L("会话"), .init(\.sessionsCount), 40, 50, numeric: true) {
                    .number($0.sessionsCount == 0 ? "—" : String($0.sessionsCount))
                },
                .init(L("进程"), .init(\.processCount), 40, 56, numeric: true) { .number(String($0.processCount)) },
                .init("CPU", .init(\.cpuValue), 60, 80, numeric: true) { .metric($0.cpu, heat: settings.heatColoring) },
                .init(L("内存"), .init(\.memoryValue), 70, 90, numeric: true) { .metric($0.memory) },
                .init(L("磁盘"), .init(\.diskValue), 70, 90, numeric: true) { .metric($0.disk) }
            ])
            .frame(minHeight: 200)

            Rectangle().fill(Theme.hairline).frame(height: 1)
            SessionsPanel(summary: selected)
                .frame(height: 150)
                .background(Theme.raised.opacity(0.5))
        }
        .onAppear { if selection == nil { selection = model.consoleUID } }
    }

    private func makeRow(_ s: UserSummary) -> UserTableRow {
        let cores = store.logicalCores
        let mode = settings.cpuMode
        let diskSum = MeasuredSum<Double>.sum([s.diskRead.total, s.diskWrite.total])
        let missing = s.cpuCorePercent.missingCount
        return UserTableRow(
            summary: s,
            cpu: .make("CPU", s.cpuCorePercent.total, partialMissing: s.cpuCorePercent.isPartial ? missing : 0) { Format.percent(mode.convert(corePercent: $0, logicalCores: cores)) },
            memory: .make(L("内存"), s.memory) { Format.bytes($0) },
            disk: .make(L("磁盘"), diskSum.total, partialMissing: s.diskRead.isPartial ? s.diskRead.missingCount : 0) { Format.byteRate($0) }
        )
    }
}

private struct SessionsPanel: View {
    let summary: UserSummary?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let s = summary {
                SectionLabel(L("\(s.name) · 登录会话"))
                if s.sessions.isEmpty {
                    Text(s.kind == .systemAccount ? L("系统账号，仅后台进程") : L("无登录会话"))
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                } else {
                    ForEach(s.sessions) { session in
                        HStack(spacing: 16) {
                            Text(session.kindLabel).frame(width: 140, alignment: .leading)
                            Text(session.terminal).monospaced().foregroundStyle(.secondary).frame(width: 90, alignment: .leading)
                            Text(DateText.string(session.loginTime)).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .font(.system(size: 12))
                        .accessibilityElement(children: .combine)
                    }
                }
                if s.deniedProcessCount > 0 {
                    Text(L("* 有 \(s.deniedProcessCount) 个进程无权限读取"))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            } else {
                Text(L("选择一个用户")).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}
