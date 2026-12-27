import SwiftUI
import ToolRegistry

// MARK: - Symlink review

/// State for one interactive symlink decision pass during an archive
/// create: the scan result plus the user's per-link policy choices.
/// `useSameForAll` collapses every choice into a single picker.
@Observable
@MainActor
final class SymlinkReviewModel: Identifiable {
    let id = UUID()
    let scan: SymlinkScanResult
    /// The format the create or save will write, used to gate the
    /// policies the sheet offers.
    let format: ArchiveFormat

    /// Per-link decisions, keyed by the link's absolute source path.
    /// Only live links appear here — broken ones are always skipped.
    var policies: [String: SymlinkPolicy]
    var useSameForAll = false
    var samePolicy: SymlinkPolicy = .retainAsFile

    init(scan: SymlinkScanResult, format: ArchiveFormat) {
        self.scan = scan
        self.format = format
        var initial: [String: SymlinkPolicy] = [:]
        for link in scan.liveSymlinks {
            initial[link.path] = .retainAsFile
        }
        self.policies = initial
    }

    /// Policies offered for this format: `.keepAsSymlink` only when
    /// the writer stores links natively.
    var availablePolicies: [SymlinkPolicy] {
        SymlinkPolicy.allCases.filter {
            $0 != .keepAsSymlink || format.supportsStoredSymlinks
        }
    }

    /// Binding for one row: follows `samePolicy` while the
    /// "same choice for all" toggle is on, otherwise the per-link value.
    func policyBinding(for link: DiscoveredSymlink) -> Binding<SymlinkPolicy> {
        // SwiftUI evaluates Binding accessors on the main thread; the
        // @Sendable closures only need to promise they *could* run
        // elsewhere, so assumeIsolated bridges the two guarantees.
        Binding(
            get: { MainActor.assumeIsolated {
                self.useSameForAll ? self.samePolicy
                                 : (self.policies[link.path] ?? .retainAsFile)
            } },
            set: { newValue in
                MainActor.assumeIsolated {
                    if self.useSameForAll {
                        self.samePolicy = newValue
                    } else {
                        self.policies[link.path] = newValue
                    }
                }
            })
    }

    /// The decisions to hand the writer: per-link choices, or the single
    /// shared choice stamped onto every live link.
    func resolvedPolicies() -> [String: SymlinkPolicy] {
        guard useSameForAll else { return policies }
        var stamped: [String: SymlinkPolicy] = [:]
        for link in scan.liveSymlinks {
            stamped[link.path] = samePolicy
        }
        return stamped
    }
}

/// Sheet content: one picker per live symlink, an "apply to all" escape
/// hatch, and a note about the broken links that will be skipped.
/// `onFinish(true)` continues the create with the chosen policies;
/// `onFinish(false)` cancels it.
struct SymlinkDecisionSheet: View {
    @Bindable var review: SymlinkReviewModel
    var onFinish: (_ accepted: Bool) -> Void

