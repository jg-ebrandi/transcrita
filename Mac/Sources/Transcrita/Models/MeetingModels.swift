import Foundation

// MARK: - Transcript

enum AudioSourceKind: String, Codable, Sendable {
    case microphone = "Você"
    case system = "Sistema"
    case video = "Vídeo"
    case imported = "Texto"
}

enum MeetingKind: String, Codable, Sendable {
    case live       // recorded in the app
    case video      // imported video / audio file
    case text       // imported transcript
    case combined   // summary built from several sources
}

struct TranscriptSegment: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    /// Seconds from the start. Negative means "no timestamp" (imported text).
    let timestamp: TimeInterval
    let source: AudioSourceKind
    var text: String
    var isFinal: Bool
    /// Nome do falante identificado pela voz (ex.: "Maria", "Participante 2"). nil = usar a fonte de áudio.
    var speaker: String?
    /// Impressão vocal local usada para reconhecer/mesclar falantes depois.
    var voiceprint: [Float]?

    init(
        id: UUID = UUID(),
        timestamp: TimeInterval,
        source: AudioSourceKind,
        text: String,
        isFinal: Bool = true,
        speaker: String? = nil,
        voiceprint: [Float]? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.source = source
        self.text = text
        self.isFinal = isFinal
        self.speaker = speaker
        self.voiceprint = voiceprint
    }

    /// Rótulo exibido: nome do falante ou, se não identificado, a fonte do áudio (vazio para texto importado).
    var speakerLabel: String {
        if let speaker, !speaker.isEmpty { return speaker }
        return source == .imported ? "" : source.rawValue
    }

    var hasTimestamp: Bool { timestamp >= 0 }

    var formattedTimestamp: String {
        guard hasTimestamp else { return "" }
        let totalSeconds = Int(timestamp)
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, seconds) }
        return String(format: "%02d:%02d", minutes, seconds)
    }
}

// MARK: - AI outputs

struct KeyQuestion: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    let text: String
    let rationale: String
    let createdAt: Date
    var isPinned: Bool
    var isDismissed: Bool

    init(
        id: UUID = UUID(),
        text: String,
        rationale: String = "",
        createdAt: Date = Date(),
        isPinned: Bool = false,
        isDismissed: Bool = false
    ) {
        self.id = id
        self.text = text
        self.rationale = rationale
        self.createdAt = createdAt
        self.isPinned = isPinned
        self.isDismissed = isDismissed
    }
}

struct ActionTask: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    var title: String
    var owner: String
    var priority: String
    var dueDate: String
    var isCompleted: Bool

    init(
        id: UUID = UUID(),
        title: String,
        owner: String = "A definir",
        priority: String = "Média",
        dueDate: String = "",
        isCompleted: Bool = false
    ) {
        self.id = id
        self.title = title
        self.owner = owner
        self.priority = priority
        self.dueDate = dueDate
        self.isCompleted = isCompleted
    }
}

struct BacklogItem: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    var title: String
    var description: String
    var category: String

    init(id: UUID = UUID(), title: String, description: String = "", category: String = "Ideia") {
        self.id = id
        self.title = title
        self.description = description
        self.category = category
    }
}

struct MeetingSummary: Codable, Sendable, Equatable {
    var title: String
    var executiveSummary: String
    var observations: [String]
    var decisions: [String]
    var tasks: [ActionTask]
    var backlog: [BacklogItem]
    var generatedAt: Date

    init(
        title: String = "",
        executiveSummary: String = "",
        observations: [String] = [],
        decisions: [String] = [],
        tasks: [ActionTask] = [],
        backlog: [BacklogItem] = [],
        generatedAt: Date = Date()
    ) {
        self.title = title
        self.executiveSummary = executiveSummary
        self.observations = observations
        self.decisions = decisions
        self.tasks = tasks
        self.backlog = backlog
        self.generatedAt = generatedAt
    }
}

// MARK: - Meeting

struct Meeting: Identifiable, Codable, Sendable, Equatable {
    var id: UUID
    var title: String
    let startedAt: Date
    var endedAt: Date?
    var durationSeconds: TimeInterval
    var segments: [TranscriptSegment]
    var originalSegments: [TranscriptSegment]?
    var keyQuestions: [KeyQuestion]
    var summary: MeetingSummary?

    // Organization
    var projectID: UUID?
    var scopeKey: String?          // direct umbrella folder (e.g. "area:Consultoria|Cliente|Área")
    var tags: [String]
    var userIntent: String
    var notes: String
    var kind: MeetingKind
    var sourceName: String          // original file name for imports
    var sourceMediaPath: String?    // optional path to imported video/audio
    var sourceMeetingIDs: [UUID]    // for combined summaries

