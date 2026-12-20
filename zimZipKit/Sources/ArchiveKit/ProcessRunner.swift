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

/// Result of a streamed subprocess run.
public struct StreamingProcessResult: Sendable {
    public let result: ProcessResult
    /// True when `shouldCancel` tripped and the child was terminated.
    public let cancelledByCaller: Bool

    public init(result: ProcessResult, cancelledByCaller: Bool) {
        self.result = result
        self.cancelledByCaller = cancelledByCaller
    }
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
            startDetachedThread {
                handle.write(standardInput)
                handle.closeFile()
            }
        }

        // Drain both pipes concurrently to avoid deadlock on large outputs.
        let outBox = DataBox()
        let errBox = DataBox()
        let drainGroup = DispatchGroup()
        drainGroup.enter()
        startDetachedThread {
            outBox.data = stdout.fileHandleForReading.readDataToEndOfFile()
            drainGroup.leave()
        }
        drainGroup.enter()
        startDetachedThread {
            errBox.data = stderr.fileHandleForReading.readDataToEndOfFile()
            drainGroup.leave()
        }

        // Timeout watchdog: terminate the child when the budget expires.
        // Runs on a dedicated serial queue — global-queue timers starve when
        // the cooperative pool saturates (see `startDetachedThread`).
        let fired = Flag()
        let watchdog = DispatchWorkItem {
            if process.isRunning {
                fired.value = true
                process.terminate()
            }
        }
        let watchdogQueue = DispatchQueue(label: "zitz.processrunner.watchdog")
        watchdogQueue.asyncAfter(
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

    /// Run `executable` while streaming its output line-by-line to
    /// `onText`, checking `shouldCancel` between lines.
    ///
    /// Lines are split on `\n` *and* `\r` (tools use `\r` for in-place
    /// progress redraws). `onText` is invoked on the calling thread. When
    /// `shouldCancel` returns true the child is terminated and the result
    /// carries `cancelledByCaller = true` instead of throwing.
    ///
    /// A non-zero exit is still not an error — inspect the returned
    /// `ProcessResult`.
    /// When `streamStderr` is true, stderr lines are also split and passed
    /// to `onText` (interleaved with stdout lines) — `tar -v`, for example,
    /// reports extracted entries on stderr while stdout stays empty.
    public func runStreaming(executable: String,
                             arguments: [String] = [],
                             currentDirectory: String? = nil,
                             timeout: Duration = .seconds(3600),
                             streamStderr: Bool = false,
                             onText: @escaping (String) -> Void,
                             shouldCancel: () -> Bool) throws -> StreamingProcessResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let currentDirectory {
            process.currentDirectoryURL = URL(fileURLWithPath: currentDirectory)
        }

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        do {
            try process.run()
        } catch {
            throw ProcessRunnerError.launchFailed(executable,
                                                  underlying: error.localizedDescription)
        }

        let start = ContinuousClock.now
        var outData = Data()
        var buffer = Data()
        var cancelled = false

        let fired = Flag()
        let watchdog = DispatchWorkItem {
            if process.isRunning {
                fired.value = true
                process.terminate()
            }
        }
        let watchdogQueue = DispatchQueue(label: "zitz.processrunner.watchdog")
        watchdogQueue.asyncAfter(
            deadline: .now() + .nanoseconds(timeoutNanoseconds(timeout)),
            execute: watchdog)

        // Drain stderr concurrently so it can never fill and deadlock.
        // When streaming stderr lines, serialize `onText` with the stdout
        // loop (via the sink's lock) so callbacks never run concurrently.
        let textSink = TextSink(onText)
        let errBox = DataBox()
        let errGroup = DispatchGroup()
        errGroup.enter()
        startDetachedThread {
            if streamStderr {
                var buffer = Data()
                while true {
                    let chunk = stderr.fileHandleForReading.availableData
                    if chunk.isEmpty { break }
                    errBox.data.append(chunk)
                    buffer.append(chunk)
                    while true {
                        let lf = buffer.firstIndex(of: 0x0A)
                        let cr = buffer.firstIndex(of: 0x0D)
                        let newline: Data.Index?
                        switch (lf, cr) {
                        case let (l?, r?): newline = min(l, r)
                        case let (l?, nil): newline = l
                        case let (nil, r?): newline = r
                        case (nil, nil): newline = nil
                        }
                        guard let newline else { break }
                        let line = buffer.subdata(in: buffer.startIndex..<newline)
                        buffer.removeSubrange(buffer.startIndex...newline)
                        let text = String(decoding: line, as: UTF8.self)
                            .trimmingCharacters(in: .whitespaces)
                        if !text.isEmpty {
                            textSink.emit(text)
                        }
                    }
                }
                if !buffer.isEmpty {
                    let text = String(decoding: buffer, as: UTF8.self)
                        .trimmingCharacters(in: .whitespaces)
                    if !text.isEmpty {
                        textSink.emit(text)
                    }
                }
            } else {
                errBox.data = stderr.fileHandleForReading.readDataToEndOfFile()
            }
            errGroup.leave()
        }

        let reader = stdout.fileHandleForReading
        while true {
            let chunk = reader.availableData
            if chunk.isEmpty { break }
            outData.append(chunk)
            buffer.append(chunk)
            // NB: Data.firstRange(of:) is unreliable after removeSubrange on
            // this toolchain (stale inline indices trap); scan bytes directly.
            while true {
                let lf = buffer.firstIndex(of: 0x0A)
                let cr = buffer.firstIndex(of: 0x0D)
                let newline: Data.Index?
                switch (lf, cr) {
                case let (l?, r?): newline = min(l, r)
                case let (l?, nil): newline = l
                case let (nil, r?): newline = r
                case (nil, nil): newline = nil
                }
                guard let newline else { break }
                let line = buffer.subdata(in: buffer.startIndex..<newline)
                buffer.removeSubrange(buffer.startIndex...newline)
                let text = String(decoding: line, as: UTF8.self)
                    .trimmingCharacters(in: .whitespaces)
                if !text.isEmpty {
                    textSink.emit(text)
                }
            }
            if shouldCancel(), process.isRunning {
                cancelled = true
                process.terminate()
                break
            }
            if fired.value { break }
        }
        watchdog.cancel()

        // terminationStatus traps unless the child has been reaped.
        if process.isRunning {
            process.terminate()
        }
        process.waitUntilExit()

        // Flush any trailing partial line.
        if !buffer.isEmpty {
            let text = String(decoding: buffer, as: UTF8.self)
                .trimmingCharacters(in: .whitespaces)
            if !text.isEmpty {
                textSink.emit(text)
            }
        }

        _ = errGroup.wait(timeout: .now() + .seconds(10))

        if fired.value && !cancelled {
            return StreamingProcessResult(
                result: ProcessResult(executable: executable,
                                      arguments: arguments,
                                      exitCode: process.terminationStatus,
                                      standardOutput: outData,
                                      standardError: errBox.data,
                                      duration: ContinuousClock.now - start),
                cancelledByCaller: false)
        }

        return StreamingProcessResult(
            result: ProcessResult(executable: executable,
                                  arguments: arguments,
                                  exitCode: process.terminationStatus,
                                  standardOutput: outData,
                                  standardError: errBox.data,
                                  duration: ContinuousClock.now - start),
            cancelledByCaller: cancelled)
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

/// Start work on a dedicated detached thread.
///
/// Pipe drains must never run on `DispatchQueue.global()`: when the Swift
/// concurrency cooperative pool saturates (every thread blocked in
/// `waitUntilExit`/`dispatch_group_wait`), libdispatch workqueue threads
/// get starved and global-queue blocks stall for seconds — deadlocking
/// the very waits they are supposed to unblock.
private func startDetachedThread(_ body: @escaping @Sendable () -> Void) {
    let thread = Thread(block: body)
    thread.start()
}

/// Thread-safe box for captured pipe data.
/// Serializes line callbacks between the stdout loop and the detached
/// stderr reader so `onText` is never invoked concurrently.
private final class TextSink: @unchecked Sendable {
    private let lock = NSLock()
    private let callback: (String) -> Void

    init(_ callback: @escaping (String) -> Void) {
        self.callback = callback
    }

    func emit(_ text: String) {
        lock.lock()
        callback(text)
        lock.unlock()
    }
}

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