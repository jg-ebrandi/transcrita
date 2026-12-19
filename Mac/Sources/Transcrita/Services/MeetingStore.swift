import Foundation

/// Pacote portátil para exportar e importar um projeto completo (projeto + reuniões + documentos + chat).
struct ProjectExportBundle: Codable, Sendable {
    var version: Int = 1
    var exportedAt: Date = Date()
    var project: Project
    var meetings: [Meeting]
    var documents: [KnowledgeDocument]
    var chatHistory: [NotebookChatMessage]
}

@MainActor
final class MeetingStore: ObservableObject {
    @Published private(set) var meetings: [Meeting] = []
    @Published private(set) var projects: [Project] = []
    @Published private(set) var scopeSummaries: [String: ProjectSummary] = [:]
    @Published private(set) var documents: [KnowledgeDocument] = []
    @Published private(set) var chatHistories: [String: [NotebookChatMessage]] = [:]

    private var meetingsByID: [UUID: Meeting] = [:]
    private var projectsByID: [UUID: Project] = [:]

    private var meetingURLs: [UUID: URL] = [:]
    private var projectURLs: [UUID: URL] = [:]
    private var documentURLs: [UUID: URL] = [:]

    private(set) var rootDirectory: URL
    private var scopeSummariesURL: URL
    private var chatHistoriesURL: URL

    private let ioQueue = DispatchQueue(label: "com.transcrita.store.io", qos: .utility)
    private var pendingMeetingWrites: [UUID: DispatchWorkItem] = [:]

    init(rootDirectory: URL = AppSettings.defaultDataDirectory) {
        self.rootDirectory = rootDirectory
        self.scopeSummariesURL = rootDirectory.appendingPathComponent("ScopeSummaries.json")
        self.chatHistoriesURL = rootDirectory.appendingPathComponent("ChatHistories.json")

        try? FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        loadAll()
    }

    var meetingsFolderPath: String { rootDirectory.path }

    // MARK: - Hierarchical Folder Paths (Consultoria / Cliente / Área / Projeto)

    nonisolated static func sanitize(_ raw: String, fallback: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = raw
            .components(separatedBy: invalid)
            .joined(separator: "-")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        let limited = String(cleaned.prefix(60)).trimmingCharacters(in: .whitespacesAndNewlines)
        return limited.isEmpty ? fallback : limited
    }

