import Foundation
import Darwin

/// Result of running a child subprocess via `SubprocessRunner`.
public struct SubprocessResult: Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public let timedOut: Bool

    public init(exitCode: Int32, stdout: String, stderr: String, timedOut: Bool = false) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
    }
}

/// Shared deadlock-free `Process` + dual-pipe runner with timeout and output byte capping.
public enum SubprocessRunner {
    public static let defaultTimeoutSeconds: TimeInterval = 30
    public static let defaultMaxOutputBytes: Int = 256 * 1024

    private final class OutputBox: @unchecked Sendable {
        private let lock = NSLock()
        private var buffer = Data()

        func append(_ chunk: Data, cap: Int) {
            guard cap > 0 else { return }
            lock.lock()
            let remaining = cap - buffer.count
            if remaining > 0 {
                if chunk.count <= remaining {
                    buffer.append(chunk)
                } else {
                    buffer.append(chunk.prefix(remaining))
                }
            }
            lock.unlock()
        }

        func snapshot() -> Data {
            lock.lock()
            let copy = buffer
            lock.unlock()
            return copy
        }
    }

    /// Runs `executablePath` with `arguments`, concurrently draining both stdout and stderr
    /// up to `maxOutputBytes` per stream and enforcing `timeout`.
    public static func run(
        _ executablePath: String,
        arguments: [String] = [],
        timeout: TimeInterval = defaultTimeoutSeconds,
        maxOutputBytes: Int = defaultMaxOutputBytes,
        environment: [String: String]? = nil
    ) -> SubprocessResult {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executablePath)
        proc.arguments = arguments
        if let environment {
            proc.environment = environment
        }

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        let doneSem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in
            doneSem.signal()
        }

        do {
            try proc.run()
        } catch {
            try? outPipe.fileHandleForReading.close()
            try? outPipe.fileHandleForWriting.close()
            try? errPipe.fileHandleForReading.close()
            try? errPipe.fileHandleForWriting.close()
            return SubprocessResult(exitCode: -1, stdout: "", stderr: error.localizedDescription, timedOut: false)
        }

        try? outPipe.fileHandleForWriting.close()
        try? errPipe.fileHandleForWriting.close()

        let outHandle = outPipe.fileHandleForReading
        let errHandle = errPipe.fileHandleForReading
        let outBox = OutputBox()
        let errBox = OutputBox()
        let cap = max(0, maxOutputBytes)
        let drainGroup = DispatchGroup()

        drainGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            drainHandle(outHandle, into: outBox, cap: cap)
            drainGroup.leave()
        }

        drainGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            drainHandle(errHandle, into: errBox, cap: cap)
            drainGroup.leave()
        }

        let effectiveTimeout = max(0.01, timeout)
        var timedOut = false
        if doneSem.wait(timeout: .now() + effectiveTimeout) == .timedOut {
            timedOut = true
            if proc.isRunning {
                proc.terminate()
                if doneSem.wait(timeout: .now() + 0.5) == .timedOut, proc.isRunning {
                    _ = Darwin.kill(proc.processIdentifier, SIGKILL)
                    _ = doneSem.wait(timeout: .now() + 0.5)
                }
            }
        }

        _ = drainGroup.wait(timeout: .now() + 2.0)

        let outData = outBox.snapshot()
        let errData = errBox.snapshot()
        let exitCode: Int32 = timedOut ? -1 : proc.terminationStatus

        return SubprocessResult(
            exitCode: exitCode,
            stdout: String(decoding: outData, as: UTF8.self),
            stderr: String(decoding: errData, as: UTF8.self),
            timedOut: timedOut
        )
    }

    private static func drainHandle(_ handle: FileHandle, into box: OutputBox, cap: Int) {
        defer { try? handle.close() }
        while autoreleasepool(invoking: {
            let chunk: Data
            do {
                chunk = try handle.read(upToCount: 16_384) ?? Data()
            } catch {
                return false
            }
            if chunk.isEmpty {
                return false
            }
            box.append(chunk, cap: cap)
            return true
        }) {}
    }
}
