import AppKit
import Combine
import Foundation
import SwiftUI

enum SessionState: Equatable {
    case idle
    case recording
    case paused
    case summarizing
}

enum SidebarSelection: Hashable {
    case all
    case unfiled
    case consultancy(String)
    case client(consultancy: String, client: String)
    case area(consultancy: String, client: String, area: String)
    case project(UUID)
}

struct ScopeDescriptor: Equatable {
    let key: String
    let kind: String
    let title: String
    let subtitle: String
    let projects: [Project]
}

@MainActor
final class MeetingSessionViewModel: ObservableObject {
    @Published var sessionState: SessionState = .idle
    @Published var sidebarSelection: SidebarSelection = .all
    @Published var selectedMeetingID: UUID?
    @Published var searchText: String = ""
    @Published var selectedTagFilter: String? = nil

    @Published var elapsedSeconds: TimeInterval = 0
    @Published var isGeneratingQuestions: Bool = false
    @Published var isGeneratingProjectSummary: Bool = false
    @Published var isSendingChat: Bool = false
    @Published var autoQuestionsPaused: Bool = true

    @Published var isImporting: Bool = false
    @Published var isRefiningTranscript: Bool = false
    @Published var isInferringSpeakers: Bool = false
    @Published var importProgress: Double = 0
    @Published var importStatusText: String = ""

    @Published var errorMessage: String?
    @Published var statusBanner: String?

    let settings: AppSettings
    let store: MeetingStore
    let audioService = AudioCaptureService()
    let meetingDetector = MeetingDetectorService()
    private let transcriptionService = TranscriptionService()
    private let aiService = AIService()
    private let mediaImportService = MediaImportService()
    private let documentExtractor = DocumentExtractorService()
    private let gitIndexer = GitRepoIndexerService()

    private var activeMeeting: Meeting?
    private var uiTimer: Timer?
    private var lastQuestionGeneratedAtCharCount: Int = 0
    private var lastQuestionTime: Date = .distantPast
    private var pendingTranscriptions: Int = 0
    private var cancellables = Set<AnyCancellable>()

