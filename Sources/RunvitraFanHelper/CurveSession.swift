import Darwin
import Foundation
import RunvitraCore

/// Parent writes one pulse per fresh sensor snapshot. The pipe is the entire
/// control channel: no paths, dynamic settings or SMC keys are accepted over it.
private final class CurveChannel {
    private let origin = ContinuousClock.now
    private var lease = FanCurveLease(now: 0)
    var now: TimeInterval {
        let elapsed = origin.duration(to: .now).components
        return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
    }

    func connected() -> Bool {
        var fd = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        return poll(&fd, 1, 0) >= 0 && fd.revents & Int16(POLLHUP | POLLERR | POLLNVAL) == 0 && lease.valid(at: now)
    }

    enum Event { case sample, closed, expired }
    func receive() -> Event {
        var fd = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        let result = poll(&fd, 1, Int32((lease.remaining(at: now) * 1000).rounded(.up)))
        guard result > 0 else { return .expired }
        guard fd.revents == Int16(POLLIN) else { return .closed }
        var bytes = [UInt8](repeating: 0, count: 64)
        let count = Darwin.read(STDIN_FILENO, &bytes, bytes.count)
        guard count > 0 else { return .closed }
        guard bytes.prefix(count).allSatisfy({ $0 == 1 }), lease.valid(at: now, pulse: true) else { return .expired }
        return .sample
    }
}

func runCurve(_ settings: [FanSetting], sensors: FanCurveSensors, reader: FanReader.KeyRead,
              writer: FanActuator, snapshot: () -> ThermalSnapshot,
              finish: (Bool, String, ThermalSnapshot?, FanHelperReport.ExitCode) -> Never) -> Never {
    signal(SIGPIPE, SIG_IGN)
    let link = CurveChannel()
    var policy = FanCurvePolicy(settings)
    var last: FanCommand?
    var lastRun = -Double.infinity
    var started = false
    var stopped = false
    var touched = false
    loop: while true {
        switch link.receive() {
        case .closed: stopped = true; break loop
        case .expired: break loop
        case .sample: break
        }
        let now = link.now
        // Ignore duplicate pulses (e.g. when opening the panel) and bound writes.
        if now - lastRun < 1 { continue }
        lastRun = now
        let fans = FanReader.fans(reader)
        guard fans.count == FanReader.fanCount(reader), settings.count == fans.count,
              let temperature = sensors.maximum(reader),
              let command = policy.targets(fans, temperature: temperature, now: now),
              link.connected() else { break }
        // Do not fight macOS or another controller that has reclaimed a fan.
        if let last, !last.confirmed(by: fans) { break }
        if command == last { continue }
        touched = true
        do {
            try writer.apply(command, allowed: { link.connected() })
        } catch { break }
        guard link.connected() else { break }
        last = command
        if !started {
            let data = Data("ready\n".utf8)
            let n = data.withUnsafeBytes { Darwin.write(STDOUT_FILENO, $0.baseAddress, $0.count) }
            if n != data.count { break }
            started = true
        }
    }
    // Restore before writing any final report. Closing the app, a stalled main
    // thread and loss of stdin all leave the loop through this same path.
    let pending = touched ? writer.restore() : []
    let result = snapshot()
    if touched && (!pending.isEmpty || result.fans.count != settings.count || !FanCommand.automatic(fan: nil).confirmed(by: result.fans)) {
        finish(false, L("曲线已停止，未能确认恢复自动控制。请立即检查风扇。"), result, .software)
    }
    if !stopped {
        let message = touched ? L("曲线保护已触发，已恢复系统自动控制。") : L("读数异常或会话已超时，未启动曲线。")
        finish(false, message, result, .software)
    }
    finish(true, "", result, .ok)
}
