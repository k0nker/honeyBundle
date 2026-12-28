import SwiftUI
import AppKit
import PackageKit

/// Scripts & Actions pane (honeypkg-window-plan.md §5.4, inspo3): pill tabs
/// per script, a code card with line-number gutter and light shell syntax
/// highlighting. Read-only in explore mode; the build pipeline stepper and
/// script editing land with the editor work packages.
struct ScriptsPane: View {
    @Bindable var model: PkgEditorModel

    /// Well-known component-level installer scripts. Anything else in
    /// Scripts/ (helper tools, bundled binaries, …) collects under the
    /// "Other Files" tab.
    private static let lifecycleScripts: [String] = ["preinstall", "postinstall"]
    private static let otherTabID = "__other__"

    @State private var helperSelection: String?
    @State private var scriptModeSelection: SourceMode?

    private var scripts: [String] { model.scriptNames }

    /// Lifecycle tabs in canonical install order (preinstall runs before
    /// postinstall), not the directory's alphabetical order.
    private var lifecycleNames: [String] {
        Self.lifecycleScripts.filter { scripts.contains($0) }
    }

    /// Non-lifecycle files in the Scripts directory. In the editor
    /// these are the component's `.helper` entries (matched by file
    /// name); elsewhere, anything not preinstall/postinstall.
    private var otherScripts: [String] {
        if model.isEditable {
            return model.helperEntries.map {
                URL(fileURLWithPath: $0.path).lastPathComponent
            }
        }
        return scripts.filter { !Self.lifecycleScripts.contains($0) }
    }

    private var showsOtherTab: Bool {
        !otherScripts.isEmpty || model.isEditable
    }

    /// Resolved tab: a script name, the other-files sentinel, or "" when
    /// the component has nothing scriptable.
    private var selectedTabID: String {
        if let selection = model.scriptSelection {
            if selection == Self.otherTabID, showsOtherTab { return selection }
            // In the editor, any lifecycle role is selectable even
            // when no script is registered for it yet — the pill is
            // the entry point to adding one.
            if model.isEditable,
               ScriptRole.allCases.contains(where: { $0.rawValue == selection && $0 != .helper }) {
                return selection
            }
            if scripts.contains(selection) { return selection }
        }
        return lifecycleNames.first ?? (showsOtherTab ? Self.otherTabID : "")
    }

    private var selectedScript: String? {
        scripts.contains(selectedTabID) ? selectedTabID : nil
    }

