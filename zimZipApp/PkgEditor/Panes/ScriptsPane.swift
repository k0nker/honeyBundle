import SwiftUI
import AppKit

/// Scripts & Actions pane (zimpkg-window-plan.md §5.4, inspo3): pill tabs
/// per script, a code card with line-number gutter and light shell syntax
/// highlighting. Read-only in explore mode; the build pipeline stepper and
/// script editing land with the editor work packages.
struct ScriptsPane: View {
    @Bindable var model: PkgDocumentModel

    private var scripts: [String] { model.scriptNames }

    private var selectedScript: String? {
        if let selection = model.scriptSelection, scripts.contains(selection) {
            return selection
        }
        return scripts.first
    }

    var body: some View {
        VStack(spacing: 14) {
            tabRow
            codeCard
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Tabs

    private var tabRow: some View {
        HStack(spacing: 10) {
            if scripts.isEmpty {
                Text("No installation scripts in this component.")
                    .font(.callout)
                    .foregroundStyle(ZimPalette.textSecondary)
            } else {
                ZimBubbleGroup {
                    ForEach(scripts, id: \.self) { name in
                        scriptTab(name)
                    }
                }
                Spacer()
                if let selectedScript,
                   let text = model.scriptText(selectedScript) {
                    ZimStatusPill(text: scriptSummary(text),
                                  systemImage: "text.alignleft",
                                  color: ZimPalette.textSecondary)
                }
            }
        }
    }

    private func scriptTab(_ name: String) -> some View {
        let isSelected = name == selectedScript
        return Button {
            model.scriptSelection = name
        } label: {
            Text(name)
                .font(.system(size: 12, design: .monospaced)
                    .weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? .white : ZimPalette.textSecondary)
                .padding(.horizontal, 13)
                .padding(.vertical, 5)
                .background {
                    if isSelected {
                        Capsule().fill(ZimBrand.start.opacity(0.85))
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .zimAnimated(.snappy, value: isSelected)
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
                .strokeBorder(ZimPalette.cardStroke, lineWidth: 1)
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
                .foregroundStyle(ZimPalette.microLabel)
                .lineSpacing(codeLineSpacing)
                .multilineTextAlignment(.trailing)
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
                .frame(width: gutterWidth)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(ZimPalette.bubbleFill.opacity(0.5))

            Divider()

            ScrollView([.horizontal, .vertical]) {
                Text(highlighted)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(ZimPalette.textPrimary)
                    .lineSpacing(codeLineSpacing)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "terminal")
                .font(.system(size: 22))
                .foregroundStyle(ZimPalette.textSecondary)
            Text("No installation scripts")
                .font(.headline)
            Text("This component installs without running any scripts.")
                .font(.callout)
                .foregroundStyle(ZimPalette.textSecondary)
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

    private static let commentColor = ZimPalette.microLabel
    private static let stringColor = Color(red: 0x34 / 255, green: 0xD3 / 255, blue: 0x99 / 255)
    private static let keywordColor = Color(red: 0x60 / 255, green: 0xA5 / 255, blue: 0xFA / 255)
    private static let pathColor = Color(red: 0xFB / 255, green: 0xBF / 255, blue: 0x24 / 255)
    private static let numberColor = Color(red: 0xF4 / 255, green: 0x72 / 255, blue: 0xB6 / 255)
    private static let baseColor = ZimPalette.textPrimary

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