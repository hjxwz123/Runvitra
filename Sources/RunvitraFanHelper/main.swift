// runvitra-fan：读取或调节风扇。
//
//   runvitra-fan status
//   runvitra-fan auto [风扇序号]
//   runvitra-fan set <风扇序号> <转/分>
//   runvitra-fan max <风扇序号>
//   可选：--output <绝对路径> --owner <uid>（结果 JSON 写到文件并交还给该用户）
//
// 调节需要 root：Runvitra 每次通过系统的管理员授权对话框运行它一次，写完就退出，不常驻。
// 转速总会被限制在 SMC 报告的最低与最高转速之间。
import Foundation
import RunvitraCore

let parsed = FanHelperArguments.parse(Array(CommandLine.arguments.dropFirst()))

func finish(_ ok: Bool, _ message: String, _ snapshot: ThermalSnapshot?, _ code: FanHelperReport.ExitCode) -> Never {
    let report = FanHelperReport(ok: ok, message: message, snapshot: snapshot)
    let data = (try? JSONEncoder().encode(report)) ?? Data(message.utf8)
    if let output = parsed?.output {
        // 只新建文件，不覆盖已有文件，也不跟随符号链接。
        let fd = open(output, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)
        if fd >= 0 {
            data.withUnsafeBytes { _ = write(fd, $0.baseAddress, $0.count) }
            if let owner = parsed?.owner { _ = fchown(fd, owner, gid_t(bitPattern: -1)) }
            close(fd)
        }
    }
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data("\n".utf8))
    if !ok { FileHandle.standardError.write(Data((message + "\n").utf8)) }
    exit(code.rawValue)
}

guard let args = parsed else {
    finish(false, "用法：runvitra-fan status | auto [n] | set <n> <rpm> | max <n> [--output 路径] [--owner uid]", nil, .usage)
}
if args.command.needsRoot && geteuid() != 0 {
    finish(false, "调节风扇需要管理员权限。", nil, .notRoot)
}
guard let smc = SMCClient() else {
    finish(false, "这台 Mac 没有可以访问的 SMC（例如虚拟机），读不到风扇。", .unavailable, .unavailable)
}

let temperatureKeys = smc.temperatureKeys()
let read: FanReader.KeyRead = { smc.read($0) }

func writeVerified(_ w: SMCWrite, retryFor seconds: Double) -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    repeat {
        if smc.write(w.key, w.bytes) == 0, smc.read(w.key)?.bytes == w.bytes { return true }
        if seconds > 0 { usleep(250_000) }
    } while Date() < deadline
    return false
}

switch FanWritePlan.make(args.command, read: read) {
case .failure(let error):
    finish(false, error.description, smc.snapshot(temperatureKeys: temperatureKeys), .software)
case .success(let plan):
    if args.command == .status {
        finish(true, "", smc.snapshot(temperatureKeys: temperatureKeys), .ok)
    }
    if plan.unlock {
        // Apple 芯片：请求系统交出风扇控制，之后模式键才能写入。
        _ = smc.write("Ftst", [1])
    }
    for w in plan.modeWrites where !writeVerified(w, retryFor: plan.unlock ? 8 : 0) {
        if plan.unlock { _ = smc.write("Ftst", [0]) }
        finish(false, "SMC 拒绝写入 \(w.key)，风扇保持原状。", smc.snapshot(temperatureKeys: temperatureKeys), .software)
    }
    for w in plan.targetWrites where smc.write(w.key, w.bytes) != 0 {
        finish(false, "SMC 拒绝写入 \(w.key)。", smc.snapshot(temperatureKeys: temperatureKeys), .software)
    }
    if plan.relock { _ = smc.write("Ftst", [0]) }
    usleep(400_000)
    let message: String
    switch args.command {
    case .automatic(let fan): message = fan.map { "风扇 \($0 + 1) 已恢复自动控制。" } ?? "所有风扇已恢复自动控制。"
    case .fixed(let fan, _), .maximum(let fan): message = "风扇 \(fan + 1) 已固定在 \(plan.appliedRPM[fan] ?? 0) 转/分。"
    case .status: message = ""
    }
    finish(true, message, smc.snapshot(temperatureKeys: temperatureKeys), .ok)
}
