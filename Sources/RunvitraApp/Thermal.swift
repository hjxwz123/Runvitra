import Foundation
import SwiftUI
import RunvitraCore
import RunvitraMac

/// 风扇与温度：定时读取、保留最近一分钟的曲线，调节时经系统管理员授权运行 runvitra-fan。
@MainActor
final class ThermalStore: ObservableObject {
    /// 关闭窗口只抑制界面通知，传感器和曲线仍按同一节奏更新。
    var publishes = true {
        didSet { if publishes && !oldValue { objectWillChange.send() } }
    }
    private(set) var snapshot: ThermalSnapshot? {
        willSet { if publishes { objectWillChange.send() } }
    }
    @Published private(set) var busy = false
    /// 仅用于界面自检截图的模拟数据（界面上会标明「预览」）。
    @Published private(set) var isPreview = false
    private var timestamps = SampleTimeline(capacity: PerformanceStore.capacity, gapLimit: 30)
    var axis: SampleTimeline.Axis { timestamps.axis() }
    private(set) var fanHistory: [Int: TimeSeries<Double?>] = [:]
    private(set) var temperatureHistory = TimeSeries<Double?>(capacity: PerformanceStore.capacity)

    private let monitor = ThermalMonitor()
    private var timer: Timer?

    /// 有风扇或温度传感器时才在性能页显示「风扇」磁贴。
    var showsTile: Bool {
        guard let s = snapshot, s.available else { return false }
        return s.hasFans || s.temperature != nil
    }

    private var interval: TimeInterval?
    private var unavailable = false

    func start(interval: TimeInterval = 2) {
        refreshHelperState()
        setInterval(interval)
    }

    /// 读取间隔由采样档位决定，nil 表示停止。
    /// SMC 读取要经过系统管理控制器，读得越勤越费电。
    func setInterval(_ newValue: TimeInterval?) {
        guard newValue != interval else { return }
        let wasStopped = interval == nil
        interval = newValue
        timer?.invalidate()
        timer = nil
        guard let newValue, !unavailable else { return }
        if wasStopped || newValue < 5 { refresh() }
        let t = Timer(timeInterval: newValue, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        t.tolerance = newValue * 0.2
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
        if !s.available { unavailable = true; timer?.invalidate(); timer = nil; return }
        timestamps.append(ProcessInfo.processInfo.systemUptime)
        for id in fanHistory.keys where !s.fans.contains(where: { $0.index == id }) { fanHistory[id]?.append(nil) }
        for fan in s.fans {
            fanHistory[fan.index, default: TimeSeries(capacity: PerformanceStore.capacity)].append(fan.currentRPM)
        }
        temperatureHistory.append(s.temperature?.maximum)
    }

    /// 免密码风扇助手的状态（见 FanHelperInstallation）。
    @Published private(set) var helperState: FanHelperInstallation.State = .notInstalled

    func refreshHelperState() {
        helperState = FanHelperInstallation.state(bundledHelper: ThermalMonitor.helperPath)
    }

    func apply(_ command: FanCommand, model: AppModel) {
        guard !busy else { return }
        guard let helper = ThermalMonitor.helperPath else {
            model.show(L("找不到随应用打包的 runvitra-fan。"), isError: true)
            return
        }
        if isPreview {
            model.show(L("预览数据，没有执行。"))
            return
        }
        refreshHelperState()
        let language = Localization.language.rawValue
        busy = true
        if helperState == .ready {
            // 已开启免密码调节：直接运行已安装的助手。
            DispatchQueue.global(qos: .userInitiated).async {
                let result = FanHelperInstallation.run(command, language: language)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.busy = false
                    if let snap = result.report?.snapshot, snap.available { self.ingest(snap) }
                    if result.code == 0 {
                        model.show(result.report?.message.isEmpty == false ? result.report!.message : L("已完成。"))
                    } else {
                        model.show(result.report?.message ?? L("风扇助手退出码 \(result.code)"), isError: true)
                    }
                    self.refresh()
                }
            }
            return
        }
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("runvitra-fan-\(UUID().uuidString).json").path
        let privileged = PrivilegedCommand.fan(helperPath: helper, command: command, output: output, ownerUID: getuid(), language: language)
        PrivilegedRunner.run(privileged, prompt: L("Runvitra 要调节风扇转速。")) { [weak self] outcome in
            guard let self else { return }
            self.busy = false
            let report = (try? Data(contentsOf: URL(fileURLWithPath: output))).flatMap { try? JSONDecoder().decode(FanHelperReport.self, from: $0) }
            try? FileManager.default.removeItem(atPath: output)
            if let snap = report?.snapshot, snap.available { self.ingest(snap) }
            switch outcome {
            case .succeeded:
                model.show(report?.message.isEmpty == false ? report!.message : L("已完成。"))
            case .cancelled:
                break
            case .failed(let message):
                model.show(report?.message ?? message, isError: true)
            }
            self.refresh()
        }
    }

    /// 开启免密码调节：授权一次，把助手安装到 /Library/PrivilegedHelperTools。
    func installHelper(model: AppModel) {
        guard let helper = ThermalMonitor.helperPath else {
            model.show(L("找不到随应用打包的 runvitra-fan。"), isError: true)
            return
        }
        busy = true
        PrivilegedRunner.run(.installFanHelper(source: helper), prompt: L("Runvitra 要安装风扇助手。之后调节风扇不再询问密码。")) { [weak self] outcome in
            guard let self else { return }
            self.busy = false
            self.refreshHelperState()
            switch outcome {
            case .succeeded:
                model.show(self.helperState == .ready ? L("已开启免密码调节。") : L("助手已复制，但权限检查没有通过。"), isError: self.helperState != .ready)
            case .cancelled:
                break
            case .failed(let message):
                model.show(message, isError: true)
            }
        }
    }

    /// 移除免密码助手（之后每次调节都请求密码）。
    func removeHelper(model: AppModel) {
        busy = true
        PrivilegedRunner.run(.removeFanHelper(), prompt: L("Runvitra 要移除风扇助手。")) { [weak self] outcome in
            guard let self else { return }
            self.busy = false
            self.refreshHelperState()
            switch outcome {
            case .succeeded: model.show(L("已移除风扇助手。"))
            case .cancelled: break
            case .failed(let message): model.show(message, isError: true)
            }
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
            timestamps.append(Double(i) * 2)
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
        timestamps.removeAll()
        temperatureHistory.removeAll()
        snapshot = nil
        start()
    }
}
