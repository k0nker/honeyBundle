import Testing
import Foundation
@testable import ArchiveKit

struct ProcessRunnerTests {

    private let runner = ProcessRunner()

    @Test func capturesStdout() async throws {
        let result = try runner.run(executable: "/bin/echo", arguments: ["hello"])
        #expect(result.succeeded)
        #expect(result.exitCode == 0)
        #expect(result.outputText.trimmed == "hello")
    }

    @Test func capturesStderrSeparately() async throws {
        let result = try runner.run(
            executable: "/bin/sh",
            arguments: ["-c", "echo out; echo err >&2"])
        #expect(result.succeeded)
        #expect(result.outputText.trimmed == "out")
        #expect(result.errorText.trimmed == "err")
    }

    @Test func nonzeroExitIsReportedNotThrown() throws {
        let result = try runner.run(executable: "/bin/sh",
                                    arguments: ["-c", "exit 3"])
        #expect(!result.succeeded)
        #expect(result.exitCode == 3)
    }

    @Test func missingBinaryThrowsLaunchFailed() {
        #expect(throws: ProcessRunnerError.self) {
            try runner.run(executable: "/nonexistent/path/to/binary",
                           arguments: [],
                           timeout: .seconds(5))
        }
    }

    @Test func timeoutTerminatesAndThrows() {
        #expect(throws: ProcessRunnerError.self) {
            try runner.run(executable: "/bin/sleep",
                           arguments: ["30"],
                           timeout: .milliseconds(200))
        }
    }

    @Test func respectsCurrentDirectory() throws {
        // Use /usr (not a symlink) to avoid /tmp → /private/tmp resolution noise.
        let result = try runner.run(executable: "/bin/pwd",
                                    currentDirectory: "/usr")
        #expect(result.outputText.trimmed == "/usr")
    }

    @Test func passesEnvironmentOverride() throws {
        let result = try runner.run(
            executable: "/bin/sh",
            arguments: ["-c", "echo $HONEYBUNDLE_TEST"],
            environment: ["PATH": "/usr/bin:/bin", "HONEYBUNDLE_TEST": "honeybundle-was-here"])
        #expect(result.outputText.trimmed == "honeybundle-was-here")
    }

    @Test func handlesLargeOutputWithoutDeadlock() throws {
        // 200 KB across both pipes; exceeds typical pipe buffers (64 KB).
        let result = try runner.run(
            executable: "/bin/sh",
            arguments: ["-c",
                        "i=0; while [ $i -lt 2000 ]; do echo 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'; i=$((i+1)); done; echo done-bad >&2; exit 7"],
            timeout: .seconds(30))
        #expect(result.exitCode == 7)
        #expect(result.standardOutput.count > 80_000)
        #expect(result.errorText.trimmed == "done-bad")
    }
}

private extension String {
    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}