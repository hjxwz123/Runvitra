import SwiftUI
import TaskScopeCore

struct HistoryTableRow: Identifiable {
    let id: String
    let name: String
    let iconPath: String?
    let isApp: Bool
    let cpuSeconds: Double
    let diskRead: UInt64
    let diskWrite: UInt64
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
        diskRead = row.usage.diskReadBytes
        diskWrite = row.usage.diskWriteBytes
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
        let rows = history.rows(range: range, appsOnly: appsOnly)
            .map(HistoryTableRow.init)
            .filter { search.isEmpty || $0.name.lowercased().contains(search) || $0.id.lowercased().contains(search) }
            .sorted(using: sortOrder)
        let covered = history.database.coveredSeconds(range: range, now: Date())

        VStack(spacing: 0) {
            statusBanner(covered: covered)
            Divider()
            HStack(spacing: 12) {
                Picker("时间范围", selection: $range) {
                    ForEach(HistoryRange.allCases, id: \.self) { r in
                        Text(r.title).tag(r)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(minWidth: 220, maxWidth: 440)
                Toggle("仅显示应用", isOn: $appsOnly)
                    .toggleStyle(.checkbox)
                Spacer()
                Button(history.pausedByUser ? "继续记录" : "暂停记录") {
                    history.pausedByUser.toggle()
                    history.updateState(settings: settings, samplingPaused: settings.updateSpeed == .paused, windowVisible: model.windowVisible)
                }
                Button("清空历史…", role: .destructive) { confirmClear = true }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Table(rows, sortOrder: $sortOrder) {
                TableColumn("名称", value: \HistoryTableRow.name) { row in
                    HStack(spacing: 6) {
                        FileIcon(path: row.iconPath)
                        Text(row.name).lineLimit(1)
                        if !row.isApp {
                            Text("进程").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .help(row.id)
                }
                .width(min: 180, ideal: 260)
                TableColumn("CPU 时间", value: \HistoryTableRow.cpuSeconds) { row in
                    Text(Format.duration(row.cpuSeconds)).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 80, ideal: 100)
                TableColumn("磁盘读取", value: \HistoryTableRow.diskRead) { row in
                    Text(Format.bytes(row.diskRead)).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 80, ideal: 100)
                TableColumn("磁盘写入", value: \HistoryTableRow.diskWrite) { row in
                    Text(Format.bytes(row.diskWrite)).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 80, ideal: 100)
                TableColumn("内存峰值", value: \HistoryTableRow.peakMemory) { row in
                    Text(Format.bytes(row.peakMemory)).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 80, ideal: 100)
                TableColumn("网络", value: \HistoryTableRow.network) { row in
                    Text(row.hasNetwork ? Format.bytes(UInt64(row.network)) : "—")
                        .monospacedDigit()
                        .foregroundStyle(row.hasNetwork ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.tertiary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .help(row.hasNetwork ? "接收与发送合计" : "这段时间没有可用的网络数据")
                }
                .width(min: 70, ideal: 90)
                TableColumn("CPU 能耗", value: \HistoryTableRow.energy) { row in
                    Text(row.hasEnergy ? Format.energy(joules: row.energy) : "—")
                        .monospacedDigit()
                        .foregroundStyle(row.hasEnergy ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.tertiary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .help(row.hasEnergy ? "内核统计的 CPU 能耗" : "没有能耗数据（仅 Apple 芯片提供，且只能读取自己的进程）")
                }
                .width(min: 70, ideal: 90)
                TableColumn("观测到运行", value: \HistoryTableRow.observed) { row in
                    Text(Format.duration(row.observed)).monospacedDigit().foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 80, ideal: 100)
            }
            .overlay {
                if rows.isEmpty {
                    Text(history.state.isRecording ? "所选时间范围内还没有记录。" : "所选时间范围内没有记录。")
                        .foregroundStyle(.secondary)
                }
            }

            FooterBar {
                Text("网络用量来自系统 nettop 工具（自记录开始起计）；「—」表示没有数据，不是 0。")
                Spacer()
                Text("数据文件：\(history.fileURL.path)").lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled)
            }
        }
        .confirmationDialog("清空全部应用历史记录？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空", role: .destructive) { history.clear() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将删除 TaskScope 在本机保存的所有历史数据和采集时段记录。此操作不能撤销。")
        }
    }

    @ViewBuilder
    private func statusBanner(covered: TimeInterval) -> some View {
        let state = history.state
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: state.isRecording ? "record.circle" : "pause.circle.fill")
                .foregroundStyle(state.isRecording ? Color.red : Color.orange)
                .font(.title3)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(state.title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(state.isRecording ? Color.primary : Color.orange)
                Text("这些数据由 TaskScope 在自身运行期间采集，不是系统开机以来的完整记录；TaskScope 未运行、更新暂停或记录暂停时没有数据。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Text(coverageText(covered: covered))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                if let error = history.lastError {
                    Text("保存失败：\(error)").font(.caption).foregroundStyle(.red)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(state.isRecording ? Color.clear : Color.orange.opacity(0.08))
        .accessibilityElement(children: .combine)
    }

    private func coverageText(covered: TimeInterval) -> String {
        let total = range.duration
        let percent = min(100, covered / total * 100)
        var text = "\(range.title)内实际采集了 \(Format.duration(covered))（约 \(Format.percent(percent, digits: 0))）"
        if let first = history.database.firstCoverageDate {
            text += "；最早的记录始于 \(DateText.string(first))"
        }
        if range == .last24Hours || range == .lastHour {
            text += "。按小时汇总，范围边界最多有 1 小时误差。"
        } else {
            text += "。超过 48 小时的数据按天汇总，范围边界最多有 1 天误差。"
        }
        return text
    }
}
