import Foundation

public extension FanCommand {
    var index: Int? {
        switch self {
        case .fixed(let i, _), .maximum(let i): return i
        case .automatic(let i): return i
        case .status, .preset, .curve: return nil
        }
    }

    var individualCommands: [FanCommand] {
        guard case .preset(let values) = self else { return [self] }
        return values.enumerated().map { index, value in
            value.map { .fixed(fan: index, rpm: $0) } ?? .automatic(fan: index)
        }
    }

    /// A successful process exit alone is not a hardware acknowledgement.
    func confirmed(by fans: [FanReading]) -> Bool {
        guard !fans.isEmpty else { return false }
        if case .preset(let values) = self {
            return fans.count == values.count && individualCommands.allSatisfy { $0.confirmed(by: fans) }
        }
        if self == .automatic(fan: nil) { return fans.allSatisfy { $0.mode == .automatic } }
        guard let fan = fans.first(where: { $0.index == index }) else { return false }
        switch self {
        case .automatic: return fan.mode == .automatic
        case .fixed, .maximum:
            guard fan.mode == .manual, let target = fan.targetRPM,
                  let lo = fan.minimumRPM, let hi = fan.maximumRPM, hi > lo else { return false }
            let rpm: Double
            if case .fixed(_, let n) = self { rpm = min(floor(hi), max(ceil(lo), Double(n))) }
            else { rpm = floor(hi) }
            return abs(target - rpm) < 1
        case .status, .preset, .curve: return false
        }
    }
}

/// One writer. Slider edits replace only that fan's pending request. A global reset
/// always cancels pending edits, even while an earlier helper is still running.
public struct FanControlQueue {
    public private(set) var current: FanCommand?
    private var pending: [(command: FanCommand, ready: TimeInterval)] = []
    public init() {}
    public var next: TimeInterval? { pending.first?.ready }
    public var busy: Bool { current != nil || !pending.isEmpty }

    public func desired(_ index: Int) -> FanCommand? {
        func matches(_ c: FanCommand) -> Bool { c.index == nil || c.index == index }
        let request = pending.last(where: { matches($0.command) })?.command ?? current.flatMap { matches($0) ? $0 : nil }
        if case .preset = request, index >= 0 { return request?.individualCommands.first { $0.index == index } }
        return request
    }

    public mutating func submit(_ command: FanCommand, now: TimeInterval, delay: TimeInterval = 0) {
        guard command != .status else { return }
        if case .curve = command { return } // Curves require a supervised session.
        if command.index == nil { pending.removeAll() }
        else { pending.removeAll { $0.command.index == command.index } }
        if desired(command.index ?? -1) == command { return }
        pending.append((command, now + delay))
        pending.sort { $0.ready < $1.ready }
    }

    public mutating func begin(now: TimeInterval) -> FanCommand? {
        guard current == nil, let next, now >= next else { return nil }
        current = pending.removeFirst().command
        return current
    }

    public mutating func finish(success: Bool) {
        current = nil
        if !success { pending.removeAll { $0.command != .automatic(fan: nil) } }
    }
}
