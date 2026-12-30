import Foundation

/// WML Update（https://github.com/yxxbc/wmlUpdate）的集成。
///
/// 应用把随包附带的 `wml-update` sidecar（Contents/MacOS/wml-update）作为子进程运行，
/// 用它的 NDJSON 协议做检查（`check`）和更新（`update`）：下载、SHA-256 校验、替换
/// `.app`、重启新版本都由 sidecar 完成。配置在每次检查前按当前安装位置生成。
public enum WmlUpdater {
    /// 稳定的应用标识（wml-update 的 `app_id`）：改动会让已记录的更新状态失效。
    public static let appID = "com.runvitra.Runvitra"

    /// 随应用附带的 wml-update 可执行文件。
    ///
    /// 取 `Contents/MacOS/wml-update`；开发时可以用 `WML_UPDATE_BIN` 指向本机构建。
    public static func sidecarURL(bundle: Bundle = .main) -> URL? {
        if let override = ProcessInfo.processInfo.environment["WML_UPDATE_BIN"], !override.isEmpty {
            let url = URL(fileURLWithPath: override)
            if FileManager.default.isExecutableFile(atPath: url.path) { return url }
        }
        if let url = bundle.url(forAuxiliaryExecutable: "wml-update") { return url }
        if let exe = bundle.executableURL {
            let sibling = exe.deletingLastPathComponent().appendingPathComponent("wml-update")
            if FileManager.default.isExecutableFile(atPath: sibling.path) { return sibling }
        }
        return nil
    }

    private static var applicationSupport: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Runvitra", isDirectory: true)
    }

    /// `updater.json` 的路径：`~/Library/Application Support/Runvitra/updater.json`。
    public static func configURL() -> URL? {
        applicationSupport?.appendingPathComponent("updater.json", isDirectory: false)
    }

    /// wml-update 的状态、下载缓存、备份和回滚日志目录。
    public static func stateDirectory() -> URL? {
        applicationSupport?.appendingPathComponent("Updater", isDirectory: true)
    }

    /// `updater.json` 的内容。
    ///
    /// - 源：Runvitra 仓库的 GitHub Releases（Tag 形如 `v0.1.2`）。
    /// - 资产：发布里的 `Runvitra.zip`（解压后是 `Runvitra.app/`）。
    /// - 安装：目录替换，直接把新版本装到正在运行的 `.app` 原地；成功后重启它。
    public static func configuration(currentVersion: String, installPath: String,
                                     stateDir: String) -> [String: Any] {
        [
            "schema_version": 1,
            "app_id": appID,
            "channel": "stable",
            "current_version": currentVersion,
            "state_dir": stateDir,
            "source": [
                "type": "github",
                "owner": RunvitraRepository.owner,
                "repo": RunvitraRepository.name,
                "tag_prefix": "v",
            ],
            "asset_rules": [
                ["os": "darwin", "arch": "arm64", "match": "Runvitra.zip", "format": "zip"],
                ["os": "darwin", "arch": "amd64", "match": "Runvitra.zip", "format": "zip"],
            ],
            "install": [
                "type": "directory",
                "path": installPath,
                "strip_components": 1,
                "keep_backups": 1,
                // 用绝对路径而不是 {target}：配置加载会把非绝对路径拼上配置目录。
                "relaunch_path": "\(installPath)/Contents/MacOS/Runvitra",
            ],
        ]
    }

    /// 把配置写到磁盘（父目录不存在时创建）。
    public static func writeConfiguration(to url: URL, currentVersion: String, installPath: String,
                                          stateDir: String) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: configuration(
            currentVersion: currentVersion, installPath: installPath, stateDir: stateDir),
            options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
    }

    /// 把 `wml-update --json check` 的 result 数据映射为界面使用的 [`UpdateVerdict`]。
    public static func verdict(fromCheckResult result: [String: Any]) -> UpdateVerdict {
        let latest = result["latest_version"] as? String ?? ""
        switch result["status"] as? String ?? "" {
        case "up_to_date":
            return .upToDate(latest: latest.isEmpty ? "—" : latest)
        case "update_available":
            return .available(release(fromCheckResult: result))
        case "no_release":
            return .noReleases
        default:
            let status = result["status"] as? String ?? "?"
            return .failed(L("wml-update 返回了未知状态：\(status)"))
        }
    }

    /// 由 check 的 result 数据构造界面展示用的 [`GitHubRelease`]。
    public static func release(fromCheckResult result: [String: Any]) -> GitHubRelease {
        let tag = result["tag"] as? String
            ?? result["latest_version"].flatMap { $0 as? String }.map { "v\($0)" } ?? ""
        let version = result["latest_version"] as? String ?? tag
        let asset = result["asset"] as? [String: Any] ?? [:]
        var assets: [GitHubRelease.Asset] = []
        if let name = asset["name"] as? String {
            let download = "\(RunvitraRepository.releasesURL.absoluteString)/download/\(tag)/\(name)"
            if let url = URL(string: download) {
                assets.append(.init(name: name, size: asset["size"] as? Int ?? 0, browserDownloadURL: url))
            }
        }
        let publishedAt = (result["published_at"] as? String).flatMap {
            ISO8601DateFormatter().date(from: $0)
        }
        let page = URL(string: "\(RunvitraRepository.releasesURL.absoluteString)/tag/\(tag)")
            ?? RunvitraRepository.releasesURL
        return GitHubRelease(
            tagName: tag,
            name: "Runvitra \(version)",
            body: result["notes"] as? String,
            htmlURL: page,
            publishedAt: publishedAt,
            draft: false,
            prerelease: false,
            assets: assets
        )
    }
}
