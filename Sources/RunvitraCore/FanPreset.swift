import Foundation

/// The percentage is relative to each fan's usable RPM range; zero never means stop.
public enum FanSetting: Equatable, Sendable, Codable {
    case automatic
    case percent(Int)
    case curve(FanCurve)

    public var valid: Bool {
        if case .curve(let curve) = self { return curve.valid }
        if case .percent(let p) = self { return (0...100).contains(p) }
        return true
    }
}

public extension FanReading {
    func rpm(at percent: Double) -> Int? {
        guard (0...100).contains(percent), let lo = minimumRPM, let hi = maximumRPM,
              lo >= 0, hi <= 20000, ceil(lo) < floor(hi) else { return nil }
        return Int(min(floor(hi), max(ceil(lo), (lo + (hi - lo) * percent / 100).rounded())))
    }
}

public struct FanPreset: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var settings: [FanSetting]
    public var linked = false

    public init(id: UUID = UUID(), name: String = "", settings: [FanSetting]) {
        self.id = id
        self.name = name
        self.settings = settings
    }

    public var valid: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.count <= 40 && !name.contains(where: \.isNewline)
            && (1...8).contains(settings.count) && settings.allSatisfy(\.valid)
            && (!linked || settings.allSatisfy { $0 == settings.first })
    }

    public var usesCurve: Bool {
        settings.contains { if case .curve = $0 { return true }; return false }
    }

    public func command(for fans: [FanReading]) -> FanCommand? {
        guard valid, fans.count == settings.count, fans.map(\.index) == Array(settings.indices) else { return nil }
        var values = [Int?]()
        for (setting, fan) in zip(settings, fans) {
            switch setting {
            case .automatic: values.append(nil)
            case .curve: return nil // Never reduce a curve to an unsupervised static write.
            case .percent(let percent):
                guard let rpm = fan.rpm(at: Double(percent)) else { return nil }
                values.append(rpm)
            }
        }
        return .preset(values)
    }
}
