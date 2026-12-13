import SwiftUI
import RunvitraCore

struct HistoryTableRow: Identifiable {
    let id: String
    let name: String
    let iconPath: String?
    let isApp: Bool
    let cpuSeconds: Double
    let diskRead: Double
    let diskWrite: Double
    let diskReadText: String
    let diskWriteText: String
    let peakMemory: UInt64
    let observed: Double
    let network: Double
    let hasNetwork: Bool
    let energy: Double
    let hasEnergy: Bool

    init(_ row: HistoryRow) {
        id = row.key
        name = row.label.displayName
        iconPath = row.label.iconPath
        isApp = row.label.isApp
        cpuSeconds = row.usage.cpuSeconds
        let usage = row.usage
        diskRead = usage.hasDiskRead ? Double(usage.diskReadBytes) : -1
        diskWrite = usage.hasDiskWrite ? Double(usage.diskWriteBytes) : -1
        diskReadText = usage.hasDiskRead ? Format.bytes(usage.diskReadBytes) + (usage.partialDiskRead ? "*" : "") : "—"
        diskWriteText = usage.hasDiskWrite ? Format.bytes(usage.diskWriteBytes) + (usage.partialDiskWrite ? "*" : "") : "—"
        peakMemory = row.usage.peakMemoryBytes
        observed = row.usage.observedSeconds
        network = Double(row.usage.networkBytes ?? 0)
        hasNetwork = row.usage.networkBytes != nil
        energy = Double(row.usage.energyNanojoules ?? 0) / 1e9
        hasEnergy = row.usage.energyNanojoules != nil
    }
}