    var body: some View {
        VStack(spacing: 14) {
            if model.isEditable, let component = model.scopedProjectComponent {
                rolePillRow
                if selectedTabID == Self.otherTabID {
                    otherFilesView
                } else if let role = selectedScriptRole {
                    scriptDetailCard(role, component: component)
                    codeCard
                }
            } else {
                tabRow
                if selectedTabID == Self.otherTabID {
                    otherFilesView
                } else {
                    codeCard
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Role pills for the four lifecycle scripts plus Other Files,
    /// always shown in the editor — a pill for an absent role is the
    /// entry point to adding one. Clicking a pill shows that role's
    /// detail card and preview below.
    private var rolePillRow: some View {
        HStack(spacing: 10) {
            ZimBubbleGroup {
                ForEach(ScriptRole.allCases.filter { $0 != .helper }, id: \.self) { role in
                    scriptTab(role.rawValue)
                }
                scriptTab(Self.otherTabID,
                          title: otherScripts.isEmpty ? "Other Files" : "Other Files (\(otherScripts.count))",
                          systemImage: "folder")
            }
            Spacer()
            statusPill
        }
    }

    /// The lifecycle role the selected pill names, if any.
    private var selectedScriptRole: ScriptRole? {
        guard model.isEditable, !selectedTabID.isEmpty,
              selectedTabID != Self.otherTabID else { return nil }
        return ScriptRole(rawValue: selectedTabID)
    }

    /// Detail card for one lifecycle role: current location, source
    /// mode, and the actions to change or drop it. Absent roles show
    /// the Add entry point instead.
    private func scriptDetailCard(_ role: ScriptRole, component: HoneyComponent) -> some View {
        ZimSection("Scripts — \(component.name)") {
            VStack(spacing: 0) {
                if let script = model.scriptEntry(for: role) {
                    let check = model.projectLinkChecks.first {
                        $0.path == script.path && $0.mode == script.sourceMode
                    }
                    VStack(spacing: 0) {
                        ZimFieldRow("Script", value: role.rawValue, mono: true,
                                    showsDivider: false, plain: true)
                        ZimFieldRow("Location",
                                    value: model.projectScriptURL(role)?.path ?? "—",
                                    mono: true, plain: true)
                        ZimFieldRow("Stored Path", value: script.path, mono: true,
                                    showsDivider: false, plain: true)
                    }
                    .padding(.horizontal, 2)
                    Picker("Source Mode", selection: $scriptModeSelection) {
                        // A saved bundle locks the script to bundled;
                        // a staged (pending) bundle can still switch
                        // away before Save.
                        if !(script.sourceMode == .bundled
                            && !model.isPendingBundle(scriptRole: role)) {
                            Text("Absolute").tag(SourceMode.absolute)
                            Text("Relative").tag(SourceMode.relative)
                        }
                        Text("Bundle").tag(SourceMode.bundled)
                    }
                    .pickerStyle(.segmented)
                    .padding(.vertical, 7)
                    .onChange(of: scriptModeSelection) { _, newValue in
                        guard let newValue, newValue != script.sourceMode else { return }
                        if newValue == .bundled {
                            if !model.makeScriptBundled(role) {
                                scriptModeSelection = script.sourceMode
                            }
                        } else if !model.changeScriptMode(role, to: newValue) {
                            scriptModeSelection = script.sourceMode
                        }
                    }
                    if model.isPendingBundle(scriptRole: role) {
                        Text("Staged bundle — copies into the project on Save.")
                            .font(.system(size: 11))
                            .foregroundStyle(HoneyPalette.textSecondary)
                            .padding(.vertical, 7)
                    }
                    if check?.isBroken == true {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11))
                            Text("Source missing: \(script.path)")
                                .font(.callout)
                        }
                        .foregroundStyle(.orange)
                        .padding(.vertical, 7)
                    }
                    HStack(spacing: 10) {
                        Button("Remove") {
                            model.removeProjectScript(role)
                        }
                        .buttonStyle(.plain)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.red)
                        Spacer()
                    }
                    .padding(.vertical, 8)
                } else {
                    Text("No \(role.rawValue) script yet.")
                        .font(.callout)
                        .foregroundStyle(HoneyPalette.textSecondary)
                        .padding(.vertical, 8)
                    HStack(spacing: 10) {
                        Button("Add \(role.rawValue)…") {
                            model.pickScript(role)
                        }
                        .buttonStyle(.plain)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(HoneyBrand.start)
                        Spacer()
                    }
                    .padding(.vertical, 8)
                }
            }
        }
        .task(id: selectedTabID) {
            scriptModeSelection = model.scriptEntry(for: role)?.sourceMode
        }
    }

    // MARK: Tabs

    private var tabRow: some View {
        HStack(spacing: 10) {
            if scripts.isEmpty && !model.isEditable {
                Text("No installation scripts in this component.")
                    .font(.callout)
                    .foregroundStyle(HoneyPalette.textSecondary)
            } else {
                ZimBubbleGroup {
                    ForEach(lifecycleNames, id: \.self) { name in
                        scriptTab(name)
                    }
                    if showsOtherTab {
                        scriptTab(Self.otherTabID,
                                  title: otherScripts.isEmpty ? "Other Files" : "Other Files (\(otherScripts.count))",
                                  systemImage: "folder")
                    }
                }
                Spacer()
                statusPill
            }
        }
    }

