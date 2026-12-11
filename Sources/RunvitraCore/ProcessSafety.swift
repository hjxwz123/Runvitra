import Foundation

// MARK: - 结束进程前的核对

/// 重新查询目标 PID 的结果（由平台层提供）。
public enum IdentityLookup: Sendable, Equatable {
    case found(ProcessIdentity)
    case notFound
    case failed(String)
}

public enum TerminationKind: String, Sendable {
    /// 正常退出：应用收到「退出」请求（可以提示保存），普通进程收到 SIGTERM。
    case quit
    /// 强制结束：SIGKILL，进程不能拦截，未保存的数据会丢失。
    case forceKill

    public var title: String {
        switch self {
        case .quit: return L("退出")
        case .forceKill: return L("强制退出")
        }
    }
}

public enum ProtectionLevel: Sendable, Equatable {
    case normal
    /// 允许，但需要额外警告（例如结束 WindowServer 会注销当前用户）。
    case critical(String)
    /// 不允许。
    case blocked(String)
}

public enum TerminationCheck: Sendable, Equatable {
    case proceed
    case targetExited
    case identityChanged
    case cannotVerify(String)
    case blocked(String)

    public var message: String {
        switch self {
        case .proceed: return ""
        case .targetExited: return L("目标进程已经退出，没有执行任何操作。")
        case .identityChanged: return L("该 PID 现在属于另一个进程（PID 已被复用），为安全起见没有执行任何操作。")
        case .cannotVerify(let reason): return L("无法确认目标进程的身份（\(reason)），没有执行任何操作。")
        case .blocked(let reason): return reason
        }
    }
}

public enum TerminationGuard {
    /// 结束后会导致注销或系统不稳定的进程名。
    public static var criticalNames: [String: String] {
        [
            "WindowServer": L("结束 WindowServer 会立即注销当前用户，所有未保存的工作都会丢失。"),
            "loginwindow": L("结束 loginwindow 会注销当前用户，所有未保存的工作都会丢失。"),
            "kernel_task": L("kernel_task 是内核，不能结束。"),
            "launchd": L("launchd 是所有进程的根进程，不能结束。"),
        ]
    }

    /// 判断对某个进程执行结束操作的保护级别。
    public static func protection(pid: Int32, name: String, ownPID: Int32) -> ProtectionLevel {
        if pid <= 0 { return .blocked(L("PID \(pid) 是内核，不能结束。")) }
        if pid == 1 { return .blocked(L("PID 1 是 launchd，不能结束。")) }
        if pid == ownPID { return .blocked(L("这是 Runvitra 自身。请用「退出 Runvitra」菜单。")) }
        if name == "kernel_task" || name == "launchd" {
            return .blocked(criticalNames[name] ?? L("该系统进程不能结束。"))
        }
        if let warning = criticalNames[name] { return .critical(warning) }
        return .normal
    }

    /// 执行前的最后一次核对：目标必须仍然存在，且 PID 与启动时间都与用户选中时一致。
    public static func check(target: ProcessIdentity, name: String, current: IdentityLookup, ownPID: Int32) -> TerminationCheck {
        if case .blocked(let reason) = protection(pid: target.pid, name: name, ownPID: ownPID) {
            return .blocked(reason)
        }
        switch current {
        case .notFound:
            return .targetExited
        case .failed(let reason):
            return .cannotVerify(reason)
        case .found(let identity):
            guard identity.pid == target.pid else { return .cannotVerify(L("系统返回的 PID 不一致")) }
            return identity.startMicroseconds == target.startMicroseconds ? .proceed : .identityChanged
        }
    }
}

// MARK: - 优先级

/// 与 Windows「设置优先级」对应的档位。macOS 用 nice 值（-20 最高，20 最低），
/// 行为与 Windows 的优先级类并不相同：nice 只影响调度权重，且普通用户只能降低优先级。
public enum PriorityLevel: String, CaseIterable, Sendable {
    case high, aboveNormal, normal, belowNormal, low

    public var title: String {
        switch self {
        case .high: return L("高（nice -10）")
        case .aboveNormal: return L("高于正常（nice -5）")
        case .normal: return L("正常（nice 0）")
        case .belowNormal: return L("低于正常（nice 10）")
        case .low: return L("低（nice 20）")
        }
    }

    public var nice: Int32 {
        switch self {
        case .high: return -10
        case .aboveNormal: return -5
        case .normal: return 0
        case .belowNormal: return 10
        case .low: return 20
        }
    }

    /// 把任意 nice 值归到最接近的档位。
    public static func nearest(toNice nice: Int32) -> PriorityLevel {
        allCases.min(by: { abs($0.nice - nice) < abs($1.nice - nice) }) ?? .normal
    }
}

public enum PriorityChangeDecision: Sendable, Equatable {
    case allowed
    case unchanged
    /// 提高优先级（降低 nice 值）需要管理员权限，Runvitra 不提权。
    case requiresAdministrator
    /// 只能调整属于自己的进程。
    case notOwner
    case blocked(String)

    public var message: String {
        switch self {
        case .allowed, .unchanged: return ""
        case .requiresAdministrator: return L("提高优先级需要管理员权限。Runvitra 不以管理员身份运行，因此只能降低优先级。")
        case .notOwner: return L("只能调整属于当前用户的进程。")
        case .blocked(let reason): return reason
        }
    }
}

public enum PriorityPolicy {
    public static func decide(currentNice: Int32?, targetNice: Int32, processUID: UInt32, currentUID: UInt32, pid: Int32, ownPID: Int32) -> PriorityChangeDecision {
        if pid <= 1 { return .blocked(L("不能调整内核或 launchd 的优先级。")) }
        if currentUID == 0 { return currentNice == targetNice ? .unchanged : .allowed }
        guard processUID == currentUID else { return .notOwner }
        guard let currentNice else { return .notOwner }
        if targetNice == currentNice { return .unchanged }
        if targetNice < currentNice { return .requiresAdministrator }
        return .allowed
    }
}

// MARK: - 运行新任务的参数

/// 把一行文本拆成参数数组。只处理引号和反斜杠，**不经过 shell**：
/// 不展开变量、通配符、`~`，也不支持管道、重定向或命令替换。
public enum ArgumentTokenizer {
    public enum TokenizeError: Error, Equatable {
        case unterminatedQuote(Character)
        case danglingEscape
    }

    public static func tokenize(_ input: String) throws -> [String] {
        var args: [String] = []
        var current = ""
        var inToken = false
        var quote: Character?
        var iterator = input.makeIterator()
        while let c = iterator.next() {
            if let q = quote {
                if c == q {
                    quote = nil
                } else if c == "\\" && q == "\"" {
                    guard let n = iterator.next() else { throw TokenizeError.danglingEscape }
                    if n == "\"" || n == "\\" {
                        current.append(n)
                    } else {
                        current.append("\\")
                        current.append(n)
                    }
                } else {
                    current.append(c)
                }
                continue
            }
            switch c {
            case "\"", "'":
                quote = c
                inToken = true
            case "\\":
                guard let n = iterator.next() else { throw TokenizeError.danglingEscape }
                current.append(n)
                inToken = true
            case _ where c.isWhitespace:
                if inToken {
                    args.append(current)
                    current = ""
                    inToken = false
                }
            default:
                current.append(c)
                inToken = true
            }
        }
        if let q = quote { throw TokenizeError.unterminatedQuote(q) }
        if inToken { args.append(current) }
        return args
    }
}
