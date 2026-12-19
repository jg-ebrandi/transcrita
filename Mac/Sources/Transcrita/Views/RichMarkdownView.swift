import AppKit
import Charts
import SwiftUI

// MARK: - Chart Spec

struct ChartDataItem: Decodable, Identifiable {
    let label: String
    let value: Double
    var id: String { label }
}

struct ChartSpec: Decodable {
    let type: String? // "bar", "line", "pie"
    let title: String?
    let items: [ChartDataItem]
}

// MARK: - Block AST

private enum MarkdownBlock: Identifiable {
    case heading(id: Int, level: Int, text: String)
    case paragraph(id: Int, text: String)
    case bullet(id: Int, text: String, indented: Bool)
    case numbered(id: Int, index: String, text: String)
    case callout(id: Int, text: String)
    case divider(id: Int)
    case code(id: Int, language: String, code: String)
    case table(id: Int, headers: [String], rows: [[String]])
    case chart(id: Int, spec: ChartSpec)

    var id: Int {
        switch self {
        case .heading(let id, _, _),
             .paragraph(let id, _),
             .bullet(let id, _, _),
             .numbered(let id, _, _),
             .callout(let id, _),
             .divider(let id),
             .code(let id, _, _),
             .table(let id, _, _),
             .chart(let id, _):
            return id
        }
    }
}

// MARK: - RichMarkdownView

struct RichMarkdownView: View {
    let markdown: String

    var body: some View {
        let blocks = Self.parse(markdown)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(blocks) { block in
                switch block {
                case .heading(_, let level, let text):
                    headingView(level: level, text: text)
                case .paragraph(_, let text):
                    inlineText(text)
                        .font(.body)
                        .lineSpacing(3)
                case .bullet(_, let text, let indented):
                    HStack(alignment: .top, spacing: 8) {
                        Circle()
                            .fill(indented ? AppTheme.brandViolet.opacity(0.75) : AppTheme.brandIndigo)
                            .frame(width: indented ? 5 : 6, height: indented ? 5 : 6)
                            .padding(.top, 7)
                        inlineText(text)
                            .font(.body)
                            .lineSpacing(3)
                    }
                    .padding(.leading, indented ? 20 : 4)
                case .numbered(_, let index, let text):
                    HStack(alignment: .top, spacing: 8) {
                        Text(index)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(minWidth: 20, minHeight: 20)
                            .background(AppTheme.brandIndigo, in: Circle())
                            .padding(.top, 1)
                        inlineText(text)
                            .font(.body)
                            .lineSpacing(3)
                    }
                    .padding(.leading, 2)
                case .callout(_, let text):
                    calloutView(text: text)
                case .divider:
                    Divider()
                        .padding(.vertical, 4)
                case .code(_, let lang, let code):
                    codeBlockView(language: lang, code: code)
                case .table(_, let headers, let rows):
                    tableView(headers: headers, rows: rows)
                case .chart(_, let spec):
                    chartView(spec: spec)
                }
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func headingView(level: Int, text: String) -> some View {
        if level <= 2 {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(level == 1 ? AppTheme.brandViolet : AppTheme.brandIndigo)
                        .frame(width: 4, height: level == 1 ? 20 : 17)
                    inlineText(text)
                        .font(headingFont(level))
                        .foregroundStyle(.primary)
                }
                if level == 1 {
                    Divider()
                }
            }
            .padding(.top, level == 1 ? 8 : 6)
        } else {
            inlineText(text)
                .font(headingFont(level))
                .foregroundStyle(AppTheme.brandIndigo)
                .padding(.top, 4)
        }
    }

