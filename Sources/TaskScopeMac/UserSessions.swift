import Darwin
import Foundation
import SystemConfiguration
import TaskScopeCore

public enum UserSessions {
    /// 登录会话（utmpx 中的 USER_PROCESS 记录）。
    public static func sessions() -> [LoginSession] {
        var result: [LoginSession] = []
        setutxent()
        defer { endutxent() }
        while let entry = getutxent() {
            let e = entry.pointee
            guard Int32(e.ut_type) == USER_PROCESS else { continue }
            let user = CStringTuple.string(e.ut_user)
            guard !user.isEmpty else { continue }
            let line = CStringTuple.string(e.ut_line)
            let host = CStringTuple.string(e.ut_host)
            let time = Date(timeIntervalSince1970: TimeInterval(e.ut_tv.tv_sec) + TimeInterval(e.ut_tv.tv_usec) / 1_000_000)
            // 已退出的会话的 pid 不存在时跳过。
            if e.ut_pid > 0 && kill(e.ut_pid, 0) != 0 && errno == ESRCH { continue }
            result.append(LoginSession(user: user, terminal: line, host: host.isEmpty ? nil : host, loginTime: time, pid: e.ut_pid))
        }
        return result
    }

    /// 当前控制台（屏幕前）用户的 uid。登录窗口状态下没有控制台用户。
    public static func consoleUID() -> UInt32? {
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard let name = SCDynamicStoreCopyConsoleUser(nil, &uid, &gid) as String?, name != "loginwindow" else { return nil }
        return uid
    }
}