    init(
        id: UUID = UUID(),
        title: String = "Nova Reunião",
        startedAt: Date = Date(),
        endedAt: Date? = nil,
        durationSeconds: TimeInterval = 0,
        segments: [TranscriptSegment] = [],
        originalSegments: [TranscriptSegment]? = nil,
        keyQuestions: [KeyQuestion] = [],
        summary: MeetingSummary? = nil,
        projectID: UUID? = nil,
        scopeKey: String? = nil,
        tags: [String] = [],
        userIntent: String = "",
        notes: String = "",
        kind: MeetingKind = .live,
        sourceName: String = "",
        sourceMediaPath: String? = nil,
        sourceMeetingIDs: [UUID] = []
    ) {
        self.id = id
        self.title = title
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.durationSeconds = durationSeconds
        self.segments = segments
        self.originalSegments = originalSegments
        self.keyQuestions = keyQuestions
        self.summary = summary
        self.projectID = projectID
        self.scopeKey = scopeKey
        self.tags = tags
        self.userIntent = userIntent
        self.notes = notes
        self.kind = kind
        self.sourceName = sourceName
        self.sourceMediaPath = sourceMediaPath
        self.sourceMeetingIDs = sourceMeetingIDs
    }

    // Tolerant decoding: meetings saved by older versions don't have the organization fields.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Reunião"
        startedAt = try c.decodeIfPresent(Date.self, forKey: .startedAt) ?? Date()
        endedAt = try c.decodeIfPresent(Date.self, forKey: .endedAt)
        durationSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .durationSeconds) ?? 0
        segments = try c.decodeIfPresent([TranscriptSegment].self, forKey: .segments) ?? []
        originalSegments = try c.decodeIfPresent([TranscriptSegment].self, forKey: .originalSegments)
        keyQuestions = try c.decodeIfPresent([KeyQuestion].self, forKey: .keyQuestions) ?? []
        summary = try c.decodeIfPresent(MeetingSummary.self, forKey: .summary)
        projectID = try c.decodeIfPresent(UUID.self, forKey: .projectID)
        scopeKey = try c.decodeIfPresent(String.self, forKey: .scopeKey)
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        userIntent = try c.decodeIfPresent(String.self, forKey: .userIntent) ?? ""
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        kind = try c.decodeIfPresent(MeetingKind.self, forKey: .kind) ?? .live
        sourceName = try c.decodeIfPresent(String.self, forKey: .sourceName) ?? ""
        sourceMeetingIDs = try c.decodeIfPresent([UUID].self, forKey: .sourceMeetingIDs) ?? []
    }

    var hasTranscript: Bool {
        segments.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// Versão original intacta da transcrição, sem nenhuma correção ou refinamento posterior.
    var rawOriginalSegments: [TranscriptSegment] {
        originalSegments ?? segments
    }

    var hasRefinedTranscript: Bool {
        guard let orig = originalSegments, !orig.isEmpty else { return false }
        return orig.map(\.text) != segments.map(\.text)
    }

    /// Transcript in the form sent to the AI.
    var fullTranscriptText: String {
        segments
            .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { seg in
                let time = seg.formattedTimestamp.isEmpty ? "" : "[\(seg.formattedTimestamp)] "
                let label = seg.speakerLabel.isEmpty ? "" : "[\(seg.speakerLabel)] "
                return time + label + seg.text
            }
            .joined(separator: "\n")
    }

    /// Clean text to paste elsewhere. Same-speaker lines are merged when timestamps are omitted.
    func transcriptPlainText(includeTimestamps: Bool, useOriginal: Bool = false) -> String {
        let sourceSegments = useOriginal ? rawOriginalSegments : segments
        var lines: [String] = []
        var lastLabel: String?

        for segment in sourceSegments {
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let label = segment.speakerLabel.isEmpty ? "" : "\(segment.speakerLabel): "

            if includeTimestamps {
                let time = segment.formattedTimestamp.isEmpty ? "" : "[\(segment.formattedTimestamp)] "
                lines.append(time + label + text)
            } else if segment.speakerLabel == lastLabel, !lines.isEmpty {
                lines[lines.count - 1] += " " + text
            } else {
                lines.append(label + text)
            }
            lastLabel = segment.speakerLabel
        }
        return lines.joined(separator: "\n\n")
    }

    func toMarkdown(projectPath: String? = nil) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.locale = Locale(identifier: "pt_BR")

        var md = "# \(title)\n\n"
        if let projectPath, !projectPath.isEmpty { md += "- **Projeto:** \(projectPath)\n" }
        md += "- **Data:** \(formatter.string(from: startedAt))\n"
        if durationSeconds > 0 {
            md += "- **Duração:** \(String(format: "%02d:%02d", Int(durationSeconds) / 60, Int(durationSeconds) % 60))\n"
        }
        if !tags.isEmpty { md += "- **Tags:** \(tags.map { "#\($0)" }.joined(separator: " "))\n" }
        md += "\n"

        if let summary {
            if !summary.executiveSummary.isEmpty { md += "## Resumo Executivo\n\n\(summary.executiveSummary)\n\n" }
            if !summary.decisions.isEmpty {
                md += "## Decisões\n\n" + summary.decisions.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
            }
            if !summary.observations.isEmpty {
                md += "## Observações\n\n" + summary.observations.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
            }
            if !summary.tasks.isEmpty {
                md += "## Tarefas\n\n"
                for t in summary.tasks {
                    let due = t.dueDate.isEmpty ? "" : " | Prazo: \(t.dueDate)"
                    md += "- [\(t.isCompleted ? "x" : " ")] **\(t.title)** — Responsável: \(t.owner) | Prioridade: \(t.priority)\(due)\n"
                }
                md += "\n"
            }
            if !summary.backlog.isEmpty {
                md += "## Backlog\n\n"
                for b in summary.backlog {
                    md += "- **[\(b.category)] \(b.title)**\(b.description.isEmpty ? "" : ": \(b.description)")\n"
                }
                md += "\n"
            }
        }

        let questions = keyQuestions.filter { !$0.isDismissed }
        if !questions.isEmpty {
            md += "## Perguntas-Chave\n\n"
            for q in questions {
                md += "- \(q.text)\(q.rationale.isEmpty ? "" : " _(\(q.rationale))_")\n"
            }
            md += "\n"
        }

        if !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            md += "## Anotações\n\n\(notes)\n\n"
        }

        if hasTranscript {
            md += "## Transcrição\n\n" + transcriptPlainText(includeTimestamps: true) + "\n"
        }
        return md
    }
}

