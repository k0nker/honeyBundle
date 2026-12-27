import Testing
import Foundation
@testable import ToolRegistry

/// Tests for the bundled-binary extraction progress parsing.
struct UnarTests {

    // MARK: - Progress parsing

    @Test func observeCpioLines() {
        var done = 0
        var current: String?
        var percent: Double?

        ExtractEngine.observe(line: "a.txt",
                              family: .cpio,
                              filesDone: &done,
                              currentFile: &current,
                              percent: &percent)
        #expect(done == 1)
        #expect(current == "a.txt")

        ExtractEngine.observe(line: "dir/",
                              family: .cpio,
                              filesDone: &done,
                              currentFile: &current,
                              percent: &percent)
        #expect(done == 1) // directory lines do not count
        #expect(current == "dir/")

        // Empty lines must not advance the counter.
        ExtractEngine.observe(line: "",
                              family: .cpio,
                              filesDone: &done,
                              currentFile: &current,
                              percent: &percent)
        #expect(done == 1)
    }
}