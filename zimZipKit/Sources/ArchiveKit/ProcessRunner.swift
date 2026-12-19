import Foundation

/// Result of a completed subprocess run.
public struct ProcessResult: Sendable, Equatable {
    public let executable: String
    public let arguments: [String]
    public let exitCode: Int32
    public let standardOutput: Data
    public let standardError: Data
    public let duration: Duration

    public init(executable: String, arguments: [String], exitCode: Int32,
                standardOutput: Data, standardError: Data, duration: Duration) {
        self.executable = executable
        self.arguments = arguments
        self.exitCode = exitCode
        self.standardOutput = standardOutput
        self.standardError = standardError
        self.duration = duration
    }

    /// stdout decoded as UTF-8, replacing invalid sequences.
    public var outputText: String {
        String(decoding: standardOutput, as: UTF8.self)
    }

    /// stderr decoded as UTF-8, replacing invalid sequences.
    public var errorText: String {
        String(decoding: standardError, as: UTF8.self)
    }

    public var succeeded: Bool { exitCode == 0 }
}

/// Errors raised by `ProcessRunner`.
public enum ProcessRunnerError: Error, Equatable, CustomStringConvertible {
    /// The executable could not be launched (missing, not executable, bad path).
    case launchFailed(String, underlying: String)
    /// The process exceeded its timeout and was terminated.
    case timedOut(timeout: Duration)

    public var description: String {
        switch self {
        case .launchFailed(let path, let underlying):
            return "Failed to launch \(path): \(underlying)"
        case .timedOut(let timeout):
            return "Process timed out after \(timeout.components.seconds)s"
        }
    }
}

/// Safe subprocess execution: argument arrays only (never a shell),
/// output capture, and timeouts.
///
/// All archive/pkg work in zimZip funnels through this type so command
/// construction stays pure and testable.
public struct ProcessRunner: Sendable {

    public init() {}

    /// Run `executable` with `arguments` and wait for completion.
    ///
    /// - Parameters:
    ///   - executable: absolute path to the binary (no PATH lookup, no shell).
    ///   - arguments: argument array; each element is passed through verbatim.
    ///   - currentDirectory: optional working directory for the child.
    ///   - environment: optional environment for the child. When nil,
    ///     the child inherits the parent environment.
    ///   - timeout: wall-clock limit; the process is terminated when exceeded
    ///     and `.timedOut` is thrown after output is drained.
    ///   - standardInput: optional data written to the child's stdin.
    /// - Returns: a `ProcessResult`. A non-zero exit is *not* an error —
    ///   callers decide (see `succeeded`).
    /// - Throws: `ProcessRunnerError.launchFailed` or `.timedOut`.
    public func run(executable: String,
                    arguments: [String] = [],
                    currentDirectory: String? = nil,
                    environment: [String: String]? = nil,
                    timeout: Duration = .seconds(120),
                    standardInput: Data? = nil) throws -> ProcessResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        if let currentDirectory {
            process.currentDirectoryURL = URL(fileURLWithPath: currentDirectory)
        }
        if let environment {
            process.environment = environment
        }

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        if standardInput != nil {
            process.standardInput = Pipe()
        }

        let start = ContinuousClock.now

        do {
            try process.run()
        } catch {
            throw ProcessRunnerError.launchFailed(executable,
                                                  underlying: error.localizedDescription)
        }

        if let standardInput, let inputPipe = process.standardInput as? Pipe {
            let handle = inputPipe.fileHandleForWriting
            DispatchQueue.global().async {
                handle.write(standardInput)
                handle.closeFile()
            }
        }

        // Drain both pipes concurrently to avoid deadlock on large outputs.
        let outBox = DataBox()
        let errBox = DataBox()
        let drainGroup = DispatchGroup()
        drainGroup.enter()
        DispatchQueue.global().async {
            outBox.data = stdout.fileHandleForReading.readDataToEndOfFile()
            drainGroup.leave()
        }
        drainGroup.enter()
        DispatchQueue.global().async {
            errBox.data = stderr.fileHandleForReading.readDataToEndOfFile()
            drainGroup.leave()
        }

        // Timeout watchdog: terminate the child when the budget expires.
        let fired = Flag()
        let watchdog = DispatchWorkItem {
            if process.isRunning {
                fired.value = true
                process.terminate()
            }
        }
        DispatchQueue.global().asyncAfter(
            deadline: .now() + .nanoseconds(timeoutNanoseconds(timeout)),
            execute: watchdog)

        process.waitUntilExit()
        watchdog.cancel()

        // Give the drain tasks a moment to finish reading what was flushed.
        let drainOutcome = drainGroup.wait(timeout: .now() + .seconds(10))

        if fired.value || drainOutcome == .timedOut {
            if process.isRunning { process.terminate() }
            throw ProcessRunnerError.timedOut(timeout: timeout)
        }

        return ProcessResult(executable: executable,
                             arguments: arguments,
                             exitCode: process.terminationStatus,
                             standardOutput: outBox.data,
                             standardError: errBox.data,
                             duration: ContinuousClock.now - start)
    }

    private func timeoutNanoseconds(_ duration: Duration) -> Int {
        let c = duration.components
        let whole = c.seconds &* 1_000_000_000
        let fraction = c.attoseconds / 1_000_000_000
        let total = whole &+ fraction
        // Clamp to a range representable by DispatchTimeInterval.
        return total > 0 ? Int(min(total, Int64(Int32.max))) : 0
    }
}

/// Thread-safe box for captured pipe data.
private final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _data = Data()
    var data: Data {
        get { lock.withLock { _data } }
        set { lock.withLock { _data = newValue } }
    }
}

/// Thread-safe boolean flag.
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var _value = false
    var value: Bool {
        get { lock.withLock { _value } }
        set { lock.withLock { _value = newValue } }
    }
}