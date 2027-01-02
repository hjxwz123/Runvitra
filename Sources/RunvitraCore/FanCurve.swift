import Foundation

public struct FanCurve: Equatable, Codable, Sendable {
    public struct Point: Equatable, Codable, Sendable {
        public let degrees: Int
        public let percent: Int
        public init(_ degrees: Int, _ percent: Int) { self.degrees = degrees; self.percent = percent }
    }
    public private(set) var points: [Point]
    public init(_ points: [Point]) { self.points = points }
    public static let balanced = FanCurve([Point(35, 15), Point(50, 30), Point(65, 55), Point(75, 80), Point(82, 100)])
    public static let cooling = FanCurve([Point(30, 25), Point(45, 45), Point(55, 65), Point(65, 85), Point(75, 100)])

    public var valid: Bool {
        guard (2...8).contains(points.count), points.last?.percent == 100,
              points.allSatisfy({ (25...85).contains($0.degrees) && (10...100).contains($0.percent) }) else { return false }
        return zip(points, points.dropFirst()).allSatisfy { $0.degrees + 3 <= $1.degrees && $0.percent <= $1.percent }
    }

    public mutating func move(_ i: Int, degrees: Int, percent: Int) {
        guard valid, points.indices.contains(i) else { return }
        let first = i == 0, last = i == points.count - 1
        let low = first ? 25 : points[i-1].degrees + 3
        let high = last ? 85 : points[i+1].degrees - 3
        let floor = first ? 10 : points[i-1].percent
        points[i] = Point(min(high, max(low, degrees)), last ? 100 : min(points[i+1].percent, max(floor, percent)))
    }

    public func percent(at t: Double) -> Double? {
        guard valid, t.isFinite, let first = points.first else { return nil }
        if t <= Double(first.degrees) { return Double(first.percent) }
        for (a, b) in zip(points, points.dropFirst()) where t <= Double(b.degrees) {
            let fraction = (t - Double(a.degrees)) / Double(b.degrees - a.degrees)
            return Double(a.percent) + fraction * Double(b.percent - a.percent)
        }
        return 100
    }
}

/// Use a stable set for the entire session. Never reinterpret a missing hot
/// sensor as a temperature drop. Generic discovery must include CPU sensors,
/// not just the battery, enclosure or a historic maximum.
public struct FanCurveSensors {
    private let keys: [String]
    public init?(temperatureKeys: [String]) {
        let cpu = temperatureKeys.filter { key in
            ["TC0P", "TC0D", "TC0E", "TC0F"].contains(key) || key.hasPrefix("Tp") || key.hasPrefix("Te")
        }
        guard !cpu.isEmpty else { return nil }
        keys = temperatureKeys.filter { key in
            cpu.contains(key) || ["TG0P", "TG0D"].contains(key) ||
                (key.hasPrefix("Tf") && !["Tf06", "Tf16", "Tf26", "Tf36", "Tf46"].contains(key))
        }
    }

    public func maximum(_ read: FanReader.KeyRead) -> Double? {
        var maximum = 0.0
        for key in keys {
            guard let raw = read(key), FanReader.isTemperatureKey(key, type: raw.type),
                  let value = SMCValue.decode(type: raw.type, bytes: raw.bytes),
                  (15..<95).contains(value) else { return nil }
            maximum = max(maximum, value)
        }
        return maximum
    }
}

/// A late wakeup must not extend an expired lease, even when a byte was buffered.
public struct FanCurveLease {
    private var last: TimeInterval
    public init(now: TimeInterval) { last = now }
    public func remaining(at now: TimeInterval) -> TimeInterval {
        max(0, FanCurvePolicy.timeout - (now - last))
    }
    public mutating func valid(at now: TimeInterval, pulse: Bool = false) -> Bool {
        guard now >= last, now - last < FanCurvePolicy.timeout else { return false }
        if pulse { last = now }
        return true
    }
}

/// Stateful only for one session. nil means *release*, never reuse the last RPM.
public struct FanCurvePolicy {
    private let settings: [FanSetting]
    private var lastDegrees: Double?
    private var fallingSince: TimeInterval?
    private var lastSample: TimeInterval?
    public static let timeout: TimeInterval = 7

    public init(_ settings: [FanSetting]) { self.settings = settings }

    public mutating func targets(_ fans: [FanReading], temperature: Double, now: TimeInterval) -> FanCommand? {
        guard (15..<95).contains(temperature), now.isFinite,
              (1...8).contains(fans.count), fans.count == settings.count,
              fans.map(\.index) == Array(settings.indices), settings.allSatisfy(\.valid),
              lastSample.map({ now >= $0 && now - $0 < Self.timeout }) ?? true else { return nil }
        lastSample = now
        let last = lastDegrees ?? temperature
        if temperature >= last + 1 || temperature >= 85 || lastDegrees == nil {
            lastDegrees = temperature
            fallingSince = nil
        } else if temperature <= last - 3 {
            if let start = fallingSince {
                if now - start >= 8 { lastDegrees = temperature; fallingSince = nil }
            } else { fallingSince = now }
        } else { fallingSince = nil }
        guard let degrees = lastDegrees else { return nil }
        var targets = [Int?]()
        for (setting, fan) in zip(settings, fans) {
            guard fan.mode != .unknown else { return nil }
            let percent: Double
            switch setting {
            case .automatic: targets.append(nil); continue
            case .percent(let value): percent = Double(value)
            case .curve(let curve):
                guard let p = curve.percent(at: degrees) else { return nil }
                percent = p
            }
            // Above the guard threshold mixed profiles cannot leave a second fan at a low fixed speed.
            guard let rpm = fan.rpm(at: degrees >= 85 ? 100 : percent) else { return nil }
            targets.append(rpm)
        }
        return .preset(targets)
    }
}
