import Foundation

/// 界面语言。源代码里的界面文字是简体中文；英文译文在 `Translations.en`。
public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    /// 跟随系统：系统首选语言里先出现中文就用简体中文，先出现英文（或都没有）就用英文。
    case system
    case zhHans = "zh-Hans"
    case en

    public var id: String { rawValue }

    /// 系统的首选语言列表。应用会换成读取全局设置的版本（不受应用自己的 AppleLanguages 覆盖影响）。
    nonisolated(unsafe) public static var systemLanguages: () -> [String] = { Locale.preferredLanguages }

    /// 实际使用的语言（不会是 `.system`）。
    public var resolved: AppLanguage {
        guard self == .system else { return self }
        return Self.fromPreferred(Self.systemLanguages())
    }

    static func fromPreferred(_ identifiers: [String]) -> AppLanguage {
        for id in identifiers {
            let lower = id.lowercased()
            if lower.hasPrefix("zh") { return .zhHans }
            if lower.hasPrefix("en") { return .en }
        }
        return .en
    }

    /// 语言选择器里的名称：语言本身用自己的文字写，「跟随系统」随当前语言翻译。
    public var displayName: String {
        switch self {
        case .system: return L("跟随系统")
        case .zhHans: return "简体中文"
        case .en: return "English"
        }
    }

    /// 写入 `AppleLanguages`（系统菜单项在下次启动时随之切换）；跟随系统时为 nil。
    public var appleLanguagesValue: [String]? {
        switch self {
        case .system: return nil
        case .zhHans: return ["zh-Hans"]
        case .en: return ["en"]
        }
    }
}

/// 当前语言与译文查找。线程安全：采样线程上格式化的文字也会调用。
public enum Localization {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var current: AppLanguage = .zhHans
    nonisolated(unsafe) private static var missing: Set<String> = []

    /// 当前（已解析的）语言。赋值 `.system` 时按系统首选语言解析。
    public static var language: AppLanguage {
        get { lock.lock(); defer { lock.unlock() }; return current }
        set { let v = newValue.resolved; lock.lock(); current = v; lock.unlock() }
    }

    /// 日期、数字格式使用的区域。
    public static var locale: Locale {
        language == .en ? Locale(identifier: "en_US") : Locale(identifier: "zh_Hans_CN")
    }

    /// 查找译文；没有译文时返回原文（简体中文），并记下来（自检会报告）。
    ///
    /// 同一个中文词在不同位置需要不同译文时，在键后面加 `@@说明`，例如 `L("用户@@页面")`（Users）
    /// 和 `L("用户")`（User）。中文界面只显示 `@@` 之前的部分。
    public static func translate(_ key: String) -> String {
        guard language == .en else { return stripContext(key) }
        if let t = Translations.en[key] { return t }
        lock.lock(); missing.insert(key); lock.unlock()
        return stripContext(key)
    }

    /// 已经显示出来的文字换成另一种语言（用于切换语言后更新已经建好的菜单项）。
    /// 不是 Runvitra 自己的文字（例如系统提供的菜单项）返回 nil。
    public static func retitle(_ title: String, to target: AppLanguage) -> String? {
        switch target.resolved {
        case .en:
            if let t = Translations.en[title] { return t }
            if Translations.en.values.contains(title) { return title }
            return nil
        default:
            if let key = englishToKey[title] { return stripContext(key) }
            if Translations.en[title] != nil { return title }
            return nil
        }
    }

    private static let englishToKey: [String: String] = {
        var map: [String: String] = [:]
        // 同一英文对应多个键时优先没有 @@ 说明的键。
        for (key, value) in Translations.en.sorted(by: { $0.key.contains("@@") && !$1.key.contains("@@") }) {
            map[value] = key
        }
        return map
    }()

    static func stripContext(_ key: String) -> String {
        guard let r = key.range(of: "@@") else { return key }
        return String(key[..<r.lowerBound])
    }

    /// 本次运行中请求过、但没有英文译文的文字。
    public static var missingTranslations: [String] {
        lock.lock(); defer { lock.unlock() }
        return missing.sorted()
    }

    /// 把 `%@`（按顺序）和 `%1$@`（按位置）换成参数；其他 `%` 原样保留（例如交给 String(format:) 的 `%d`）。
    public static func substitute(_ template: String, _ arguments: [String]) -> String {
        var out = ""
        var next = 0
        var i = template.startIndex
        while i < template.endIndex {
            let c = template[i]
            if c == "%" {
                let j = template.index(after: i)
                if j < template.endIndex, template[j] == "@" {
                    out += next < arguments.count ? arguments[next] : ""
                    next += 1
                    i = template.index(after: j)
                    continue
                }
                var k = j
                var digits = ""
                while k < template.endIndex, template[k].isASCII, template[k].isNumber {
                    digits.append(template[k])
                    k = template.index(after: k)
                }
                if !digits.isEmpty, k < template.endIndex, template[k] == "$" {
                    let m = template.index(after: k)
                    if m < template.endIndex, template[m] == "@", let n = Int(digits), n >= 1 {
                        out += n - 1 < arguments.count ? arguments[n - 1] : ""
                        i = template.index(after: m)
                        continue
                    }
                }
            }
            out.append(c)
            i = template.index(after: i)
        }
        return out
    }
}

/// `L("…")` 的参数：字面量加插值。插值处在查找键里记作 `%@`，例如
/// `L("\(n) 个进程")` 的键是 `"%@ 个进程"`，英文译文是 `"%@ processes"`。
public struct LocalizedText: ExpressibleByStringInterpolation, Sendable {
    public let key: String
    public let arguments: [String]

    public init(stringLiteral value: String) {
        key = value
        arguments = []
    }

    public init(stringInterpolation: StringInterpolation) {
        key = stringInterpolation.key
        arguments = stringInterpolation.arguments
    }

    public struct StringInterpolation: StringInterpolationProtocol, Sendable {
        var key = ""
        var arguments: [String] = []

        public init(literalCapacity: Int, interpolationCount: Int) {
            key.reserveCapacity(literalCapacity + interpolationCount * 2)
        }

        public mutating func appendLiteral(_ literal: String) {
            key += literal
        }

        public mutating func appendInterpolation<T>(_ value: T) {
            key += "%@"
            arguments.append(String(describing: value))
        }
    }
}

/// 界面文字：按当前语言返回译文。
public func L(_ text: LocalizedText) -> String {
    let template = Localization.translate(text.key)
    return text.arguments.isEmpty ? template : Localization.substitute(template, text.arguments)
}
