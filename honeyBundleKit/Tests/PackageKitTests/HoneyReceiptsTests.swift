import Testing
import Foundation
@testable import PackageKit

/// WP6 — receipt reading.
@Suite("HoneyReceipts — WP6")
struct HoneyReceiptsTests {

    func makeReceiptsDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("honeyreceipts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir,
                                                withIntermediateDirectories: true)
        return dir
    }

    func writeReceipt(_ identifier: String, version: String,
                      installDate: Date, in dir: URL) throws {
        let plist: [String: Any] = [
            "PackageIdentifier": identifier,
            "PackageVersion": version,
            "InstallDate": installDate,
            "InstallPrefixPath": "",
            "PackageFileName": "fixture.pkg",
            "InstallProcessName": "Installer",
        ]
        let data = try PropertyListSerialization.data(
            fromPropertyList: plist, format: .binary, options: 0)
        try data.write(to: dir.appendingPathComponent(identifier + ".plist"))
    }

    @Test("receipt plist parses identifier, version, and install date")
    func readReceipt() throws {
        let dir = try makeReceiptsDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let installDate = Date(timeIntervalSince1970: 1_787_387_151)
        try writeReceipt("com.example.fixture", version: "2.0",
                          installDate: installDate, in: dir)

        let receipt = HoneyReceipts.readReceipt(
            identifier: "com.example.fixture", from: dir)
        #expect(receipt?.identifier == "com.example.fixture")
        #expect(receipt?.version == "2.0")
        #expect(receipt?.installDate == installDate)
        #expect(receipt?.installPrefix == "")
    }

    @Test("missing receipt returns nil; refresh preserves request order")
    func refreshOrder() throws {
        let dir = try makeReceiptsDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try writeReceipt("com.example.a", version: "1.0",
                         installDate: date, in: dir)
        try writeReceipt("com.example.b", version: "3.0",
                         installDate: date, in: dir)

        #expect(HoneyReceipts.readReceipt(identifier: "com.example.missing",
                                           from: dir) == nil)
        let found = HoneyReceipts.refresh(
            identifiers: ["com.example.b", "com.example.missing",
                          "com.example.a"], from: dir)
        #expect(found.map(\.identifier) == ["com.example.b", "com.example.a"])
    }
}
