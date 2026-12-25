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
public enum ProcessRunnerError: Error, Equatable, CustomStringConvertible, LocalizedError {
    /// The executable could not be launched (missing, not executable, bad path).
    case launchFailed(String, underlying: String)
    /// The process exceeded its timeout and was terminated.
    case timedOut(timeout: Duration)
    /// The caller cancelled the run.
    case cancelled

    public var description: String {
        switch self {
        case .launchFailed(let path, let underlying):
            return "Failed to launch \(path): \(underlying)"
        case .timedOut(let timeout):
            return "Process timed out after \(timeout.components.seconds)s"
        case .cancelled:
            return "Process was cancelled"
        }
    }

    public var errorDescription: String? { description }
}

/// Safe subprocess execution: argument arrays only (never a shell),
/// output capture, and timeouts.
///
/// All archive/pkg work in honeyBundle funnels through this type so command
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
    ///     and `.timedOut` is thrown after output is drained. Pass `nil` for
    ///     an unbounded run whose only escape is `shouldCancel`.
    ///   - standardInput: optional data written to the child's stdin.
    ///   - shouldCancel: polled cooperatively; when it returns true the
    ///     child is terminated and `.cancelled` is thrown.
    /// - Returns: a `ProcessResult`. A non-zero exit is *not* an error —
    ///   callers decide (see `succeeded`).
    /// - Throws: `ProcessRunnerError.launchFailed`, `.timedOut`, or `.cancelled`.
    public func run(executable: String,
                    arguments: [String] = [],
                    currentDirectory: String? = nil,
                    environment: [String: String]? = nil,
                    timeout: Duration? = .seconds(120),
                    standardInput: Data? = nil,
                    shouldCancel: @escaping @Sendable () -> Bool = { false }) throws -> ProcessResult {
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
            // Write synchronously: the payload is tiny and the pipe
            // buffer holds it, so a detached write could land after
            // the child already read EOF on its first prompt.
            let handle = inputPipe.fileHandleForWriting
            handle.write(standardInput)
            handle.closeFile()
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

        // Poll loop replaces the old fixed-delay watchdog: it honors a nil
        // (unbounded) timeout and gives `shouldCancel` a chance to stop the
        // child promptly. Termination is SIGTERM with a SIGKILL backstop so
        // a wedged child can never hold the run open.
        let fired = Flag()
        let wasCancelled = Flag()
        let deadline = timeout.map {
            DispatchTime.now() + .nanoseconds(timeoutNanoseconds($0))
        }
        while process.isRunning {
            if shouldCancel() {
                wasCancelled.value = true
                terminateProcess(process)
                break
            }
            if let deadline, DispatchTime.now() >= deadline {
                fired.value = true
                terminateProcess(process)
                break
            }
            Thread.sleep(forTimeInterval: 0.05)
        }

        // Reap the child (returns immediately once terminated above).
        process.waitUntilExit()

        // Give the drain tasks a moment to finish reading what was flushed.
        let drainOutcome = drainGroup.wait(timeout: .now() + .seconds(10))

        if wasCancelled.value {
            if drainOutcome == .timedOut { terminateProcess(process) }
            throw ProcessRunnerError.cancelled
        }
        if fired.value || drainOutcome == .timedOut {
            terminateProcess(process)
            throw ProcessRunnerError.timedOut(timeout: timeout ?? .seconds(0))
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
    ///
    /// Deliberate: stdout is buffered in a single read loop rather than
    /// streamed per-chunk. `-bb3` output volumes are bounded (one line
    /// per stored file), so buffering is cheap and keeps line splitting
    /// and cancellation checks in one place.
    public func runStreaming(executable: String,
                             arguments: [String] = [],
                             currentDirectory: String? = nil,
                             timeout: Duration? = nil,
                             streamStderr: Bool = false,
                             onText: @escaping (String) -> Void,
                             standardInput: Data? = nil,
                             shouldCancel: @escaping @Sendable () -> Bool) throws -> StreamingProcessResult {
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

        if standardInput != nil {
            process.standardInput = Pipe()
        }

        do {
            try process.run()
        } catch {
            throw ProcessRunnerError.launchFailed(executable,
                                                  underlying: error.localizedDescription)
        }

        if let standardInput, let inputPipe = process.standardInput as? Pipe {
            // Write synchronously: the payload is tiny and the pipe
            // buffer holds it, so a detached write could land after
            // the child already read EOF on its first prompt.
            let handle = inputPipe.fileHandleForWriting
            handle.write(standardInput)
            handle.closeFile()
        }

        let start = ContinuousClock.now
        var outData = Data()
        var buffer = Data()
        var cancelled = false

        // Monitor thread: the stdout loop below only wakes when data
        // arrives, so cancellation and the (optional) timeout budget are
        // checked here. Terminating the child closes its pipes, which
        // releases the read loop with EOF.
        let fired = Flag()
        let deadline = timeout.map {
            DispatchTime.now() + .nanoseconds(timeoutNanoseconds($0))
        }
        let callerCancel = Flag()
        let monitorQueue = DispatchQueue(label: "zitz.processrunner.monitor")
        monitorQueue.async {
            while process.isRunning {
                if shouldCancel() {
                    callerCancel.value = true
                    terminateProcess(process)
                    return
                }
                if let deadline, DispatchTime.now() >= deadline {
                    fired.value = true
                    terminateProcess(process)
                    return
                }
                Thread.sleep(forTimeInterval: 0.05)
            }
        }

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
            if callerCancel.value || fired.value { break }
        }

        // terminationStatus traps unless the child has been reaped.
        if process.isRunning || callerCancel.value {
            terminateProcess(process)
        }
        process.waitUntilExit()
        cancelled = cancelled || callerCancel.value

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
        // DispatchTimeInterval.nanoseconds takes a 64-bit Int — no 32-bit
        // clamp here; that cap silently turned every timeout into ~2.1s.
        return total > 0 ? Int(clamping: total) : 0
    }
}

/// Terminate a child process: SIGTERM first, SIGKILL if it ignores it.
private func terminateProcess(_ process: Process) {
    guard process.isRunning else { return }
    process.terminate()
    let grace = DispatchTime.now() + .seconds(5)
    while process.isRunning && DispatchTime.now() < grace {
        Thread.sleep(forTimeInterval: 0.05)
    }
    if process.isRunning {
        kill(process.processIdentifier, SIGKILL)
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