// MARK: - Projects (folders)

enum ProjectStatus: String, Codable, CaseIterable, Identifiable, Sendable {
    case development = "Em desenvolvimento"
    case blocked = "Bloqueado"
    case delivered = "Entregue"
    case cancelled = "Cancelado"

    var id: String { rawValue }
}

struct ProjectSummary: Codable, Sendable, Equatable {
    var executiveSummary: String
    var currentSituation: String
    var progress: [String]
    var decisions: [String]
    var risks: [String]
    var openTasks: [ActionTask]
    var backlog: [BacklogItem]
    var nextSteps: [String]
    var timeline: [String]
    var generatedAt: Date
    var meetingCount: Int

    init(
        executiveSummary: String = "",
        currentSituation: String = "",
        progress: [String] = [],
        decisions: [String] = [],
        risks: [String] = [],
        openTasks: [ActionTask] = [],
        backlog: [BacklogItem] = [],
        nextSteps: [String] = [],
        timeline: [String] = [],
        generatedAt: Date = Date(),
        meetingCount: Int = 0
    ) {
        self.executiveSummary = executiveSummary
        self.currentSituation = currentSituation
        self.progress = progress
        self.decisions = decisions
        self.risks = risks
        self.openTasks = openTasks
        self.backlog = backlog
        self.nextSteps = nextSteps
        self.timeline = timeline
        self.generatedAt = generatedAt
        self.meetingCount = meetingCount
    }
}

