// runvitra-fan：读取或调节风扇。
//
//   runvitra-fan status
//   runvitra-fan auto [风扇序号]
//   runvitra-fan set <风扇序号> <转/分>
//   runvitra-fan max <风扇序号>
//   runvitra-fan preset <auto|rpm> ...
//   runvitra-fan curve <settings>（仅免密码助手，心跳失效后交还系统）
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
// Only the installed helper can take a supervised lease. Serialize its writes
// across application instances without creating a privileged writable lock file.
if case .curve = args.command, !setuidMode {
    finish(false, L("曲线需要已授权的免密码风扇助手。"), nil, .notRoot)
}
if setuidMode && args.command.needsRoot {
    let lock = open(PrivilegedCommand.fanHelperInstallPath, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
    guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else {
        finish(false, L("风扇助手正忙或不可用。"), nil, .software)
    }
}
guard let smc = SMCClient() else {
    finish(false, L("这台 Mac 没有可以访问的 SMC（例如虚拟机），读不到风扇。"), .unavailable, .unavailable)
}

let temperatureKeys = smc.temperatureKeys()
let read: FanReader.KeyRead = { smc.read($0) }
let writeSMC: (SMCWrite) -> Int32 = { smc.write($0.key, $0.bytes) }

let actuator = FanActuator(read: read, write: writeSMC)
func snapshot() -> ThermalSnapshot { smc.snapshot(temperatureKeys: temperatureKeys) }

if args.command == .status { finish(true, "", snapshot(), .ok) }
if case .curve(let settings) = args.command {
    guard let sensors = FanCurveSensors(temperatureKeys: temperatureKeys) else {
        finish(false, L("找不到适合曲线调速的实时温度传感器。"), snapshot(), .unavailable)
    }
    runCurve(settings, sensors: sensors, reader: read, writer: actuator, snapshot: snapshot, finish: finish)
}

do {
    try actuator.apply(args.command)
    let result = snapshot()
    guard args.command.confirmed(by: result.fans) else {
        throw FanActuator.Failure.unconfirmed("SMC", restored: actuator.restore(args.command.index).isEmpty)
    }
    let message: String
    switch args.command {
    case .automatic(let fan):
        message = fan.map { L("风扇 \($0 + 1) 已恢复自动控制。") } ?? L("所有风扇已恢复自动控制。")
    case .maximum(let fan), .fixed(let fan, _):
        let rpm = Int(result.fans.first(where: { $0.index == fan })?.targetRPM ?? 0)
        message = L("风扇 \(fan + 1) 已固定在 \(rpm) 转/分。")
    default: message = L("已完成。")
    }
    finish(true, message, result, .ok)
} catch {
    let message: String
    switch error {
    case FanActuator.Failure.plan(let problem):
        if problem == .noControlKey {
            let keys = smc.allKeys().filter { $0.hasPrefix("F") }.sorted().joined(separator: " ")
            message = problem.description + "\n" + L("这台 Mac 的风扇键：\(keys)")
        } else { message = problem.description }
    case FanActuator.Failure.restore(let pending):
        let keys = pending.joined(separator: ", ")
        message = L("未能确认恢复自动控制（\(keys)）。")
    case FanActuator.Failure.unconfirmed(let key, let restored):
        message = restored ? L("未能核实写入（\(key)），已恢复自动控制。") : L("写入失败，未能确认恢复自动控制（\(key)）。")
    default: message = L("风扇配置与本机不匹配。")
    }
    finish(false, message, snapshot(), .software)
}
