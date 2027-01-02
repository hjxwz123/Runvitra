import Foundation

// 风扇与温度。
//
// macOS 没有读取风扇转速的公开框架；Runvitra 和 iStat Menus、Stats 等工具一样，通过 IOKit 打开
// AppleSMC 驱动读取 SMC 键值。读取不需要管理员权限；改变转速要写 SMC，只能以 root 运行，
// 由 runvitra-fan 写入：普通命令写完退出，曲线会话只在已授权且心跳有效时持续。
//
// 这里是与平台无关的部分：SMC 数值的编解码、风扇读数的整理、命令的解析与写入计划。

// MARK: - SMC 数值

public enum SMCValue {
    /// SMC 数据类型（四个字符，不足补空格）。
    public static func decode(type: String, bytes: [UInt8]) -> Double? {
        switch type {
        case "flt ":
            guard bytes.count >= 4 else { return nil }
            let bits = UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
            let v = Double(Float(bitPattern: bits))
            return v.isFinite ? v : nil
        case "fpe2":
            guard bytes.count >= 2 else { return nil }
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) / 4
        case "fp88":
            guard bytes.count >= 2 else { return nil }
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) / 256
        case "sp78":
            guard bytes.count >= 2 else { return nil }
            return Double(Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))) / 256
        case "ui8 ":
            guard bytes.count >= 1 else { return nil }
            return Double(bytes[0])
        case "ui16":
            guard bytes.count >= 2 else { return nil }
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1]))
        case "ui32":
            guard bytes.count >= 4 else { return nil }
            return Double(UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16 | UInt32(bytes[2]) << 8 | UInt32(bytes[3]))
        default:
            return nil
        }
    }

    /// 把转速编码成目标键的类型。只支持风扇键实际使用的 `flt ` 与 `fpe2`。
    public static func encodeRPM(_ rpm: Int, type: String) -> [UInt8]? {
        let value = max(0, rpm)
        switch type {
        case "flt ":
            let bits = Float(value).bitPattern
            return [UInt8(bits & 0xff), UInt8(bits >> 8 & 0xff), UInt8(bits >> 16 & 0xff), UInt8(bits >> 24 & 0xff)]
        case "fpe2":
            let raw = UInt16(min(value, 16383)) << 2
            return [UInt8(raw >> 8), UInt8(raw & 0xff)]
        default:
            return nil
        }
    }

    public static func encodeUInt8(_ v: UInt8) -> [UInt8] { [v] }

    public static func encodeUInt16(_ v: UInt16) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 0xff)] }

    /// 温度传感器键的读数是否可信（SMC 里有不少以 T 开头、但没有接传感器的键，读数为 0 或很离谱）。
    public static func isPlausibleTemperature(_ celsius: Double) -> Bool {
        celsius >= 5 && celsius <= 125
    }
}

// MARK: - 读数

public enum FanMode: String, Codable, Sendable, Equatable {
    case automatic
    case manual
    case unknown
}

public struct FanReading: Codable, Sendable, Equatable, Identifiable {
    public var id: Int { index }
    public var index: Int
    public var currentRPM: Double
    public var minimumRPM: Double?
    public var maximumRPM: Double?
    public var targetRPM: Double?
    public var mode: FanMode

    public init(index: Int, currentRPM: Double, minimumRPM: Double?, maximumRPM: Double?, targetRPM: Double?, mode: FanMode) {
        self.index = index
        self.currentRPM = currentRPM
        self.minimumRPM = minimumRPM
        self.maximumRPM = maximumRPM
        self.targetRPM = targetRPM
        self.mode = mode
    }

    public var name: String { L("风扇 \(index + 1)") }

    /// 当前转速在最低到最高之间的位置（0...1）；缺少范围时为 nil。
    public var fraction: Double? {
        guard let lo = minimumRPM, let hi = maximumRPM, hi > lo else { return nil }
        return min(1, max(0, (currentRPM - lo) / (hi - lo)))
    }

