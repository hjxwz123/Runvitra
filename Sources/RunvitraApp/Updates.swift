import AppKit
import Foundation
import RunvitraCore

/// 检查更新和更新：运行随应用附带的 WML Update sidecar（`Contents/MacOS/wml-update`）。
/// 「检查更新」只读地查询一次 GitHub Releases（用户点按或开启自动检查时），不发送本机数据；
/// 「下载」由 sidecar 完成下载、校验并原地替换 `.app`，成功后它重启新版本、本进程退出。
@MainActor
final class UpdateChecker: ObservableObject {
    enum State: Equatable {
        case idle
        case checking
        case done(UpdateVerdict, Date)
    }

    @Published private(set) var state: State = .idle
    /// 正在下载并安装更新（sidecar 的 `update` 正在运行）。
    @Published private(set) var isApplying = false

    nonisolated static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    nonisolated static var buildNumber: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
    }

    var isChecking: Bool { state == .checking }

    var verdict: UpdateVerdict? {
        if case .done(let v, _) = state { return v }
        return nil
    }

    var checkedAt: Date? {
        if case .done(_, let date) = state { return date }
        return nil
    }

    /// 回到未检查的状态（自检用：检查结果不留在之后的截图里）。
    func reset() {
        guard !isChecking, !isApplying else { return }
        state = .idle
    }

    func check() async {
        guard !isChecking else { return }
        state = .checking
        let verdict = await Task.detached(priority: .userInitiated) {
            Self.sidecarVerdict()
        }.value
        UserDefaults.standard.set(Date(), forKey: SettingsKeys.lastUpdateCheck)
        state = .done(verdict, Date())
    }

    /// 开启了自动检查时，启动后检查一次（距上次检查不足一天则跳过）。
    func checkAutomaticallyIfDue(settings: AppSettings) {
        guard settings.autoCheckUpdates else { return }
        let last = UserDefaults.standard.object(forKey: SettingsKeys.lastUpdateCheck) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 24 * 3600 else { return }
        Task { await check() }
    }

    /// 点按「下载」：让 wml-update 下载、校验并把 `.app` 换到新版本；成功后本进程退出
    /// （sidecar 的 `relaunch_path` 已经启动新版本）。
    func openDownload(_ release: GitHubRelease) {
        guard !isApplying else { return }
        isApplying = true
        Task { await applyUpdate() }
    }

    private func applyUpdate() async {
        let result = await Task.detached(priority: .userInitiated) {
            Self.sidecarUpdate()
        }.value
        isApplying = false
        switch result {
        case .success:
            NSApp.terminate(nil)
        case .failure(let error):
            state = .done(.failed(error.message), Date())
        }
    }

    // MARK: - sidecar

    /// `wml-update --json check` 的结论；失败原因用界面上的「检查失败：…」呈现。
    nonisolated private static func sidecarVerdict() -> UpdateVerdict {
        switch runSidecar(command: "check", timeout: 60) {
        case .failure(let error):
            return .failed(error.message)
        case .success(let outcome):
            guard let result = outcome.result else { return .failed("wml-update returned no result") }
            return WmlUpdater.verdict(fromCheckResult: result)
        }
    }

    /// `wml-update --json update`：下载、校验、替换 `.app`、重启新版本。
    nonisolated private static func sidecarUpdate() -> Result<Void, WmlUpdateError> {
        switch runSidecar(command: "update", timeout: 900) {
        case .failure(let error):
            return .failure(error)
        case .success(let outcome):
            guard outcome.status == "updated" else {
                return .failure(WmlUpdateError(
                    code: "internal",
                    message: "wml-update finished with status '\(outcome.status)'",
                    exitCode: outcome.exitCode,
                    events: outcome.events
                ))
            }
            return .success(())
        }
    }

    nonisolated private static func runSidecar(command: String, timeout: TimeInterval) -> Result<Outcome, WmlUpdateError> {
        guard let binary = WmlUpdater.sidecarURL() else {
            return .failure(WmlUpdateError(
                code: "config",
                message: "wml-update is missing from the app bundle (Contents/MacOS/wml-update)",
                exitCode: nil,
                events: []
            ))
        }
        guard let configURL = WmlUpdater.configURL(), let stateDir = WmlUpdater.stateDirectory() else {
            return .failure(WmlUpdateError(
                code: "config",
                message: "cannot locate ~/Library/Application Support/Runvitra",
                exitCode: nil,
                events: []
            ))
        }
        do {
            try WmlUpdater.writeConfiguration(
                to: configURL,
                currentVersion: currentVersion,
                installPath: Bundle.main.bundleURL.path,
                stateDir: stateDir.path
            )
            return .success(try WmlUpdate.run(
                binary: binary.path,
                config: configURL.path,
                command: command,
                currentVersion: currentVersion,
                timeout: timeout
            ))
        } catch let error as WmlUpdateError {
            return .failure(error)
        } catch {
            return .failure(WmlUpdateError(code: "internal", message: error.localizedDescription,
                                           exitCode: nil, events: []))
        }
    }
}
