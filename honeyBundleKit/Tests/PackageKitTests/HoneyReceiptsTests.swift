import Testing
import Foundation
@testable import PackageKit
import ArchiveKit

/// WP6 — receipt reading via `pkgutil --pkg-info-plist`.
@Suite("HoneyReceipts — WP6")
struct HoneyReceiptsTests {

    /// Serves canned `pkgutil --pkg-info-plist` output keyed by
    /// identifier (mirrors the real key set: pkgid, pkg-version,
    /// install-time as epoch, install-location).
    struct FakePkgutil: ProcessRunning {
        let receipts: [String: (version: String, installTime: Double)]

        func run(executable: String, arguments: [String],
                 currentDirectory: String? = nil,
                 environment: [String: String]? = nil,
                 timeout: Duration? = nil, standardInput: Data? = nil,
                 shouldCancel: @escaping @Sendable () -> Bool = { false })
            throws -> ProcessResult {
            guard arguments.first == "--pkg-info-plist",
                  let id = arguments.last,
                  let entry = receipts[id] else {
                return ProcessResult(executable: executable,
                                     arguments: arguments, exitCode: 1,
                                     standardOutput: Data(),
                                     standardError: Data(),
                                     duration: .zero)
            }
            let plist: [String: Any] = [
                "pkgid": id,
                "pkg-version": entry.version,
                "install-time": NSNumber(value: entry.installTime),
                "install-location": "",
            ]
            let data = try PropertyListSerialization.data(
                fromPropertyList: plist, format: .xml, options: 0)
            return ProcessResult(executable: executable,
                                 arguments: arguments, exitCode: 0,
                                 standardOutput: data,
                                 standardError: Data(),
                                 duration: .zero)
        }
    }

    @Test("pkg-info-plist parses identifier, version, install time, prefix")
    func readReceipt() {
        let runner = FakePkgutil(receipts: [
            "com.example.fixture": ("2.0", 1_787_387_151),
        ])
        let receipt = HoneyReceipts.readReceipt(
            identifier: "com.example.fixture", runner: runner)
        #expect(receipt?.identifier == "com.example.fixture")
        #expect(receipt?.version == "2.0")
        #expect(receipt?.installDate == Date(timeIntervalSince1970: 1_787_387_151))
        #expect(receipt?.installPrefix == "")
    }

    @Test("missing receipt returns nil; refresh preserves request order")
    func refreshOrder() {
        let runner = FakePkgutil(receipts: [
            "com.example.a": ("1.0", 1_700_000_000),
            "com.example.b": ("3.0", 1_700_000_000),
        ])
        #expect(HoneyReceipts.readReceipt(identifier: "com.example.missing",
                                           runner: runner) == nil)
        let found = HoneyReceipts.refresh(
            identifiers: ["com.example.b", "com.example.missing",
                          "com.example.a"], runner: runner)
        #expect(found.map(\.identifier) == ["com.example.b", "com.example.a"])
    }

    @Test("pkg-info-plist argv names the identifier")
    func pkgInfoPlistArgs() {
        #expect(HoneyReceipts.pkgInfoPlistArguments(identifier: "com.example.a")
                == ["--pkg-info-plist", "com.example.a"])
    }
}
