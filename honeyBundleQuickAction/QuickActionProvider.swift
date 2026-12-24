import Foundation
import AppKit
import UniformTypeIdentifiers
import SharedSettings

// Finder Quick Action provider (Action Extension, com.apple.ui-services).
//
// M1 skeleton behavior: collect the selected files and hand the job to the
// main app through the honeybundle-quickaction URL scheme (§1.6). The sandbox
// spike decides whether the fast path can run the archive tool in-process;
// until then, delegation is the guaranteed-working strategy.
final class QuickActionProvider: NSObject, NSExtensionRequestHandling {

    func beginRequest(with context: NSExtensionContext) {
        // NOTE: the App Group settings bridge is deferred. App Groups require
        // an explicit (non-wildcard) App ID in the provisioning profile; until
        // that is set up, HoneyBundleSettings falls back to standard defaults.
        guard let items = context.inputItems as? [NSItemProvider] else {
            context.completeRequest(returningItems: nil)
            return
        }

        let collector = URLCollector()
        let group = DispatchGroup()

        for item in items {
            guard item.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else {
                continue
            }
            group.enter()
            _ = item.loadObject(ofClass: URL.self) { url, _ in
                if let url {
                    collector.add(url)
                }
                group.leave()
            }
        }

        group.notify(queue: .main) {
            let collected = collector.allURLs
            guard !collected.isEmpty else {
                context.completeRequest(returningItems: nil)
                return
            }
            let job = QuickActionJob(kind: .extractHere,
                                     files: collected,
                                     transient: true)
            if let url = job.url {
                NSWorkspace.shared.open(url)
            }
            context.completeRequest(returningItems: nil)
        }
    }
}

/// Lock-protected URL collector. The loadObject completion handlers run on
/// arbitrary queues, so a plain captured `var` is not safe (and not
/// concurrency-check-clean); the class box keeps mutation centralized.
private final class URLCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []

    func add(_ url: URL) {
        lock.lock()
        urls.append(url)
        lock.unlock()
    }

    var allURLs: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return urls
    }
}
