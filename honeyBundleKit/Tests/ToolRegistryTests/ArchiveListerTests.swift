import Testing
import Foundation
@testable import ToolRegistry

struct ArchiveListParserTests {

    // MARK: 7z -slt

    static let sevenZipOutput = """
    Listing archive: sample.7z

    Path = sample.7z
    Properties = ....

    ----------------
    Path = readme.txt
    Flags = R...
    Size = 12
    Packed Size = 8
    Modified = 2026-12-18 10:30:00
    Attributes = ....A
    Encrypted = -

    Path = docs/
    Flags = D....
    Size = 0
    Packed Size = 0
    Modified = 2026-12-17 08:00:00
    Attributes = D.......
    Encrypted = -

    Path = docs/notes.md
    Size = 34
    Packed Size = 20
    Modified = 2026-12-16 06:15:30
    Attributes = ....A
    Encrypted = -

    Path = secret.bin
    Size = 100
    Packed Size = 100
    Encrypted = +

    ----------------
    4 files, 0 directories

    """

    @Test func parseSevenZipBasic() {
        let parsed = ArchiveLister.parseSevenZipList(Self.sevenZipOutput)
        #expect(parsed.entries.count == 4)
        #expect(parsed.encryptedHeader == true)

        let readme = parsed.entries.first { $0.path == "readme.txt" }
        #expect(readme != nil)
        #expect(readme?.uncompressedSize == 12)
        #expect(readme?.compressedSize == 8)
        #expect(readme?.isDirectory == false)
        #expect(readme?.isEncrypted == false)
        #expect(readme?.depth == 0)

        let docs = parsed.entries.first { $0.path == "docs/" }
        #expect(docs?.isDirectory == true)

        let notes = parsed.entries.first { $0.path == "docs/notes.md" }
        #expect(notes?.depth == 1)
        #expect(notes?.modified == ArchiveLister.parseSevenZipDate("2026-12-16 06:15:30"))

        let secret = parsed.entries.first { $0.path == "secret.bin" }
        #expect(secret?.isEncrypted == true)

        // Facts fold from the same pass: header + entry `Encrypted = +`.
        #expect(parsed.facts.encrypted == true)
        #expect(parsed.facts.methods.isEmpty)
        #expect(parsed.facts.solid == nil)
        #expect(parsed.facts.compressionLevel == nil)
        #expect(parsed.facts.dictionarySize == nil)
        #expect(parsed.facts.headerEncryption == nil)
    }

    @Test func parseSevenZipFoldsFacts() {
        let output = """
        Listing archive: solid.7z

        Path = solid.7z
        Properties = ....
        Encrypted = +

        ----------------
        Path = a.bin
        Size = 10
        Packed Size = 10
        Method = LZMA2:24
        Block = solid
        Dictionary Size = 8388608
        Encrypted = -
        Header Encryption = +

        Path = b.bin
        Size = 20
        Packed Size = 20
        Method = LZMA2:24
        Solid = +
        Encrypted = -
        """
        let parsed = ArchiveLister.parseSevenZipList(output)
        #expect(parsed.entries.count == 2)
        #expect(parsed.facts.encrypted == true)
        #expect(parsed.facts.methods == ["LZMA2:24"])
        #expect(parsed.facts.compressionLevel == 24)
        #expect(parsed.facts.dictionarySize == 8_388_608)
        #expect(parsed.facts.solid == true)
        #expect(parsed.facts.headerEncryption == true)
    }

    @Test func parseSevenZipDateHandlesFractionalSeconds() {
        let date = ArchiveLister.parseSevenZipDate("2026-12-19 04:28:20.6335220")
        #expect(date != nil)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        #expect(formatter.string(from: date!) == "2026-12-19 04:28:20")
        #expect(ArchiveLister.parseSevenZipDate("not a date") == nil)
        #expect(ArchiveLister.parseSevenZipDate("2026-13-99 25:61:61") == nil)
    }

    @Test func parseSevenZipDateIsUTC() {
        let date = ArchiveLister.parseSevenZipDate("2026-12-18 10:30:00")
        #expect(date != nil)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        #expect(formatter.string(from: date!) == "2026-12-18 10:30:00")
    }

    // MARK: tar tvf

    @Test func parseTarBasic() {
        let now = Date()
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d HH:mm"
        let stamp = formatter.string(from: now) // e.g. "Dec 19 04:00"
        let parts = stamp.split(separator: " ")
        let line = "drwxr-xr-x  0 blake  staff  1024 \(parts[0]) \(parts[1]) \(parts[2]) docs/"
        let fileLine = "-rw-r--r--  1 blake  staff   12 \(parts[0]) \(parts[1]) \(parts[2]) readme.txt"
        let spaced = "-rw-r--r--  1 blake  staff   12 \(parts[0]) \(parts[1]) \(parts[2]) a file with spaces.txt"

        let entries = ArchiveLister.parseTarList(line + "\n" + fileLine + "\n" + spaced)
        #expect(entries.count == 3)
        #expect(entries[0].path == "docs")
        #expect(entries[0].isDirectory == true)
        #expect(entries[0].uncompressedSize == 1024)
        #expect(entries[1].path == "readme.txt")
        #expect(entries[1].isDirectory == false)
        #expect(entries[1].uncompressedSize == 12)
        #expect(entries[2].path == "a file with spaces.txt")
    }

    @Test func parseTarOldFileShowsYear() {
        let line = "-rw-r--r--  1 blake  staff   5 Dec 25  1998 old.txt"
        let entries = ArchiveLister.parseTarList(line)
        #expect(entries.count == 1)
        #expect(entries[0].path == "old.txt")
        #expect(entries[0].modified != nil)
        let year = Calendar(identifier: .gregorian).component(
            .year, from: entries[0].modified!)
        #expect(year == 1998)
    }

    @Test func parseTarSkipsGarbage() {
        #expect(ArchiveLister.parseTarList("not a tar line").isEmpty)
        #expect(ArchiveLister.parseTarList("").isEmpty)
        #expect(ArchiveLister.parseTarList("??? ??? ?? ?? ?? ?? ?? ?? x").isEmpty)
    }

    @Test func parseAAListInfersDirectoriesFromPrefixes() {
        // `aa list -i` prints one line per entry; a bare "sub" line means
        // sub is a directory because "sub/x.txt" is also present.
        let entries = ArchiveLister.parseAAList("a.txt\nsub\nsub/x.txt\n")
        let paths = entries.map(\.path)
        #expect(paths == ["a.txt", "sub", "sub/x.txt"])
        #expect(entries.first { $0.path == "sub" }?.isDirectory == true)
        #expect(entries.first { $0.path == "a.txt" }?.isDirectory == false)
    }

    @Test func parseAASkipsBlanksAndDuplicates() {
        let entries = ArchiveLister.parseAAList("a.txt\n\na.txt\n")
        #expect(entries.map(\.path) == ["a.txt"])
        #expect(ArchiveLister.parseAAList("").isEmpty)
    }

    @Test func parseXorrisoFindParsesQuotedPaths() {
        let entries = ArchiveLister.parseXorrisoFind(
            dirs: "'/'\n'/sub'\n",
            files: "'/alpha.txt'\n'/sub/beta.txt'\n")
        #expect(entries.map(\.path)
                == ["alpha.txt", "sub", "sub/beta.txt"])
        #expect(entries.filter(\.isDirectory).map(\.path) == ["sub"])
    }

    @Test func parseXorrisoFindIgnoresUnquotedAndEmpty() {
        #expect(ArchiveLister.parseXorrisoFind(dirs: "", files: "noise\n'/'\n").isEmpty)
    }
}