    init(settings: AppSettings, store: MeetingStore) {
        self.settings = settings
        self.store = store
        self.selectedMeetingID = store.meetings.first?.id

        store.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.objectWillChange.send() } }
            .store(in: &cancellables)
        audioService.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.objectWillChange.send() } }
            .store(in: &cancellables)
        settings.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.objectWillChange.send() } }
            .store(in: &cancellables)

        audioService.onChunkReady = { [weak self] chunk in
            self?.handleAudioChunk(chunk)
        }
        audioService.onStreamError = { [weak self] message in
            self?.errorMessage = message
        }

        meetingDetector.start(
            settings: settings,
            isRecording: { [weak self] in self?.sessionState != .idle },
            onStartRecording: { [weak self] _ in
                guard let self else { return }
                Task { await self.startNewMeeting() }
            }
        )
    }

    var selectedMeeting: Meeting? {
        guard let id = selectedMeetingID else { return nil }
        return currentMeeting(id)
    }

    var selectedProject: Project? {
        if case .project(let pid) = sidebarSelection {
            return store.project(pid)
        }
        return nil
    }

    var selectedScope: ScopeDescriptor? {
        switch sidebarSelection {
        case .consultancy(let c):
            let projs = store.projects.filter { $0.consultancy == c }
            return ScopeDescriptor(
                key: "consultancy:\(c)",
                kind: "Consultoria",
                title: c,
                subtitle: "\(Set(projs.map(\.client).filter { !$0.isEmpty }).count) cliente(s) · \(projs.count) projeto(s)",
                projects: projs
            )
        case .client(let c, let cl):
            let projs = store.projects.filter { $0.consultancy == c && $0.client == cl }
            return ScopeDescriptor(
                key: "client:\(c)|\(cl)",
                kind: "Cliente",
                title: cl,
                subtitle: c.isEmpty ? "\(projs.count) projeto(s)" : "\(c) · \(projs.count) projeto(s)",
                projects: projs
            )
        case .area(let c, let cl, let ar):
            let projs = store.projects.filter { $0.consultancy == c && $0.client == cl && $0.area == ar }
            let sub = [c, cl].filter { !$0.isEmpty }.joined(separator: " › ")
            return ScopeDescriptor(
                key: "area:\(c)|\(cl)|\(ar)",
                kind: "Área / Demanda",
                title: ar,
                subtitle: sub.isEmpty ? "\(projs.count) projeto(s)" : "\(sub) · \(projs.count) projeto(s)",
                projects: projs
            )
        default:
            return nil
        }
    }

    var activeMeetingID: UUID? { activeMeeting?.id }

    var isRecordingActive: Bool {
        sessionState == .recording || sessionState == .paused
    }

    var filteredMeetings: [Meeting] {
        store.meetings.filter { meeting in
            switch sidebarSelection {
            case .all:
                break
            case .unfiled:
                if meeting.projectID != nil || !(meeting.scopeKey ?? "").isEmpty { return false }
            case .consultancy(let c):
                let pids = Set(store.projects.filter { $0.consultancy == c }.map(\.id))
                let matchesProj = meeting.projectID.map { pids.contains($0) } ?? false
                let sk = meeting.scopeKey ?? ""
                let matchesScope = sk == "consultancy:\(c)" || sk.hasPrefix("client:\(c)|") || sk.hasPrefix("area:\(c)|")
                if !matchesProj && !matchesScope { return false }
            case .client(let c, let cl):
                let pids = Set(store.projects.filter { $0.consultancy == c && $0.client == cl }.map(\.id))
                let matchesProj = meeting.projectID.map { pids.contains($0) } ?? false
                let sk = meeting.scopeKey ?? ""
                let matchesScope = sk == "client:\(c)|\(cl)" || sk.hasPrefix("area:\(c)|\(cl)|")
                if !matchesProj && !matchesScope { return false }
            case .area(let c, let cl, let ar):
                let pids = Set(store.projects.filter { $0.consultancy == c && $0.client == cl && $0.area == ar }.map(\.id))
                let matchesProj = meeting.projectID.map { pids.contains($0) } ?? false
                let matchesScope = (meeting.scopeKey ?? "") == "area:\(c)|\(cl)|\(ar)"
                if !matchesProj && !matchesScope { return false }
            case .project(let pid):
                if meeting.projectID != pid { return false }
            }

            if let tag = selectedTagFilter, !meeting.tags.contains(tag) {
                return false
            }

            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !q.isEmpty {
                let inTitle = meeting.title.lowercased().contains(q)
                let inTags = meeting.tags.contains { $0.lowercased().contains(q) }
                let inNotes = meeting.notes.lowercased().contains(q)
                let inTranscript = meeting.fullTranscriptText.lowercased().contains(q)
                if !(inTitle || inTags || inNotes || inTranscript) { return false }
            }
            return true
        }
    }

    // MARK: - Meeting lifecycle

    func startNewMeeting(inProject projectID: UUID? = nil, inScopeKey scopeKey: String? = nil) async {
        guard sessionState == .idle else { return }
        errorMessage = nil
        statusBanner = nil

        if !settings.captureMicrophone && !settings.captureSystemAudio {
            errorMessage = "Ative pelo menos Microfone ou Áudio do Sistema nas Configurações."
            return
        }

        let targetProjectID: UUID? = projectID ?? {
            if case .project(let pid) = sidebarSelection { return pid }
            return nil
        }()
        let targetScopeKey: String? = targetProjectID == nil ? (scopeKey ?? selectedScope?.key) : nil

        let formatter = DateFormatter()
        formatter.dateFormat = "dd/MM HH:mm"
        let newMeeting = Meeting(
            title: "Reunião \(formatter.string(from: Date()))",
            projectID: targetProjectID,
            scopeKey: targetScopeKey
        )

        lastQuestionGeneratedAtCharCount = 0
        lastQuestionTime = Date()
        autoQuestionsPaused = true
        elapsedSeconds = 0
        pendingTranscriptions = 0

        do {
            let service = transcriptionService
            let lang = settings.language
            Task.detached { await service.prewarm(language: lang) }

            try await audioService.start(
                captureMic: settings.captureMicrophone,
                captureSystem: settings.captureSystemAudio,
                microphoneUID: settings.selectedMicrophoneUID,
                systemTargetMode: settings.systemAudioTargetMode,
                displayID: settings.selectedDisplayID,
                appBundleID: settings.selectedAppBundleID,
                windowID: settings.selectedWindowID
            )
        } catch {
            sessionState = .idle
            errorMessage = error.localizedDescription
            return
        }

        activeMeeting = newMeeting
        store.save(newMeeting)
        selectedMeetingID = newMeeting.id
        sessionState = .recording
        startUITimer()
        DebugLog.write("Reunião iniciada (mic=\(settings.captureMicrophone), sistema=\(settings.captureSystemAudio), motor=\(settings.transcriptionEngine.rawValue))")
    }

    func togglePause() {
        switch sessionState {
        case .recording:
            audioService.pause()
            sessionState = .paused
        case .paused:
            audioService.resume()
            sessionState = .recording
        default:
            break
        }
    }

    func finishMeeting() async {
        guard sessionState == .recording || sessionState == .paused else { return }
        sessionState = .summarizing
        uiTimer?.invalidate()
        uiTimer = nil

        let finalDuration = audioService.currentElapsedTime
        await audioService.stop()

        statusBanner = "Finalizando transcrição..."
        try? await Task.sleep(nanoseconds: 500_000_000)
        let waitStart = Date()
        while pendingTranscriptions > 0 && Date().timeIntervalSince(waitStart) < 30 {
            try? await Task.sleep(nanoseconds: 200_000_000)
        }

        guard var meeting = activeMeeting ?? selectedMeeting else {
            statusBanner = nil
            sessionState = .idle
            return
        }

        meeting.endedAt = Date()
        meeting.durationSeconds = finalDuration
        // Sempre preserva a versão original exata sem nenhuma correção
        if meeting.originalSegments == nil {
            meeting.originalSegments = meeting.segments
        }
        activeMeeting = nil
        store.save(meeting)
        statusBanner = nil

        if !meeting.hasTranscript {
            statusBanner = "Nenhuma fala foi transcrita. Veja o log em ~/Library/Application Support/Transcrita/debug.log"
        } else if settings.hasValidAIConfig {
            await refineTranscript(meetingID: meeting.id)
            if settings.identifySpeakers && !settings.economicMode {
                await inferSpeakersWithAI(meetingID: meeting.id)
            }
            let refinedMeeting = currentMeeting(meeting.id) ?? meeting
            let personaCtx = aiPersonaContext(for: refinedMeeting)
            statusBanner = "Gerando resumo, observações, backlog e tarefas..."
            do {
                let summary = try await aiService.generateMeetingSummary(
                    transcript: refinedMeeting.fullTranscriptText,
                    questions: meeting.keyQuestions,
                    personaContext: personaCtx,
                    settings: settings
                )
                mutate(meeting.id) { m in
                    m.summary = summary
                    if !summary.title.isEmpty && m.title.hasPrefix("Reunião ") {
                        m.title = summary.title
                    }
                }
                if (currentMeeting(meeting.id)?.keyQuestions ?? []).isEmpty, !settings.economicMode {
                    if let qs = try? await aiService.generateKeyQuestions(
                        transcript: refinedMeeting.fullTranscriptText,
                        existingQuestions: [],
                        personaContext: personaCtx,
                        settings: settings
                    ), !qs.isEmpty {
                        mutate(meeting.id) { $0.keyQuestions.insert(contentsOf: qs, at: 0) }
                    }
                }
                statusBanner = nil
            } catch {
                errorMessage = "Reunião salva, mas falhou ao gerar resumo: \(error.localizedDescription)"
                statusBanner = nil
            }
        } else {
            statusBanner = "Transcrição salva. Configure sua API de IA nas Configurações para gerar o resumo."
        }

        sessionState = .idle
    }

    // MARK: - Live Questions & Summary

    func toggleAutoQuestions() {
        autoQuestionsPaused.toggle()
        if !autoQuestionsPaused {
            lastQuestionTime = Date()
        }
    }

    func toggleEconomicMode() {
        settings.economicMode.toggle()
        showToast(settings.economicMode
                  ? "Modo Econômico ATIVADO (mínimo de créditos)"
                  : "Modo Econômico DESATIVADO")
    }

    var secondsUntilAutoQuestions: Int? {
        guard sessionState == .recording, !autoQuestionsPaused else { return nil }
        let remaining = TimeInterval(settings.questionIntervalSeconds) - Date().timeIntervalSince(lastQuestionTime)
        return max(0, Int(remaining.rounded(.up)))
    }

    func generateQuestionsNow() async {
        guard !isGeneratingQuestions else { return }
        guard let meetingID = activeMeeting?.id ?? selectedMeetingID,
              let meeting = currentMeeting(meetingID) else { return }

        let transcript = meeting.fullTranscriptText
        guard !transcript.isEmpty else {
            errorMessage = "Ainda não há transcrição suficiente para formular perguntas."
            return
        }

        isGeneratingQuestions = true
        lastQuestionTime = Date()
        defer { isGeneratingQuestions = false }

        do {
            let newQuestions = try await aiService.generateKeyQuestions(
                transcript: transcript,
                existingQuestions: meeting.keyQuestions,
                personaContext: aiPersonaContext(for: meeting),
                settings: settings
            )
            guard !newQuestions.isEmpty else { return }
            mutate(meetingID) { $0.keyQuestions.insert(contentsOf: newQuestions, at: 0) }
            lastQuestionGeneratedAtCharCount = transcript.count
        } catch {
            if errorMessage == nil { errorMessage = error.localizedDescription }
        }
    }

    func regenerateSummary(for meeting: Meeting) async {
        guard sessionState == .idle, meeting.hasTranscript else { return }
        sessionState = .summarizing
        statusBanner = "Gerando resumo, observações, backlog e tarefas..."
        defer {
            sessionState = .idle
            statusBanner = nil
        }

        let personaCtx = aiPersonaContext(for: meeting)
        do {
            let summary = try await aiService.generateMeetingSummary(
                transcript: meeting.fullTranscriptText,
                questions: meeting.keyQuestions,
                personaContext: personaCtx,
                settings: settings
            )
            mutate(meeting.id) { m in
                m.summary = summary
                if !summary.title.isEmpty && (m.title.hasPrefix("Reunião ") || m.title.hasPrefix("Resumo ")) {
                    m.title = summary.title
                }
            }
            if (currentMeeting(meeting.id)?.keyQuestions ?? []).isEmpty {
                if let qs = try? await aiService.generateKeyQuestions(
                    transcript: meeting.fullTranscriptText,
                    existingQuestions: [],
                    personaContext: personaCtx,
                    settings: settings
                ), !qs.isEmpty {
                    mutate(meeting.id) { $0.keyQuestions.insert(contentsOf: qs, at: 0) }
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func generateQuestions(for meeting: Meeting) async {
        guard !isGeneratingQuestions, meeting.hasTranscript else { return }
        guard settings.hasValidAIConfig else {
            errorMessage = "Configure uma chave de IA nas Configurações para gerar perguntas."
            return
        }
        isGeneratingQuestions = true
        defer { isGeneratingQuestions = false }

        do {
            let newQuestions = try await aiService.generateKeyQuestions(
                transcript: meeting.fullTranscriptText,
                existingQuestions: meeting.keyQuestions,
                personaContext: aiPersonaContext(for: meeting),
                settings: settings
            )
            guard !newQuestions.isEmpty else { return }
            mutate(meeting.id) { $0.keyQuestions.insert(contentsOf: newQuestions, at: 0) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Import Video & Transcript

    func importAndSummarize(
        videoURL: URL?,
        transcriptURL: URL?,
        pastedTranscript: String,
        title: String,
        projectID: UUID?,
        scopeKey: String? = nil,
        tags: [String],
        generateSummary: Bool,
        transcribeVideoAudio: Bool = true
    ) async {
        guard !isImporting else { return }
        errorMessage = nil
        isImporting = true
        importProgress = 0.02
        importStatusText = "Preparando importação..."
        defer {
            isImporting = false
            importProgress = 0
            importStatusText = ""
        }

        do {
            var allSegments: [TranscriptSegment] = []
            var totalDuration: TimeInterval = 0
            var sourceNames: [String] = []

            let hasTranscriptSource = transcriptURL != nil || !pastedTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

            if let videoURL {
                let accessed = videoURL.startAccessingSecurityScopedResource()
                defer { if accessed { videoURL.stopAccessingSecurityScopedResource() } }
                sourceNames.append(videoURL.lastPathComponent)

                if transcribeVideoAudio {
                    let identify = settings.identifySpeakers
                    let profiles = SpeakerProfileStore.shared.profiles
                    do {
                        let (videoSegments, duration) = try await mediaImportService.transcribeMediaFile(
                            url: videoURL,
                            engine: settings.transcriptionEngine,
                            language: settings.language,
                            whisperBinaryPath: settings.whisperBinaryPath,
                            whisperModelPath: settings.whisperModelPath,
                            identifySpeakers: identify,
                            speakerProfiles: profiles
                        ) { [weak self] progress, status in
                            Task { @MainActor in
                                self?.importProgress = progress * 0.78
                                self?.importStatusText = status
                            }
                        }
                        allSegments.append(contentsOf: videoSegments)
                        totalDuration = duration
                    } catch {
                        if hasTranscriptSource {
                            DebugLog.write("Vídeo ignorado (usando transcrição anexada): \(error.localizedDescription)")
                            importStatusText = "Áudio do vídeo incompatível — usando transcrição anexada..."
                        } else {
                            throw error
                        }
                    }
                } else {
                    importProgress = 0.15
                    importStatusText = "Vinculando vídeo à reunião..."
                }
            }

            var textContent = pastedTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
            if let transcriptURL {
                let accessed = transcriptURL.startAccessingSecurityScopedResource()
                defer { if accessed { transcriptURL.stopAccessingSecurityScopedResource() } }
                sourceNames.append(transcriptURL.lastPathComponent)
                importProgress = max(importProgress, 0.80)
                importStatusText = "Lendo arquivo de transcrição..."
                let extractor = self.documentExtractor
                let (_, extractedText, _) = try await Task.detached(priority: .userInitiated) {
                    try extractor.extract(from: transcriptURL)
                }.value
                if textContent.isEmpty {
                    textContent = extractedText
                } else {
                    textContent += "\n\n" + extractedText
                }
            }

            if !textContent.isEmpty {
                importProgress = max(importProgress, 0.84)
                importStatusText = "Processando transcrição importada..."
                let parsed = mediaImportService.parseTranscriptText(textContent)
                allSegments.append(contentsOf: parsed)
            }

            guard !allSegments.isEmpty else {
                throw MediaImportError.emptyInput
            }

            let kind: MeetingKind
            if videoURL != nil && !textContent.isEmpty {
                kind = .combined
            } else if videoURL != nil {
                kind = .video
            } else {
                kind = .text
            }

            let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackTitle: String = {
                if !cleanTitle.isEmpty { return cleanTitle }
                if let first = sourceNames.first { return (first as NSString).deletingPathExtension }
                return "Resumo Importado"
            }()

            var newMeeting = Meeting(
                title: fallbackTitle,
                durationSeconds: totalDuration,
                segments: allSegments,
                originalSegments: allSegments,
                projectID: projectID,
                scopeKey: projectID == nil ? scopeKey : nil,
                tags: tags,
                kind: kind,
                sourceName: sourceNames.joined(separator: " + "),
                sourceMediaPath: videoURL?.path
            )

            // Salva antes da chamada à IA para nunca perder a transcrição importada em caso de timeout/erro da API
            store.save(newMeeting)
            selectedMeetingID = newMeeting.id
            if let projectID {
                sidebarSelection = .project(projectID)
            }

            if settings.hasValidAIConfig && !settings.economicMode && settings.refineTranscriptWithAI
                && allSegments.contains(where: { $0.source == .video }) {
                importProgress = 0.85
                importStatusText = "Refinando transcrição do vídeo..."
                await refineTranscript(meetingID: newMeeting.id)
                if settings.identifySpeakers {
                    importProgress = 0.87
                    importStatusText = "Identificando nomes dos falantes..."
                    await inferSpeakersWithAI(meetingID: newMeeting.id)
                }
                if let updated = currentMeeting(newMeeting.id) { newMeeting = updated; allSegments = updated.segments }
            }

            if generateSummary && settings.hasValidAIConfig {
                importProgress = 0.88
                importStatusText = "Gerando resumo com IA..."
                // Se houver transcrição importada (texto/DOCX), ela já representa o conteúdo do vídeo — evita duplicar na IA
                let importedSegments = allSegments.filter { $0.source == .imported }
                let summaryPromptInput: String
                if !importedSegments.isEmpty {
                    summaryPromptInput = importedSegments.map { $0.text }.joined(separator: "\n")
                } else {
                    summaryPromptInput = newMeeting.fullTranscriptText
                }

                let personaCtx = aiPersonaContext(for: newMeeting)
                do {
                    let summary = try await aiService.generateMeetingSummary(
                        transcript: summaryPromptInput,
                        questions: [],
                        personaContext: personaCtx,
                        settings: settings
                    )
                    newMeeting.summary = summary
                    if cleanTitle.isEmpty && !summary.title.isEmpty {
                        newMeeting.title = summary.title
                    }
                    if newMeeting.keyQuestions.isEmpty {
                        if let qs = try? await aiService.generateKeyQuestions(
                            transcript: summaryPromptInput,
                            existingQuestions: [],
                            personaContext: personaCtx,
                            settings: settings
                        ), !qs.isEmpty {
                            newMeeting.keyQuestions = qs
                        }
                    }
                    store.save(newMeeting)
                } catch {
                    DebugLog.write("importAndSummarize resumo IA falhou: \(error.localizedDescription)")
                    errorMessage = "Transcrição importada e salva, mas o resumo com IA falhou: \(error.localizedDescription)"
                    return
                }
            }

            importProgress = 1.0
        } catch {
            DebugLog.write("importAndSummarize falhou: \(error.localizedDescription)")
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Notebook Documents & Chat

    func documents(forProject projectID: UUID) -> [KnowledgeDocument] {
        store.documents.filter { $0.projectID == projectID }
    }

    func documents(forScope scope: ScopeDescriptor) -> [KnowledgeDocument] {
        let projectIDs = Set(scope.projects.map(\.id))
        return store.documents.filter { doc in
            if let pid = doc.projectID, projectIDs.contains(pid) { return true }
            guard let sk = doc.scopeKey, !sk.isEmpty else { return false }
            if sk == scope.key { return true }
            if scope.key.hasPrefix("consultancy:") {
                let c = String(scope.key.dropFirst("consultancy:".count))
                return sk.hasPrefix("client:\(c)|") || sk.hasPrefix("area:\(c)|")
            }
            if scope.key.hasPrefix("client:") {
                let rest = String(scope.key.dropFirst("client:".count))
                return sk.hasPrefix("area:\(rest)|")
            }
            return false
        }
    }

    func addDocument(url: URL, projectID: UUID?, scopeKey: String?) {
        do {
            let (title, text, ext) = try documentExtractor.extract(from: url)
            let doc = KnowledgeDocument(
                title: title,
                fileName: url.lastPathComponent,
                fileExtension: ext,
                extractedText: text,
                projectID: projectID,
                scopeKey: projectID == nil ? scopeKey : nil
            )
            store.saveDocument(doc)
            showToast("Documento \"\(url.lastPathComponent)\" adicionado à base!")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteDocument(_ doc: KnowledgeDocument) {
        store.deleteDocument(doc)
    }

    func addGitRepository(url: URL, projectID: UUID?, scopeKey: String?) {
        do {
            let (title, fileName, text) = try gitIndexer.indexDirectory(at: url)
            let doc = KnowledgeDocument(
                title: title,
                fileName: fileName,
                fileExtension: "git",
                extractedText: text,
                projectID: projectID,
                scopeKey: projectID == nil ? scopeKey : nil,
                sourcePath: url.path
            )
            store.saveDocument(doc)
            showToast("Repositório \"\(url.lastPathComponent)\" integrado à base!")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func refreshGitRepository(_ doc: KnowledgeDocument) {
        guard let path = doc.sourcePath else { return }
        let url = URL(fileURLWithPath: path)
        do {
            let (title, fileName, text) = try gitIndexer.indexDirectory(at: url)
            var updated = doc
            updated.title = title
            updated.fileName = fileName
            updated.extractedText = text
            store.saveDocument(updated)
            showToast("Repositório \"\(url.lastPathComponent)\" atualizado!")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func chatMessages(forKey key: String) -> [NotebookChatMessage] {
        store.chatHistories[key] ?? []
    }

    func clearChat(forKey key: String) {
        store.clearChat(forKey: key)
    }

    func sendChatMessage(
        question: String,
        scopeKey: String,
        scopeName: String,
        scopeKind: String,
        meetings: [Meeting],
        projects: [Project],
        documents: [KnowledgeDocument],
        allowWebSearch: Bool,
        forcedSelection: (provider: AIProvider, modelID: String)? = nil
    ) async {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSendingChat else { return }
        guard settings.hasValidAIConfig else {
            errorMessage = "Configure sua API de IA nas Configurações para usar o Chat do Notebook."
            return
        }

        let userMsg = NotebookChatMessage(role: .user, text: trimmed)
        store.appendChatMessage(userMsg, forKey: scopeKey)

        isSendingChat = true
        defer { isSendingChat = false }

        let contextText = buildNotebookContext(
            question: trimmed,
            projects: projects,
            meetings: meetings,
            documents: documents
        )

        do {
            let history = store.chatHistories[scopeKey] ?? []
            let (answer, usedWeb, providerName) = try await aiService.askNotebookChat(
                scopeName: scopeName,
                scopeKind: scopeKind,
                contextText: contextText,
                history: Array(history.dropLast()),
                question: trimmed,
                allowWebSearch: allowWebSearch,
                forcedSelection: forcedSelection,
                settings: settings
            )
            let botMsg = NotebookChatMessage(role: .assistant, text: answer, usedWebSearch: usedWeb, providerName: providerName)
            store.appendChatMessage(botMsg, forKey: scopeKey)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func buildNotebookContext(
        question: String,
        projects: [Project],
        meetings: [Meeting],
        documents: [KnowledgeDocument]
    ) -> String {
        let df = DateFormatter()
        df.dateStyle = .short
        df.locale = Locale(identifier: "pt_BR")

        let keywords = Set(
            question.lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count >= 3 }
        )

        func relevanceScore(_ text: String) -> Int {
            guard !keywords.isEmpty else { return 0 }
            let lower = text.lowercased()
            return keywords.reduce(0) { $0 + (lower.contains($1) ? 1 : 0) }
        }

        var out = ""
        if !projects.isEmpty {
            out += "=== PROJETOS DO ESCOPO ===\n"
            for p in projects {
                out += "- \(p.fullPath) | Status: \(p.status.rawValue)\n"
                if !p.notes.isEmpty { out += "  Anotações: \(String(p.notes.prefix(1500)))\n" }
                if let s = p.summary { out += "  Resumo: \(String(s.executiveSummary.prefix(2000)))\n" }
            }
            out += "\n"
        }

        let docBudgetLimit = settings.economicMode ? 4_000 : 8_500
        let meetingBudgetLimit = settings.economicMode ? 4_500 : 9_000
        let totalLimit = settings.economicMode ? 10_000 : 20_000

        // Prioritize documents matching the question
        let sortedDocs = documents.sorted { relevanceScore($0.extractedText + $0.title) > relevanceScore($1.extractedText + $1.title) }
        if !sortedDocs.isEmpty {
            out += "=== DOCUMENTOS E APRESENTAÇÕES ===\n"
            var docBudget = docBudgetLimit
            for d in sortedDocs where docBudget > 400 {
                let slice = String(d.extractedText.prefix(min(settings.economicMode ? 1_800 : 3_000, docBudget)))
                out += "### [DOCUMENTO: \(d.fileName)]\n\(slice)\n\n"
                docBudget -= slice.count
            }
        }

        // Prioritize meetings matching the question (or most recent)
        let sortedMeetings = meetings.sorted {
            let sa = relevanceScore($0.title + " " + $0.fullTranscriptText)
            let sb = relevanceScore($1.title + " " + $1.fullTranscriptText)
            if sa != sb { return sa > sb }
            return $0.startedAt > $1.startedAt
        }
        if !sortedMeetings.isEmpty {
            out += "=== REUNIÕES E TRANSCRIÇÕES ===\n"
            var meetingBudget = meetingBudgetLimit
            for m in sortedMeetings where meetingBudget > 350 {
                var block = "### [REUNIÃO \(df.string(from: m.startedAt))] \(m.title)\n"
                if let s = m.summary {
                    block += "Resumo: \(String(s.executiveSummary.prefix(1_200)))\n"
                    if !s.decisions.isEmpty { block += "Decisões: \(s.decisions.prefix(6).joined(separator: " | "))\n" }
                    if !s.observations.isEmpty { block += "Observações: \(s.observations.prefix(6).joined(separator: " | "))\n" }
                    if !s.tasks.isEmpty {
                        block += "Tarefas: \(s.tasks.prefix(8).map { "\($0.title) [\($0.owner)]" }.joined(separator: " | "))\n"
                    }
                }
                if !m.notes.isEmpty { block += "Anotações: \(String(m.notes.prefix(800)))\n" }
                if m.hasTranscript {
                    let transcriptAllowance = min(settings.economicMode ? 1_200 : 2_200, max(400, meetingBudget - block.count))
                    block += "Transcrição:\n\(String(m.fullTranscriptText.prefix(transcriptAllowance)))\n"
                }
                block += "\n"
                out += block
                meetingBudget -= block.count
            }
        }
        return String(out.prefix(totalLimit))
    }

    /// Constrói o contexto combinado do Workspace (profissão/estudo), intuito do projeto e resumo dos arquivos/reuniões do projeto.
    func aiPersonaContext(for meeting: Meeting) -> String {
        var parts: [String] = []
        let ws = settings.workspaceProfileSummary
        if !ws.isEmpty { parts.append(ws) }

        if let pid = meeting.projectID, let proj = store.project(pid) {
            parts.append("Projeto atual: \(proj.fullPath) (Status: \(proj.status.rawValue))")
            let intent = proj.userIntent.trimmingCharacters(in: .whitespacesAndNewlines)
            if !intent.isEmpty {
                parts.append("Intuito / papel do usuário neste projeto: \(intent)")
            }
            let pNotes = proj.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            if !pNotes.isEmpty {
                parts.append("Anotações do projeto: \(String(pNotes.prefix(600)))")
            }
            let docs = store.documents.filter { $0.projectID == pid }
            if !docs.isEmpty {
                let docDigest = docs.prefix(5).map { d in
                    "[\(d.fileName)]: \(String(d.extractedText.prefix(450)))"
                }.joined(separator: "\n")
                parts.append("Documentos anexados no projeto:\n\(docDigest)")
            }
            let prevMeetings = store.meetings(inProject: pid)
                .filter { $0.id != meeting.id && $0.summary != nil }
                .prefix(3)
            if !prevMeetings.isEmpty {
                let mDigest = prevMeetings.map { m in
                    "[\(m.title)]: \(String((m.summary?.executiveSummary ?? "").prefix(350)))"
                }.joined(separator: "\n")
                parts.append("Histórico recente do projeto:\n\(mDigest)")
            }
        }
        return String(parts.joined(separator: "\n\n").prefix(3500))
    }

    // MARK: - Projects

    func createProject(
        name: String,
        client: String,
        consultancy: String,
        area: String,
        status: ProjectStatus,
        tags: [String],
        userIntent: String = "",
        notes: String
    ) -> Project {
        let project = Project(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            client: client.trimmingCharacters(in: .whitespacesAndNewlines),
            consultancy: consultancy.trimmingCharacters(in: .whitespacesAndNewlines),
            area: area.trimmingCharacters(in: .whitespacesAndNewlines),
            status: status,
            tags: tags,
            userIntent: userIntent.trimmingCharacters(in: .whitespacesAndNewlines),
            notes: notes
        )
        store.saveProject(project)
        sidebarSelection = .project(project.id)
        return project
    }

    func updateProject(_ project: Project) {
        store.saveProject(project)
    }

    func deleteProject(_ project: Project, deleteMeetings: Bool) {
        store.deleteProject(project.id, deleteMeetings: deleteMeetings)
        if case .project(let pid) = sidebarSelection, pid == project.id {
            sidebarSelection = .all
        }
        if let sel = selectedMeetingID, store.meeting(sel) == nil {
            selectedMeetingID = store.meetings.first?.id
        }
    }

    /// Exclui uma Consultoria, Cliente ou Área/Demanda.
    /// Se `deleteAllContents` for true, apaga projetos e reuniões vinculados; caso contrário, apenas remove o nível da pasta.
    func deleteScope(_ scope: ScopeDescriptor, deleteAllContents: Bool) {
        let projectIDs = Set(scope.projects.map(\.id))

        func matchesScope(_ sk: String?) -> Bool {
            guard let sk, !sk.isEmpty else { return false }
            if sk == scope.key { return true }
            if scope.key.hasPrefix("consultancy:") {
                let c = String(scope.key.dropFirst("consultancy:".count))
                return sk.hasPrefix("client:\(c)|") || sk.hasPrefix("area:\(c)|")
            }
            if scope.key.hasPrefix("client:") {
                let rest = String(scope.key.dropFirst("client:".count))
                return sk.hasPrefix("area:\(rest)|")
            }
            return false
        }

        if deleteAllContents {
            for p in scope.projects {
                store.deleteProject(p.id, deleteMeetings: true)
            }
            let directMeetings = store.meetings.filter { $0.projectID == nil && matchesScope($0.scopeKey) }
            for m in directMeetings {
                store.delete(m)
            }
            let docsToRemove = store.documents.filter {
                ( $0.projectID != nil && projectIDs.contains($0.projectID!) ) || matchesScope($0.scopeKey)
            }
            for d in docsToRemove {
                store.deleteDocument(d)
            }
        } else {
            for var p in scope.projects {
                if scope.key.hasPrefix("consultancy:") {
                    p.consultancy = ""
                } else if scope.key.hasPrefix("client:") {
                    p.client = ""
                } else if scope.key.hasPrefix("area:") {
                    p.area = ""
                }
                store.saveProject(p)
            }
            let directMeetings = store.meetings.filter { $0.projectID == nil && matchesScope($0.scopeKey) }
            for m in directMeetings {
                store.update(m.id) { $0.scopeKey = nil }
            }
        }

        sidebarSelection = .all
        if let sel = selectedMeetingID, store.meeting(sel) == nil {
            selectedMeetingID = store.meetings.first?.id
        }
    }

    func generateProjectSummary(for project: Project) async {
        guard !isGeneratingProjectSummary else { return }
        guard settings.hasValidAIConfig else {
            errorMessage = "Configure sua API de IA nas Configurações para gerar o resumo do projeto."
            return
        }

        isGeneratingProjectSummary = true
        defer { isGeneratingProjectSummary = false }

        do {
            let projectMeetings = store.meetings(inProject: project.id)
            let projectDocs = documents(forProject: project.id)
            let summary = try await aiService.generateProjectSummary(
                project: project,
                meetings: projectMeetings,
                documents: projectDocs,
                settings: settings
            )
            store.updateProject(project.id) { $0.summary = summary }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func generateScopeSummary(for scope: ScopeDescriptor) async {
        guard !isGeneratingProjectSummary else { return }
        guard settings.hasValidAIConfig else {
            errorMessage = "Configure sua API de IA nas Configurações para gerar o resumo consolidado."
            return
        }

        isGeneratingProjectSummary = true
        defer { isGeneratingProjectSummary = false }

        do {
            let direct = store.meetings.filter { m in
                guard let sk = m.scopeKey, !sk.isEmpty, m.projectID == nil else { return false }
                switch sidebarSelection {
                case .consultancy(let c):
                    return sk == "consultancy:\(c)" || sk.hasPrefix("client:\(c)|") || sk.hasPrefix("area:\(c)|")
                case .client(let c, let cl):
                    return sk == "client:\(c)|\(cl)" || sk.hasPrefix("area:\(c)|\(cl)|")
                case .area(let c, let cl, let ar):
                    return sk == "area:\(c)|\(cl)|\(ar)"
                default:
                    return sk == scope.key
                }
            }
            let scopeDocs = documents(forScope: scope)
            let summary = try await aiService.generateScopeSummary(
                scopeTitle: scope.title,
                scopeKind: scope.kind,
                projects: scope.projects,
                directMeetings: direct,
                documents: scopeDocs,
                allMeetings: store.meetings,
                settings: settings
            )
            store.saveScopeSummary(summary, forKey: scope.key)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func toggleProjectTask(_ taskID: UUID, in project: Project) {
        store.updateProject(project.id) { p in
            if let idx = p.summary?.openTasks.firstIndex(where: { $0.id == taskID }) {
                p.summary?.openTasks[idx].isCompleted.toggle()
            }
        }
    }

    func copyProjectMarkdown(_ project: Project) {
        let md = project.toMarkdown(meetings: store.meetings(inProject: project.id))
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(md, forType: .string)
        showToast("Resumo do projeto copiado em Markdown!")
    }

    func exportProjectMarkdown(_ project: Project) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "\(project.name.replacingOccurrences(of: "/", with: "-")) - Resumo.md"
        if panel.runModal() == .OK, let url = panel.url {
            let md = project.toMarkdown(meetings: store.meetings(inProject: project.id))
            try? md.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    func exportProjectPackage(_ project: Project) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = []
        panel.allowsOtherFileTypes = true
        panel.nameFieldStringValue = "\(MeetingStore.sanitize(project.name, fallback: "Projeto")).transcrita"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let bundle = store.exportProjectBundle(project)
                let enc = JSONEncoder()
                enc.dateEncodingStrategy = .iso8601
                let data = try enc.encode(bundle)
                try data.write(to: url, options: .atomic)
                showToast("Projeto exportado com \(bundle.meetings.count) reunião(ões) e \(bundle.documents.count) documento(s)!")
            } catch {
                errorMessage = "Não foi possível exportar o projeto: \(error.localizedDescription)"
            }
        }
    }

    func exportProjectZip(_ project: Project) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = []
        panel.allowsOtherFileTypes = true
        panel.nameFieldStringValue = "\(MeetingStore.sanitize(project.name, fallback: "Projeto")).zip"
        guard panel.runModal() == .OK, let destURL = panel.url else { return }

        let stageRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("TranscritaExport_\(UUID().uuidString)", isDirectory: true)
        let projectDir = stageRoot.appendingPathComponent(MeetingStore.sanitize(project.name, fallback: "Projeto"), isDirectory: true)
        defer { try? FileManager.default.removeItem(at: stageRoot) }

        do {
            try stageProjectContents(project, into: projectDir)
            try createZip(from: projectDir, to: destURL)
            showToast("Arquivo ZIP do projeto exportado com sucesso!")
        } catch {
            errorMessage = "Não foi possível gerar o arquivo ZIP: \(error.localizedDescription)"
        }
    }

    func exportScopeZip(_ scope: ScopeDescriptor) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = []
        panel.allowsOtherFileTypes = true
        panel.nameFieldStringValue = "\(MeetingStore.sanitize(scope.title, fallback: "Escopo")).zip"
        guard panel.runModal() == .OK, let destURL = panel.url else { return }

        let stageRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("TranscritaExport_\(UUID().uuidString)", isDirectory: true)
        let scopeDir = stageRoot.appendingPathComponent(MeetingStore.sanitize(scope.title, fallback: "Escopo"), isDirectory: true)
        defer { try? FileManager.default.removeItem(at: stageRoot) }

        do {
            let fm = FileManager.default
            try fm.createDirectory(at: scopeDir, withIntermediateDirectories: true)

            if let scopeSummary = store.scopeSummaries[scope.key] {
                var md = "# \(scope.title)\n\n"
                if !scopeSummary.executiveSummary.isEmpty {
                    md += "## Resumo Consolidado\n\n\(scopeSummary.executiveSummary)\n\n"
                }
                if !scopeSummary.currentSituation.isEmpty {
                    md += "## Situação Atual\n\n\(scopeSummary.currentSituation)\n\n"
                }
                try md.write(to: scopeDir.appendingPathComponent("Resumo_Consolidado.md"), atomically: true, encoding: .utf8)
            }

            for project in scope.projects {
                let pDir = scopeDir.appendingPathComponent(MeetingStore.sanitize(project.name, fallback: "Projeto"), isDirectory: true)
                try stageProjectContents(project, into: pDir)
            }

            // Reuniões gerais diretas do escopo
            let directMeetings = store.meetings.filter { $0.projectID == nil && scopeMatches($0.scopeKey, scopeKey: scope.key) }
            if !directMeetings.isEmpty {
                let mDir = scopeDir.appendingPathComponent("Reuniões Gerais", isDirectory: true)
                try stageMeetings(directMeetings, into: mDir)
            }

            // Documentos gerais diretos do escopo
            let directDocs = store.documents.filter { $0.projectID == nil && scopeMatches($0.scopeKey, scopeKey: scope.key) }
            if !directDocs.isEmpty {
                let dDir = scopeDir.appendingPathComponent("Documentos Gerais", isDirectory: true)
                try stageDocuments(directDocs, into: dDir)
            }

            try createZip(from: scopeDir, to: destURL)
            showToast("Arquivo ZIP de \"\(scope.title)\" exportado com sucesso!")
        } catch {
            errorMessage = "Não foi possível gerar o arquivo ZIP: \(error.localizedDescription)"
        }
    }

    private func scopeMatches(_ sk: String?, scopeKey: String) -> Bool {
        guard let sk, !sk.isEmpty else { return false }
        if sk == scopeKey { return true }
        if scopeKey.hasPrefix("consultancy:") {
            let c = String(scopeKey.dropFirst("consultancy:".count))
            return sk.hasPrefix("client:\(c)|") || sk.hasPrefix("area:\(c)|")
        }
        if scopeKey.hasPrefix("client:") {
            let rest = String(scopeKey.dropFirst("client:".count))
            return sk.hasPrefix("area:\(rest)|")
        }
        return false
    }

    private func stageProjectContents(_ project: Project, into projectDir: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: projectDir, withIntermediateDirectories: true)

        let bundle = store.exportProjectBundle(project)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let bundleData = try enc.encode(bundle)
        let bundleName = "\(MeetingStore.sanitize(project.name, fallback: "Projeto")).transcrita"
        try bundleData.write(to: projectDir.appendingPathComponent(bundleName), options: .atomic)

        let projectMeetings = store.meetings(inProject: project.id)
        let md = project.toMarkdown(meetings: projectMeetings)
        try md.write(to: projectDir.appendingPathComponent("Resumo_do_Projeto.md"), atomically: true, encoding: .utf8)

        if !projectMeetings.isEmpty {
            try stageMeetings(projectMeetings, into: projectDir.appendingPathComponent("Reuniões", isDirectory: true))
        }

        let docs = documents(forProject: project.id)
        if !docs.isEmpty {
            try stageDocuments(docs, into: projectDir.appendingPathComponent("Documentos", isDirectory: true))
        }
    }

    private func stageMeetings(_ list: [Meeting], into dir: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let videosDir = dir.appendingPathComponent("Vídeos", isDirectory: true)

        for m in list {
            let base = MeetingStore.sanitize(m.title, fallback: "Reunião")
            let short = String(m.id.uuidString.prefix(6))
            try m.toMarkdown().write(to: dir.appendingPathComponent("\(base)_\(short).md"), atomically: true, encoding: .utf8)
            try m.transcriptPlainText(includeTimestamps: true, useOriginal: true)
                .write(to: dir.appendingPathComponent("\(base)_\(short)_transcricao_original.txt"), atomically: true, encoding: .utf8)
            if m.hasRefinedTranscript {
                try m.transcriptPlainText(includeTimestamps: true, useOriginal: false)
                    .write(to: dir.appendingPathComponent("\(base)_\(short)_transcricao_revisada.txt"), atomically: true, encoding: .utf8)
            }

            if let mediaPath = m.sourceMediaPath, fm.fileExists(atPath: mediaPath) {
                try fm.createDirectory(at: videosDir, withIntermediateDirectories: true)
                let src = URL(fileURLWithPath: mediaPath)
                let dst = videosDir.appendingPathComponent(src.lastPathComponent)
                if !fm.fileExists(atPath: dst.path) {
                    try? fm.copyItem(at: src, to: dst)
                }
            }
        }
    }

    private func stageDocuments(_ docs: [KnowledgeDocument], into dir: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for doc in docs {
            if let srcPath = doc.sourcePath, fm.fileExists(atPath: srcPath) {
                let src = URL(fileURLWithPath: srcPath)
                let dst = dir.appendingPathComponent(src.lastPathComponent)
                if !fm.fileExists(atPath: dst.path) {
                    try? fm.copyItem(at: src, to: dst)
                    continue
                }
            }
            let base = MeetingStore.sanitize((doc.fileName as NSString).deletingPathExtension, fallback: "Documento")
            try doc.extractedText.write(to: dir.appendingPathComponent("\(base).txt"), atomically: true, encoding: .utf8)
        }
    }

    private func createZip(from folder: URL, to destZip: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: destZip.path) {
            try fm.removeItem(at: destZip)
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        proc.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", folder.path, destZip.path]
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            throw NSError(domain: "TranscritaExport", code: Int(proc.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "Falha ao compactar arquivo ZIP."])
        }
    }

    func importProjectPackage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = []
        panel.allowsOtherFileTypes = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Importar Projeto"
        panel.message = "Selecione um arquivo .transcrita ou .zip exportado pelo aplicativo."
        if panel.runModal() == .OK, let url = panel.url {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                if url.pathExtension.lowercased() == "zip" {
                    let tempUnzip = FileManager.default.temporaryDirectory
                        .appendingPathComponent("TranscritaImport_\(UUID().uuidString)", isDirectory: true)
                    defer { try? FileManager.default.removeItem(at: tempUnzip) }
                    try FileManager.default.createDirectory(at: tempUnzip, withIntermediateDirectories: true)

                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                    proc.arguments = ["-x", "-k", url.path, tempUnzip.path]
                    try proc.run()
                    proc.waitUntilExit()

                    var importedProjects: [Project] = []
                    if let en = FileManager.default.enumerator(at: tempUnzip, includingPropertiesForKeys: nil) {
                        for case let file as URL in en where file.pathExtension.lowercased() == "transcrita" {
                            if let p = try? store.importProjectBundle(from: file) {
                                importedProjects.append(p)
                            }
                        }
                    }
                    guard let first = importedProjects.first else {
                        throw NSError(domain: "TranscritaImport", code: 1, userInfo: [NSLocalizedDescriptionKey: "Nenhum projeto .transcrita encontrado dentro do ZIP."])
                    }
                    sidebarSelection = .project(first.id)
                    selectedMeetingID = store.meetings(inProject: first.id).first?.id
                    showToast("\(importedProjects.count) projeto(s) importado(s) do ZIP!")
                } else {
                    let imported = try store.importProjectBundle(from: url)
                    sidebarSelection = .project(imported.id)
                    selectedMeetingID = store.meetings(inProject: imported.id).first?.id
                    showToast("Projeto \"\(imported.name)\" importado!")
                }
            } catch {
                errorMessage = "Não foi possível importar este arquivo de projeto: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Meeting Organization & Editing

    func moveMeeting(_ meetingID: UUID, to projectID: UUID?, scopeKey: String? = nil) {
        mutate(meetingID) {
            $0.projectID = projectID
            $0.scopeKey = projectID == nil ? scopeKey : nil
        }
    }

    func moveMeetings(_ ids: Set<UUID>, to projectID: UUID?, scopeKey: String? = nil) {
        for id in ids {
            mutate(id) {
                $0.projectID = projectID
                $0.scopeKey = projectID == nil ? scopeKey : nil
            }
        }
        let targetName: String = {
            if let pid = projectID { return store.project(pid)?.name ?? "Projeto" }
            if let sk = scopeKey { return scopeDisplayName(sk) }
            return "Sem Projeto"
        }()
        showToast("\(ids.count) reunião(ões) movida(s) para \(targetName).")
    }

    func folderDisplayName(for meeting: Meeting) -> String {
        if let pid = meeting.projectID {
            return store.project(pid)?.fullPath ?? "Sem Projeto"
        }
        if let sk = meeting.scopeKey, !sk.isEmpty {
            return scopeDisplayName(sk)
        }
        return "Sem Projeto"
    }

    private func scopeDisplayName(_ key: String) -> String {
        if key.hasPrefix("consultancy:") {
            return String(key.dropFirst("consultancy:".count))
        }
        if key.hasPrefix("client:") {
            return String(key.dropFirst("client:".count)).split(separator: "|").joined(separator: " › ")
        }
        if key.hasPrefix("area:") {
            return String(key.dropFirst("area:".count)).split(separator: "|").joined(separator: " › ")
        }
        return key
    }

    func deleteMeetings(_ ids: Set<UUID>) {
        var deletedCount = 0
        for id in ids {
            if activeMeeting?.id == id { continue }
            if let meeting = store.meeting(id) {
                store.delete(meeting)
                deletedCount += 1
            }
        }
        if let sel = selectedMeetingID, ids.contains(sel) {
            selectedMeetingID = filteredMeetings.first?.id
        }
        if deletedCount > 0 {
            showToast("\(deletedCount) reunião(ões) excluída(s).")
        }
    }

    func addTag(_ tag: String, to meetingID: UUID) {
        let clean = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        mutate(meetingID) { m in
            if !m.tags.contains(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) {
                m.tags.append(clean)
            }
        }
    }

    func removeTag(_ tag: String, from meetingID: UUID) {
        mutate(meetingID) { m in
            m.tags.removeAll { $0 == tag }
        }
    }

    func updateMeetingNotes(_ notes: String, for meetingID: UUID) {
        mutate(meetingID) { $0.notes = notes }
    }

    func togglePinQuestion(_ questionID: UUID, in meeting: Meeting) {
        mutate(meeting.id) { m in
            if let idx = m.keyQuestions.firstIndex(where: { $0.id == questionID }) {
                m.keyQuestions[idx].isPinned.toggle()
            }
        }
    }

    func dismissQuestion(_ questionID: UUID, in meeting: Meeting) {
        mutate(meeting.id) { m in
            if let idx = m.keyQuestions.firstIndex(where: { $0.id == questionID }) {
                m.keyQuestions[idx].isDismissed = true
            }
        }
    }

    func toggleTask(_ taskID: UUID, in meeting: Meeting) {
        mutate(meeting.id) { m in
            if let idx = m.summary?.tasks.firstIndex(where: { $0.id == taskID }) {
                m.summary?.tasks[idx].isCompleted.toggle()
            }
        }
    }

    func renameMeeting(_ meeting: Meeting, newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        mutate(meeting.id) { $0.title = trimmed }
    }

    func deleteMeeting(_ meeting: Meeting) {
        if activeMeeting?.id == meeting.id { return }
        store.delete(meeting)
        if selectedMeetingID == meeting.id {
            selectedMeetingID = filteredMeetings.first?.id
        }
    }

    func copyTranscript(_ meeting: Meeting, includeTimestamps: Bool) {
        let text = meeting.transcriptPlainText(includeTimestamps: includeTimestamps)
        guard !text.isEmpty else {
            errorMessage = "Ainda não há transcrição para copiar."
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showToast("Transcrição copiada! Cole onde quiser.")
    }

    func exportTranscriptText(_ meeting: Meeting, includeTimestamps: Bool) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "Transcrição - \(meeting.title.replacingOccurrences(of: "/", with: "-")).txt"
        if panel.runModal() == .OK, let url = panel.url {
            try? meeting.transcriptPlainText(includeTimestamps: includeTimestamps).write(to: url, atomically: true, encoding: .utf8)
        }
    }

    func copyMarkdown(_ meeting: Meeting) {
        let projectPath = meeting.projectID.flatMap { store.project($0)?.fullPath }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(meeting.toMarkdown(projectPath: projectPath), forType: .string)
        showToast("Markdown copiado para a área de transferência!")
    }

    func exportMarkdown(_ meeting: Meeting) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "\(meeting.title.replacingOccurrences(of: "/", with: "-")).md"
        if panel.runModal() == .OK, let url = panel.url {
            let projectPath = meeting.projectID.flatMap { store.project($0)?.fullPath }
            try? meeting.toMarkdown(projectPath: projectPath).write(to: url, atomically: true, encoding: .utf8)
        }
    }

    // MARK: - Private helpers

    private func showToast(_ message: String) {
        statusBanner = message
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if self.statusBanner == message { self.statusBanner = nil }
        }
    }

    private func currentMeeting(_ id: UUID) -> Meeting? {
        if let active = activeMeeting, active.id == id { return active }
        return store.meeting(id)
    }

    private func mutate(_ id: UUID, _ change: (inout Meeting) -> Void) {
        guard var meeting = currentMeeting(id) else { return }
        change(&meeting)
        if activeMeeting?.id == id { activeMeeting = meeting }
        store.save(meeting)
    }

    // MARK: - Falantes (reconhecimento de voz)

    func speakers(in meeting: Meeting) -> [SpeakerSummary] {
        var order: [String] = []
        var counts: [String: Int] = [:]
        var samples: [String: String] = [:]
        var voices: [String: Bool] = [:]
        for seg in meeting.segments where !seg.text.isEmpty {
            let label = seg.speakerLabel
            guard !label.isEmpty else { continue }
            if counts[label] == nil { order.append(label); samples[label] = String(seg.text.prefix(80)) }
            counts[label, default: 0] += 1
            if seg.voiceprint != nil { voices[label] = true }
        }
        return order.map { SpeakerSummary(label: $0, count: counts[$0] ?? 0, sample: samples[$0] ?? "", hasVoice: voices[$0] ?? false) }
    }

    /// Renomeia (ou mescla, se o nome já existir) um falante em todos os trechos da reunião.
    func renameSpeaker(meetingID: UUID, from oldLabel: String, to newName: String, saveVoice: Bool) {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let meeting = currentMeeting(meetingID) else { return }

        if saveVoice {
            let prints = meeting.segments.filter { $0.speakerLabel == oldLabel }.compactMap(\.voiceprint)
            if !prints.isEmpty {
                var centroid = [Float](repeating: 0, count: VoiceFeatures.dimension)
                for p in prints where p.count == centroid.count {
                    for k in 0..<centroid.count { centroid[k] += p[k] }
                }
                for k in 0..<centroid.count { centroid[k] /= Float(prints.count) }
                SpeakerProfileStore.shared.upsert(name: name, centroid: centroid, count: prints.count)
                showToast("Voz de \(name) salva para reconhecer em próximas reuniões")
            } else {
                showToast("Sem impressão vocal neste falante — nome aplicado, voz não salva")
            }
        }

        mutate(meetingID) { m in
            for i in m.segments.indices where m.segments[i].speakerLabel == oldLabel {
                m.segments[i].speaker = name
            }
        }
        if activeMeeting == nil { liveSpeakerTracker = nil }  // recria com os perfis atualizados
    }

    /// Usa a IA para inferir nomes de falantes genéricos a partir do contexto do diálogo.
    func inferSpeakersWithAI(meetingID: UUID, manual: Bool = false) async {
        guard settings.hasValidAIConfig, let meeting = currentMeeting(meetingID) else {
            if manual { errorMessage = "Configure uma chave de IA nas Configurações para identificar nomes." }
            return
        }
        let hasGeneric = meeting.segments.contains {
            let l = $0.speakerLabel
            return l.hasPrefix("Participante ") || l == "Sistema" || l == "Vídeo"
        }
        guard hasGeneric else {
            if manual { showToast("Todos os falantes desta reunião já estão nomeados") }
            return
        }

        isInferringSpeakers = true
        let previousBanner = statusBanner
        statusBanner = "Identificando nomes dos falantes pelo contexto..."
        defer {
            isInferringSpeakers = false
            statusBanner = previousBanner
        }

        let mapping = await aiService.inferSpeakerNames(
            segments: meeting.segments,
            glossary: transcriptGlossary(for: meeting),
            settings: settings
        )

        if mapping.isEmpty {
            if manual { showToast("A IA não encontrou pistas suficientes no diálogo para identificar os nomes") }
            return
        }

        for (oldLabel, inferredName) in mapping {
            renameSpeaker(meetingID: meetingID, from: oldLabel, to: inferredName, saveVoice: false)
        }
        let namesList = mapping.values.sorted().joined(separator: ", ")
        DebugLog.write("IA identificou falantes: \(mapping)")
        if manual {
            showToast("IA identificou \(mapping.count) falante(s): \(namesList)")
        }
    }

    // MARK: - Refino da transcrição (acentos, pontuação, contexto)

    private func transcriptGlossary(for meeting: Meeting) -> String {
        var terms: [String] = settings.customVocabulary
            .split(whereSeparator: { $0 == "," || $0 == "\n" || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let pid = meeting.projectID, let p = store.project(pid) {
            terms += [p.name, p.client, p.consultancy] + p.tags
        }
        terms += meeting.tags
        var seen = Set<String>()
        let unique = terms.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        return String(unique.joined(separator: ", ").prefix(1500))
    }

    /// Revisa com IA os trechos falados (microfone/sistema/vídeo). Falhas mantêm o texto original.
    func refineTranscript(meetingID: UUID, manual: Bool = false) async {
        guard settings.hasValidAIConfig, let meeting = currentMeeting(meetingID) else { return }
        if !manual && (!settings.refineTranscriptWithAI || settings.economicMode) { return }

        let indices = meeting.segments.indices.filter { meeting.segments[$0].source != .imported && !meeting.segments[$0].text.isEmpty }
        guard !indices.isEmpty else {
            if manual { errorMessage = "Não há trechos falados para refinar (textos importados já vêm prontos)." }
            return
        }

        isRefiningTranscript = true
        let previousBanner = statusBanner
        statusBanner = "Refinando transcrição (acentos, pontuação e contexto)..."
        defer {
            isRefiningTranscript = false
            statusBanner = previousBanner
        }

        let originals = indices.map { meeting.segments[$0].text }
        let refined = await aiService.refineTranscriptTexts(
            originals,
            glossary: transcriptGlossary(for: meeting),
            settings: settings
        )
        let ids = indices.map { meeting.segments[$0].id }
        mutate(meetingID) { m in
            // Garante que a transcrição original intacta nunca seja perdida
            if m.originalSegments == nil {
                m.originalSegments = m.segments
            }
            for (k, segID) in ids.enumerated() {
                if let pos = m.segments.firstIndex(where: { $0.id == segID }) {
                    m.segments[pos].text = refined[k]
                }
            }
        }
        if manual { showToast("Transcrição refinada com IA (original preservada)") }
    }

    func restoreOriginalTranscript(meetingID: UUID) {
        mutate(meetingID) { m in
            if let orig = m.originalSegments {
                m.segments = orig
            }
        }
        showToast("Transcrição original restaurada")
    }

    func copyOriginalTranscript(of meeting: Meeting) {
        let text = meeting.transcriptPlainText(includeTimestamps: true, useOriginal: true)
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showToast("Transcrição original copiada")
    }

    private func startUITimer() {
        uiTimer?.invalidate()
        uiTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.elapsedSeconds = self.audioService.currentElapsedTime
                self.checkAutoQuestions()
            }
        }
    }

    private func checkAutoQuestions() {
        guard sessionState == .recording,
              !autoQuestionsPaused,
              settings.hasValidAIConfig,
              !isGeneratingQuestions,
              let meeting = activeMeeting else { return }

        let minInterval = settings.economicMode
            ? max(600, settings.questionIntervalSeconds)
            : settings.questionIntervalSeconds
        let minNewChars = settings.economicMode ? 500 : 150
        guard Date().timeIntervalSince(lastQuestionTime) >= TimeInterval(minInterval) else { return }
        guard meeting.fullTranscriptText.count - lastQuestionGeneratedAtCharCount >= minNewChars else { return }

        Task { await generateQuestionsNow() }
    }

    // MARK: - Audio chunk transcription

    private func handleAudioChunk(_ chunk: AudioChunk) {
        guard activeMeeting != nil else { return }

        if chunk.source == .microphone, settings.echoSuppression, settings.captureSystemAudio,
           let verdict = audioService.evaluateMicEcho(chunk) {
            let detail = String(format: "corr=%.2f sistemaAtivo=%.2f", verdict.correlation, verdict.systemActive)
            if verdict.isEcho {
                DebugLog.write("DESCARTADO (eco das caixas no microfone) \(detail)")
                return
            }
            DebugLog.write("Microfone mantido (voz do usuário) \(detail)")
        }

        pendingTranscriptions += 1
        let engine = settings.transcriptionEngine
        let lang = settings.language
        let binPath = settings.whisperBinaryPath
        let modelPath = settings.whisperModelPath
        let service = transcriptionService
        let identify = settings.identifySpeakers

        Task.detached { [weak self] in
            var text = ""
            var failure: String?
            do {
                text = try await service.transcribe(
                    chunk: chunk,
                    engine: engine,
                    language: lang,
                    whisperBinaryPath: binPath,
                    whisperModelPath: modelPath
                )
            } catch {
                failure = error.localizedDescription
                DebugLog.write("ERRO transcrição: \(error.localizedDescription)")
            }
            let voiceprint: [Float]? = (identify && !text.isEmpty) ? VoiceFeatures.embedding(from: chunk.samples) : nil

            await MainActor.run {
                guard let self else { return }
                self.pendingTranscriptions = max(0, self.pendingTranscriptions - 1)
                if let failure, self.errorMessage == nil {
                    self.errorMessage = failure
                }
                if !text.isEmpty {
                    self.appendSegment(text: text, chunk: chunk, voiceprint: voiceprint)
                }
            }
        }
    }

    private var liveSpeakerTracker: SpeakerTracker?
    private var liveSpeakerMeetingID: UUID?

    private func liveSpeaker(for voiceprint: [Float]?, source: AudioSourceKind, meetingID: UUID) -> String? {
        guard settings.identifySpeakers, let voiceprint else { return nil }
        if liveSpeakerTracker == nil || liveSpeakerMeetingID != meetingID {
            liveSpeakerTracker = SpeakerTracker(profiles: SpeakerProfileStore.shared.profiles)
            liveSpeakerMeetingID = meetingID
        }
        return liveSpeakerTracker?.assign(voiceprint, sourceKey: source.rawValue)
    }

    private func appendSegment(text: String, chunk: AudioChunk, voiceprint: [Float]? = nil) {
        guard var meeting = activeMeeting else { return }
        let words = Self.significantWords(text)

        if chunk.source == .microphone {
            if Self.isEcho(micWords: words, timestamp: chunk.timestamp, systemSegments: meeting.segments.filter { $0.source == .system }) {
                DebugLog.write("DESCARTADO (eco do sistema no microfone): \(text)")
                return
            }
        } else {
            let sysWords = words
            meeting.segments.removeAll { seg in
                guard seg.source == .microphone, abs(seg.timestamp - chunk.timestamp) <= 5 else { return false }
                let micWords = Self.significantWords(seg.text)
                guard micWords.count >= 4 else { return false }
                let overlap = Double(micWords.intersection(sysWords).count) / Double(micWords.count)
                return overlap >= 0.7
            }
        }

        let speaker = liveSpeaker(for: voiceprint, source: chunk.source, meetingID: meeting.id)
        meeting.segments.append(TranscriptSegment(
            timestamp: chunk.timestamp,
            source: chunk.source,
            text: text,
            speaker: speaker,
            voiceprint: voiceprint
        ))
        meeting.segments.sort { $0.timestamp < $1.timestamp }
        activeMeeting = meeting
        store.save(meeting)
    }

    private static func significantWords(_ text: String) -> Set<String> {
        Set(
            text.lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count >= 2 }
        )
    }

    private static func isEcho(micWords: Set<String>, timestamp: TimeInterval, systemSegments: [TranscriptSegment]) -> Bool {
        guard micWords.count >= 4 else { return false }
        for sys in systemSegments where abs(sys.timestamp - timestamp) <= 5 {
            let sysWords = significantWords(sys.text)
            guard !sysWords.isEmpty else { continue }
            let overlap = Double(micWords.intersection(sysWords).count) / Double(micWords.count)
            if overlap >= 0.7 { return true }
        }
        return false
    }
}
