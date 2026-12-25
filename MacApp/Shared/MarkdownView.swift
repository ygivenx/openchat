import SwiftUI

/// Shows an answer: each Markdown block is a plain view in a stack.
struct MarkdownView: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(MarkdownParser.parse(text)) { block in
                view(for: block.kind)
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            // The model writes these links. Only open what a browser or mail app handles.
            let schemes = ["http", "https", "mailto"]
            return schemes.contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
        })
    }

    @ViewBuilder
    private func view(for kind: MarkdownBlock.Kind) -> some View {
        switch kind {
        case .heading(let level, let text):
            InlineText(source: text, size: [22, 19, 17, 15.5][min(level, 4) - 1], weight: .semibold)
                .padding(.top, level < 3 ? 6 : 2)
                .accessibilityAddTraits(.isHeader)
        case .paragraph(let text):
            InlineText(source: text)
        case .listItem(let indent, let marker, let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(marker)
                    .font(.system(size: 14.5).monospacedDigit())
                    .foregroundStyle(.secondary)
                InlineText(source: text)
            }
            .padding(.leading, CGFloat(min(indent, 6)) * 18)
        case .quote(let text):
            InlineText(source: text)
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    Theme.border.frame(width: 3).clipShape(Capsule())
                }
        case .code(let language, let code):
            CodeBlock(language: language, code: code)
        case .table(let header, let rows):
            TableBlock(header: header, rows: rows)
        case .rule:
            Divider().padding(.vertical, 4)
        }
    }
}

private struct InlineText: View {
    let source: String
    var size: CGFloat = 14.5
    var weight: Font.Weight = .regular

    var body: some View {
        Text(attributed)
            .font(.system(size: size, weight: weight))
            .lineSpacing(5)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var attributed: AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        return (try? AttributedString(markdown: source, options: options))
            ?? AttributedString(source)
    }
}

private struct CodeBlock: View {
    let language: String
    let code: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                CopyButton(title: "Copy", text: code)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.accent)
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Theme.surface)
            Divider().opacity(0.6)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 12.5, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(12)
            }
        }
        .background(Theme.background)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border))
    }
}

private struct TableBlock: View {
    let header: [String]
    let rows: [[String]]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow { cells(header, weight: .semibold) }
                    .background(Theme.surface)
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    Divider().gridCellUnsizedAxes(.horizontal)
                    GridRow { cells(row, weight: .regular) }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border))
        }
    }

    private func cells(_ row: [String], weight: Font.Weight) -> some View {
        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
            InlineText(source: cell, size: 13.5, weight: weight)
                .frame(maxWidth: 320, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
        }
    }
}