struct AppHistoryView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var history: HistoryController

    @State private var range: HistoryRange = .last24Hours
    @State private var appsOnly = true
    @State private var confirmClear = false
    @State private var sortOrder = [KeyPathComparator(\HistoryTableRow.cpuSeconds, order: .reverse)]

    var body: some View {
        // 依赖 revision，数据更新时（约每 5 秒）重新汇总。
        let _ = history.revision
        let search = model.searchText.trimmingCharacters(in: .whitespaces).lowercased()
        let now = Date()
        let rows = history.rows(range: range, appsOnly: appsOnly, now: now)
            .map(HistoryTableRow.init)
            .filter { search.isEmpty || $0.name.lowercased().contains(search) || $0.id.lowercased().contains(search) }
            .sorted(using: sortOrder)
        let covered = history.database.coveredSeconds(range: range, now: now)

        VStack(spacing: 0) {
            // 窗口窄时：时间范围改为菜单，记录状态只留圆点和文字。
            AdaptiveCardToolbar {
                toolbarItems(compact: false, covered: covered)
            } compact: {
                toolbarItems(compact: true, covered: covered)
            }
            if range == .lastHour && history.database.hasIncompleteHour(now: now) {
                Text(L("旧记录缺少采样明细，跨边界的旧数据请在最近 24 小时查看。"))
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).padding(.horizontal, 14)
            }
            if range != .lastHour, let start = history.database.earliestBucketStart(in: range, now: now),
               start < now.addingTimeInterval(-range.duration), !rows.isEmpty {
                Text(L("用量按整小时或整天汇总，起始时间：") + DateText.string(start))
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).padding(.horizontal, 14)
            }
            if let error = history.lastError {
                Text(L("保存失败：\(error)")).font(.system(size: 11.5)).foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 6)
            }

            Table(rows, sortOrder: $sortOrder) {
                TableColumn(L("名称"), value: \HistoryTableRow.name) { row in
                    HStack(spacing: 6) {
                        FileIcon(path: row.iconPath)
                        Text(row.name).lineLimit(1)
                        if !row.isApp {
                            Pill(text: L("进程@@标签"))
                        }
                    }
                    .help(row.id)
                }
                .width(min: 180, ideal: 204)
                TableColumn(L("CPU 时间"), value: \HistoryTableRow.cpuSeconds) { row in
                    Text(Format.duration(row.cpuSeconds)).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 72, ideal: 75)
                TableColumn(L("磁盘读取"), value: \HistoryTableRow.diskRead) { row in
                    Text(row.diskReadText).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                        .help(L("— 表示未测得，* 表示只统计了可读取的部分。"))
                }
                .width(min: 72, ideal: 75)
                TableColumn(L("磁盘写入"), value: \HistoryTableRow.diskWrite) { row in
                    Text(row.diskWriteText).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                        .help(L("— 表示未测得，* 表示只统计了可读取的部分。"))
                }
                .width(min: 72, ideal: 75)
                TableColumn(L("内存峰值"), value: \HistoryTableRow.peakMemory) { row in
                    Text(Format.bytes(row.peakMemory)).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 72, ideal: 75)
                TableColumn(L("网络"), value: \HistoryTableRow.network) { row in
                    Text(row.hasNetwork ? Format.bytes(UInt64(row.network)) : "—")
                        .monospacedDigit()
                        .foregroundStyle(row.hasNetwork ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.tertiary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 64, ideal: 68)
                TableColumn(L("CPU 能耗"), value: \HistoryTableRow.energy) { row in
                    Text(row.hasEnergy ? Format.energy(joules: row.energy) : "—")
                        .monospacedDigit()
                        .foregroundStyle(row.hasEnergy ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.tertiary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 64, ideal: 68)
                TableColumn(L("运行时长"), value: \HistoryTableRow.observed) { row in
                    Text(Format.duration(row.observed)).monospacedDigit().foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 72, ideal: 75)
            }
            .overlay {
                if rows.isEmpty {
                    Text(L("没有记录")).font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }

        }
        .confirmationDialog(L("清空全部应用历史记录？"), isPresented: $confirmClear, titleVisibility: .visible) {
            Button(L("清空"), role: .destructive) { history.clear() }
            Button(L("取消"), role: .cancel) {}
        } message: {
            Text(L("此操作不能撤销。"))
        }
    }

    /// 记录状态：圆点 + 「记录中 / 已暂停」+ 这个范围内实际采集的时长。悬停显示完整说明。
    @ViewBuilder
    private func toolbarItems(compact: Bool, covered: TimeInterval) -> some View {
        if compact {
            Picker(L("时间范围"), selection: $range) {
                ForEach(HistoryRange.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
        } else {
            SegmentedPills(options: HistoryRange.allCases, selection: $range, title: { $0.title })
        }
        SegmentedPills(options: [true, false], selection: $appsOnly, title: { $0 ? L("应用") : L("全部进程") })
        Spacer(minLength: 8)
        statusBadge(covered: covered, compact: compact)
        Button {
            history.pausedByUser.toggle()
            history.updateState(settings: settings, samplingPaused: settings.updateSpeed == .paused, windowVisible: model.windowVisible)
        } label: {
            Image(systemName: history.pausedByUser ? "play.fill" : "pause.fill")
        }
        .buttonStyle(IconButtonStyle())
        .help(history.pausedByUser ? L("继续记录") : L("暂停记录"))
        .accessibilityLabel(history.pausedByUser ? L("继续记录") : L("暂停记录"))
        Button {
            confirmClear = true
        } label: {
            Image(systemName: "trash")
        }
        .buttonStyle(IconButtonStyle())
        .help(L("清空历史…"))
        .accessibilityLabel(L("清空历史"))
    }

    private func statusBadge(covered: TimeInterval, compact: Bool = false) -> some View {
        let state = history.state
        return HStack(spacing: 6) {
            Circle()
                .fill(state.isRecording ? Color.red : Color.orange)
                .frame(width: 7, height: 7)
            Text(state.isRecording ? L("记录中") : state.title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(state.isRecording ? Color.primary : Color.orange)
            if !compact {
                Text(Format.duration(covered))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background((state.isRecording ? Theme.groupFill : Color.orange.opacity(0.12)), in: Capsule())
        .help(L("已记录 \(Format.duration(covered))") + (history.database.firstCoverageDate.map { L("，最早 \(DateText.string($0))") } ?? ""))
        .accessibilityElement(children: .combine)
    }
}