    /// 优先整百取整，但不能超出硬件范围。
    public var adjustableRange: ClosedRange<Int>? {
        guard let lo = minimumRPM, let hi = maximumRPM, lo >= 0, hi <= 20000, hi > lo else { return nil }
        let low = Int((lo / 100).rounded(.up)) * 100
        let high = Int((hi / 100).rounded(.down)) * 100
        if high > low { return low...high }
        guard ceil(lo) < floor(hi) else { return nil }
        return Int(ceil(lo))...Int(floor(hi))
    }
}

public struct TemperatureSummary: Codable, Sendable, Equatable {
    public var sensorCount: Int
    public var maximum: Double
    public var average: Double

    public init(sensorCount: Int, maximum: Double, average: Double) {
        self.sensorCount = sensorCount
        self.maximum = maximum
        self.average = average
    }

    public static func make(_ readings: [Double]) -> TemperatureSummary? {
        let valid = readings.filter(SMCValue.isPlausibleTemperature)
        guard let max = valid.max() else { return nil }
        return TemperatureSummary(sensorCount: valid.count, maximum: max, average: valid.reduce(0, +) / Double(valid.count))
    }
}

/// 一次读取的结果。`available == false` 表示这台 Mac 没有可以打开的 AppleSMC（例如虚拟机）。
public struct ThermalSnapshot: Codable, Sendable, Equatable {
    public var available: Bool
    public var fans: [FanReading]
    public var temperature: TemperatureSummary?
    /// 独立的电池传感器读数，不以整机温度代替。
    public var batteryTemperature: Double?
    /// 写入时是否需要先解锁（Apple 芯片的 `Ftst` 键）。只用于提示。
    public var needsUnlock: Bool

    public init(available: Bool, fans: [FanReading], temperature: TemperatureSummary?, batteryTemperature: Double? = nil, needsUnlock: Bool = false) {
        self.batteryTemperature = batteryTemperature
        self.available = available
        self.fans = fans
        self.temperature = temperature
        self.needsUnlock = needsUnlock
    }

    public static let unavailable = ThermalSnapshot(available: false, fans: [], temperature: nil)

    public var hasFans: Bool { !fans.isEmpty }
    public var anyManual: Bool { fans.contains { $0.mode == .manual } }
}

// MARK: - 读数整理

/// 从 SMC 读出的原始键值整理成风扇读数。`read` 返回键的类型与字节；键不存在时返回 nil。
public enum FanReader {
    public typealias KeyRead = (String) -> (type: String, bytes: [UInt8])?

    public static func fanCount(_ read: KeyRead) -> Int {
        guard let v = read("FNum"), let n = SMCValue.decode(type: v.type, bytes: v.bytes) else { return 0 }
        return Int(min(8, max(0, n)))
    }

    /// 风扇模式键：大多数机型是 `F<n>Md`，部分较新的 Apple 芯片机型是小写的 `F<n>md`。
    public static func modeKey(_ index: Int, _ read: KeyRead) -> String? {
        for key in ["F\(index)Md", "F\(index)md"] where read(key) != nil { return key }
        return nil
    }

    public static func value(_ key: String, _ read: KeyRead) -> Double? {
        guard let v = read(key) else { return nil }
        return SMCValue.decode(type: v.type, bytes: v.bytes)
    }

    public static func fans(_ read: KeyRead) -> [FanReading] {
        let count = fanCount(read)
        guard count > 0 else { return [] }
        let forcedMask = value("FS! ", read).flatMap { UInt16(exactly: $0) }
        return (0..<count).compactMap { i in
            func rpm(_ key: String) -> Double? {
                guard let n = value(key, read), Int(exactly: n.rounded()) != nil else { return nil }
                return n
            }
            guard let current = rpm("F\(i)Ac") else { return nil }
            let mode: FanMode
            if let key = modeKey(i, read), let md = value(key, read) {
                switch md {
                case 0, 3: mode = .automatic
                case 1, 2: mode = .manual
                default: mode = .unknown
                }
            } else if let mask = forcedMask {
                mode = mask & (1 << UInt16(i)) != 0 ? .manual : .automatic
            } else {
                mode = .unknown
            }
            return FanReading(
                index: i,
                currentRPM: max(0, current),
                minimumRPM: rpm("F\(i)Mn"),
                maximumRPM: rpm("F\(i)Mx"),
                targetRPM: rpm("F\(i)Tg"),
                mode: mode
            )
        }
    }

