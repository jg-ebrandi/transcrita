import AppKit
import Foundation
import UniformTypeIdentifiers

enum ExportFormat: String {
    case pdf = "pdf"
    case docx = "docx"
    case xlsx = "xlsx"
    case markdown = "md"
}

@MainActor
enum DocumentExportService {
    static func exportWithPanel(markdown: String, suggestedName: String, format: ExportFormat) {
        let panel = NSSavePanel()
        let safeName = suggestedName.replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = "\(safeName).\(format.rawValue)"

        switch format {
        case .pdf:
            panel.allowedContentTypes = [.pdf]
        case .docx:
            if let t = UTType(filenameExtension: "docx") { panel.allowedContentTypes = [t] }
        case .xlsx:
            if let t = UTType(filenameExtension: "xlsx") { panel.allowedContentTypes = [t] }
        case .markdown:
            panel.allowedContentTypes = [.plainText]
        }

        guard panel.runModal() == .OK, let url = panel.url else { return }

        switch format {
        case .markdown:
            try? markdown.write(to: url, atomically: true, encoding: .utf8)
        case .pdf:
            exportPDF(markdown: markdown, title: suggestedName, to: url)
        case .docx:
            exportDOCX(markdown: markdown, title: suggestedName, to: url)
        case .xlsx:
            exportXLSX(markdown: markdown, to: url)
        }
    }

    // MARK: - PDF

