import Foundation
import RunvitraCore

/// 在后台队列上读取 SMC 的风扇与温度。读取不需要管理员权限。
/// 温度传感器键在第一次读取时枚举一次（键很多），之后只读这些键。
public final class ThermalMonitor: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.runvitra.thermal", qos: .utility)
    private var client: SMCClient?
    private var opened = false
    private var temperatureKeys: [String] = []

    public init() {}

    public func read(_ completion: @escaping @Sendable (ThermalSnapshot) -> Void) {
        queue.async { [self] in
            completion(readSynchronously())
        }
    }

    private func readSynchronously() -> ThermalSnapshot {
        if !opened {
            opened = true
            client = SMCClient()
            temperatureKeys = client?.temperatureKeys() ?? []
        }
        guard let client else { return .unavailable }
        return client.snapshot(temperatureKeys: temperatureKeys)
    }

    /// 随应用打包的 runvitra-fan（与主程序在同一目录）。
    public static var helperPath: String? {
        guard let dir = Bundle.main.executableURL?.deletingLastPathComponent() else { return nil }
        let path = dir.appendingPathComponent("runvitra-fan").path
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }
}