    /// 温度传感器键：以 T 开头、类型为浮点或 sp78。
    public static func isTemperatureKey(_ key: String, type: String) -> Bool {
        key.hasPrefix("T") && key.count == 4 && (type == "flt " || type == "sp78")
    }

    static func liveTemperatureKeys(forModel model: String) -> [String]? {
        guard model == "Mac15,9" else { return nil }
        // https://github.com/aurora-silicon/linux/pull/5396
        return ["Te05", "Te0L", "Te0P", "Te0S",
                "Tp0V", "Tp0b", "Tp1J", "Tp1R", "Tp0h", "Tp0n",
                "Tp2A", "Tp2I", "Tp2Q", "Tp2Y", "Tp34", "Tp3C",
                "Tf04", "Tf09", "Tf14", "Tf18", "Tf19", "Tf1A", "Tf1B",
                "Tf24", "Tf28", "Tf29", "Tf2A", "Tf2B", "Tf34", "Tf44"]
    }
}

// MARK: - 命令

/// runvitra-fan 支持的命令。参数结构化传递，不经过 shell 解析。
public enum FanCommand: Equatable, Sendable {
    /// 读取当前状态（不需要 root）。
    case status
    /// 恢复系统自动控制。`fan == nil` 时恢复全部风扇。
    case automatic(fan: Int?)
    /// 固定转速（会限制在该风扇的最低与最高转速之间）。
    case fixed(fan: Int, rpm: Int)
    /// 以最高转速运行。
    case maximum(fan: Int)
    /// Ordered by hardware index. nil means system automatic.
    case preset([Int?])
    case curve([FanSetting])

    public var arguments: [String] {
        switch self {
        case .status: return ["status"]
        case .curve(let settings):
            let bytes = try? JSONEncoder().encode(settings)
            return ["curve", bytes?.base64EncodedString() ?? ""]
        case .preset(let values): return ["preset"] + values.map { $0.map(String.init) ?? "auto" }
        case .automatic(let fan): return ["auto"] + (fan.map { [String($0)] } ?? [])
        case .fixed(let fan, let rpm): return ["set", String(fan), String(rpm)]
        case .maximum(let fan): return ["max", String(fan)]
        }
    }

    public var needsRoot: Bool { self != .status }

    public static func parse(_ args: [String]) -> FanCommand? {
        guard let verb = args.first else { return nil }
        let rest = Array(args.dropFirst())
        func index(_ s: String) -> Int? {
            guard let n = Int(s), (0..<8).contains(n) else { return nil }
            return n
        }
        switch verb {
        case "status":
            return rest.isEmpty ? .status : nil
        case "auto":
            if rest.isEmpty { return .automatic(fan: nil) }
            guard rest.count == 1, let i = index(rest[0]) else { return nil }
            return .automatic(fan: i)
        case "set":
            guard rest.count == 2, let i = index(rest[0]), let rpm = Int(rest[1]), (0...20000).contains(rpm) else { return nil }
            return .fixed(fan: i, rpm: rpm)
        case "curve":
            guard rest.count == 1, rest[0].utf8.count <= 8192,
                  let data = Data(base64Encoded: rest[0]),
                  let settings = try? JSONDecoder().decode([FanSetting].self, from: data) else { return nil }
            let profile = FanPreset(name: "curve", settings: settings)
            return profile.valid && profile.usesCurve ? .curve(settings) : nil
        case "preset":
            guard (1...8).contains(rest.count) else { return nil }
            var values = [Int?]()
            for text in rest {
                if text == "auto" { values.append(nil) }
                else if let n = Int(text), (0...20000).contains(n) { values.append(n) }
                else { return nil }
            }
            return .preset(values)
        case "max":
            guard rest.count == 1, let i = index(rest[0]) else { return nil }
            return .maximum(fan: i)
        default:
            return nil
        }
    }
}

/// 一次写入。
public struct SMCWrite: Equatable, Sendable {
    public var key: String
    public var bytes: [UInt8]

    public init(_ key: String, _ bytes: [UInt8]) {
        self.key = key
        self.bytes = bytes
    }
}