struct Project: Identifiable, Codable, Sendable, Equatable {
    var id: UUID
    var name: String
    var client: String
    var consultancy: String
    var area: String
    var status: ProjectStatus
    var tags: [String]
    var userIntent: String
    var notes: String
    var summary: ProjectSummary?
    let createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        client: String = "",
        consultancy: String = "",
        area: String = "",
        status: ProjectStatus = .development,
        tags: [String] = [],
        userIntent: String = "",
        notes: String = "",
        summary: ProjectSummary? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.client = client
        self.consultancy = consultancy
        self.area = area
        self.status = status
        self.tags = tags
        self.userIntent = userIntent
        self.notes = notes
        self.summary = summary
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Projeto"
        client = try c.decodeIfPresent(String.self, forKey: .client) ?? ""
        consultancy = try c.decodeIfPresent(String.self, forKey: .consultancy) ?? ""
        area = try c.decodeIfPresent(String.self, forKey: .area) ?? ""
        status = try c.decodeIfPresent(ProjectStatus.self, forKey: .status) ?? .development
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        userIntent = try c.decodeIfPresent(String.self, forKey: .userIntent) ?? ""
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        summary = try c.decodeIfPresent(ProjectSummary.self, forKey: .summary)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }

    /// "Consultoria › Cliente › Área"
    var breadcrumb: String {
        [consultancy, client, area]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " › ")
    }

    /// "Consultoria › Cliente › Área › Projeto"
    var fullPath: String {
        breadcrumb.isEmpty ? name : "\(breadcrumb) › \(name)"
    }

    func toMarkdown(meetings: [Meeting]) -> String {
        var md = "# \(name)\n\n"
        if !consultancy.isEmpty { md += "- **Consultoria:** \(consultancy)\n" }
        if !client.isEmpty { md += "- **Cliente:** \(client)\n" }
        if !area.isEmpty { md += "- **Área / Demanda:** \(area)\n" }
        md += "- **Status:** \(status.rawValue)\n"
        if !tags.isEmpty { md += "- **Tags:** \(tags.map { "#\($0)" }.joined(separator: " "))\n" }
        md += "- **Reuniões:** \(meetings.count)\n\n"

        if let s = summary {
            func bullets(_ title: String, _ items: [String]) -> String {
                items.isEmpty ? "" : "## \(title)\n\n" + items.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
            }
            if !s.executiveSummary.isEmpty { md += "## Resumo Executivo\n\n\(s.executiveSummary)\n\n" }
            if !s.currentSituation.isEmpty { md += "## Situação Atual\n\n\(s.currentSituation)\n\n" }
            md += bullets("Avanços", s.progress)
            md += bullets("Decisões", s.decisions)
            md += bullets("Riscos e Bloqueios", s.risks)
            if !s.openTasks.isEmpty {
                md += "## Tarefas em Aberto\n\n"
                for t in s.openTasks {
                    md += "- [\(t.isCompleted ? "x" : " ")] **\(t.title)** — \(t.owner) | \(t.priority)\(t.dueDate.isEmpty ? "" : " | Prazo: \(t.dueDate)")\n"
                }
                md += "\n"
            }
            if !s.backlog.isEmpty {
                md += "## Backlog\n\n"
                for b in s.backlog { md += "- **[\(b.category)] \(b.title)**\(b.description.isEmpty ? "" : ": \(b.description)")\n" }
                md += "\n"
            }
            md += bullets("Próximos Passos", s.nextSteps)
            md += bullets("Linha do Tempo", s.timeline)
        }

        if !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            md += "## Anotações do Projeto\n\n\(notes)\n\n"
        }
        return md
    }
}

// MARK: - Notebook Knowledge Documents & Chat

struct KnowledgeDocument: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    var title: String
    var fileName: String
    var fileExtension: String
    var extractedText: String
    let addedAt: Date
    var projectID: UUID?
    var scopeKey: String?
    var sourcePath: String?

    init(
        id: UUID = UUID(),
        title: String,
        fileName: String,
        fileExtension: String,
        extractedText: String,
        addedAt: Date = Date(),
        projectID: UUID? = nil,
        scopeKey: String? = nil,
        sourcePath: String? = nil
    ) {
        self.id = id
        self.title = title
        self.fileName = fileName
        self.fileExtension = fileExtension
        self.extractedText = extractedText
        self.addedAt = addedAt
        self.projectID = projectID
        self.scopeKey = scopeKey
        self.sourcePath = sourcePath
    }

    var charCount: Int { extractedText.count }
}

enum ChatRole: String, Codable, Sendable {
    case user
    case assistant
}

struct NotebookChatMessage: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    let role: ChatRole
    let text: String
    let createdAt: Date
    var usedWebSearch: Bool
    var providerName: String?

    init(
        id: UUID = UUID(),
        role: ChatRole,
        text: String,
        createdAt: Date = Date(),
        usedWebSearch: Bool = false,
        providerName: String? = nil
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.createdAt = createdAt
        self.usedWebSearch = usedWebSearch
        self.providerName = providerName
    }
}

// MARK: - Settings enums

enum AIProvider: String, CaseIterable, Codable, Identifiable, Sendable {
    case gemini = "Gemini"
    case claude = "Claude (Anthropic)"
    case openAI = "OpenAI"
    case deepSeek = "DeepSeek"
    case ollama = "Ollama (Local)"

    var id: String { rawValue }
}

enum TranscriptionEngineKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case whisperCpp = "Whisper Local (whisper.cpp)"
    case appleSpeech = "Apple Speech (On-Device)"

    var id: String { rawValue }
}

enum MeetingLanguage: String, CaseIterable, Codable, Identifiable, Sendable {
    case portuguese = "pt-BR"
    case english = "en-US"
    case auto = "auto"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .portuguese: return "Português (pt-BR)"
        case .english: return "Inglês (en-US)"
        case .auto: return "Automático (Misto)"
        }
    }

    var whisperCode: String {
        switch self {
        case .portuguese: return "pt"
        case .english: return "en"
        case .auto: return "auto"
        }
    }
}
