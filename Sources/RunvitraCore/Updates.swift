import Foundation

/// 项目仓库（检查更新、关于和仓库页面使用）。
public enum RunvitraRepository {
    public static let owner = "hjxwz123"
    public static let name = "Runvitra"
    public static let webURL = URL(string: "https://github.com/\(owner)/\(name)")!
    public static let issuesURL = URL(string: "https://github.com/\(owner)/\(name)/issues")!
    public static let releasesURL = URL(string: "https://github.com/\(owner)/\(name)/releases")!
    public static let actionsURL = URL(string: "https://github.com/\(owner)/\(name)/actions")!
    public static let parityURL = URL(string: "https://github.com/\(owner)/\(name)/blob/main/docs/feature-parity.md")!
    public static let licenseURL = URL(string: "https://github.com/\(owner)/\(name)/blob/main/LICENSE")!
    /// 许可证（SPDX 标识与全称）。完整文本随应用附带：Contents/Resources/LICENSE.txt。
    public static let licenseID = "AGPL-3.0"
    public static let licenseName = "GNU Affero General Public License v3.0"
    public static let copyright = "Copyright © 2026 \(owner)"
    /// GitHub REST API：最新的正式发布版本（不含草稿和预发布）。
    public static let latestReleaseAPI = URL(string: "https://api.github.com/repos/\(owner)/\(name)/releases/latest")!
}

/// 版本号：`1.2.3`、`v1.2`、`1.2.3-beta.1`。比较时先比数字部分，正式版高于同号的预发布版。
public struct AppVersion: Comparable, Sendable, CustomStringConvertible {
    public var numbers: [Int]
    public var prerelease: String?

    public init?(_ text: String) {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        guard !s.isEmpty else { return nil }
        let parts = s.split(separator: "-", maxSplits: 1).map(String.init)
        let core = parts[0].split(separator: "+", maxSplits: 1)[0]
        let numbers = core.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !numbers.isEmpty, numbers.count <= 4, numbers.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
        self.numbers = numbers.map { $0! }
        self.prerelease = parts.count > 1 ? parts[1].split(separator: "+", maxSplits: 1).first.map(String.init) : nil
        if self.prerelease?.isEmpty == true { self.prerelease = nil }
    }

    public var description: String {
        numbers.map(String.init).joined(separator: ".") + (prerelease.map { "-" + $0 } ?? "")
    }

    public static func < (a: AppVersion, b: AppVersion) -> Bool {
        let n = max(a.numbers.count, b.numbers.count)
        for i in 0..<n {
            let x = i < a.numbers.count ? a.numbers[i] : 0
            let y = i < b.numbers.count ? b.numbers[i] : 0
            if x != y { return x < y }
        }
        switch (a.prerelease, b.prerelease) {
        case (nil, nil), (nil, _?): return false
        case (_?, nil): return true
        case (let p?, let q?): return p.compare(q, options: .numeric) == .orderedAscending
        }
    }

    public static func == (a: AppVersion, b: AppVersion) -> Bool { !(a < b) && !(b < a) }
}

/// GitHub Releases API 返回的发布版本（只取用得到的字段）。
public struct GitHubRelease: Decodable, Equatable, Sendable {
    public struct Asset: Decodable, Equatable, Sendable {
        public var name: String
        public var size: Int
        public var browserDownloadURL: URL

        public init(name: String, size: Int, browserDownloadURL: URL) {
            self.name = name
            self.size = size
            self.browserDownloadURL = browserDownloadURL
        }

        enum CodingKeys: String, CodingKey {
            case name, size
            case browserDownloadURL = "browser_download_url"
        }
    }

    public var tagName: String
    public var name: String?
    public var body: String?
    public var htmlURL: URL
    public var publishedAt: Date?
    public var draft: Bool
    public var prerelease: Bool
    public var assets: [Asset]

    public init(tagName: String, name: String? = nil, body: String? = nil, htmlURL: URL,
                publishedAt: Date? = nil, draft: Bool = false, prerelease: Bool = false,
                assets: [Asset] = []) {
        self.tagName = tagName
        self.name = name
        self.body = body
        self.htmlURL = htmlURL
        self.publishedAt = publishedAt
        self.draft = draft
        self.prerelease = prerelease
        self.assets = assets
    }

    enum CodingKeys: String, CodingKey {
        case name, body, draft, prerelease, assets
        case tagName = "tag_name"
        case htmlURL = "html_url"
        case publishedAt = "published_at"
    }

    public var version: AppVersion? { AppVersion(tagName) }

    /// 发布页里的应用压缩包（Runvitra.zip），没有时返回 nil（界面改为打开发布页）。
    public var appArchive: Asset? {
        assets.first { $0.name.lowercased().hasSuffix(".zip") && $0.name.lowercased().contains("runvitra") }
            ?? assets.first { $0.name.lowercased().hasSuffix(".zip") }
    }

    public static func decode(_ data: Data) throws -> GitHubRelease {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(GitHubRelease.self, from: data)
    }
}

/// 检查更新的结论。
public enum UpdateVerdict: Equatable, Sendable {
    case upToDate(latest: String)
    case available(GitHubRelease)
    /// 仓库还没有正式发布版本（API 返回 404）。
    case noReleases
    case failed(String)

    /// 由 HTTP 状态码和响应体得出结论。`rateLimitReset`：GitHub 的 `X-RateLimit-Reset`（限流时何时恢复）。
    public static func evaluate(status: Int, data: Data, currentVersion: String,
                                rateLimitReset: Date? = nil, timeZone: TimeZone = .current) -> UpdateVerdict {
        switch status {
        case 200:
            guard let release = try? GitHubRelease.decode(data) else { return .failed(L("无法解析 GitHub 的响应")) }
            guard !release.draft, !release.prerelease, let latest = release.version else {
                return .failed(L("最新发布版本的标签不是版本号：\(release.tagName)"))
            }
            guard let current = AppVersion(currentVersion) else { return .available(release) }
            return latest > current ? .available(release) : .upToDate(latest: latest.description)
        case 404:
            return .noReleases
        case 403, 429:
            guard let reset = rateLimitReset else { return .failed(L("GitHub 暂时限制了请求次数，请稍后再试")) }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let c = calendar.dateComponents([.hour, .minute], from: reset)
            return .failed(String(format: L("GitHub 暂时限制了请求次数，请在 %02d:%02d 后再试"), c.hour ?? 0, c.minute ?? 0))
        default:
            return .failed(L("GitHub 返回 HTTP \(status)"))
        }
    }
}