public enum FanPlanError: Error, Equatable, CustomStringConvertible {
    case noSuchFan(Int)
    case noRange(Int)
    case unsupportedTargetType(String)
    case noControlKey

    public var description: String {
        switch self {
        case .noSuchFan(let i): return L("没有风扇 \(i + 1)。")
        case .noRange(let i): return L("读不到风扇 \(i + 1) 的转速范围，没有写入。")
        case .unsupportedTargetType(let t): return L("不认识目标转速键的类型「\(t)」，没有写入。")
        case .noControlKey: return L("这台 Mac 的 SMC 没有风扇模式键，无法手动控制。")
        }
    }
}

/// 根据当前键值决定要写什么。真正的写入（以及 Apple 芯片上的解锁等待）由 runvitra-fan 执行。
public struct FanWritePlan: Equatable, Sendable {
    /// 这台 Mac 有 `Ftst` 键（M1–M4）：直接写模式键被拒绝时，先写 `Ftst = 1`，
    /// 等系统（thermalmonitord）交出风扇控制后再重试。较新的机型可以直接写模式键。
    public var unlock: Bool
    /// 模式键（`F<n>Md`）或强制位图（`FS! `）的写入，按顺序执行。
    public var modeWrites: [SMCWrite]
    /// 目标转速写入。
    public var targetWrites: [SMCWrite]
    /// 恢复自动后可以重新上锁（`Ftst = 0`）。
    public var relock: Bool
    /// 实际使用的转速（限制在范围内之后）。
    public var appliedRPM: [Int: Int]

    public static func make(_ command: FanCommand, read: FanReader.KeyRead) -> Result<FanWritePlan, FanPlanError> {
        let fans = FanReader.fans(read)
        let hasUnlockKey = read("Ftst") != nil
        let forcedMask = FanReader.value("FS! ", read).flatMap { UInt16(exactly: $0) }

        func modeKey(_ i: Int) -> String? { FanReader.modeKey(i, read) }

        switch command {
        case .preset, .curve:
            // Multi-fan requests must be expanded and replanned before each write (shared FS! mask).
            return .failure(.noControlKey)
        case .status:
            return .success(FanWritePlan(unlock: false, modeWrites: [], targetWrites: [], relock: false, appliedRPM: [:]))

        case .automatic(let only):
            let indices = 0..<FanReader.fanCount(read)
            let targets = only.map { [$0] } ?? Array(indices)
            for i in targets where !indices.contains(i) { return .failure(.noSuchFan(i)) }
            var writes: [SMCWrite] = []
            var maskTargets: [Int] = []
            for i in targets {
                if let key = modeKey(i) { writes.append(SMCWrite(key, [0])) }
                else { maskTargets.append(i) }
            }
            if !maskTargets.isEmpty {
                guard var mask = forcedMask else { return .failure(.noControlKey) }
                for i in maskTargets { mask &= ~(1 << UInt16(i)) }
                writes.append(SMCWrite("FS! ", SMCValue.encodeUInt16(mask)))
            }
            guard !writes.isEmpty else { return .failure(.noControlKey) }
            // 其余风扇也都是自动时才重新上锁。
            let allFansReleased = only == nil || indices.allSatisfy { index in
                targets.contains(index) || fans.contains { $0.index == index && $0.mode == .automatic }
            }
            return .success(FanWritePlan(unlock: false, modeWrites: writes, targetWrites: [], relock: hasUnlockKey && allFansReleased, appliedRPM: [:]))

        case .fixed(let i, _), .maximum(let i):
            guard let fan = fans.first(where: { $0.index == i }) else { return .failure(.noSuchFan(i)) }
            guard let range = fan.adjustableRange, let maxRPM = fan.maximumRPM else { return .failure(.noRange(i)) }
            let wanted: Int
            if case .fixed(_, let rpm) = command { wanted = rpm } else { wanted = Int(maxRPM.rounded(.down)) }
            let lowest = Int((fan.minimumRPM ?? Double(range.lowerBound)).rounded(.up))
            let rpm = min(Int(maxRPM.rounded(.down)), max(lowest, wanted))
            guard let target = read("F\(i)Tg") else { return .failure(.noRange(i)) }
            guard let bytes = SMCValue.encodeRPM(rpm, type: target.type) else { return .failure(.unsupportedTargetType(target.type)) }
            var modeWrites: [SMCWrite] = []
            if let key = modeKey(i) {
                modeWrites.append(SMCWrite(key, [1]))
            } else if let mask = forcedMask {
                modeWrites.append(SMCWrite("FS! ", SMCValue.encodeUInt16(mask | (1 << UInt16(i)))))
            } else {
                return .failure(.noControlKey)
            }
            return .success(FanWritePlan(
                unlock: hasUnlockKey && modeKey(i) != nil,
                modeWrites: modeWrites,
                targetWrites: [SMCWrite("F\(i)Tg", bytes)],
                relock: false,
                appliedRPM: [i: rpm]
            ))
        }
    }

