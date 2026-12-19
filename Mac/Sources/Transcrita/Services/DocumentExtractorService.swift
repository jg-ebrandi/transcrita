import AppKit
import Foundation
import PDFKit

enum DocumentExtractorError: LocalizedError {
    case unreadableFile(String)

    var errorDescription: String? {
        switch self {
        case .unreadableFile(let name):
            return "Não foi possível ler o arquivo \"\(name)\"."
        }
    }
}

final class DocumentExtractorService: @unchecked Sendable {
    func extract(from url: URL) throws -> (title: String, text: String, ext: String) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw DocumentExtractorError.unreadableFile(url.lastPathComponent)
        }

        let ext = url.pathExtension.lowercased()
        let title = (url.lastPathComponent as NSString).deletingPathExtension
        var extracted = ""

        switch ext {
        case "pdf":
            extracted = extractPDF(url: url)
        case "xlsx":
            extracted = extractXLSX(url: url)
        case "docx":
            let txt = extractWithTextUtil(url: url)
            extracted = txt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? extractOpenXML(url: url, innerPathPattern: "word/document.xml")
                : txt
        case "pptx":
            extracted = extractPowerPoint(url: url)
        case "doc", "rtf", "rtfd", "odt", "html", "htm":
            extracted = extractWithTextUtil(url: url)
            if extracted.isEmpty, let attr = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) {
                extracted = attr.string
            }
        default:
            if let utf8 = try? String(contentsOf: url, encoding: .utf8) {
                extracted = utf8
            } else if let latin1 = try? String(contentsOf: url, encoding: .isoLatin1) {
                extracted = latin1
            } else {
                extracted = extractWithTextUtil(url: url)
            }
        }

        let clean = extracted.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty {
            return (title, "[Arquivo anexado: \(url.lastPathComponent) — formato binário sem texto extraível]", ext)
        }
        return (title, clean, ext)
    }

    private func extractPDF(url: URL) -> String {
        guard let doc = PDFDocument(url: url) else { return "" }
        var pages: [String] = []
        for i in 0..<doc.pageCount {
            if let pageText = doc.page(at: i)?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
               !pageText.isEmpty {
                pages.append("[Página \(i + 1)]\n\(pageText)")
            }
        }
        return pages.joined(separator: "\n\n")
    }

    private func extractXLSX(url: URL) -> String {
        // Use macOS built-in python3 zipfile + ElementTree to cleanly parse sharedStrings + all sheets
        let script = """
        import sys, zipfile, xml.etree.ElementTree as ET
        path = sys.argv[1]
        with zipfile.ZipFile(path) as z:
            shared = []
            if 'xl/sharedStrings.xml' in z.namelist():
                root = ET.fromstring(z.read('xl/sharedStrings.xml'))
                for si in root.iter():
                    if si.tag.endswith('}si'):
                        shared.append(''.join(t.text or '' for t in si.iter() if t.tag.endswith('}t')))
            sheets = sorted([n for n in z.namelist() if n.startswith('xl/worksheets/sheet') and n.endswith('.xml')],
                            key=lambda s: int(''.join(c for c in s if c.isdigit()) or '0'))
            out = []
            for idx, sname in enumerate(sheets, 1):
                root = ET.fromstring(z.read(sname))
                rows = []
                for row in root.iter():
                    if row.tag.endswith('}row'):
                        vals = []
                        for c in row:
                            if not c.tag.endswith('}c'):
                                continue
                            t = c.attrib.get('t', '')
                            v_el = next((ch for ch in c if ch.tag.endswith('}v')), None)
                            is_el = next((ch for ch in c if ch.tag.endswith('}is')), None)
                            val = ''
                            if t == 's' and v_el is not None and v_el.text:
                                i = int(v_el.text)
                                val = shared[i] if 0 <= i < len(shared) else ''
                            elif t == 'inlineStr' and is_el is not None:
                                val = ''.join(x.text or '' for x in is_el.iter() if x.tag.endswith('}t'))
                            elif v_el is not None and v_el.text:
                                val = v_el.text
                            if val.strip():
                                vals.append(val.strip())
                        if vals:
                            rows.append(' | '.join(vals))
                if rows:
                    out.append(f'[Planilha {idx}]\\n' + '\\n'.join(rows))
            print('\\n\\n'.join(out))
        """

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = ["-c", script, url.path]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }

    private func extractWithTextUtil(url: URL) -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/textutil")
        proc.arguments = ["-convert", "txt", "-stdout", url.path]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }

    private func extractOpenXML(url: URL, innerPathPattern: String) -> String {
        guard let xml = unzipEntry(zipURL: url, entry: innerPathPattern) else { return "" }
        return stripXMLTags(xml)
    }

    private func extractPowerPoint(url: URL) -> String {
        let listProc = Process()
        listProc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        listProc.arguments = ["-Z1", url.path]
        let pipe = Pipe()
        listProc.standardOutput = pipe
        listProc.standardError = Pipe()
        try? listProc.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        listProc.waitUntilExit()

        let entries = (String(data: data, encoding: .utf8) ?? "")
            .components(separatedBy: "\n")
            .filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }
            .sorted { a, b in
                let na = Int(a.filter(\.isNumber)) ?? 0
                let nb = Int(b.filter(\.isNumber)) ?? 0
                return na < nb
            }

        var slides: [String] = []
        for (idx, entry) in entries.enumerated() {
            if let xml = unzipEntry(zipURL: url, entry: entry) {
                let text = stripXMLTags(xml)
                if !text.isEmpty {
                    slides.append("[Slide \(idx + 1)]\n\(text)")
                }
            }
        }
        return slides.joined(separator: "\n\n")
    }

    private func unzipEntry(zipURL: URL, entry: String) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        proc.arguments = ["-p", zipURL.path, entry]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }

    private func stripXMLTags(_ xml: String) -> String {
        var text = xml
            .replacingOccurrences(of: "</w:p>", with: "\n")
            .replacingOccurrences(of: "</a:p>", with: "\n")
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        text = text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
        let lines = text
            .components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.joined(separator: "\n")
    }
}
