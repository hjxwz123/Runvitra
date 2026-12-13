import Foundation
import Security
import RunvitraCore

/// 代码签名信息，用作「发布者」。
public struct CodeSignatureInfo: Sendable, Equatable {
    public enum Validity: Sendable, Equatable {
        case valid
        case invalid(String)
        case unsigned
    }

    public var validity: Validity
    /// 签名证书的通用名，例如「Developer ID Application: Example Inc. (ABCDE12345)」。
    public var signer: String?
    public var teamIdentifier: String?
    public var isApple: Bool

    /// 简短的发布者名称。
    public var publisher: String {
        switch validity {
        case .unsigned: return L("未签名")
        case .invalid: return L("签名无效")
        case .valid:
            if isApple { return "Apple" }
            guard let signer else { return teamIdentifier ?? L("已签名（未知发布者）") }
            // 去掉证书类型前缀和团队 ID 后缀。
            var name = signer
            for prefix in ["Developer ID Application: ", "Apple Development: ", "Apple Distribution: ", "Mac Developer: ", "3rd Party Mac Developer Application: "] where name.hasPrefix(prefix) {
                name = String(name.dropFirst(prefix.count))
            }
            if let paren = name.range(of: " (", options: .backwards), name.hasSuffix(")") {
                name = String(name[..<paren.lowerBound])
            }
            return name
        }
    }
}

public enum CodeSignature {
    private static let cache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.countLimit = 512
        return cache
    }()

    final class Box {
        let value: CodeSignatureInfo
        init(_ value: CodeSignatureInfo) { self.value = value }
    }

    /// 读取并校验代码签名（不校验资源文件，以控制耗时）。结果按路径缓存。
    public static func info(forPath path: String) -> CodeSignatureInfo {
        if let cached = cache.object(forKey: path as NSString) { return cached.value }
        let value = read(path)
        cache.setObject(Box(value), forKey: path as NSString)
        return value
    }

    private static func read(_ path: String) -> CodeSignatureInfo {
        var staticCode: SecStaticCode?
        let url = URL(fileURLWithPath: path) as CFURL
        guard SecStaticCodeCreateWithPath(url, [], &staticCode) == errSecSuccess, let code = staticCode else {
            return CodeSignatureInfo(validity: .invalid(L("无法读取")), signer: nil, teamIdentifier: nil, isApple: false)
        }
        let status = SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSDoNotValidateResources), nil)
        if status == errSecCSUnsigned {
            return CodeSignatureInfo(validity: .unsigned, signer: nil, teamIdentifier: nil, isApple: false)
        }
        var infoRef: CFDictionary?
        SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &infoRef)
        let info = (infoRef as? [String: Any]) ?? [:]
        let team = info[kSecCodeInfoTeamIdentifier as String] as? String
        var signer: String?
        if let certificates = info[kSecCodeInfoCertificates as String] as? [SecCertificate], let leaf = certificates.first {
            signer = SecCertificateCopySubjectSummary(leaf) as String?
        }
        let validity: CodeSignatureInfo.Validity = status == errSecSuccess ? .valid : .invalid("OSStatus \(status)")
        // Apple 平台二进制：没有团队 ID，签名链满足「anchor apple」（Apple 自己的签名证书）。
        // 叶证书的名字随系统版本变化（macOS 15「Software Signing」，macOS 26「macOS Software Signing」），只作后备。
        let namedApple = signer == "Software Signing" || signer?.hasSuffix(" Software Signing") == true || signer?.hasPrefix("Apple ") == true
        let isApple = team == nil && validity == .valid && (satisfiesAnchorApple(code) || namedApple)
        return CodeSignatureInfo(validity: validity, signer: signer, teamIdentifier: team, isApple: isApple)
    }

    private static let anchorApple: SecRequirement? = {
        var requirement: SecRequirement?
        return SecRequirementCreateWithString("anchor apple" as CFString, [], &requirement) == errSecSuccess ? requirement : nil
    }()

    private static func satisfiesAnchorApple(_ code: SecStaticCode) -> Bool {
        guard let anchorApple else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSDoNotValidateResources), anchorApple) == errSecSuccess
    }
}
