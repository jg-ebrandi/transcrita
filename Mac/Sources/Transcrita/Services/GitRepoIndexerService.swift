import Foundation

enum GitRepoIndexerError: LocalizedError {
    case unreadableDirectory(String)
    case emptyRepository(String)

    var errorDescription: String? {
        switch self {
        case .unreadableDirectory(let name):
            return "Não foi possível acessar a pasta \"\(name)\"."
        case .emptyRepository(let name):
            return "Nenhum arquivo de código ou documentação encontrado em \"\(name)\"."
        }
    }
}

final class GitRepoIndexerService: @unchecked Sendable {
    private let allowedExtensions: Set<String> = [
        "md", "txt", "sql", "py", "ts", "tsx", "js", "jsx", "swift",
        "json", "yaml", "yml", "toml", "tf", "sh", "env", "example",
        "java", "kt", "go", "rs", "cs", "rb", "php", "r", "scala"
    ]

    private let priorityNames: [String] = [
        "readme.md", "architecture.md", "dbt_project.yml", "package.json",
        "pyproject.toml", "requirements.txt", "dockerfile", "docker-compose.yml",
        "makefile", "package.swift"
    ]

    private let ignoredDirs: Set<String> = [
        ".git", "node_modules", ".build", "build", "dist", "target",
        "venv", ".venv", "__pycache__", ".pytest_cache", ".next", ".nuxt",
        "pods", "deriveddata", ".idea", ".vscode"
    ]

    func indexDirectory(at url: URL) throws -> (title: String, fileName: String, text: String) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            throw GitRepoIndexerError.unreadableDirectory(url.lastPathComponent)
        }

        let repoName = url.lastPathComponent
        var sections: [String] = []
        sections.append("=== REPOSITÓRIO GIT / CÓDIGO: \(repoName) ===")
        sections.append("Caminho: \(url.path)")

        // 1. Git metadata (branch + recent commits) if it is a git repository
        let branch = runGit(in: url, args: ["rev-parse", "--abbrev-ref", "HEAD"])
        if let branch, !branch.isEmpty {
            sections.append("Branch atual: \(branch)")
        }
        if let log = runGit(in: url, args: ["log", "-n", "15", "--oneline"]), !log.isEmpty {
            sections.append("\nÚltimos commits:\n\(log)")
        }

        // 2. File list (prefer `git ls-files` so .gitignore is respected)
        var relativePaths: [String] = []
        if let tracked = runGit(in: url, args: ["ls-files"]), !tracked.isEmpty {
            relativePaths = tracked
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        } else {
            relativePaths = scanDirectory(url)
        }

        let textFiles = relativePaths.filter { path in
            let lower = path.lowercased()
            let ext = (lower as NSString).pathExtension
            let base = (lower as NSString).lastPathComponent
            return allowedExtensions.contains(ext) || priorityNames.contains(base)
        }

        guard !textFiles.isEmpty else {
            throw GitRepoIndexerError.emptyRepository(repoName)
        }

        // Include directory tree overview (up to 150 paths)
        let treePreview = textFiles.prefix(150).joined(separator: "\n")
        sections.append("\nEstrutura de arquivos (\(textFiles.count) arquivos relevantes):\n\(treePreview)")

        // 3. Sort files: priority docs/configs first, then SQL/code, then rest
        let sorted = textFiles.sorted { a, b in
            let pa = filePriority(a)
            let pb = filePriority(b)
            if pa != pb { return pa < pb }
            return a.localizedCaseInsensitiveCompare(b) == .orderedAscending
        }

        // 4. Read key file contents up to ~65,000 chars total
        var charBudget = 65_000
        sections.append("\n=== CONTEÚDO DOS ARQUIVOS PRINCIPAIS ===")
        for relPath in sorted {
            guard charBudget > 500 else { break }
            let fileURL = url.appendingPathComponent(relPath)
            guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            let slice = String(trimmed.prefix(min(3_500, charBudget)))
            sections.append("\n--- ARQUIVO: \(relPath) ---\n\(slice)")
            charBudget -= slice.count
        }

        return (
            title: "Repo: \(repoName)",
            fileName: "\(repoName) (Git)",
            text: sections.joined(separator: "\n")
        )
    }

    private func filePriority(_ path: String) -> Int {
        let lower = path.lowercased()
        let base = (lower as NSString).lastPathComponent
        if priorityNames.contains(base) { return 0 }
        let ext = (lower as NSString).pathExtension
        if ["md", "sql", "py", "ts", "swift", "yml", "yaml"].contains(ext) { return 1 }
        return 2
    }

    private func runGit(in dir: URL, args: [String]) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        proc.arguments = ["-C", dir.path] + args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }

    private func scanDirectory(_ root: URL) -> [String] {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var results: [String] = []
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"

        while let item = enumerator.nextObject() as? URL {
            let name = item.lastPathComponent.lowercased()
            if ignoredDirs.contains(name) {
                enumerator.skipDescendants()
                continue
            }
            let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if !isDir {
                let rel = item.path.replacingOccurrences(of: rootPath, with: "")
                results.append(rel)
            }
            if results.count >= 500 { break }
        }
        return results
    }
}