    private static func exportPDF(markdown: String, title: String, to url: URL) {
        let html = markdownToHTML(markdown: markdown, title: title)
        guard let htmlData = html.data(using: .utf8),
              let attr = try? NSAttributedString(
                  data: htmlData,
                  options: [
                      .documentType: NSAttributedString.DocumentType.html,
                      .characterEncoding: String.Encoding.utf8.rawValue
                  ],
                  documentAttributes: nil
              ) else { return }

        let pageWidth: CGFloat = 595
        let margin: CGFloat = 44
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: pageWidth - margin * 2, height: 800))
        textView.textStorage?.setAttributedString(attr)
        textView.sizeToFit()

        let pdfData = textView.dataWithPDF(inside: textView.bounds)
        try? pdfData.write(to: url, options: .atomic)
    }

    // MARK: - Word (.docx)

    private static func exportDOCX(markdown: String, title: String, to url: URL) {
        let html = markdownToHTML(markdown: markdown, title: title)
        let tempHTML = FileManager.default.temporaryDirectory
            .appendingPathComponent("transcrita_export_\(UUID().uuidString).html")
        defer { try? FileManager.default.removeItem(at: tempHTML) }

        guard (try? html.write(to: tempHTML, atomically: true, encoding: .utf8)) != nil else { return }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/textutil")
        proc.arguments = ["-convert", "docx", "-output", url.path, tempHTML.path]
        try? proc.run()
        proc.waitUntilExit()
    }

    // MARK: - Excel (.xlsx)

    private static func exportXLSX(markdown: String, to url: URL) {
        let tempMD = FileManager.default.temporaryDirectory
            .appendingPathComponent("transcrita_xlsx_\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: tempMD) }
        guard (try? markdown.write(to: tempMD, atomically: true, encoding: .utf8)) != nil else { return }

        let script = """
        import sys, zipfile, html, re
        md_path, out_path = sys.argv[1], sys.argv[2]
        lines = open(md_path, encoding='utf-8').read().splitlines()

        tables = []
        notes = []
        i = 0
        while i < len(lines):
            line = lines[i].strip()
            if '|' in line and i + 1 < len(lines) and '|' in lines[i+1] and '-' in lines[i+1]:
                rows = []
                def split_row(r):
                    r = r.strip()
                    if r.startswith('|'): r = r[1:]
                    if r.endswith('|'): r = r[:-1]
                    return [re.sub(r'\\*\\*|`|_', '', c.strip()) for c in r.split('|')]
                rows.append(split_row(line))
                i += 2
                while i < len(lines) and '|' in lines[i] and lines[i].strip():
                    rows.append(split_row(lines[i]))
                    i += 1
                tables.append(rows)
            else:
                if line and not line.startswith('```'):
                    clean = re.sub(r'^#+\\s*|\\*\\*|`|_', '', line).strip()
                    if clean:
                        notes.append([clean])
                i += 1

        sheets = []
        for idx, t in enumerate(tables, 1):
            sheets.append((f'Tabela {idx}', t))
        if notes:
            sheets.append(('Texto', [['Conteudo']] + notes))
        if not sheets:
            sheets.append(('Conteudo', [['Sem dados']]))

        def col_name(n):
            s = ''
            while n > 0:
                n, r = divmod(n - 1, 26)
                s = chr(65 + r) + s
            return s

        def make_sheet_xml(rows):
            parts = ['<?xml version="1.0" encoding="UTF-8" standalone="yes"?>',
                     '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>']
            for r_idx, row in enumerate(rows, 1):
                parts.append(f'<row r="{r_idx}">')
                for c_idx, val in enumerate(row, 1):
                    ref = f'{col_name(c_idx)}{r_idx}'
                    esc = html.escape(str(val))
                    parts.append(f'<c r="{ref}" t="inlineStr"><is><t>{esc}</t></is></c>')
                parts.append('</row>')
            parts.append('</sheetData></worksheet>')
            return ''.join(parts)

        with zipfile.ZipFile(out_path, 'w', zipfile.ZIP_DEFLATED) as z:
            overrides = ''.join(
                f'<Override PartName="/xl/worksheets/sheet{i}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
                for i in range(1, len(sheets) + 1)
            )
            z.writestr('[Content_Types].xml',
                '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
                '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
                '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package/relationships+xml"/>'
                '<Default Extension="xml" ContentType="application/xml"/>'
                '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
                + overrides + '</Types>')
            z.writestr('_rels/.rels',
                '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
                '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
                '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
                '</Relationships>')
            sheet_defs = ''.join(
                f'<sheet name="{html.escape(name[:31])}" sheetId="{i}" r:id="rId{i}"/>'
                for i, (name, _) in enumerate(sheets, 1)
            )
            z.writestr('xl/workbook.xml',
                '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
                '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
                'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
                f'<sheets>{sheet_defs}</sheets></workbook>')
            rels = ''.join(
                f'<Relationship Id="rId{i}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet{i}.xml"/>'
                for i in range(1, len(sheets) + 1)
            )
            z.writestr('xl/_rels/workbook.xml.rels',
                '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
                '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
                + rels + '</Relationships>')
            for i, (_, rows) in enumerate(sheets, 1):
                z.writestr(f'xl/worksheets/sheet{i}.xml', make_sheet_xml(rows))
        """

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = ["-c", script, tempMD.path, url.path]
        try? proc.run()
        proc.waitUntilExit()
    }

    // MARK: - HTML Converter

    private static func markdownToHTML(markdown: String, title: String) -> String {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var body = "<h1>\(escapeHTML(title))</h1>\n"
        var i = 0

        func inlineHTML(_ s: String) -> String {
            var out = escapeHTML(s)
            out = out.replacingOccurrences(of: #"\*\*(.+?)\*\*"#, with: "<strong>$1</strong>", options: .regularExpression)
            out = out.replacingOccurrences(of: #"\*(.+?)\*"#, with: "<em>$1</em>", options: .regularExpression)
            out = out.replacingOccurrences(of: #"`(.+?)`"#, with: "<code>$1</code>", options: .regularExpression)
            return out
        }

        while i < lines.count {
            let t = lines[i].trimmingCharacters(in: .whitespaces)
            if t.isEmpty { i += 1; continue }

            if t.hasPrefix("```") {
                i += 1
                var code: [String] = []
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(lines[i])
                    i += 1
                }
                if i < lines.count { i += 1 }
                body += "<pre><code>\(escapeHTML(code.joined(separator: "\n")))</code></pre>\n"
                continue
            }

            if t.contains("|"), i + 1 < lines.count, lines[i + 1].contains("-") && lines[i + 1].contains("|") {
                func split(_ r: String) -> [String] {
                    var s = r.trimmingCharacters(in: .whitespaces)
                    if s.hasPrefix("|") { s.removeFirst() }
                    if s.hasSuffix("|") { s.removeLast() }
                    return s.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                }
                let headers = split(t)
                i += 2
                body += "<table><thead><tr>" + headers.map { "<th>\(inlineHTML($0))</th>" }.joined() + "</tr></thead><tbody>"
                while i < lines.count && lines[i].contains("|") && !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                    let row = split(lines[i])
                    body += "<tr>" + headers.indices.map { idx in
                        "<td>\(inlineHTML(idx < row.count ? row[idx] : ""))</td>"
                    }.joined() + "</tr>"
                    i += 1
                }
                body += "</tbody></table>\n"
                continue
            }

            if t.hasPrefix("### ") { body += "<h3>\(inlineHTML(String(t.dropFirst(4))))</h3>\n"; i += 1; continue }
            if t.hasPrefix("## ") { body += "<h2>\(inlineHTML(String(t.dropFirst(3))))</h2>\n"; i += 1; continue }
            if t.hasPrefix("# ") { body += "<h1>\(inlineHTML(String(t.dropFirst(2))))</h1>\n"; i += 1; continue }

            if t.hasPrefix("- ") || t.hasPrefix("* ") {
                body += "<ul>"
                while i < lines.count {
                    let lt = lines[i].trimmingCharacters(in: .whitespaces)
                    if lt.hasPrefix("- ") || lt.hasPrefix("* ") {
                        body += "<li>\(inlineHTML(String(lt.dropFirst(2))))</li>"
                        i += 1
                    } else { break }
                }
                body += "</ul>\n"
                continue
            }

            body += "<p>\(inlineHTML(t))</p>\n"
            i += 1
        }

        return """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <style>
          body { font-family: -apple-system, Helvetica, Arial, sans-serif; font-size: 12pt; line-height: 1.5; color: #1a1a1a; }
          h1 { font-size: 18pt; color: #312e81; border-bottom: 1px solid #e5e7eb; padding-bottom: 6px; }
          h2 { font-size: 14pt; color: #1e1b4b; margin-top: 16px; }
          h3 { font-size: 12pt; color: #374151; margin-top: 12px; }
          code { background: #f3f4f6; padding: 1px 4px; border-radius: 4px; font-family: Menlo, monospace; font-size: 10pt; }
          pre { background: #f3f4f6; padding: 10px; border-radius: 6px; font-size: 9.5pt; }
          table { border-collapse: collapse; width: 100%; margin: 12px 0; font-size: 10.5pt; }
          th, td { border: 1px solid #d1d5db; padding: 6px 10px; text-align: left; }
          th { background: #eef2ff; font-weight: bold; }
          ul { margin: 6px 0 10px 20px; }
        </style>
        </head>
        <body>\(body)</body>
        </html>
        """
    }

    private static func escapeHTML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
         .replacingOccurrences(of: "<", with: "&lt;")
         .replacingOccurrences(of: ">", with: "&gt;")
    }
}