    private func calloutView(text: String) -> some View {
        let accent = Self.calloutAccent(for: text)
        return HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(accent)
                .frame(width: 4)
            inlineText(text)
                .font(.body)
                .lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 2)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(accent.opacity(0.18), lineWidth: 1))
    }

    private static func calloutAccent(for text: String) -> Color {
        let lower = text.lowercased()
        if text.contains("🚨") || text.contains("❌") || lower.contains("bloqueio") || lower.contains("crítico") {
            return AppTheme.recordRed
        }
        if text.contains("⚠️") || text.contains("⏳") || lower.contains("atenção") || lower.contains("risco") {
            return AppTheme.softAmber
        }
        if text.contains("✅") || text.contains("🟢") || lower.contains("concluído") || lower.contains("aprovado") {
            return AppTheme.softSage
        }
        return AppTheme.brandIndigo
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: return .title3.weight(.bold)
        case 2: return .headline.weight(.bold)
        default: return .subheadline.weight(.bold)
        }
    }

    private func inlineText(_ raw: String) -> Text {
        if let attr = try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return Text(attr)
        }
        return Text(raw)
    }

    private func codeBlockView(language: String, code: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "código" : language)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                } label: {
                    Label("Copiar", systemImage: "doc.on.doc")
                        .font(.caption2)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.05))

            ScrollView(.horizontal, showsIndicators: true) {
                Text(code)
                    .font(.system(.caption, design: .monospaced))
                    .padding(10)
            }
        }
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.1), lineWidth: 1))
    }

    private func tableView(headers: [String], rows: [[String]]) -> some View {
        ScrollView(.horizontal, showsIndicators: true) {
            Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(headers.indices, id: \.self) { col in
                        inlineText(headers[col])
                            .font(.callout.weight(.bold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .frame(minWidth: 120, maxWidth: 380, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxHeight: .infinity, alignment: .topLeading)
                            .background(Color.accentColor.opacity(0.12))
                    }
                }

                ForEach(rows.indices, id: \.self) { rowIdx in
                    let row = rows[rowIdx]
                    Divider().gridCellColumns(headers.count)
                    GridRow {
                        ForEach(headers.indices, id: \.self) { col in
                            let cell = col < row.count ? row[col] : ""
                            inlineText(cell)
                                .font(.callout)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .frame(minWidth: 120, maxWidth: 380, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxHeight: .infinity, alignment: .topLeading)
                                .background(rowIdx % 2 == 1 ? Color.primary.opacity(0.03) : Color.clear)
                        }
                    }
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.12), lineWidth: 1))
        }
    }

    private func chartView(spec: ChartSpec) -> some View {
        let kind = (spec.type ?? "bar").lowercased()
        return VStack(alignment: .leading, spacing: 10) {
            if let title = spec.title, !title.isEmpty {
                Label(title, systemImage: "chart.bar.xaxis")
                    .font(.subheadline.weight(.semibold))
            }

            if kind == "pie" {
                Chart(spec.items) { item in
                    SectorMark(
                        angle: .value("Valor", item.value),
                        innerRadius: .ratio(0.45),
                        angularInset: 1.5
                    )
                    .foregroundStyle(by: .value("Categoria", item.label))
                }
                .frame(height: 210)
            } else if kind == "line" {
                Chart(spec.items) { item in
                    LineMark(
                        x: .value("Item", item.label),
                        y: .value("Valor", item.value)
                    )
                    .foregroundStyle(Color.indigo)
                    PointMark(
                        x: .value("Item", item.label),
                        y: .value("Valor", item.value)
                    )
                    .foregroundStyle(Color.indigo)
                }
                .frame(height: 200)
            } else {
                Chart(spec.items) { item in
                    BarMark(
                        x: .value("Item", item.label),
                        y: .value("Valor", item.value)
                    )
                    .foregroundStyle(AppTheme.brandGradient)
                    .cornerRadius(4)
                }
                .frame(height: 200)
            }
        }
        .padding(14)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.1), lineWidth: 1))
    }

    // MARK: - Parser

    private static func parse(_ markdown: String) -> [MarkdownBlock] {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var nextID = 0
        var i = 0

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                i += 1
                continue
            }

            // Fenced code or chart block
            if trimmed.hasPrefix("```") {
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces).lowercased()
                i += 1
                var codeLines: [String] = []
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    codeLines.append(lines[i])
                    i += 1
                }
                if i < lines.count { i += 1 }
                let body = codeLines.joined(separator: "\n")
                if lang == "chart",
                   let data = body.data(using: .utf8),
                   let spec = try? JSONDecoder().decode(ChartSpec.self, from: data),
                   !spec.items.isEmpty {
                    blocks.append(.chart(id: nextID, spec: spec))
                } else {
                    blocks.append(.code(id: nextID, language: lang, code: body))
                }
                nextID += 1
                continue
            }

            // Markdown table: line has '|' and next line is separator |---|
            if trimmed.contains("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]) {
                let headers = splitTableRow(trimmed)
                i += 2
                var rows: [[String]] = []
                while i < lines.count {
                    let rowLine = lines[i].trimmingCharacters(in: .whitespaces)
                    if rowLine.isEmpty || !rowLine.contains("|") { break }
                    rows.append(splitTableRow(rowLine))
                    i += 1
                }
                blocks.append(.table(id: nextID, headers: headers, rows: rows))
                nextID += 1
                continue
            }

            // Headings
            if trimmed.hasPrefix("### ") {
                blocks.append(.heading(id: nextID, level: 3, text: String(trimmed.dropFirst(4))))
                nextID += 1; i += 1; continue
            }
            if trimmed.hasPrefix("## ") {
                blocks.append(.heading(id: nextID, level: 2, text: String(trimmed.dropFirst(3))))
                nextID += 1; i += 1; continue
            }
            if trimmed.hasPrefix("# ") {
                blocks.append(.heading(id: nextID, level: 1, text: String(trimmed.dropFirst(2))))
                nextID += 1; i += 1; continue
            }

            // Horizontal rule
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                blocks.append(.divider(id: nextID))
                nextID += 1; i += 1; continue
            }

            // Blockquote / Callout (> ...)
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while i < lines.count {
                    let qTrim = lines[i].trimmingCharacters(in: .whitespaces)
                    guard qTrim.hasPrefix(">") else { break }
                    var content = String(qTrim.dropFirst())
                    if content.hasPrefix(" ") { content = String(content.dropFirst()) }
                    quoteLines.append(content)
                    i += 1
                }
                let joined = quoteLines.joined(separator: " ").trimmingCharacters(in: .whitespaces)
                if !joined.isEmpty {
                    blocks.append(.callout(id: nextID, text: joined))
                    nextID += 1
                }
                continue
            }

            // Bullet list (including indented sub-bullets)
            let rawLine = lines[i]
            let leadingSpaces = rawLine.prefix(while: { $0 == " " || $0 == "\t" }).count
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
                blocks.append(.bullet(id: nextID, text: String(trimmed.dropFirst(2)), indented: leadingSpaces >= 2))
                nextID += 1; i += 1; continue
            }

            // Numbered list: "1. text"
            if let dotRange = trimmed.range(of: #"^\d+\.\s+"#, options: .regularExpression) {
                let num = String(trimmed[..<dotRange.upperBound]).replacingOccurrences(of: ".", with: "").trimmingCharacters(in: .whitespaces)
                let rest = String(trimmed[dotRange.upperBound...])
                blocks.append(.numbered(id: nextID, index: num, text: rest))
                nextID += 1; i += 1; continue
            }

            // Paragraph (collect consecutive plain lines)
            var paraLines = [trimmed]
            i += 1
            while i < lines.count {
                let nextTrim = lines[i].trimmingCharacters(in: .whitespaces)
                if nextTrim.isEmpty || nextTrim.hasPrefix("#") || nextTrim.hasPrefix("- ") ||
                    nextTrim.hasPrefix("* ") || nextTrim.hasPrefix("• ") || nextTrim.hasPrefix(">") ||
                    nextTrim == "---" || nextTrim == "***" || nextTrim.hasPrefix("```") ||
                    (nextTrim.contains("|") && i + 1 < lines.count && isTableSeparator(lines[i + 1])) ||
                    nextTrim.range(of: #"^\d+\.\s+"#, options: .regularExpression) != nil {
                    break
                }
                paraLines.append(nextTrim)
                i += 1
            }
            blocks.append(.paragraph(id: nextID, text: paraLines.joined(separator: " ")))
            nextID += 1
        }

        return blocks
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return t.contains("|") && t.contains("-") &&
            t.replacingOccurrences(of: "|", with: "")
             .replacingOccurrences(of: "-", with: "")
             .replacingOccurrences(of: ":", with: "")
             .trimmingCharacters(in: .whitespaces).isEmpty
    }

    private static func splitTableRow(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
