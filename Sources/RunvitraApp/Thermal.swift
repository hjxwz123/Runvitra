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
    @Published private(set) var installing = false
    @Published private(set) var controls = FanControlQueue()
    @Published private(set) var controlError: String?
    var busy: Bool { installing || controls.busy || session != nil }
    @Published private(set) var curve: FanPreset?
    @Published private(set) var curveReady = false
    @Published private(set) var releasing = false
    private var session: FanCurveSession?
    private enum AfterRelease { case preset(FanPreset), command(FanCommand) }
    private var afterRelease: AfterRelease?
    private var quitReply: ((Bool) -> Void)?
    private var requestedInterval: TimeInterval?
    var onSample: (() -> Void)?
    private var deferredWrite: Task<Void, Never>?
    /// 仅用于界面自检截图的模拟数据（界面上会标明「预览」）。
    @Published private(set) var isPreview = false
    private var timestamps = SampleTimeline(capacity: PerformanceStore.capacity, gapLimit: 30)
    var axis: SampleTimeline.Axis { timestamps.axis() }
    private(set) var fanHistory: [Int: TimeSeries<Double?>] = [:]
    private(set) var temperatureHistory = TimeSeries<Double?>(capacity: PerformanceStore.capacity)

    private static let presetsKey = "fanPresets.v1"
    @Published private(set) var presets: [FanPreset] = {
        guard let data = UserDefaults.standard.data(forKey: ThermalStore.presetsKey),
              let list = try? JSONDecoder().decode([FanPreset].self, from: data) else { return [] }
        var ids = Set<UUID>()
        return list.filter { $0.valid && ids.insert($0.id).inserted }
    }()
    private var selectedPreset: UUID?

    func savePreset(_ preset: FanPreset, remove: Bool = false) {
        guard !isPreview, preset.valid else { return }
        var list = presets.filter { $0.id != preset.id }
        if !remove { list.insert(preset, at: presets.firstIndex { $0.id == preset.id } ?? list.count) }
        guard let data = try? JSONEncoder().encode(list) else { return }
        UserDefaults.standard.set(data, forKey: Self.presetsKey)
        presets = list
    }

    var activePreset: FanPreset? {
        if let curve { return curveReady && !releasing ? curve : nil }
        guard let fans = snapshot?.fans, let preset = presets.first(where: { $0.id == selectedPreset }),
              preset.command(for: fans)?.confirmed(by: fans) == true else { return nil }
        return preset
    }

    func select(_ preset: FanPreset, model: AppModel) {
        guard !isPreview, !installing, quitReply == nil else { return }
        if preset.usesCurve {
            guard !controls.busy else { controlError = L("请等待本次风扇调节完成。"); return }
            if session != nil {
                afterRelease = .preset(preset)
                releaseCurve()
            } else { beginCurve(preset, model: model) }
            return
        }
        if session != nil {
            afterRelease = .preset(preset)
            releaseCurve()
            return
        }
        guard let command = preset.command(for: snapshot?.fans ?? []) else {
            controlError = L("风扇配置与本机不匹配。")
            return
        }
        apply(command, model: model)
        selectedPreset = preset.id
    }

    private func beginCurve(_ preset: FanPreset, model: AppModel) {
        refreshHelperState()
        guard helperState == .ready else {
            controlError = L("曲线需要已授权的免密码风扇助手。")
            return
        }
        guard preset.valid, let snap = snapshot, snap.available,
              snap.fans.map(\.index) == Array(preset.settings.indices), snap.temperature != nil,
              ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue else {
            controlError = L("当前温度或风扇状态不适合启动曲线。")
            return
        }
        let worker = FanCurveSession()
        do {
            try worker.start(settings: preset.settings, language: Localization.language.rawValue, ready: { [weak self, weak worker] in
                guard let self, let worker, self.session === worker, !self.releasing else { return }
                self.curveReady = true
                self.refresh()
            }, completed: { [weak self, weak worker, weak model] report in
                guard let self, let worker, self.session === worker, let model else { return }
                self.didRelease(report, model: model)
            })
        } catch {
            controlError = L("启动风扇助手失败，请检查授权。")
            return
        }
        session = worker
        selectedPreset = nil
        controlError = nil
        curve = preset
        let previous = interval
        setInterval(requestedInterval)
        if previous == interval { refresh() }
    }

    private func releaseCurve() {
        guard let session, !releasing else { return }
        releasing = true
        session.stop()
    }

    func suspendCurve() {
        afterRelease = nil
        releaseCurve()
    }

    func finishBeforeQuit(_ reply: @escaping (Bool) -> Void) {
        quitReply = reply
        suspendCurve()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard let self, let reply = self.quitReply else { return }
            self.quitReply = nil
            self.controlError = L("未能核实风扇状态，请检查实际转速。")
            reply(false)
        }
    }

    private func didRelease(_ report: FanHelperReport?, model: AppModel) {
        let next = afterRelease
        let expectedCount = curve?.settings.count
        let commanded = releasing
        afterRelease = nil
        session = nil
        curve = nil
        curveReady = false
        releasing = false
        if let snap = report?.snapshot, snap.available { ingest(snap) }
        setInterval(requestedInterval)
        refresh()
        let fans = report?.snapshot?.fans ?? []
        let verified = report?.ok == true && fans.count == expectedCount && FanCommand.automatic(fan: nil).confirmed(by: fans)
        let reply = quitReply
        quitReply = nil
        if !verified || !commanded {
            controlError = report?.message.isEmpty == false ? report?.message : L("未能核实风扇状态，请检查实际转速。")
            if let controlError { model.show(controlError, isError: true) }
            reply?(false)
            return
        }
        if controlError != nil { controlError = L("曲线保护已触发，已恢复系统自动控制。") }
        if let reply { reply(true); return }
        switch next {
        case .preset(let preset): select(preset, model: model)
        case .command(let cmd): apply(cmd, model: model)
        case nil: break
        }
    }

    private func pulse(_ sample: ThermalSnapshot, since start: ContinuousClock.Instant) {
        guard let session, !releasing else { return }
        guard start.duration(to: .now) < .seconds(4), sample.available, sample.temperature != nil,
              sample.fans.count == curve?.settings.count,
              ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue,
              session.pulse() else {
            controlError = L("温度或读数异常，正在交还系统控制。")
            suspendCurve()
            return
        }
    }

    private let monitor = ThermalMonitor()
    private var timer: Timer?

    /// 有风扇或温度传感器时才在性能页显示「风扇」磁贴。
    var showsTile: Bool {
        if controlError != nil || curve != nil { return true }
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
    func setInterval(_ requested: TimeInterval?) {
        requestedInterval = requested
        let newValue = session == nil ? requested : min(2, requested ?? 2)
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
        let start = ContinuousClock.now
        monitor.read { [weak self] snap in
            Task { @MainActor in
                guard let self, !self.isPreview else { return }
                self.ingest(snap)
                self.pulse(snap, since: start)
                self.onSample?()
            }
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

    func apply(_ command: FanCommand, model: AppModel, delay: TimeInterval = 0) {
        guard !isPreview, !installing, quitReply == nil else { return }
        if session != nil {
            afterRelease = command == .automatic(fan: nil) ? nil : .command(command)
            releaseCurve()
            return
        }
        selectedPreset = nil
        controlError = nil
        controls.submit(command, now: ProcessInfo.processInfo.systemUptime, delay: delay)
        drain(model)
    }

    private func drain(_ model: AppModel) {
        deferredWrite?.cancel()
        deferredWrite = nil
        guard controls.current == nil, let deadline = controls.next else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard let command = controls.begin(now: now) else {
            deferredWrite = Task { [weak self, weak model] in
                do { try await Task.sleep(for: .seconds(max(0, deadline - now))) } catch { return }
                if let model { self?.drain(model) }
            }
            return
        }
        guard let helper = ThermalMonitor.helperPath else {
            complete(command, nil, .failed(L("找不到随应用打包的 runvitra-fan。")), model)
            return
        }
        refreshHelperState()
        let language = Localization.language.rawValue
        if helperState == .ready {
            Task {
                let result = await Task.detached(priority: .userInitiated) {
                    FanHelperInstallation.run(command, language: language)
                }.value
                complete(command, result.report, result.code == 0 ? .succeeded(path: "") :
                    .failed(L("风扇助手退出码 \(result.code)")), model)
            }
            return
        }
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("runvitra-fan-\(UUID().uuidString).json")
        let privileged = PrivilegedCommand.fan(helperPath: helper, command: command, output: output.path,
                                               ownerUID: getuid(), language: language)
        PrivilegedRunner.run(privileged, prompt: L("Runvitra 要调节风扇转速。")) { [weak self] outcome in
            let report = (try? Data(contentsOf: output)).flatMap { try? JSONDecoder().decode(FanHelperReport.self, from: $0) }
            try? FileManager.default.removeItem(at: output)
            self?.complete(command, report, outcome, model)
        }
    }

    private func complete(_ command: FanCommand, _ report: FanHelperReport?, _ outcome: PrivilegedRunner.Outcome, _ model: AppModel) {
        guard controls.current == command else { return }
        if let snap = report?.snapshot, snap.available { ingest(snap) }
        var success = false
        switch outcome {
        case .succeeded:
            success = report?.ok == true && command.confirmed(by: report?.snapshot?.fans ?? [])
            if !success { controlError = L("未能核实风扇状态，请检查实际转速。") }
        case .failed(let error): controlError = report?.message ?? error
        case .cancelled: break
        }
        if !success { selectedPreset = nil }
        controls.finish(success: success)
        if let controlError { model.show(controlError, isError: true) }
        refresh()
        drain(model)
    }

    /// 开启免密码调节：授权一次，把助手安装到 /Library/PrivilegedHelperTools。
    func installHelper(model: AppModel) {
        guard !busy, !isPreview else { return }
        guard let helper = ThermalMonitor.helperPath else {
            model.show(L("找不到随应用打包的 runvitra-fan。"), isError: true)
            return
        }
        installing = true
        PrivilegedRunner.run(.installFanHelper(source: helper), prompt: L("Runvitra 要安装风扇助手。之后调节风扇不再询问密码。")) { [weak self] outcome in
            guard let self else { return }
            self.installing = false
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
        guard !busy, !isPreview else { return }
        installing = true
        PrivilegedRunner.run(.removeFanHelper(), prompt: L("Runvitra 要移除风扇助手。")) { [weak self] outcome in
            guard let self else { return }
            self.installing = false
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
        interval = nil
        fanHistory = [:]
        timestamps.removeAll()
        temperatureHistory.removeAll()
        snapshot = nil
        start()
    }
}
