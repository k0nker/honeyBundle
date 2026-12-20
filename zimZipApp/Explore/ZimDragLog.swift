import Foundation

/// Temporary drag-debug logger: appends one line per call to a fixed file so
/// drag lifecycle events survive stdout buffering quirks. Removed once the
/// drag bug is diagnosed.
enum ZimDragLog {
    static func write(_ message: String) {
        let line = "\(Date().formatted(date: .omitted, time: .standard)) \(message)\n"
        let url = URL(fileURLWithPath: "/tmp/zimzip-drag.log")
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }
}