    private func scriptTab(_ id: String, title: String? = nil, systemImage: String? = nil) -> some View {
        let isSelected = id == selectedTabID
        return Button {
            model.scriptSelection = id
            helperSelection = nil
        } label: {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 11))
                }
                Text(title ?? id)
                    .font(.system(size: 12, design: .monospaced)
                        .weight(isSelected ? .semibold : .regular))
            }
            .foregroundStyle(isSelected ? .white : HoneyPalette.textSecondary)
            .padding(.horizontal, 13)
            .padding(.vertical, 5)
            .background {
                if isSelected {
                    Capsule().fill(HoneyBrand.start.opacity(0.85))
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .zimAnimated(.snappy, value: isSelected)
    }

    @ViewBuilder
    private var statusPill: some View {
        if let text = selectedScript.flatMap({ model.scriptText($0) }) {
            ZimStatusPill(text: scriptSummary(text),
                          systemImage: "text.alignleft",
                          color: HoneyPalette.textSecondary)
        } else if !otherScripts.isEmpty {
            // Helpers are chmod +x on their staged copy at build time, so
            // no executability check is needed in the editor.
            ZimStatusPill(text: "\(otherScripts.count) helper file\(otherScripts.count == 1 ? "" : "s")",
                          systemImage: "folder",
                          color: HoneyPalette.textSecondary)
        }
    }

    private func scriptSummary(_ text: String) -> String {
        let lines = text.split(whereSeparator: \.isNewline).count
        let bytes = text.utf8.count
        return "\(lines) lines • \(GeneralPane.formatBytes(Int64(bytes)))"
    }

    // MARK: Code card

    private var codeCard: some View {
        VStack(spacing: 0) {
            if let selectedScript,
               let text = model.scriptText(selectedScript) {
                scriptView(text)
            } else {
                emptyState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .zimCard(cornerRadius: 14)
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(HoneyPalette.cardStroke, lineWidth: 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// Row pitch so the whole-script Text lines up with the gutter.
    private static let codeRowHeight: CGFloat = 20

    private var codeLineSpacing: CGFloat {
        let font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        let natural = font.ascender - font.descender + font.leading
        return max(0, Self.codeRowHeight - natural)
    }

    private func scriptView(_ text: String) -> some View {
        let lines = text.components(separatedBy: "\n")
        let numbers = lines.enumerated()
            .map { "\($0.offset + 1)" }
            .joined(separator: "\n")
        // One AttributedString for the entire script so .textSelection
        // spans multiple lines.
        var highlighted = AttributedString()
        for (index, line) in lines.enumerated() {
            if index > 0 { highlighted.append(AttributedString("\n")) }
            highlighted.append(ShellHighlighter.highlight(line))
        }
        let gutterWidth = CGFloat(String(lines.count).count) * 8 + 22

        return HStack(alignment: .top, spacing: 0) {
            // Line-number gutter — a single Text with the same row pitch
            // as the code so numbers stay aligned.
            Text(numbers)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(HoneyPalette.microLabel)
                .lineSpacing(codeLineSpacing)
                .multilineTextAlignment(.trailing)
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
                .frame(width: gutterWidth)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(HoneyPalette.bubbleFill.opacity(0.5))

            Divider()

            ScrollView([.horizontal, .vertical]) {
                Text(highlighted)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(HoneyPalette.textPrimary)
                    .lineSpacing(codeLineSpacing)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Other files (Scripts/ helpers)

    private static let helperListWidth: CGFloat = 300

    /// Payload-style layout: file list on the left, content preview (or a
    /// graceful binary state) on the right. Edit mode adds file mutation.
    private var otherFilesView: some View {
        HStack(spacing: 14) {
            helperListCard
            helperPreviewCard
                .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var helperListCard: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Scripts Directory")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(otherScripts.count)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(HoneyPalette.microLabel)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider()

            if otherScripts.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "folder")
                        .font(.system(size: 20))
                        .foregroundStyle(HoneyPalette.textSecondary)
                    Text(model.isEditable
                         ? "No helper files yet."
                         : "Only standard installer scripts present.")
                        .font(.callout)
                        .foregroundStyle(HoneyPalette.textSecondary)
                        .multilineTextAlignment(.center)
                    Spacer()
                }
                .padding(.horizontal, 18)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(otherScripts, id: \.self) { name in
                            helperRow(name)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                }
            }

            if model.isEditable {
                Divider()
                HStack(spacing: 14) {
                    editButton("Add", systemImage: "plus", enabled: true) {
                        addHelperFile()
                    }
                    editButton("Remove", systemImage: "trash",
                               enabled: helperSelection.map(otherScripts.contains) ?? false) {
                        removeHelperFile()
                    }
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }
        }
        .frame(width: Self.helperListWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .zimCard(cornerRadius: 14)
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(HoneyPalette.cardStroke, lineWidth: 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func helperRow(_ name: String) -> some View {
        let isSelected = name == helperSelection
        return Button {
            helperSelection = name
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isTextFile(name) ? "doc.plaintext" : "terminal")
                    .font(.system(size: 12))
                    .foregroundStyle(HoneyPalette.textSecondary)
                Text(name)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(HoneyPalette.textPrimary)
                    .lineLimit(1)
                Spacer()
                if let size = model.helperSize(name) {
                    Text(GeneralPane.formatBytes(size))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(HoneyPalette.microLabel)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(HoneyBrand.start.opacity(0.22))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .zimAnimated(.snappy, value: isSelected)
    }

    @ViewBuilder
    private var helperPreviewCard: some View {
        VStack(spacing: 0) {
            if let name = helperSelection ?? otherScripts.first,
               otherScripts.contains(name) {
                if model.isEditable, let mode = model.helperMode(named: name) {
                    HStack(spacing: 10) {
                        Text(name)
                            .font(.system(.callout, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 0)
                        Text(mode.rawValue)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(HoneyPalette.textSecondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(HoneyPalette.wellFill, in: Capsule())
                        if mode != .bundled {
                            Button("Make Bundled…") {
                                model.makeHelperBundled(named: name)
                            }
                            .buttonStyle(.plain)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(HoneyBrand.start)
                        } else if model.isPendingBundle(helperName: name) {
                            Text("Staged bundle — copies into the project on Save.")
                                .font(.system(size: 11))
                                .foregroundStyle(HoneyPalette.textSecondary)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    Divider()
                }
                if let text = model.helperText(name) {
                    scriptView(text)
                } else {
                    binaryState(name)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 22))
                        .foregroundStyle(HoneyPalette.textSecondary)
                    Text("Select a file to preview")
                        .font(.callout)
                        .foregroundStyle(HoneyPalette.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .zimCard(cornerRadius: 14)
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(HoneyPalette.cardStroke, lineWidth: 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func binaryState(_ name: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "terminal")
                .font(.system(size: 22))
                .foregroundStyle(HoneyPalette.textSecondary)
            Text(name)
                .font(.system(.headline, design: .monospaced))
            if let size = model.helperSize(name) {
                Text(GeneralPane.formatBytes(size))
                    .font(.callout)
                    .foregroundStyle(HoneyPalette.textSecondary)
            }
            Text("Binary or non-text file.")
                .font(.callout)
                .foregroundStyle(HoneyPalette.textSecondary)
            if let url = model.helperURL(name) {
                Button {
                    model.revealInFinder(fileURL: url)
                } label: {
                    Label("Reveal in Finder", systemImage: "folder")
                        .font(.callout)
                        .foregroundStyle(HoneyPalette.textPrimary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(HoneyPalette.bubbleFill))
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func editButton(_ title: String, systemImage: String,
                            enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 11))
                Text(title)
                    .font(.callout)
            }
            .foregroundStyle(enabled ? HoneyPalette.textPrimary : HoneyPalette.microLabel)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .zimAnimated(.snappy, value: enabled)
    }

    // MARK: Helper file mutations (edit mode only)

    /// Pick files, then ask absolute / relative / bundle once for
    /// the whole batch — same as payload and lifecycle scripts.
    private func addHelperFile() {
        model.pickHelperFiles()
    }

    private func removeHelperFile() {
        guard let name = helperSelection else { return }
        model.removeProjectHelper(named: name)
        helperSelection = nil
    }

    // MARK: File inspection

    private func isTextFile(_ name: String) -> Bool {
        model.helperText(name) != nil
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "terminal")
                .font(.system(size: 22))
                .foregroundStyle(HoneyPalette.textSecondary)
            Text("No installation scripts")
                .font(.headline)
            Text("This component installs without running any scripts.")
                .font(.callout)
                .foregroundStyle(HoneyPalette.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Shell highlighting

/// Minimal read-only shell tinting: comments, quoted strings, keywords,
/// absolute command paths, and numbers. Deliberately lightweight — a real
/// tokenizer/editor lands with the editing work packages.
enum ShellHighlighter {
    private static let keywords: Set<String> = [
        "if", "then", "else", "elif", "fi", "for", "in", "do", "done",
        "while", "until", "case", "esac", "function", "return", "exit",
        "break", "continue", "local", "set", "shift", "trap",
    ]

    private static let commentColor = HoneyPalette.microLabel
    private static let stringColor = Color(red: 0x34 / 255, green: 0xD3 / 255, blue: 0x99 / 255)
    private static let keywordColor = Color(red: 0x60 / 255, green: 0xA5 / 255, blue: 0xFA / 255)
    private static let pathColor = Color(red: 0xFB / 255, green: 0xBF / 255, blue: 0x24 / 255)
    private static let numberColor = Color(red: 0xF4 / 255, green: 0x72 / 255, blue: 0xB6 / 255)
    private static let baseColor = HoneyPalette.textPrimary

    static func highlight(_ line: String) -> AttributedString {
        var attributed = AttributedString(line)
        guard !line.isEmpty else { return attributed }

        var index = line.startIndex
        var inString: Character? = nil

        while index < line.endIndex {
            let char = line[index]

            if let quote = inString {
                // Inside a quoted run: look for the closing quote.
                if char == quote { inString = nil }
                index = line.index(after: index)
                continue
            }

            if char == "#" {
                tint(&attributed, from: index, to: line.endIndex, color: commentColor)
                return attributed
            }

            if char == "\"" || char == "'" {
                let start = index
                inString = char
                index = line.index(after: index)
                while index < line.endIndex {
                    if line[index] == char {
                        index = line.index(after: index)
                        break
                    }
                    index = line.index(after: index)
                }
                tint(&attributed, from: start, to: index, color: stringColor)
                continue
            }

            if char.isLetter || char == "_" {
                var end = index
                while end < line.endIndex,
                      line[end].isLetter || line[end].isNumber || line[end] == "_" {
                    end = line.index(after: end)
                }
                let word = String(line[index..<end])
                if keywords.contains(word) {
                    tint(&attributed, from: index, to: end, color: keywordColor)
                }
                index = end
                continue
            }

            if char == "/" || char == "." {
                // Absolute path / command at a token start.
                let prev = line[index == line.startIndex ? index : line.index(before: index)]
                if index == line.startIndex || prev == " " || prev == "\t" || prev == "(" {
                    var end = index
                    while end < line.endIndex, line[end] != " ", line[end] != "\t" {
                        end = line.index(after: end)
                    }
                    tint(&attributed, from: index, to: end, color: pathColor)
                    index = end
                    continue
                }
            }

            if char.isNumber {
                var end = index
                while end < line.endIndex, line[end].isNumber {
                    end = line.index(after: end)
                }
                tint(&attributed, from: index, to: end, color: numberColor)
                index = end
                continue
            }

            index = line.index(after: index)
        }
        return attributed
    }

    private static func tint(_ attributed: inout AttributedString,
                             from start: String.Index,
                             to end: String.Index,
                             color: Color) {
        guard let lower = AttributedString.Index(start, within: attributed),
              let upper = AttributedString.Index(end, within: attributed) else { return }
        attributed[lower..<upper].foregroundColor = NSColor(color)
    }
}