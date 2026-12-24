import Testing
import Foundation
@testable import ToolRegistry

/// Tests for the unar/lsar (The Unarchiver) code path used for RAR
/// browsing and extraction.
struct UnarTests {

    // MARK: - lsar listing parse

    @Test func parseLsarListRealShape() {
        let output = """
        archive.tar.xz: XZ format (with LZMA2 compression)
          Flags   Size   Ratio  Mode   Date      Time    Name
        ----------------------------------------
          0. D----           0  -----  ----  2026-12-19 23:07  ./folder/
          1. -R--        1234  60.5%  -rw-  2026-12-19 23:07  ./folder/a b.txt
          2. -R--        4567  55.0%  -rw-  2026-12-19 23:08  ./plain.txt
        """
        let (entries, encrypted) = ArchiveLister.parseLsarList(output)
        #expect(encrypted == false)
        #expect(entries.count == 3)
        #expect(entries[0].path == "./folder")
        #expect(entries[0].isDirectory == true)
        #expect(entries[1].path == "./folder/a b.txt")
        #expect(entries[1].uncompressedSize == 1234)
        #expect(entries[1].isDirectory == false)
        #expect(entries[2].uncompressedSize == 4567)
    }

    @Test func parseLsarListDetectsEncryption() {
        let output = """
        archive.rar: RAR archive data
          0. D----           0  -----  ----  2026-01-02 10:00  ./secret/
          1. -E---        999  10.0%  -rw-  2026-01-02 10:01  ./secret/file.txt
        """
        let (entries, encrypted) = ArchiveLister.parseLsarList(output)
        #expect(encrypted == true)
        #expect(entries.count == 2)
        #expect(entries[1].isEncrypted == true)
    }

    // MARK: - unar arguments

    @Test func unarArgsModes() {
        let base = ["-o", "/tmp/out", "-D"]
        #expect(ExtractEngine.unarArgs(archive: "/tmp/a.rar",
                                       destination: "/tmp/out",
                                       mode: .ask,
                                       password: nil)
                == base + ["/tmp/a.rar"])
        #expect(ExtractEngine.unarArgs(archive: "/tmp/a.rar",
                                       destination: "/tmp/out",
                                       mode: .overwrite,
                                       password: nil)
                == base + ["-f", "/tmp/a.rar"])
        #expect(ExtractEngine.unarArgs(archive: "/tmp/a.rar",
                                       destination: "/tmp/out",
                                       mode: .skip,
                                       password: nil)
                == base + ["-s", "/tmp/a.rar"])
        #expect(ExtractEngine.unarArgs(archive: "/tmp/a.rar",
                                       destination: "/tmp/out",
                                       mode: .rename,
                                       password: nil)
                == base + ["-r", "/tmp/a.rar"])
    }

    @Test func unarArgsPassword() {
        #expect(ExtractEngine.unarArgs(archive: "/tmp/a.rar",
                                       destination: "/tmp/out",
                                       mode: .overwrite,
                                       password: "secret")
                == ["-o", "/tmp/out", "-D", "-f", "-p", "secret", "/tmp/a.rar"])
        // Empty password is ignored.
        #expect(ExtractEngine.unarArgs(archive: "/tmp/a.rar",
                                       destination: "/tmp/out",
                                       mode: .ask,
                                       password: "")
                == ["-o", "/tmp/out", "-D", "/tmp/a.rar"])
    }

    // MARK: - Progress parsing

    @Test func observeUnarLines() {
        var done = 0
        var current: String?
        var percent: Double?

        ExtractEngine.observe(line: "  ./a.txt  (6 B)... OK.",
                              family: .unar,
                              filesDone: &done,
                              currentFile: &current,
                              percent: &percent)
        #expect(done == 1)
        #expect(current == "./a.txt")

        ExtractEngine.observe(line: "  ./dir/  (dir)... OK.",
                              family: .unar,
                              filesDone: &done,
                              currentFile: &current,
                              percent: &percent)
        #expect(done == 2)
        // The trailing slash is part of lsar/unar's directory naming.
        #expect(current == "./dir/")

        // Non-entry lines must not advance the counter.
        ExtractEngine.observe(line: "Testing...",
                              family: .unar,
                              filesDone: &done,
                              currentFile: &current,
                              percent: &percent)
        #expect(done == 2)
    }
}