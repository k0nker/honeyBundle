import Foundation
import SwiftUI

// MARK: - Recent items (welcome window right column)

/// The kind of document a recent item points at — drives the row icon and
/// which window reopens it.
enum RecentItemKind: String, Codable, CaseIterable, Sendable {
    case archive
    case honeypkg
    case pkg

    var filterLabel: String {
        switch self {
        case .archive: return "Archive"
        case .honeypkg: return "honeyPkg"
        case .pkg: return ".pkg"
        }
    }
}

/// One recently opened document. Identity is the resolved file path so
/// re-opening the same file just moves it to the top.
struct RecentItem: Codable, Identifiable, Hashable, Sendable {
    var id: String { path }
    let path: String
    let kind: RecentItemKind
    let openedAt: Date

    var url: URL { URL(fileURLWithPath: path) }
    var name: String { url.lastPathComponent }
    /// Parent directory shown under the file name in the row.
    var parentDirectory: String {
        url.deletingLastPathComponent().path
    }

    static func item(for url: URL, kind: RecentItemKind) -> RecentItem {
        RecentItem(
            path: url.resolvingSymlinksInPath().standardizedFileURL.path,
            kind: kind,
            openedAt: Date())
    }
}

/// UserDefaults-backed history of opened documents, surfaced as the
/// welcome window's Recent Items column. Capped so the store never grows
/// without bound; entries whose file has disappeared are dropped when the
/// list is read.
@MainActor
final class RecentItemsStore: ObservableObject {
    static let shared = RecentItemsStore()

    /// Maximum number of entries kept.
    static let limit = 30

    @Published private(set) var items: [RecentItem] = []

    private static let defaultsKey = "welcome.recentItems"

    private init() {
        load()
    }

    // MARK: Reading

    /// Items surviving the given kind filter (All passes everything),
    /// newest first, with vanished files already pruned.
    func filtered(by kind: RecentItemKind?) -> [RecentItem] {
        guard let kind else { return items }
        return items.filter { $0.kind == kind }
    }

    // MARK: Mutating

    /// Records an open: moves an existing entry for the path to the top,
    /// otherwise prepends it, then trims to the cap.
    func record(_ url: URL, kind: RecentItemKind) {
        let item = RecentItem.item(for: url, kind: kind)
        items.removeAll { $0.id == item.id }
        items.insert(item, at: 0)
        if items.count > Self.limit {
            items = Array(items.prefix(Self.limit))
        }
        save()
    }

    func clear() {
        items = []
        save()
    }

    // MARK: Persistence

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
              let decoded = try? JSONDecoder().decode([RecentItem].self, from: data) else {
            return
        }
        // Drop entries whose file no longer exists so the column never shows
        // a dead row; keep everything else newest-first as stored.
        items = decoded.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        UserDefaults.standard.set(data, forKey: Self.defaultsKey)
    }
}