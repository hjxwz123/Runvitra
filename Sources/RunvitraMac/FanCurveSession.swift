import Darwin
import Foundation
import RunvitraCore

/// Only live while a curve is selected. The app never sends arbitrary commands
/// through the pipe. Closing its write end is both cancellation and a crash guard.
@MainActor
public final class FanCurveSession {
    private let process = Process()
    private let input = Pipe()
    private var closed = false

    public init() {}

    public func start(settings: [FanSetting], language: String,
                      ready: @escaping @MainActor @Sendable () -> Void,
                      completed: @escaping @MainActor @Sendable (FanHelperReport?) -> Void) throws {
        guard !closed, FanHelperInstallation.state(bundledHelper: ThermalMonitor.helperPath) == .ready else {
            throw CocoaError(.fileReadNoPermission)
        }
        let fd = input.fileHandleForWriting.fileDescriptor
        guard fcntl(fd, F_SETNOSIGPIPE, 1) != -1, fcntl(fd, F_SETFL, O_NONBLOCK) != -1 else {
            throw CocoaError(.fileWriteUnknown)
        }
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: FanHelperInstallation.installedPath)
        process.arguments = FanCommand.curve(settings).arguments + ["--lang", language]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let worker = process
        DispatchQueue.global(qos: .utility).async {
            let stream = output.fileHandleForReading
            var data = Data()
            var acknowledged = false
            while true {
                let chunk = stream.availableData
                guard !chunk.isEmpty else { break }
                data.append(chunk)
                if !acknowledged, data.starts(with: "ready\n".utf8) {
                    acknowledged = true
                    data.removeFirst(6)
                    DispatchQueue.main.async { ready() }
                }
            }
            worker.waitUntilExit()
            let report = try? JSONDecoder().decode(FanHelperReport.self, from: data)
            let verified = worker.terminationStatus == 0 || report?.ok == false ? report : nil
            DispatchQueue.main.async { completed(verified) }
        }
    }

    @discardableResult
    public func pulse() -> Bool {
        guard !closed else { return false }
        var byte: UInt8 = 1
        return Darwin.write(input.fileHandleForWriting.fileDescriptor, &byte, 1) == 1
    }

    public func stop() {
        guard !closed else { return }
        closed = true
        try? input.fileHandleForWriting.close()
    }
}