    private var brokenCount: Int {
        review.scan.symlinks.count - review.scan.liveSymlinks.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Symlinks Found")
                .font(.headline)

            Text("honeyBundle found \(review.scan.liveSymlinks.count) "
                 + "\(review.scan.liveSymlinks.count == 1 ? "symbolic link" : "symbolic links") in the items being compressed. Choose what to do with each one.")
                .font(.callout)
                .foregroundStyle(.secondary)

            // Large trees can hold hundreds of links — keep the list
            // scrollable inside a fixed band so the sheet stays on screen.
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(review.scan.liveSymlinks) { link in
                        symlinkRow(link)
                    }
                }
            }
            .frame(height: 260)

            if brokenCount > 0 {
                Text("\(brokenCount) \(brokenCount == 1 ? "broken symlink will" : "broken symlinks will") be skipped — their targets no longer exist.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Toggle("Use the same choice for all", isOn: $review.useSameForAll)
                    .toggleStyle(.checkbox)
                if review.useSameForAll {
                    Picker("", selection: $review.samePolicy) {
                        ForEach(review.availablePolicies, id: \.rawValue) { policy in
                            Text(policy.displayName).tag(policy)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }
                Spacer()
            }

            HStack {
                Spacer()
                Button("Cancel") { onFinish(false) }
                    .keyboardShortcut(.cancelAction)
                Button("Continue") { onFinish(true) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560)
    }

    @ViewBuilder
    private func symlinkRow(_ link: DiscoveredSymlink) -> some View {
        HStack(spacing: 8) {
            Image(systemName: link.resolvesToDirectory ? "folder" : "doc")
                .foregroundStyle(.secondary)
            Text(link.displayName)
                .lineLimit(1)
                .truncationMode(.middle)
            Text("→ \(link.destination)")
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Picker("", selection: review.policyBinding(for: link)) {
                ForEach(review.availablePolicies, id: \.rawValue) { policy in
                    Text(policy.displayName).tag(policy)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            .disabled(review.useSameForAll)
        }
        .padding(8)
        .background(.quaternary, in: .rect(cornerRadius: 8))
    }
}

// MARK: - Symlinks-detected badge (explore toolbar)

/// Orange toolbar pill shown while staged local additions contain
/// symlinks. Clicking it expands a scrollable list of every link so the
/// user can see what the save will ask about before they save.
struct SymlinkDetectedBadge: View {
    let symlinks: [PreviewedSymlink]
    /// Expands the ancestor folders of every link in the file viewer.
    var onShowAll: () -> Void = {}
    @State private var isExpanded = false

    var body: some View {
        Button {
            isExpanded.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "link")
                    .font(.system(size: 10, weight: .semibold))
                Text(symlinks.count == 1 ? "SYMLINK DETECTED"
                                         : "SYMLINKS DETECTED")
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(HoneyPalette.warning)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(HoneyPalette.warning.opacity(0.14), in: Capsule())
            .overlay {
                Capsule().strokeBorder(HoneyPalette.warning.opacity(0.35),
                                       lineWidth: 1)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Staged items contain symbolic links. Click to see them; "
            + "you will choose how each one is handled when you save.")
        .popover(isPresented: $isExpanded, arrowEdge: .bottom) {
            SymlinkDetectedList(symlinks: symlinks, onShowAll: {
                isExpanded = false
                onShowAll()
            })
        }
    }
}

/// The expanded list behind the badge: one row per discovered symlink,
/// scrollable for large trees. "Show All" closes the list and expands
/// the viewer to reveal every link in place.
struct SymlinkDetectedList: View {
    let symlinks: [PreviewedSymlink]
    var onShowAll: () -> Void = {}

    private var brokenCount: Int {
        symlinks.filter(\.link.isBroken).count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Symlinks in Staged Items")
                    .font(.headline)
                Spacer()
                // Plain style: the default focusable styles draw a border
                // around the button when the popover takes focus.
                Button("Show All") { onShowAll() }
                    .buttonStyle(.plain)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                    .help("Expand the file viewer to show every symlink")
            }
            Text("You will choose how each of these is handled when you "
                 + "save the archive.")
                .font(.callout)
                .foregroundStyle(.secondary)

            ScrollView {
                VStack(spacing: 6) {
                    ForEach(symlinks) { found in
                        symlinkListRow(found)
                    }
                }
            }
            .frame(maxHeight: 320)

            if brokenCount > 0 {
                Text("\(brokenCount) \(brokenCount == 1 ? "link is" : "links are") broken and will be skipped — their targets no longer exist.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 460)
    }

    @ViewBuilder
    private func symlinkListRow(_ found: PreviewedSymlink) -> some View {
        HStack(spacing: 8) {
            Image(systemName: found.link.resolvesToDirectory
                  ? "folder" : "doc")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(found.displayName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("→ \(found.link.destination)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            if found.link.isBroken {
                Text("BROKEN")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            } else {
                Text("SYMLINK")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(HoneyPalette.warning)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(HoneyPalette.warning.opacity(0.14),
                                in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(
                            HoneyPalette.warning.opacity(0.35), lineWidth: 1)
                    }
            }
        }
        .padding(8)
        .background(.quaternary, in: .rect(cornerRadius: 8))
    }
}

// MARK: - Create progress

/// Progress state for an archive create run. The scan that precedes the
/// run supplies the total so the bar can be determinate; tools that
/// report nothing leave it indeterminate.
@MainActor
@Observable
final class CreateProgressModel {
    var totalFiles = 0
    var filesDone = 0
    var currentFile: String?

    /// 0...100 when the total is known, nil otherwise.
    var percent: Double? {
        guard totalFiles > 0 else { return nil }
        return min(100.0, Double(filesDone) / Double(totalFiles) * 100.0)
    }

    func reset(total: Int) {
        totalFiles = total
        filesDone = 0
        currentFile = nil
    }

    func update(_ progress: ArchiveWriteProgress) {
        filesDone = progress.filesDone
        currentFile = progress.currentFile
    }
}

/// Rate-limits `onProgress` callbacks coming from the tool's output
/// thread: the first event goes through immediately, later ones at most
/// every `minInterval` seconds. Keeps tens of thousands of per-file
/// events from flooding the main actor.
final class ProgressThrottler: @unchecked Sendable {
    private let lock = NSLock()
    private var lastForward = Date.distantPast
    private let minInterval: TimeInterval
    private let forward: @Sendable (ArchiveWriteProgress) -> Void

    init(minInterval: TimeInterval = 0.1,
         forward: @escaping @Sendable (ArchiveWriteProgress) -> Void) {
        self.minInterval = minInterval
        self.forward = forward
    }

    func emit(_ progress: ArchiveWriteProgress) {
        lock.lock()
        let now = Date()
        let due = now.timeIntervalSince(lastForward) >= minInterval
        if due { lastForward = now }
        lock.unlock()
        if due { forward(progress) }
    }
}

/// Thread-safe collector for the tool's non-fatal warnings during a
/// create run, read back once the run finishes.
final class WarningBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []

    func add(_ warning: String) {
        lock.lock()
        storage.append(warning)
        lock.unlock()
    }

    var all: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}