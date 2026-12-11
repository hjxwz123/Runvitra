import Foundation

/// 一个登录会话（来自 utmpx）。
public struct LoginSession: Sendable, Equatable, Identifiable {
    public var id: String { "\(user)|\(terminal)|\(loginTime.timeIntervalSince1970)" }
    public var user: String
    /// 终端：图形登录为 console，终端窗口或 SSH 为 ttys00x。
    public var terminal: String
    /// 远程主机（SSH 登录时）。
    public var host: String?
    public var loginTime: Date
    public var pid: Int32

    public init(user: String, terminal: String, host: String?, loginTime: Date, pid: Int32) {
        self.user = user
        self.terminal = terminal
        self.host = host
        self.loginTime = loginTime
        self.pid = pid
    }

    public var isGraphical: Bool { terminal == "console" }

    public var kindLabel: String {
        if isGraphical { return L("图形界面") }
        if let host, !host.isEmpty { return L("远程（\(host)）") }
        return L("终端")
    }
}

public enum AccountKind: String, Sendable, Equatable {
    /// 当前控制台（屏幕前）的用户。
    case consoleUser
    /// 有登录会话（终端、SSH，或快速切换后在后台的图形会话）的用户。
    case loggedIn
    /// 没有登录会话、只拥有后台进程的系统账号（root、_windowserver 等）。
    case systemAccount
    /// 没有登录会话的普通账号（例如由 launchd 以该用户身份运行的进程）。
    case regularWithoutSession

    public var label: String {
        switch self {
        case .consoleUser: return L("已登录（当前控制台）")
        case .loggedIn: return L("已登录")
        case .systemAccount: return L("系统账号（仅后台进程）")
        case .regularWithoutSession: return L("未登录（仅后台进程）")
        }
    }

    public var isLoggedIn: Bool { self == .consoleUser || self == .loggedIn }
}

public struct UserSummary: Sendable, Identifiable {
    public var id: UInt32 { uid }
    public var uid: UInt32
    public var name: String
    public var fullName: String?
    public var kind: AccountKind
    public var sessions: [LoginSession]
    public var processCount: Int
    public var cpuCorePercent: MeasuredSum<Double>
    public var memory: MeasuredSum<UInt64>
    public var diskRead: MeasuredSum<Double>
    public var diskWrite: MeasuredSum<Double>

    public var deniedProcessCount: Int { cpuCorePercent.missingCount }
}

public enum UserAggregator {
    /// 按用户汇总进程资源，并区分已登录用户与仅拥有后台进程的系统账号。
    /// - Parameters:
    ///   - consoleUID: 当前控制台用户的 uid（取不到时为 nil）。
    ///   - fullName: 由 uid 取全名（取不到返回 nil）。
    public static func summarize(
        records: [ProcessRecord],
        sessions: [LoginSession],
        consoleUID: UInt32?,
        uidForName: (String) -> UInt32?,
        fullName: (UInt32) -> String?
    ) -> [UserSummary] {
        var byUID: [UInt32: [ProcessRecord]] = [:]
        var names: [UInt32: String] = [:]
        for r in records {
            byUID[r.uid, default: []].append(r)
            names[r.uid] = r.userName
        }
        var sessionsByUID: [UInt32: [LoginSession]] = [:]
        for s in sessions {
            guard let uid = uidForName(s.user) else { continue }
            sessionsByUID[uid, default: []].append(s)
            if names[uid] == nil { names[uid] = s.user }
        }
        if let consoleUID, names[consoleUID] == nil, byUID[consoleUID] != nil {
            names[consoleUID] = byUID[consoleUID]?.first?.userName
        }

        let uids = Set(byUID.keys).union(sessionsByUID.keys)
        return uids.map { uid in
            let list = byUID[uid] ?? []
            let userSessions = (sessionsByUID[uid] ?? []).sorted { $0.loginTime < $1.loginTime }
            let name = names[uid] ?? String(uid)
            let kind: AccountKind
            if let consoleUID, uid == consoleUID {
                kind = .consoleUser
            } else if !userSessions.isEmpty {
                kind = .loggedIn
            } else if isSystemAccount(uid: uid, name: name) {
                kind = .systemAccount
            } else {
                kind = .regularWithoutSession
            }
            return UserSummary(
                uid: uid,
                name: name,
                fullName: fullName(uid),
                kind: kind,
                sessions: userSessions,
                processCount: list.count,
                cpuCorePercent: MeasuredSum.sum(list.map(\.cpuCorePercent)),
                memory: MeasuredSum.sum(list.map(\.memoryFootprint)),
                diskRead: MeasuredSum.sum(list.map(\.diskReadRate)),
                diskWrite: MeasuredSum.sum(list.map(\.diskWriteRate))
            )
        }
        .sorted { a, b in
            if a.kind.isLoggedIn != b.kind.isLoggedIn { return a.kind.isLoggedIn }
            if a.kind == .consoleUser { return true }
            if b.kind == .consoleUser { return false }
            return a.name.compare(b.name, options: [.caseInsensitive]) == .orderedAscending
        }
    }

    /// root、uid < 500 或以下划线开头的账号视为系统账号。
    public static func isSystemAccount(uid: UInt32, name: String) -> Bool {
        uid == 0 || uid < 500 || name.hasPrefix("_") || uid == UInt32(bitPattern: -2)
    }
}
