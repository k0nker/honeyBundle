import Testing
import Foundation
@testable import ArchiveKit

struct ExtractErrorPasswordTests {
    @Test func detectsPasswordRelatedFailures() {
        // 7zz prompts on stdout when no password is supplied.
        let prompt = ExtractError.toolFailed(tool: "7zz", exitCode: 255,
                                             message: "Enter password:")
        #expect(prompt.isPasswordRelated)

        // Wrong password on a plain encrypted 7z.
        let wrong = ExtractError.toolFailed(
            tool: "7zz", exitCode: 2,
            message: "ERROR: Data Error in encrypted file. Wrong password? : f.txt")
        #expect(wrong.isPasswordRelated)

        // Wrong password on a header-encrypted 7z.
        let headers = ExtractError.toolFailed(tool: "7zz", exitCode: 2,
                                              message: "ERRORS:\nHeaders Error")
        #expect(headers.isPasswordRelated)

        // Unrelated failures are not password-related.
        let missing = ExtractError.toolFailed(tool: "tar", exitCode: 2,
                                              message: "tar: missing file")
        #expect(!missing.isPasswordRelated)
        #expect(!ExtractError.cancelled.isPasswordRelated)
    }
}

struct SubfolderNameTests {
    @Test func stripsAllArchiveExtensions() {
        #expect(ArchiveFormat.subfolderName(forPath: "bundle.tar.gz") == "bundle")
        #expect(ArchiveFormat.subfolderName(forPath: "/tmp/a/archive.7z") == "archive")
        #expect(ArchiveFormat.subfolderName(forPath: "notes.txt.gz") == "notes.txt")
        #expect(ArchiveFormat.subfolderName(forPath: "thing.tbz2") == "thing")
        #expect(ArchiveFormat.subfolderName(forPath: "weird") == "weird")
    }

    @Test func stripsTrailingAppFromFolderName() {
        // A folder named `Foo.app` would masquerade as an app bundle.
        #expect(ArchiveFormat.subfolderName(forPath: "Foo.app.tar.bz2") == "Foo")
        #expect(ArchiveFormat.subfolderName(forPath: "/tmp/Bar.app.zip") == "Bar")
        #expect(ArchiveFormat.subfolderName(forPath: "Baz.APP.tar.gz") == "Baz")
        // ".app" in the middle of the file name is untouched.
        #expect(ArchiveFormat.subfolderName(forPath: "/tmp/Foo.app/Contents.zip") == "Contents")
        // A name that is only ".app" has nothing to strip.
        #expect(ArchiveFormat.subfolderName(forPath: ".app.tar.gz") == ".app")
    }
}

struct StreamingRunnerTests {
    private let runner = ProcessRunner()

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var _value = 0
        var value: Int {
            get { lock.withLock { _value } }
        }
        func bump() { lock.withLock { _value += 1 } }
    }

    private final class LineLog: @unchecked Sendable {
        private let lock = NSLock()
        private var _lines: [String] = []
        var lines: [String] { lock.withLock { _lines } }
        func append(_ line: String) { lock.withLock { _lines.append(line) } }
    }

    @Test func deliversLinesSplitOnNewlineAndCR() throws {
        let log = LineLog()
        let result = try runner.runStreaming(
            executable: "/bin/sh",
            arguments: ["-c", "printf 'one\\ntwo\\rthree\\n'"],
            onText: { log.append($0) },
            shouldCancel: { false })
        #expect(result.result.exitCode == 0)
        #expect(log.lines == ["one", "two", "three"])
    }

    @Test func cancelTerminatesAndReportsFlag() throws {
        let seen = Counter()
        let result = try runner.runStreaming(
            executable: "/bin/sh",
            arguments: ["-c", "for i in 1 2 3 4 5 6 7 8 9 10; do echo $i; sleep 0.05; done"],
            onText: { _ in seen.bump() },
            shouldCancel: { seen.value >= 2 })
        #expect(result.cancelledByCaller)
        #expect(seen.value < 10)
    }

    @Test func capturesStderrSeparately() throws {
        let result = try runner.runStreaming(
            executable: "/bin/sh",
            arguments: ["-c", "echo out; echo err >&2"],
            onText: { _ in },
            shouldCancel: { false })
        #expect(result.result.outputText.contains("out"))
        #expect(result.result.errorText.contains("err"))
    }
}