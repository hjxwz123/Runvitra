import Foundation
import ServiceManagement
import RunvitraCore

/// 一个 launchd 任务定义文件。
public struct LaunchdPlistItem: Sendable, Identifiable, Equatable {
    public var id: String { path }
    public var path: String
    public var scope: LaunchdScope
    public var job: LaunchdJobDefinition
}

/// launchd 服务（对应 Windows 的「服务」）。只读。
public struct LaunchdService: Sendable, Identifiable, Equatable {
    public enum Domain: String, Sendable, CaseIterable {
        case user
        case system

        public var title: String { self == .user ? L("当前用户") : L("系统") }
    }

    public var id: String { domain.rawValue + ":" + label }
    public var label: String
    public var domain: Domain
    public var status: LaunchdServiceStatus
    /// launchctl print-disabled 的结果；nil 表示没有记录（按默认值处理）。
    public var disabled: Bool?
    public var plist: LaunchdPlistItem?

    public var stateTitle: String {
        if disabled == true { return status.isRunning ? L("运行中（已标记禁用）") : L("已禁用") }
        return status.isRunning ? L("运行中") : L("已停止")
    }
}

public enum LaunchdReader {
    public enum ReadError: LocalizedError {
        case launchctlFailed(String)

        public var errorDescription: String? {
            switch self {
            case .launchctlFailed(let m): return m
            }
        }
    }

    static let directories: [(String, LaunchdScope)] = [
        (NSHomeDirectory() + "/Library/LaunchAgents", .userAgent),
        ("/Library/LaunchAgents", .globalAgent),
        ("/Library/LaunchDaemons", .globalDaemon),
        ("/System/Library/LaunchAgents", .systemAgent),
        ("/System/Library/LaunchDaemons", .systemDaemon),
    ]

    /// 读取各目录中的 launchd plist。只读，不修改任何文件。
    public static func plists(includeSystem: Bool) -> [LaunchdPlistItem] {
        let fm = FileManager.default
        var result: [LaunchdPlistItem] = []
        for (dir, scope) in directories where includeSystem || !scope.isApple {
            guard let names = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for name in names where name.hasSuffix(".plist") {
                let path = (dir as NSString).appendingPathComponent(name)
                guard let data = fm.contents(atPath: path),
                      let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
                      let dict = object as? [String: Any],
                      let job = LaunchdJobDefinition(plist: dict) else { continue }
                result.append(LaunchdPlistItem(path: path, scope: scope, job: job))
            }
        }
        return result
    }

    /// 运行 launchctl（只读子命令），返回标准输出。
    static func launchctl(_ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        try process.run()
        // 先读完输出再等待退出，避免输出较大时管道写满导致死锁。
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw ReadError.launchctlFailed(L("launchctl \(arguments.joined(separator: " ")) 失败（\(process.terminationStatus)）：\(message)"))
        }
        return String(decoding: data, as: UTF8.self)
    }

    public static func domainTarget(_ domain: LaunchdService.Domain) -> String {
        domain == .user ? "gui/\(getuid())" : "system"
    }

    /// 读取一个域内的服务及状态。
    public static func services(domain: LaunchdService.Domain, plists: [LaunchdPlistItem]) throws -> [LaunchdService] {
        let target = domainTarget(domain)
        let printed = try launchctl(["print", target])
        var statuses = LaunchctlParser.parsePrintServices(printed)
        if statuses.isEmpty && domain == .user {
            // 个别系统版本的 print 输出格式不同时，退回 launchctl list（仅用户域）。
            statuses = LaunchctlParser.parseList(try launchctl(["list"]))
        }
        let disabled = (try? launchctl(["print-disabled", target])).map(LaunchctlParser.parseDisabled) ?? [:]
        let relevantScopes: Set<LaunchdScope> = domain == .user ? [.userAgent, .globalAgent, .systemAgent] : [.globalDaemon, .systemDaemon]
        var byLabel: [String: LaunchdPlistItem] = [:]
        for item in plists where relevantScopes.contains(item.scope) {
            byLabel[item.job.label] = item
        }
        return statuses.map { status in
            LaunchdService(label: status.label, domain: domain, status: status, disabled: disabled[status.label], plist: byLabel[status.label])
        }
        .sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
    }
}

// MARK: - 启动项

public struct StartupItem: Sendable, Identifiable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// Runvitra 自身（SMAppService.mainApp），可以开关。
        case thisApp
        /// launchd plist（第三方），只读。
        case launchd(LaunchdScope)
        /// 「登录时打开」列表中的项目（通过「系统事件」读取），只读。
        case loginItem
    }

    public enum Status: Sendable, Equatable {
        case enabled
        case disabled
        case requiresApproval
        case notRegistered
        case unknown(String)

        public var title: String {
            switch self {
            case .enabled: return L("已启用")
            case .disabled: return L("已禁用")
            case .requiresApproval: return L("等待批准")
            case .notRegistered: return L("未注册")
            case .unknown(let s): return s
            }
        }
    }

    public var id: String
    public var name: String
    public var kind: Kind
    public var status: Status
    public var trigger: String
    public var executablePath: String?
    public var plistPath: String?
    /// 关联的应用包（用于图标）。
    public var appBundlePath: String?
    public var publisher: String?

    public var kindTitle: String {
        switch kind {
        case .thisApp: return L("登录项（本应用）")
        case .launchd(let scope): return scope.title
        case .loginItem: return L("登录时打开")
        }
    }
}

