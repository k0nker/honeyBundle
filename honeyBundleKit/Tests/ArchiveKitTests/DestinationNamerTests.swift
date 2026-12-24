import Testing
import Foundation
@testable import ArchiveKit

struct DestinationNamerTests {
    private let dir = URL(fileURLWithPath: "/tmp/zitz-namer")

    /// Builds an existence checker from an explicit set of occupied paths.
    private func exists(_ occupied: Set<String>) -> (URL) -> Bool {
        { occupied.contains($0.path) }
    }

    @Test func freeDestinationIsReturnedUnchanged() {
        let url = dir.appendingPathComponent("alpha")
        let result = DestinationNamer.uniqueURL(for: url, exists: exists([]))
        #expect(result == url)
    }

    @Test func existingDestinationGetsCounterTwo() {
        let url = dir.appendingPathComponent("alpha")
        let result = DestinationNamer.uniqueURL(
            for: url, exists: exists([url.path]))
        #expect(result == dir.appendingPathComponent("alpha_2"))
    }

    @Test func counterIncrementsUntilFree() {
        let url = dir.appendingPathComponent("alpha")
        let occupied: Set<String> = [
            url.path,
            url.deletingLastPathComponent().appendingPathComponent("alpha_2").path,
            url.deletingLastPathComponent().appendingPathComponent("alpha_3").path,
        ]
        let result = DestinationNamer.uniqueURL(for: url, exists: exists(occupied))
        #expect(result == dir.appendingPathComponent("alpha_4"))
    }

    @Test func claimedButNotYetOnDiskNamesCountAsOccupied() {
        // Two archives resolving to the same folder name in one batch: the
        // second must not reuse the first pick, even though nothing exists
        // on disk yet — the caller folds prior picks into `exists`.
        let url = dir.appendingPathComponent("alpha")
        var chosen: [URL] = []
        func pick() -> URL {
            let unique = DestinationNamer.uniqueURL(for: url) { candidate in
                chosen.contains(candidate) || false
            }
            chosen.append(unique)
            return unique
        }
        #expect(pick() == url)
        #expect(pick() == dir.appendingPathComponent("alpha_2"))
        #expect(pick() == dir.appendingPathComponent("alpha_3"))
    }
}