    private func projectFolderURL(for project: Project) -> URL {
        var url = rootDirectory
        url.appendPathComponent(Self.sanitize(project.consultancy, fallback: "Sem Consultoria"), isDirectory: true)
        url.appendPathComponent(Self.sanitize(project.client, fallback: "Sem Cliente"), isDirectory: true)
        if !project.area.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            url.appendPathComponent(Self.sanitize(project.area, fallback: "Geral"), isDirectory: true)
        }
        url.appendPathComponent(Self.sanitize(project.name, fallback: project.id.uuidString), isDirectory: true)
        return url
    }

    private func scopeFolderURL(forScopeKey sk: String) -> URL? {
        if sk.hasPrefix("consultancy:") {
            let c = String(sk.dropFirst("consultancy:".count))
            return rootDirectory.appendingPathComponent(Self.sanitize(c, fallback: "Sem Consultoria"), isDirectory: true)
        }
        if sk.hasPrefix("client:") {
            let parts = String(sk.dropFirst("client:".count)).split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            let c = parts.first ?? ""
            let cl = parts.count > 1 ? parts[1] : ""
            return rootDirectory
                .appendingPathComponent(Self.sanitize(c, fallback: "Sem Consultoria"), isDirectory: true)
                .appendingPathComponent(Self.sanitize(cl, fallback: "Sem Cliente"), isDirectory: true)
        }
        if sk.hasPrefix("area:") {
            let parts = String(sk.dropFirst("area:".count)).split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            let c = parts.first ?? ""
            let cl = parts.count > 1 ? parts[1] : ""
            let ar = parts.count > 2 ? parts[2] : ""
            return rootDirectory
                .appendingPathComponent(Self.sanitize(c, fallback: "Sem Consultoria"), isDirectory: true)
                .appendingPathComponent(Self.sanitize(cl, fallback: "Sem Cliente"), isDirectory: true)
                .appendingPathComponent(Self.sanitize(ar, fallback: "Área"), isDirectory: true)
        }
        return nil
    }

    private func targetProjectFileURL(for project: Project) -> URL {
        projectFolderURL(for: project).appendingPathComponent("projeto.json")
    }

    private func targetMeetingFileURL(for meeting: Meeting) -> URL {
        let dir: URL
        if let pid = meeting.projectID, let proj = projectsByID[pid] {
            dir = projectFolderURL(for: proj).appendingPathComponent("Reuniões", isDirectory: true)
        } else if let sk = meeting.scopeKey, !sk.isEmpty, let scopeDir = scopeFolderURL(forScopeKey: sk) {
            dir = scopeDir.appendingPathComponent("Reuniões Gerais", isDirectory: true)
        } else {
            dir = rootDirectory.appendingPathComponent("Sem Projeto/Reuniões", isDirectory: true)
        }
        let shortID = String(meeting.id.uuidString.prefix(8))
        let name = Self.sanitize(meeting.title, fallback: "Reunião")
        return dir.appendingPathComponent("\(name)_\(shortID).json")
    }

    private func targetDocumentFileURL(for doc: KnowledgeDocument) -> URL {
        let dir: URL
        if let pid = doc.projectID, let proj = projectsByID[pid] {
            dir = projectFolderURL(for: proj).appendingPathComponent("Documentos", isDirectory: true)
        } else if let sk = doc.scopeKey, !sk.isEmpty, let scopeDir = scopeFolderURL(forScopeKey: sk) {
            dir = scopeDir.appendingPathComponent("Documentos Gerais", isDirectory: true)
        } else {
            dir = rootDirectory.appendingPathComponent("Sem Projeto/Documentos", isDirectory: true)
        }
        let shortID = String(doc.id.uuidString.prefix(8))
        let name = Self.sanitize((doc.fileName as NSString).deletingPathExtension, fallback: "Documento")
        return dir.appendingPathComponent("\(name)_\(shortID).json")
    }

    // MARK: - Relocate Storage (PC / Pendrive / Drive / Nuvem)

    func relocateStorage(to newRoot: URL, migrateExisting: Bool) throws {
        guard newRoot.standardizedFileURL != rootDirectory.standardizedFileURL else { return }

        flushPendingWritesSync()

        let fm = FileManager.default
        try fm.createDirectory(at: newRoot, withIntermediateDirectories: true)

        let oldRoot = rootDirectory
        rootDirectory = newRoot
        scopeSummariesURL = newRoot.appendingPathComponent("ScopeSummaries.json")
        chatHistoriesURL = newRoot.appendingPathComponent("ChatHistories.json")

        if migrateExisting {
            let projectsSnapshot = projects
            let meetingsSnapshot = meetings
            let docsSnapshot = documents
            let scopeSnap = scopeSummaries
            let chatSnap = chatHistories

            // Escreve tudo já organizado na nova pasta
            for p in projectsSnapshot {
                let target = targetProjectFileURL(for: p)
                Self.writeSync(p, to: target)
                projectURLs[p.id] = target
            }
            for m in meetingsSnapshot {
                let target = targetMeetingFileURL(for: m)
                Self.writeSync(m, to: target)
                meetingURLs[m.id] = target
            }
            for d in docsSnapshot {
                let target = targetDocumentFileURL(for: d)
                Self.writeSync(d, to: target)
                documentURLs[d.id] = target
            }
            if !scopeSnap.isEmpty, !fm.fileExists(atPath: scopeSummariesURL.path) {
                Self.writeSync(scopeSnap, to: scopeSummariesURL)
            }
            if !chatSnap.isEmpty, !fm.fileExists(atPath: chatHistoriesURL.path) {
                Self.writeSync(chatSnap, to: chatHistoriesURL)
            }
            _ = oldRoot
        }

        loadAll()
    }

    // MARK: - Export & Import Project Bundle

    func exportProjectBundle(_ project: Project) -> ProjectExportBundle {
        let projMeetings = meetings(inProject: project.id)
        let projDocs = documents.filter { $0.projectID == project.id }
        let chat = chatHistories["project:\(project.id.uuidString)"] ?? []
        return ProjectExportBundle(
            project: project,
            meetings: projMeetings,
            documents: projDocs,
            chatHistory: chat
        )
    }

    func importProjectBundle(from url: URL) throws -> Project {
        let data = try Data(contentsOf: url)
        let dec = Self.makeDecoder()
        let bundle = try dec.decode(ProjectExportBundle.self, from: data)

        // Se já existir um projeto com mesmo ID, cria novo ID para não sobrescrever sem querer
        let existingSameID = projectsByID[bundle.project.id] != nil
        var importedProject = bundle.project
        if existingSameID {
            importedProject.id = UUID()
        }
        saveProject(importedProject)

        for var m in bundle.meetings {
            if existingSameID || meetingsByID[m.id] != nil {
                m.id = UUID()
            }
            m.projectID = importedProject.id
            m.scopeKey = nil
            save(m)
        }

        for var d in bundle.documents {
            if existingSameID || documents.contains(where: { $0.id == d.id }) {
                d = KnowledgeDocument(
                    id: UUID(),
                    title: d.title,
                    fileName: d.fileName,
                    fileExtension: d.fileExtension,
                    extractedText: d.extractedText,
                    addedAt: d.addedAt,
                    projectID: importedProject.id,
                    scopeKey: nil,
                    sourcePath: d.sourcePath
                )
            } else {
                d.projectID = importedProject.id
                d.scopeKey = nil
            }
            saveDocument(d)
        }

        if !bundle.chatHistory.isEmpty {
            let chatKey = "project:\(importedProject.id.uuidString)"
            chatHistories[chatKey] = bundle.chatHistory
            writeAsync(chatHistories, to: chatHistoriesURL)
        }

        return importedProject
    }

    // MARK: - Loading

    func loadAll() {
        let dec = Self.makeDecoder()
        let fm = FileManager.default

        var loadedProjects: [Project] = []
        var loadedMeetings: [Meeting] = []
        var loadedDocs: [KnowledgeDocument] = []
        var pURLs: [UUID: URL] = [:]
        var mURLs: [UUID: URL] = [:]
        var dURLs: [UUID: URL] = [:]
        var legacyFilesToMigrate: [URL] = []

        if let enumerator = fm.enumerator(
            at: rootDirectory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let fileURL as URL in enumerator {
                guard fileURL.pathExtension.lowercased() == "json" else { continue }
                let name = fileURL.lastPathComponent
                if name == "ScopeSummaries.json" || name == "ChatHistories.json" || name == "speakers.json" {
                    continue
                }

                let parentName = fileURL.deletingLastPathComponent().lastPathComponent
                guard let data = try? Data(contentsOf: fileURL) else { continue }

                if name == "projeto.json" || parentName == "Projects" {
                    if let p = try? dec.decode(Project.self, from: data) {
                        loadedProjects.append(p)
                        pURLs[p.id] = fileURL
                        if parentName == "Projects" { legacyFilesToMigrate.append(fileURL) }
                    }
                } else if parentName == "Reuniões" || parentName == "Reuniões Gerais" || parentName == "Meetings" {
                    if let m = try? dec.decode(Meeting.self, from: data) {
                        loadedMeetings.append(m)
                        mURLs[m.id] = fileURL
                        if parentName == "Meetings" { legacyFilesToMigrate.append(fileURL) }
                    }
                } else if parentName == "Documentos" || parentName == "Documentos Gerais" || parentName == "Documents" {
                    if let d = try? dec.decode(KnowledgeDocument.self, from: data) {
                        loadedDocs.append(d)
                        dURLs[d.id] = fileURL
                        if parentName == "Documents" { legacyFilesToMigrate.append(fileURL) }
                    }
                }
            }
        }

        let sortedProj = sortedProjects(loadedProjects)
        let sortedMeet = loadedMeetings.sorted { $0.startedAt > $1.startedAt }
        let sortedDocs = loadedDocs.sorted { $0.addedAt > $1.addedAt }

        projects = sortedProj
        projectsByID = Dictionary(uniqueKeysWithValues: sortedProj.map { ($0.id, $0) })
        projectURLs = pURLs

        meetings = sortedMeet
        meetingsByID = Dictionary(uniqueKeysWithValues: sortedMeet.map { ($0.id, $0) })
        meetingURLs = mURLs

        documents = sortedDocs
        documentURLs = dURLs

        if let data = try? Data(contentsOf: scopeSummariesURL),
           let decoded = try? dec.decode([String: ProjectSummary].self, from: data) {
            scopeSummaries = decoded
        } else {
            scopeSummaries = [:]
        }

        if let data = try? Data(contentsOf: chatHistoriesURL),
           let decoded = try? dec.decode([String: [NotebookChatMessage]].self, from: data) {
            chatHistories = decoded
        } else {
            chatHistories = [:]
        }

        // Migra arquivos antigos da estrutura plana (Meetings/, Projects/, Documents/) para pastas por hierarquia
        if !legacyFilesToMigrate.isEmpty {
            migrateLegacyStructure(legacyFilesToMigrate)
        }
    }

    private func migrateLegacyStructure(_ legacyURLs: [URL]) {
        for p in projects {
            let target = targetProjectFileURL(for: p)
            if projectURLs[p.id] != target {
                Self.writeSync(p, to: target)
                projectURLs[p.id] = target
            }
        }
        for m in meetings {
            let target = targetMeetingFileURL(for: m)
            if meetingURLs[m.id] != target {
                Self.writeSync(m, to: target)
                meetingURLs[m.id] = target
            }
        }
        for d in documents {
            let target = targetDocumentFileURL(for: d)
            if documentURLs[d.id] != target {
                Self.writeSync(d, to: target)
                documentURLs[d.id] = target
            }
        }
        let fm = FileManager.default
        for oldURL in legacyURLs {
            try? fm.removeItem(at: oldURL)
        }
        for legacyFolder in ["Meetings", "Projects", "Documents"] {
            let dir = rootDirectory.appendingPathComponent(legacyFolder, isDirectory: true)
            if let contents = try? fm.contentsOfDirectory(atPath: dir.path), contents.isEmpty {
                try? fm.removeItem(at: dir)
            }
        }
    }

    nonisolated private static func makeEncoder() -> JSONEncoder {
        let enc = JSONEncoder()
        enc.outputFormatting = []
        enc.dateEncodingStrategy = .iso8601
        return enc
    }

    nonisolated private static func makeDecoder() -> JSONDecoder {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }

    // MARK: - Documents & Chat

    func saveDocument(_ doc: KnowledgeDocument) {
        if let idx = documents.firstIndex(where: { $0.id == doc.id }) {
            documents[idx] = doc
        } else {
            documents.insert(doc, at: 0)
        }
        let oldURL = documentURLs[doc.id]
        let target = targetDocumentFileURL(for: doc)
        documentURLs[doc.id] = target
        ioQueue.async {
            if let oldURL, oldURL != target {
                try? FileManager.default.removeItem(at: oldURL)
            }
            Self.writeSync(doc, to: target)
        }
    }

    func deleteDocument(_ doc: KnowledgeDocument) {
        documents.removeAll { $0.id == doc.id }
        let url = documentURLs.removeValue(forKey: doc.id) ?? targetDocumentFileURL(for: doc)
        ioQueue.async { try? FileManager.default.removeItem(at: url) }
    }

    func appendChatMessage(_ message: NotebookChatMessage, forKey key: String) {
        var list = chatHistories[key] ?? []
        list.append(message)
        chatHistories[key] = list
        writeAsync(chatHistories, to: chatHistoriesURL)
    }

    func clearChat(forKey key: String) {
        chatHistories[key] = []
        writeAsync(chatHistories, to: chatHistoriesURL)
    }

    func saveScopeSummary(_ summary: ProjectSummary, forKey key: String) {
        scopeSummaries[key] = summary
        writeAsync(scopeSummaries, to: scopeSummariesURL)
    }

    private func sortedProjects(_ list: [Project]) -> [Project] {
        list.sorted {
            let a = ($0.consultancy.lowercased(), $0.client.lowercased(), $0.area.lowercased(), $0.name.lowercased())
            let b = ($1.consultancy.lowercased(), $1.client.lowercased(), $1.area.lowercased(), $1.name.lowercased())
            return a < b
        }
    }

    // MARK: - Meetings

    func meeting(_ id: UUID) -> Meeting? {
        meetingsByID[id]
    }

    func meetings(inProject projectID: UUID?) -> [Meeting] {
        if projectID == nil {
            return meetings.filter { $0.projectID == nil && ($0.scopeKey ?? "").isEmpty }
        }
        return meetings.filter { $0.projectID == projectID }
    }

    func save(_ meeting: Meeting) {
        meetingsByID[meeting.id] = meeting
        if let index = meetings.firstIndex(where: { $0.id == meeting.id }) {
            meetings[index] = meeting
        } else {
            meetings.append(meeting)
        }
        meetings.sort { $0.startedAt > $1.startedAt }

        let oldURL = meetingURLs[meeting.id]
        let target = targetMeetingFileURL(for: meeting)
        meetingURLs[meeting.id] = target

        pendingMeetingWrites[meeting.id]?.cancel()
        let work = DispatchWorkItem {
            if let oldURL, oldURL != target {
                try? FileManager.default.removeItem(at: oldURL)
            }
            Self.writeSync(meeting, to: target)
        }
        pendingMeetingWrites[meeting.id] = work
        ioQueue.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// Applies a change on top of the LATEST stored version.
    func update(_ id: UUID, _ change: (inout Meeting) -> Void) {
        guard var meeting = meeting(id) else { return }
        change(&meeting)
        save(meeting)
    }

    func delete(_ meeting: Meeting) {
        pendingMeetingWrites[meeting.id]?.cancel()
        pendingMeetingWrites.removeValue(forKey: meeting.id)
        meetingsByID.removeValue(forKey: meeting.id)
        meetings.removeAll { $0.id == meeting.id }
        let url = meetingURLs.removeValue(forKey: meeting.id) ?? targetMeetingFileURL(for: meeting)
        ioQueue.async { try? FileManager.default.removeItem(at: url) }
    }

    // MARK: - Projects

    func project(_ id: UUID) -> Project? {
        projectsByID[id]
    }

    func saveProject(_ project: Project) {
        var updated = project
        updated.updatedAt = Date()
        projectsByID[updated.id] = updated
        if let index = projects.firstIndex(where: { $0.id == updated.id }) {
            projects[index] = updated
        } else {
            projects.append(updated)
        }
        projects = sortedProjects(projects)

        let oldProjectURL = projectURLs[updated.id]
        let target = targetProjectFileURL(for: updated)
        projectURLs[updated.id] = target

        ioQueue.async {
            if let oldProjectURL, oldProjectURL != target {
                try? FileManager.default.removeItem(at: oldProjectURL)
            }
            Self.writeSync(updated, to: target)
        }

        // Se o projeto mudou de nome/consultoria/cliente/área, move suas reuniões e documentos para a nova pasta
        if let oldProjectURL, oldProjectURL != target {
            for m in meetings(inProject: updated.id) {
                save(m)
            }
            for d in documents where d.projectID == updated.id {
                saveDocument(d)
            }
        }
    }

    func updateProject(_ id: UUID, _ change: (inout Project) -> Void) {
        guard var project = project(id) else { return }
        change(&project)
        saveProject(project)
    }

    /// Deletes the folder. Its meetings are either deleted too or moved to "Sem projeto".
    func deleteProject(_ id: UUID, deleteMeetings: Bool) {
        for meeting in meetings(inProject: id) {
            if deleteMeetings {
                delete(meeting)
            } else {
                update(meeting.id) { $0.projectID = nil }
            }
        }
        if let proj = projectsByID[id] {
            let folder = projectFolderURL(for: proj)
            let oldURL = projectURLs.removeValue(forKey: id) ?? targetProjectFileURL(for: proj)
            ioQueue.async {
                try? FileManager.default.removeItem(at: oldURL)
                if let contents = try? FileManager.default.contentsOfDirectory(atPath: folder.path), contents.isEmpty {
                    try? FileManager.default.removeItem(at: folder)
                }
            }
        }
        projectsByID.removeValue(forKey: id)
        projects.removeAll { $0.id == id }
    }

    // MARK: - Suggestions

    var allTags: [String] {
        let tags = meetings.flatMap { $0.tags } + projects.flatMap { $0.tags }
        return Array(Set(tags)).sorted { $0.lowercased() < $1.lowercased() }
    }

    var consultancies: [String] {
        Array(Set(projects.map { $0.consultancy }.filter { !$0.isEmpty })).sorted()
    }

    func clients(forConsultancy consultancy: String) -> [String] {
        let list = projects
            .filter { consultancy.isEmpty || $0.consultancy == consultancy }
            .map { $0.client }
            .filter { !$0.isEmpty }
        return Array(Set(list)).sorted()
    }

    func areas(forConsultancy consultancy: String, client: String) -> [String] {
        let list = projects
            .filter {
                (consultancy.isEmpty || $0.consultancy == consultancy) &&
                (client.isEmpty || $0.client == client)
            }
            .map { $0.area }
            .filter { !$0.isEmpty }
        return Array(Set(list)).sorted()
    }

    struct FolderTarget: Identifiable, Hashable {
        let id: String
        let label: String
        let projectID: UUID?
        let scopeKey: String?
    }

    /// All destination folders (Consultancies, Clients, Areas, and Projects) for moving/importing meetings.
    var allFolderTargets: [FolderTarget] {
        var targets: [FolderTarget] = []
        let consList = consultancies
        for c in consList {
            targets.append(FolderTarget(id: "scope:consultancy:\(c)", label: c, projectID: nil, scopeKey: "consultancy:\(c)"))
            for cl in clients(forConsultancy: c) {
                targets.append(FolderTarget(id: "scope:client:\(c)|\(cl)", label: "\(c) › \(cl)", projectID: nil, scopeKey: "client:\(c)|\(cl)"))
                for ar in areas(forConsultancy: c, client: cl) {
                    targets.append(FolderTarget(id: "scope:area:\(c)|\(cl)|\(ar)", label: "\(c) › \(cl) › \(ar)", projectID: nil, scopeKey: "area:\(c)|\(cl)|\(ar)"))
                }
            }
        }
        for p in projects {
            targets.append(FolderTarget(id: "proj:\(p.id.uuidString)", label: p.fullPath, projectID: p.id, scopeKey: nil))
        }
        return targets
    }

    // MARK: - Disk

    func flushPendingWritesSync() {
        for (_, work) in pendingMeetingWrites {
            work.cancel()
        }
        pendingMeetingWrites.removeAll()
        let snapshot = meetings
        let urls = meetingURLs
        ioQueue.sync {
            for m in snapshot {
                if let target = urls[m.id] {
                    Self.writeSync(m, to: target)
                }
            }
        }
    }

    private func writeAsync<T: Encodable & Sendable>(_ value: T, to url: URL) {
        ioQueue.async {
            Self.writeSync(value, to: url)
        }
    }

    nonisolated private static func writeSync<T: Encodable>(_ value: T, to url: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = makeEncoder()
        if let data = try? enc.encode(value) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
