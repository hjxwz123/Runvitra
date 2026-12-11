import Foundation

/// launchd 服务在某个域里的运行状态（来自 `launchctl print` / `launchctl list`）。
public struct LaunchdServiceStatus: Sendable, Equatable {
    public var label: String
    /// 运行中时的 PID；未运行为 nil。
    public var pid: Int32?
    /// 上次退出状态：正数为退出码，负数为终止信号（例如 -9 表示 SIGKILL），nil 表示没有记录。
    public var lastExitStatus: Int32?

    public init(label: String, pid: Int32?, lastExitStatus: Int32?) {
        self.label = label
        self.pid = pid
        self.lastExitStatus = lastExitStatus
    }

    public var isRunning: Bool { pid != nil }

    public var statusDescription: String {
        if let pid { return L("运行中（PID \(pid)）") }
        guard let s = lastExitStatus else { return L("已停止") }
        if s == 0 { return L("已停止") }
        if s < 0 { return L("已停止（被信号 \(-s) 终止）") }
        return L("已停止（退出码 \(s)）")
    }
}

public enum LaunchctlParser {
    /// 解析 `launchctl list` 的输出：
    /// ```
    /// PID	Status	Label
    /// 123	0	com.example.agent
    /// -	78	com.example.other
    /// ```
    public static func parseList(_ output: String) -> [LaunchdServiceStatus] {
        var result: [LaunchdServiceStatus] = []
        for line in output.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count >= 3 else { continue }
            if fields[0] == "PID" && fields[2] == "Label" { continue }
            let label = fields[2...].joined(separator: "\t")
            guard !label.isEmpty else { continue }
            result.append(LaunchdServiceStatus(label: label, pid: parsePID(fields[0]), lastExitStatus: parseStatus(fields[1])))
        }
        return result
    }

    /// 解析 `launchctl print <domain>` 输出里的 `services = { ... }` 段：
    /// ```
    /// 	services = {
    /// 		     420      - 	com.apple.cfprefsd.xpc.daemon
    /// 		       0     78 	com.apple.example
    /// 	}
    /// ```
    /// 第一列为 PID（0 或 - 表示未运行），第二列为上次退出状态（- 表示无）。
    public static func parsePrintServices(_ output: String) -> [LaunchdServiceStatus] {
        guard let block = block(named: "services", in: output) else { return [] }
        var result: [LaunchdServiceStatus] = []
        for line in block {
            let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard tokens.count >= 3 else { continue }
            guard tokens[0] == "-" || Int32(tokens[0]) != nil else { continue }
            let label = tokens[2...].joined(separator: " ")
            result.append(LaunchdServiceStatus(label: label, pid: parsePID(tokens[0]), lastExitStatus: parseStatus(tokens[1])))
        }
        return result
    }

    /// 解析 `launchctl print-disabled <domain>`：
    /// ```
    /// disabled services = {
    /// 	"com.apple.ftpd" => disabled
    /// 	"com.openssh.sshd" => enabled
    /// }
    /// ```
    /// 旧版本系统用 true / false。返回 标签 → 是否禁用。
    public static func parseDisabled(_ output: String) -> [String: Bool] {
        let lines = block(named: "disabled services", in: output) ?? output.components(separatedBy: .newlines)
        var result: [String: Bool] = [:]
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("\""), let arrow = line.range(of: "=>") else { continue }
            let labelPart = line[..<arrow.lowerBound].trimmingCharacters(in: .whitespaces)
            guard labelPart.count >= 2, labelPart.hasSuffix("\"") else { continue }
            let label = String(labelPart.dropFirst().dropLast())
            let value = line[arrow.upperBound...].trimmingCharacters(in: .whitespaces).lowercased()
            switch value {
            case "disabled", "true": result[label] = true
            case "enabled", "false": result[label] = false
            default: continue
            }
        }
        return result
    }

    /// 取出 `name = {` 到对应 `}` 之间的行（支持嵌套）。
    static func block(named name: String, in output: String) -> [String]? {
        let lines = output.components(separatedBy: .newlines)
        var start: Int?
        for (i, line) in lines.enumerated() where line.trimmingCharacters(in: .whitespaces) == "\(name) = {" {
            start = i
            break
        }
        guard let start else { return nil }
        var depth = 0
        var body: [String] = []
        for line in lines[(start + 1)...] {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasSuffix("= {") || t == "{" { depth += 1 }
            if t == "}" {
                if depth == 0 { return body }
                depth -= 1
                continue
            }
            if depth == 0 { body.append(line) }
        }
        return body
    }

    static func parsePID(_ s: String) -> Int32? {
        guard let v = Int32(s), v > 0 else { return nil }
        return v
    }

    static func parseStatus(_ s: String) -> Int32? {
        Int32(s)
    }
}