public enum StartupItemsReader {
    /// Runvitra 自身的登录项状态。需要以 .app 形式运行。
    public static var canManageThisApp: Bool { Bundle.main.bundleIdentifier != nil && Bundle.main.bundlePath.hasSuffix(".app") }

    public static func thisAppItem() -> StartupItem? {
        guard canManageThisApp else { return nil }
        let status: StartupItem.Status
        switch SMAppService.mainApp.status {
        case .enabled: status = .enabled
        case .requiresApproval: status = .requiresApproval
        case .notRegistered: status = .notRegistered
        case .notFound: status = .unknown(L("未找到"))
        @unknown default: status = .unknown(L("未知"))
        }
        return StartupItem(
            id: "this-app",
            name: "Runvitra",
            kind: .thisApp,
            status: status,
            trigger: L("登录时打开"),
            executablePath: Bundle.main.executablePath,
            plistPath: nil,
            appBundlePath: Bundle.main.bundlePath,
            publisher: nil
        )
    }

    public static func setThisAppEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    /// 第三方 launchd 启动项（不含 macOS 自带的）。状态来自「登录项与扩展」的记录
    /// （SMAppService.statusForLegacyPlist），读不到时退回 plist 的 Disabled 键。
    public static func launchdItems() -> [StartupItem] {
        LaunchdReader.plists(includeSystem: false).compactMap { item in
            let job = item.job
            // 既不在加载时运行也不保持运行、没有定时触发的，不算启动项。
            guard job.runAtLoad || job.keepAlive || job.startInterval != nil || job.hasCalendarInterval else { return nil }
            let url = URL(fileURLWithPath: item.path)
            var status: StartupItem.Status
            switch SMAppService.statusForLegacyPlist(at: url) {
            case .enabled: status = .enabled
            case .requiresApproval: status = .requiresApproval
            case .notRegistered: status = .notRegistered
            case .notFound: status = .unknown(L("未记录"))
            @unknown default: status = .unknown(L("未知"))
            }
            if job.disabledKey == true, status != .enabled { status = .disabled }
            let exe = job.executablePath
            let bundle = exe.flatMap(BundlePath.outermostAppBundle(of:))
            let name = bundle.map { ($0 as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: "") }
                ?? exe.map { ($0 as NSString).lastPathComponent }
                ?? job.label
            let publisher = exe.flatMap { path -> String? in
                FileManager.default.fileExists(atPath: path) ? CodeSignature.info(forPath: bundle ?? path).publisher : L("文件不存在")
            }
            return StartupItem(
                id: item.path,
                name: name,
                kind: .launchd(item.scope),
                status: status,
                trigger: job.triggerDescription,
                executablePath: exe,
                plistPath: item.path,
                appBundlePath: bundle,
                publisher: publisher
            )
        }
    }

    /// 通过「系统事件」读取「登录时打开」列表。首次调用时 macOS 会请求自动化授权；
    /// 只在用户点击按钮后调用。只读，不修改列表。
    @MainActor
    public static func loginItemsViaSystemEvents() -> Result<[StartupItem], Error> {
        let source = """
        tell application "System Events"
            set out to {}
            repeat with li in login items
                set end of out to ((name of li) as text) & tab & ((path of li) as text) & tab & ((hidden of li) as text)
            end repeat
            set AppleScript's text item delimiters to linefeed
            return out as text
        end tell
        """
        guard let script = NSAppleScript(source: source) else {
            return .failure(LaunchdReader.ReadError.launchctlFailed(L("无法创建脚本")))
        }
        var errorInfo: NSDictionary?
        let descriptor = script.executeAndReturnError(&errorInfo)
        if let errorInfo {
            let message = (errorInfo[NSAppleScript.errorMessage] as? String) ?? L("未知错误")
            let code = (errorInfo[NSAppleScript.errorNumber] as? Int) ?? 0
            let hint = code == -1743 ? L("（没有获得自动化授权，可在「系统设置 › 隐私与安全性 › 自动化」中允许 Runvitra 控制「系统事件」）") : ""
            return .failure(LaunchdReader.ReadError.launchctlFailed(message + hint))
        }
        let text = descriptor.stringValue ?? ""
        let items: [StartupItem] = text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard let name = parts.first, !name.isEmpty else { return nil }
            let path = parts.count > 1 && !parts[1].isEmpty && parts[1] != "missing value" ? parts[1] : nil
            let hidden = parts.count > 2 && parts[2] == "true"
            return StartupItem(
                id: "login:" + name + (path ?? ""),
                name: name,
                kind: .loginItem,
                status: .enabled,
                trigger: hidden ? L("登录时打开（隐藏）") : L("登录时打开"),
                executablePath: path,
                plistPath: nil,
                appBundlePath: path.flatMap { $0.hasSuffix(".app") || $0.hasSuffix(".app/") ? $0 : BundlePath.outermostAppBundle(of: $0) },
                publisher: path.map { CodeSignature.info(forPath: $0).publisher }
            )
        }
        return .success(items)
    }

    @MainActor
    public static func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
