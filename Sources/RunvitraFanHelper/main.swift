// runvitra-fan：读取或调节风扇。
//
//   runvitra-fan status
//   runvitra-fan auto [风扇序号]
//   runvitra-fan set <风扇序号> <转/分>
//   runvitra-fan max <风扇序号>
//   可选：--lang en|zh-Hans（消息语言）
//   可选：--output <绝对路径> --owner <uid>（结果 JSON 写到文件并交还给该用户；只在经授权对话框以 root 运行时使用）
//
// 两种运行方式：
// 1. 每次调节时由 Runvitra 通过系统的管理员授权对话框以 root 运行一次，写完就退出。
// 2. 用户在 Runvitra 里开启「免密码调节」后，这个文件被复制到
//    /Library/PrivilegedHelperTools/com.runvitra.fan（root 所有、setuid）。此时：
//    - 只有管理员账户（admin 组）可以使用；
//    - 只接受风扇命令，不接受 --output / --owner（结果只写到标准输出），不读取环境变量；
//    - 转速总会被限制在 SMC 报告的最低与最高转速之间。
import Foundation
import RunvitraCore

let realUID = getuid()
let setuidMode = geteuid() == 0 && realUID != 0
if setuidMode {
    // 以 setuid 方式运行：不信任调用者的环境。
    for key in ProcessInfo.processInfo.environment.keys { unsetenv(key) }
}

let parsed = FanHelperArguments.parse(Array(CommandLine.arguments.dropFirst()))
if let language = parsed?.language, let lang = AppLanguage(rawValue: language) {
    Localization.language = lang
}

func finish(_ ok: Bool, _ message: String, _ snapshot: ThermalSnapshot?, _ code: FanHelperReport.ExitCode) -> Never {
    let report = FanHelperReport(ok: ok, message: message, snapshot: snapshot)
    let data = (try? JSONEncoder().encode(report)) ?? Data(message.utf8)
    if !setuidMode, let output = parsed?.output {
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

/// 调用者是否属于 admin 组（gid 80）。
func callerIsAdmin() -> Bool {
    guard let pw = getpwuid(realUID) else { return false }
    var count: Int32 = 128
    var groups = [Int32](repeating: 0, count: Int(count))
    guard getgrouplist(pw.pointee.pw_name, Int32(bitPattern: pw.pointee.pw_gid), &groups, &count) != -1 else { return false }
    return groups.prefix(Int(count)).contains(80)
}

guard let args = parsed else {
    finish(false, L("用法：runvitra-fan status | auto [n] | set <n> <rpm> | max <n> [--lang en|zh-Hans]"), nil, .usage)
}
if setuidMode {
    guard args.output == nil, args.owner == nil else {
        finish(false, L("免密码助手不接受 --output 和 --owner。"), nil, .usage)
    }
    guard callerIsAdmin() else {
        finish(false, L("只有管理员账户可以使用免密码风扇调节。"), nil, .notRoot)
    }
    _ = setuid(0)
}
if args.command.needsRoot && geteuid() != 0 {
    finish(false, L("调节风扇需要管理员权限。"), nil, .notRoot)
}
guard let smc = SMCClient() else {
    finish(false, L("这台 Mac 没有可以访问的 SMC（例如虚拟机），读不到风扇。"), .unavailable, .unavailable)
}

let temperatureKeys = smc.temperatureKeys()
let read: FanReader.KeyRead = { smc.read($0) }
let writeSMC: (SMCWrite) -> Int32 = { smc.write($0.key, $0.bytes) }

/// 写入并读回核对；`seconds > 0` 时在这段时间内重试。
func writeVerified(_ w: SMCWrite, retryFor seconds: Double, interval: useconds_t = 100_000) -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    repeat {
        if smc.read(w.key)?.bytes == w.bytes { return true }
        if writeSMC(w) == 0, smc.read(w.key)?.bytes == w.bytes { return true }
        if seconds > 0 { usleep(interval) }
    } while Date() < deadline
    return false
}

/// 这台 Mac 上与风扇有关的键，写进失败消息，方便排查。
func fanKeyList() -> String {
    smc.allKeys().filter { $0.hasPrefix("F") }.sorted().joined(separator: " ")
}

func failManualChange(_ key: String, fan: Int) -> Never {
    let restored: Bool
    switch FanWritePlan.make(.automatic(fan: fan), read: read) {
    case .success(let recovery): restored = recovery.restoreAutomatic(read: read, write: writeSMC).isEmpty
    case .failure: restored = false
    }
    let message = restored
        ? L("未能确认 SMC 键 \(key) 的写入，已恢复该风扇的自动控制。")
        : L("未能确认 SMC 键 \(key) 的写入，也未能确认该风扇恢复自动控制。")
    finish(false, message, smc.snapshot(temperatureKeys: temperatureKeys), .software)
}

switch FanWritePlan.make(args.command, read: read) {
case .failure(let error):
    var message = error.description
    if error == .noControlKey { message += "\n" + L("这台 Mac 的风扇键：\(fanKeyList())") }
    finish(false, message, smc.snapshot(temperatureKeys: temperatureKeys), .software)
case .success(let plan):
    if args.command == .status {
        finish(true, "", smc.snapshot(temperatureKeys: temperatureKeys), .ok)
    }
    if case .automatic(let fan) = args.command {
        let pending = plan.restoreAutomatic(read: read, write: writeSMC)
        let snapshot = smc.snapshot(temperatureKeys: temperatureKeys)
        guard pending.isEmpty else {
            let keys = pending.joined(separator: ", ")
            finish(false, L("未能确认恢复自动控制（\(keys)）。"), snapshot, .software)
        }
        let message = fan.map { L("风扇 \($0 + 1) 已恢复自动控制。") } ?? L("所有风扇已恢复自动控制。")
        finish(true, message, snapshot, .ok)
    }
    guard let (fan, rpm) = plan.appliedRPM.first else {
        finish(false, FanPlanError.noControlKey.description, smc.snapshot(temperatureKeys: temperatureKeys), .software)
    }
    var unlocked = false
    for w in plan.modeWrites {
        // 先直接写（较新的机型可以）；被拒绝且有 Ftst 时，请系统交出风扇控制后再重试。
        if writeVerified(w, retryFor: 0) { continue }
        if plan.unlock && w.bytes == [1] {
            if !unlocked {
                guard writeVerified(SMCWrite("Ftst", [1]), retryFor: 10) else {
                    failManualChange("Ftst", fan: fan)
                }
                unlocked = true
                usleep(3_000_000)
            }
            if writeVerified(w, retryFor: 30) { continue }
        }
        failManualChange(w.key, fan: fan)
    }
    for w in plan.targetWrites where !writeVerified(w, retryFor: 3) {
        failManualChange(w.key, fan: fan)
    }
    usleep(400_000)
    let snapshot = smc.snapshot(temperatureKeys: temperatureKeys)
    guard snapshot.fans.first(where: { $0.index == fan })?.mode == .manual else {
        failManualChange(plan.modeWrites[0].key, fan: fan)
    }
    let message = L("风扇 \(fan + 1) 已固定在 \(rpm) 转/分。")
    finish(true, message, snapshot, .ok)
}
