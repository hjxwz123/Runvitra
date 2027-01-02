import Foundation

/// Serial writer shared by one-shot changes and supervised control. All hardware
/// effects are injected so failure and recovery can be exercised with a fake SMC.
public struct FanActuator {
    public typealias Write = (SMCWrite) -> Int32
    private let read: FanReader.KeyRead
    private let write: Write
    private let wait: (TimeInterval) -> Void

    public init(read: @escaping FanReader.KeyRead, write: @escaping Write,
                wait: @escaping (TimeInterval) -> Void = Thread.sleep(forTimeInterval:)) {
        self.read = read
        self.write = write
        self.wait = wait
    }

    public enum Failure: Error, Equatable {
        case plan(FanPlanError)
        case unconfirmed(String, restored: Bool)
        case restore([String])
        case topology
    }

    public func restore(_ index: Int? = nil) -> [String] {
        if case .success(let plan) = FanWritePlan.make(.automatic(fan: index), read: read) {
            return plan.restoreAutomatic(read: read, write: write, wait: wait)
        }
        // One missing mode key must not prevent releasing the remaining fans.
        let count = FanReader.fanCount(read)
        guard index == nil, count > 0 else { return ["SMC"] }
        var failed: [String] = []
        for i in 0..<count {
            guard case .success(let one) = FanWritePlan.make(.automatic(fan: i), read: read) else {
                failed.append("F\(i)Md")
                continue
            }
            failed += one.restoreAutomatic(read: read, write: write, wait: wait)
        }
        return failed
    }

    /// Preflight every target. Re-read after each change, since a single FS! mask
    /// can control several fans. A failed group write rolls the entire group back.
    public func apply(_ command: FanCommand, allowed: () -> Bool = { true }) throws {
        if command == .automatic(fan: nil) {
            let pending = restore()
            guard pending.isEmpty else { throw Failure.restore(pending) }
            return
        }
        let requests = command.individualCommands
        if case .preset = command {
            guard !requests.isEmpty, requests.count == FanReader.fanCount(read) else { throw Failure.topology }
        }
        for request in requests {
            if case .failure(let error) = FanWritePlan.make(request, read: read) { throw Failure.plan(error) }
        }
        var changed = false
        for request in requests {
            guard case .success(let plan) = FanWritePlan.make(request, read: read) else {
                if changed { throw Failure.unconfirmed("SMC", restored: restore(command.index).isEmpty) }
                throw Failure.topology
            }
            if case .automatic = request {
                let pending = plan.restoreAutomatic(read: read, write: write, wait: wait)
                if !pending.isEmpty {
                    if case .preset = command { throw Failure.unconfirmed(pending.joined(separator: ", "), restored: restore().isEmpty) }
                    throw Failure.restore(pending)
                }
            } else if let key = applyManual(plan, allowed: allowed) {
                throw Failure.unconfirmed(key, restored: restore(command.index).isEmpty)
            }
            changed = true
        }
        if command != .status && !command.confirmed(by: FanReader.fans(read)) {
            throw Failure.unconfirmed("SMC", restored: restore(command.index).isEmpty)
        }
    }

    private func applyManual(_ plan: FanWritePlan, allowed: () -> Bool) -> String? {
        func verified(_ change: SMCWrite, attempts: Int) -> Bool {
            for i in 0..<attempts {
                guard allowed() else { return false }
                if read(change.key)?.bytes == change.bytes { return true }
                if write(change) == 0, read(change.key)?.bytes == change.bytes { return true }
                if i + 1 < attempts { wait(0.1) }
            }
            return false
        }
        var unlocked = false
        for mode in plan.modeWrites {
            if mode.key != "FS! ", read(mode.key)?.bytes == [2] { continue }
            if verified(mode, attempts: 1) { continue }
            guard plan.unlock && mode.bytes == [1] else { return mode.key }
            if !unlocked {
                guard verified(SMCWrite("Ftst", [1]), attempts: 101) else { return "Ftst" }
                unlocked = true
                for _ in 0..<30 {
                    guard allowed() else { return mode.key }
                    wait(0.1)
                }
            }
            guard verified(mode, attempts: 301) else { return mode.key }
        }
        for target in plan.targetWrites where !verified(target, attempts: 31) { return target.key }
        wait(0.4)
        return nil
    }
}