/// launchd 任务定义（plist 文件内容）中 Runvitra 关心的部分。
public struct LaunchdJobDefinition: Sendable, Equatable {
    public var label: String
    public var program: String?
    public var programArguments: [String]
    public var runAtLoad: Bool
    public var keepAlive: Bool
    /// plist 自身的 Disabled 键（旧机制；现在 launchd 以 print-disabled 的结果为准）。
    public var disabledKey: Bool?
    public var startInterval: Int?
    public var hasCalendarInterval: Bool
    public var hasWatchPaths: Bool
    public var associatedBundleIdentifiers: [String]

    public init(label: String, program: String?, programArguments: [String], runAtLoad: Bool, keepAlive: Bool, disabledKey: Bool?, startInterval: Int?, hasCalendarInterval: Bool, hasWatchPaths: Bool, associatedBundleIdentifiers: [String]) {
        self.label = label
        self.program = program
        self.programArguments = programArguments
        self.runAtLoad = runAtLoad
        self.keepAlive = keepAlive
        self.disabledKey = disabledKey
        self.startInterval = startInterval
        self.hasCalendarInterval = hasCalendarInterval
        self.hasWatchPaths = hasWatchPaths
        self.associatedBundleIdentifiers = associatedBundleIdentifiers
    }

    /// 从 plist 字典解析；没有 Label 的视为无效。
    public init?(plist: [String: Any]) {
        guard let label = plist["Label"] as? String, !label.isEmpty else { return nil }
        self.label = label
        self.program = plist["Program"] as? String
        self.programArguments = (plist["ProgramArguments"] as? [Any])?.compactMap { $0 as? String } ?? []
        self.runAtLoad = (plist["RunAtLoad"] as? Bool) ?? false
        if let b = plist["KeepAlive"] as? Bool {
            self.keepAlive = b
        } else {
            // KeepAlive 为字典时表示按条件保持运行。
            self.keepAlive = plist["KeepAlive"] is [String: Any]
        }
        self.disabledKey = plist["Disabled"] as? Bool
        self.startInterval = plist["StartInterval"] as? Int
        self.hasCalendarInterval = plist["StartCalendarInterval"] != nil
        self.hasWatchPaths = plist["WatchPaths"] != nil || plist["QueueDirectories"] != nil
        if let one = plist["AssociatedBundleIdentifiers"] as? String {
            self.associatedBundleIdentifiers = [one]
        } else {
            self.associatedBundleIdentifiers = (plist["AssociatedBundleIdentifiers"] as? [Any])?.compactMap { $0 as? String } ?? []
        }
    }

    /// 实际执行的程序路径：Program 优先，否则 ProgramArguments 的第一项。
    public var executablePath: String? {
        if let p = program, !p.isEmpty { return p }
        return programArguments.first
    }

    /// 运行时机说明。
    public var triggerDescription: String {
        var parts: [String] = []
        if runAtLoad { parts.append(L("加载时运行")) }
        if keepAlive { parts.append(L("保持运行")) }
        if let s = startInterval { parts.append(L("每 \(s) 秒")) }
        if hasCalendarInterval { parts.append(L("按日程")) }
        if hasWatchPaths { parts.append(L("路径变化时")) }
        return parts.isEmpty ? L("按需启动") : parts.joined(separator: L("、"))
    }
}

public enum LaunchdScope: String, Sendable, Codable, CaseIterable {
    /// ~/Library/LaunchAgents：当前用户登录后加载。
    case userAgent
    /// /Library/LaunchAgents：任何用户登录后加载。
    case globalAgent
    /// /Library/LaunchDaemons：开机时以系统身份加载。
    case globalDaemon
    /// /System/Library/LaunchAgents
    case systemAgent
    /// /System/Library/LaunchDaemons
    case systemDaemon

    public var title: String {
        switch self {
        case .userAgent: return L("用户代理（仅当前用户）")
        case .globalAgent: return L("全局代理（所有用户登录时）")
        case .globalDaemon: return L("系统守护进程（开机时）")
        case .systemAgent: return L("macOS 自带代理")
        case .systemDaemon: return L("macOS 自带守护进程")
        }
    }

    public var isApple: Bool { self == .systemAgent || self == .systemDaemon }
}
