import Testing
import Foundation
@testable import SharedSettings

struct QuickActionJobTests {
    @Test func roundTripExtractHere() throws {
        let job = QuickActionJob(
            kind: .extractHere,
            files: [URL(fileURLWithPath: "/tmp/one.zip"),
                    URL(fileURLWithPath: "/tmp/two.7z")],
            transient: true)
        let url = try #require(job.url)
        let parsed = try #require(QuickActionJob.parse(url))
        #expect(parsed.kind == .extractHere)
        #expect(parsed.files == job.files)
        #expect(parsed.transient)
    }

    @Test func roundTripExtractPerSettings() throws {
        let job = QuickActionJob(
            kind: .extractPerSettings,
            files: [URL(fileURLWithPath: "/tmp/one.zip")],
            transient: false)
        let url = try #require(job.url)
        let parsed = try #require(QuickActionJob.parse(url))
        #expect(parsed.kind == .extractPerSettings)
        #expect(parsed.files == job.files)
        #expect(!parsed.transient)
    }

    @Test func roundTripNonTransient() throws {
        let job = QuickActionJob(kind: .addToArchive,
                                 files: [URL(fileURLWithPath: "/tmp/a.tar")],
                                 transient: false)
        let url = try #require(job.url)
        let parsed = try #require(QuickActionJob.parse(url))
        #expect(parsed.kind == .addToArchive)
        #expect(!parsed.transient)
    }

    @Test func pathsWithSpecialCharactersSurvive() throws {
        let job = QuickActionJob(
            kind: .extractTo,
            files: [URL(fileURLWithPath: "/tmp/My Archive #1 (copy).zip")],
            transient: true)
        let url = try #require(job.url)
        let parsed = try #require(QuickActionJob.parse(url))
        #expect(parsed.files.first?.path == "/tmp/My Archive #1 (copy).zip")
    }

    @Test func roundTripOpenArchive() throws {
        let job = QuickActionJob(
            kind: .openArchive,
            files: [URL(fileURLWithPath: "/tmp/my.7z")],
            transient: false)
        let url = try #require(job.url)
        let parsed = try #require(QuickActionJob.parse(url))
        #expect(parsed.kind == .openArchive)
        #expect(parsed.files == job.files)
    }

    @Test func roundTripPackageKinds() throws {
        for kind in [QuickActionKind.inspectPackage, .clonePackage] {
            let job = QuickActionJob(
                kind: kind,
                files: [URL(fileURLWithPath: "/tmp/My Installer.pkg")],
                transient: false)
            let url = try #require(job.url)
            let parsed = try #require(QuickActionJob.parse(url))
            #expect(parsed.kind == kind)
            #expect(parsed.files == job.files)
            #expect(!parsed.transient)
        }
    }

    @Test func rejectsForeignURLs() {
        #expect(QuickActionJob.parse(URL(string: "https://example.com")!) == nil)
        #expect(QuickActionJob.parse(URL(string: "honeybundle-quickaction://bogus")!) == nil)
    }

    @Test func hostMatchingIsCaseInsensitive() throws {
        // URL hosts are case-insensitive (RFC 3986 §3.2.2); a delivered
        // URL may arrive with a lowercased host.
        let url = try #require(
            URL(string: "honeybundle-quickaction://openarchive?file=%2Ftmp%2Fmy.7z"))
        let parsed = try #require(QuickActionJob.parse(url))
        #expect(parsed.kind == .openArchive)
        #expect(parsed.files.first?.path == "/tmp/my.7z")
    }
}