    /// Attempts every fan before releasing the controller and verifies the resulting modes.
    public func restoreAutomatic(read: FanReader.KeyRead, write: (SMCWrite) -> Int32,
                                 wait: (TimeInterval) -> Void = Thread.sleep(forTimeInterval:)) -> [String] {
        func confirmed(_ change: SMCWrite) -> Bool {
            guard let raw = read(change.key)?.bytes else { return false }
            if change.key == "FS! " { return raw == change.bytes }
            return raw == [0] || raw == [3]
        }

        for change in modeWrites where !confirmed(change) { _ = write(change) }
        var failed: [String] = []
        if relock && read("Ftst")?.bytes != [0] {
            let release = SMCWrite("Ftst", [0])
            for _ in 0..<10 {
                _ = write(release)
                if read(release.key)?.bytes == release.bytes { break }
                wait(0.1)
            }
            if read(release.key)?.bytes != release.bytes { failed.append(release.key) }
        }

        var pending = modeWrites.filter { !confirmed($0) }
        for _ in 0..<10 {
            guard !pending.isEmpty else { break }
            wait(0.1)
            pending = pending.filter { !confirmed($0) }
            for change in pending { _ = write(change) }
            pending = pending.filter { !confirmed($0) }
        }
        return failed + pending.map { $0.key }
    }
}

/// runvitra-fan 的输出（JSON，一行）。
public struct FanHelperReport: Codable, Sendable, Equatable {
    public var ok: Bool
    public var message: String
    public var snapshot: ThermalSnapshot?

    public init(ok: Bool, message: String, snapshot: ThermalSnapshot?) {
        self.ok = ok
        self.message = message
        self.snapshot = snapshot
    }

    /// 退出码：0 成功；64 参数错误；69 没有 SMC；77 需要 root；70 写入失败。
    public enum ExitCode: Int32 {
        case ok = 0
        case usage = 64
        case unavailable = 69
        case software = 70
        case notRoot = 77
    }
}

/// runvitra-fan 的完整命令行：命令本身，加上可选的 `--output <路径>` 与 `--owner <uid>`。
public struct FanHelperArguments: Equatable, Sendable {
    public var command: FanCommand
    public var output: String?
    public var owner: UInt32?
    /// 消息语言（`en` / `zh-Hans`），由 Runvitra 传入。
    public var language: String?

    public init(command: FanCommand, output: String? = nil, owner: UInt32? = nil, language: String? = nil) {
        self.command = command
        self.output = output
        self.owner = owner
        self.language = language
    }

    public static func parse(_ args: [String]) -> FanHelperArguments? {
        var rest: [String] = []
        var output: String?
        var owner: UInt32?
        var language: String?
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--output":
                guard i + 1 < args.count, args[i + 1].hasPrefix("/"), output == nil else { return nil }
                output = args[i + 1]
                i += 2
            case "--owner":
                guard i + 1 < args.count, let uid = UInt32(args[i + 1]), owner == nil else { return nil }
                owner = uid
                i += 2
            case "--lang":
                guard i + 1 < args.count, ["en", "zh-Hans"].contains(args[i + 1]), language == nil else { return nil }
                language = args[i + 1]
                i += 2
            default:
                rest.append(args[i])
                i += 1
            }
        }
        guard let command = FanCommand.parse(rest) else { return nil }
        return FanHelperArguments(command: command, output: output, owner: owner, language: language)
    }
}
