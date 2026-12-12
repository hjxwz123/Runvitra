import AppKit
import Foundation
import RunvitraCore

/// 检查更新：向 GitHub Releases API 请求一次最新的正式版本，与本机版本比较。
/// 这是 Runvitra 唯一的网络请求，只在用户点按「检查更新」或开启了自动检查时发出；
/// 请求不携带任何本机数据（只有通用的 User-Agent）。不会自动下载或安装。
@MainActor
final class UpdateChecker: ObservableObject {
    enum State: Equatable {
        case idle
        case checking
        case done(UpdateVerdict, Date)
    }

    @Published private(set) var state: State = .idle

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    static var buildNumber: String {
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
        guard !isChecking else { return }
        state = .idle
    }

    func check() async {
        guard !isChecking else { return }
        state = .checking
        var request = URLRequest(url: RunvitraRepository.latestReleaseAPI, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Runvitra", forHTTPHeaderField: "User-Agent")
        let verdict: UpdateVerdict
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let http = response as? HTTPURLResponse
            let reset = (http?.value(forHTTPHeaderField: "X-RateLimit-Reset")).flatMap(TimeInterval.init).map(Date.init(timeIntervalSince1970:))
            verdict = UpdateVerdict.evaluate(status: http?.statusCode ?? 0, data: data,
                                             currentVersion: Self.currentVersion, rateLimitReset: reset)
        } catch {
            verdict = .failed((error as NSError).localizedDescription)
        }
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

    /// 打开下载：有 Runvitra.zip 时直接下载，否则打开发布页。
    func openDownload(_ release: GitHubRelease) {
        NSWorkspace.shared.open(release.appArchive?.browserDownloadURL ?? release.htmlURL)
    }
}
