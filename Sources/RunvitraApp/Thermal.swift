import Foundation
import SwiftUI
import RunvitraCore
import RunvitraMac

/// 风扇与温度：定时读取、保留最近一分钟的曲线，调节时经系统管理员授权运行 runvitra-fan。
@MainActor
final class ThermalStore: ObservableObject {
    @Published private(set) var snapshot: ThermalSnapshot?
    @Published private(set) var busy = false
    /// 仅用于界面自检截图的模拟数据（界面上会标明「预览」）。
    @Published private(set) var isPreview = false
    private(set) var fanHistory: [Int: TimeSeries<Double?>] = [:]
    private(set) var temperatureHistory = TimeSeries<Double?>(capacity: PerformanceStore.capacity)

    private let monitor = ThermalMonitor()
    private var timer: Timer?

    /// 有风扇或温度传感器时才在性能页显示「风扇」磁贴。
    var showsTile: Bool {
        guard let s = snapshot, s.available else { return false }
        return s.hasFans || s.temperature != nil
    }

    func start(interval: TimeInterval = 2) {
        timer?.invalidate()
        refresh()
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func refresh() {
        guard !isPreview else { return }
        monitor.read { [weak self] snap in
            Task { @MainActor in self?.ingest(snap) }
        }
    }

    private func ingest(_ s: ThermalSnapshot) {
        snapshot = s
        // 没有 SMC（虚拟机）：不再定时读取。
        if !s.available { timer?.invalidate(); timer = nil; return }
        for fan in s.fans {
            fanHistory[fan.index, default: TimeSeries(capacity: PerformanceStore.capacity)].append(fan.currentRPM)
        }
        temperatureHistory.append(s.temperature?.maximum)
    }

    func apply(_ command: FanCommand, model: AppModel) {
        guard !busy else { return }
        guard let helper = ThermalMonitor.helperPath else {
            model.show("找不到随应用打包的 runvitra-fan。", isError: true)
            return
        }
        if isPreview {
            model.show("预览数据，没有执行。")
            return
        }
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("runvitra-fan-\(UUID().uuidString).json").path
        let command = PrivilegedCommand.fan(helperPath: helper, command: command, output: output, ownerUID: getuid())
        busy = true
        PrivilegedRunner.run(command, prompt: "Runvitra 要调节风扇转速。") { [weak self] outcome in
            guard let self else { return }
            self.busy = false
            let report = (try? Data(contentsOf: URL(fileURLWithPath: output))).flatMap { try? JSONDecoder().decode(FanHelperReport.self, from: $0) }
            try? FileManager.default.removeItem(atPath: output)
            if let snap = report?.snapshot, snap.available { self.ingest(snap) }
            switch outcome {
            case .succeeded:
                model.show(report?.message.isEmpty == false ? report!.message : "已完成。")
            case .cancelled:
                break
            case .failed(let message):
                model.show(report?.message ?? message, isError: true)
            }
            self.refresh()
        }
    }

    /// 自检截图用：没有风扇的虚拟机上也能检查风扇页的布局。
    func injectPreview() {
        isPreview = true
        timer?.invalidate()
        timer = nil
        let fans = [
            FanReading(index: 0, currentRPM: 2380, minimumRPM: 1200, maximumRPM: 5779, targetRPM: 2400, mode: .manual),
            FanReading(index: 1, currentRPM: 1310, minimumRPM: 1200, maximumRPM: 6241, targetRPM: 1300, mode: .automatic),
        ]
        for i in 0..<PerformanceStore.capacity {
            let wobble = sin(Double(i) / 6)
            fanHistory[0, default: TimeSeries(capacity: PerformanceStore.capacity)].append(2380 + wobble * 60)
            fanHistory[1, default: TimeSeries(capacity: PerformanceStore.capacity)].append(1310 + wobble * 30)
            temperatureHistory.append(58 + wobble * 4)
        }
        snapshot = ThermalSnapshot(available: true, fans: fans, temperature: TemperatureSummary(sensorCount: 24, maximum: 61.5, average: 47.2), needsUnlock: true)
    }

    func endPreview() {
        isPreview = false
        fanHistory = [:]
        temperatureHistory.removeAll()
        snapshot = nil
        start()
    }
}
