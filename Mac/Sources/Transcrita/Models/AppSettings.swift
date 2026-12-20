import Foundation
import ServiceManagement

enum WorkspaceUsageMode: String, CaseIterable, Identifiable {
    case work = "work"
    case study = "study"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .work: return "Trabalho"
        case .study: return "Estudo"
        }
    }
}

enum StudyEducationLevel: String, CaseIterable, Identifiable {
    case highSchool = "Ensino Médio"
    case college = "Faculdade / Graduação"
    case postgrad = "Pós-graduação / Mestrado"
    case other = "Outros"

    var id: String { rawValue }
}

enum SystemAudioTargetMode: String, CaseIterable, Identifiable {
    case all = "all"
    case display = "display"
    case application = "application"
    case window = "window"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .all: return "Todo o áudio do computador"
        case .display: return "Tela / Monitor específico"
        case .application: return "Aplicativo específico"
        case .window: return "Janela específica"
        }
    }
}

enum AppAppearanceMode: String, CaseIterable, Identifiable {
    case system = "system"
    case light = "light"
    case dark = "dark"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "Usar configuração do sistema"
        case .light: return "Claro"
        case .dark: return "Escuro"
        }
    }
}
import SwiftUI

struct AIModelPreset: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let name: String
    let performance: String
    let bestFor: String
}

@MainActor
final class AppSettings: ObservableObject {
    @Published var aiProvider: AIProvider {
        didSet { UserDefaults.standard.set(aiProvider.rawValue, forKey: "aiProvider") }
    }
    @Published var autoRouteAI: Bool {
        didSet { UserDefaults.standard.set(autoRouteAI, forKey: "autoRouteAI") }
    }
    @Published var economicMode: Bool {
        didSet { UserDefaults.standard.set(economicMode, forKey: "economicMode") }
    }
    @Published var maxAICallsPerMinute: Int {
        didSet { UserDefaults.standard.set(maxAICallsPerMinute, forKey: "maxAICallsPerMinute") }
    }
    @Published var identifySpeakers: Bool {
        didSet { UserDefaults.standard.set(identifySpeakers, forKey: "identifySpeakers") }
    }
    @Published var refineTranscriptWithAI: Bool {
        didSet { UserDefaults.standard.set(refineTranscriptWithAI, forKey: "refineTranscriptWithAI") }
    }
    @Published var customVocabulary: String {
        didSet { UserDefaults.standard.set(customVocabulary, forKey: "customVocabulary") }
    }
    @Published var ollamaEnabled: Bool {
        didSet { UserDefaults.standard.set(ollamaEnabled, forKey: "ollamaEnabled") }
    }
    @Published var fetchedModels: [String: [AIModelPreset]] {
        didSet {
            if let data = try? JSONEncoder().encode(fetchedModels) {
                UserDefaults.standard.set(data, forKey: "fetchedAIModels")
            }
        }
    }
    @Published var geminiApiKey: String {
        didSet { UserDefaults.standard.set(geminiApiKey, forKey: "geminiApiKey") }
    }
    @Published var geminiModel: String {
        didSet { UserDefaults.standard.set(geminiModel, forKey: "geminiModel") }
    }
    @Published var claudeApiKey: String {
        didSet { UserDefaults.standard.set(claudeApiKey, forKey: "claudeApiKey") }
    }
    @Published var claudeModel: String {
        didSet { UserDefaults.standard.set(claudeModel, forKey: "claudeModel") }
    }
    @Published var openAIApiKey: String {
        didSet { UserDefaults.standard.set(openAIApiKey, forKey: "openAIApiKey") }
    }
    @Published var openAIModel: String {
        didSet { UserDefaults.standard.set(openAIModel, forKey: "openAIModel") }
    }
    @Published var deepSeekApiKey: String {
        didSet { UserDefaults.standard.set(deepSeekApiKey, forKey: "deepSeekApiKey") }
    }
    @Published var deepSeekModel: String {
        didSet { UserDefaults.standard.set(deepSeekModel, forKey: "deepSeekModel") }
    }
    @Published var ollamaEndpoint: String {
        didSet { UserDefaults.standard.set(ollamaEndpoint, forKey: "ollamaEndpoint") }
    }
    @Published var ollamaModel: String {
        didSet { UserDefaults.standard.set(ollamaModel, forKey: "ollamaModel") }
    }
    @Published var transcriptionEngine: TranscriptionEngineKind {
        didSet { UserDefaults.standard.set(transcriptionEngine.rawValue, forKey: "transcriptionEngine") }
    }
    @Published var language: MeetingLanguage {
        didSet { UserDefaults.standard.set(language.rawValue, forKey: "meetingLanguage") }
    }
    @Published var whisperBinaryPath: String {
        didSet { UserDefaults.standard.set(whisperBinaryPath, forKey: "whisperBinaryPath") }
    }
    @Published var whisperModelPath: String {
        didSet { UserDefaults.standard.set(whisperModelPath, forKey: "whisperModelPath") }
    }
    @Published var autoGenerateQuestions: Bool {
        didSet { UserDefaults.standard.set(autoGenerateQuestions, forKey: "autoGenerateQuestions") }
    }
    @Published var questionIntervalSeconds: Int {
        didSet { UserDefaults.standard.set(questionIntervalSeconds, forKey: "questionIntervalSecondsV2") }
    }
    @Published var captureMicrophone: Bool {
        didSet { UserDefaults.standard.set(captureMicrophone, forKey: "captureMicrophone") }
    }
    @Published var echoSuppression: Bool {
        didSet { UserDefaults.standard.set(echoSuppression, forKey: "echoSuppression") }
    }
    @Published var captureSystemAudio: Bool {
        didSet { UserDefaults.standard.set(captureSystemAudio, forKey: "captureSystemAudio") }
    }
    @Published var selectedMicrophoneUID: String {
        didSet { UserDefaults.standard.set(selectedMicrophoneUID, forKey: "selectedMicrophoneUID") }
    }
    @Published var systemAudioTargetMode: SystemAudioTargetMode {
        didSet { UserDefaults.standard.set(systemAudioTargetMode.rawValue, forKey: "systemAudioTargetMode") }
    }
    @Published var selectedDisplayID: String {
        didSet { UserDefaults.standard.set(selectedDisplayID, forKey: "selectedDisplayID") }
    }
    @Published var selectedAppBundleID: String {
        didSet { UserDefaults.standard.set(selectedAppBundleID, forKey: "selectedAppBundleID") }
    }
    @Published var selectedWindowID: String {
        didSet { UserDefaults.standard.set(selectedWindowID, forKey: "selectedWindowID") }
    }
    @Published var autoDetectMeetings: Bool {
        didSet { UserDefaults.standard.set(autoDetectMeetings, forKey: "autoDetectMeetings") }
    }
    @Published var workspaceUsageMode: WorkspaceUsageMode {
        didSet { UserDefaults.standard.set(workspaceUsageMode.rawValue, forKey: "workspaceUsageMode") }
    }
    @Published var workspaceProfession: String {
        didSet { UserDefaults.standard.set(workspaceProfession, forKey: "workspaceProfession") }
    }
    @Published var workspaceStudyLevel: StudyEducationLevel {
        didSet { UserDefaults.standard.set(workspaceStudyLevel.rawValue, forKey: "workspaceStudyLevel") }
    }
    @Published var workspaceStudyCourse: String {
        didSet { UserDefaults.standard.set(workspaceStudyCourse, forKey: "workspaceStudyCourse") }
    }
    @Published var workspaceDetails: String {
        didSet { UserDefaults.standard.set(workspaceDetails, forKey: "workspaceDetails") }
    }
    @Published var appearanceMode: AppAppearanceMode {
        didSet { UserDefaults.standard.set(appearanceMode.rawValue, forKey: "appearanceMode") }
    }
    @Published var dataStoragePath: String {
        didSet { UserDefaults.standard.set(dataStoragePath, forKey: "dataStoragePath") }
    }
    @Published var launchAtLogin: Bool = false
    @Published var launchAtLoginNeedsApproval: Bool = false
    @Published var launchAtLoginError: String? = nil

    init() {
        let defaults = UserDefaults.standard

        let savedProvider = defaults.string(forKey: "aiProvider") ?? AIProvider.gemini.rawValue
        self.aiProvider = AIProvider(rawValue: savedProvider) ?? .gemini
        self.autoRouteAI = defaults.object(forKey: "autoRouteAI") == nil ? true : defaults.bool(forKey: "autoRouteAI")
        self.economicMode = defaults.bool(forKey: "economicMode")
        let rpm = defaults.integer(forKey: "maxAICallsPerMinute")
        self.maxAICallsPerMinute = rpm > 0 ? rpm : 10
        self.identifySpeakers = defaults.object(forKey: "identifySpeakers") == nil ? true : defaults.bool(forKey: "identifySpeakers")
        self.refineTranscriptWithAI = defaults.object(forKey: "refineTranscriptWithAI") == nil ? false : defaults.bool(forKey: "refineTranscriptWithAI")
        self.customVocabulary = defaults.string(forKey: "customVocabulary") ?? ""
        self.ollamaEnabled = defaults.bool(forKey: "ollamaEnabled")
        if let data = defaults.data(forKey: "fetchedAIModels"),
           let decoded = try? JSONDecoder().decode([String: [AIModelPreset]].self, from: data) {
            self.fetchedModels = decoded
        } else {
            self.fetchedModels = [:]
        }

        self.geminiApiKey = defaults.string(forKey: "geminiApiKey") ?? ""
        let savedGeminiModel = defaults.string(forKey: "geminiModel")
        if let savedGeminiModel, !savedGeminiModel.isEmpty,
           savedGeminiModel != "gemini-2.5-flash",
           savedGeminiModel != "gemini-2.5-pro" {
            self.geminiModel = savedGeminiModel
        } else {
            self.geminiModel = "gemini-3.5-flash-lite"
        }

        self.claudeApiKey = defaults.string(forKey: "claudeApiKey") ?? ""
        self.claudeModel = defaults.string(forKey: "claudeModel") ?? "claude-sonnet-4-20250514"

        self.openAIApiKey = defaults.string(forKey: "openAIApiKey") ?? ""
        self.openAIModel = defaults.string(forKey: "openAIModel") ?? "gpt-4o-mini"

        self.deepSeekApiKey = defaults.string(forKey: "deepSeekApiKey") ?? ""
        self.deepSeekModel = defaults.string(forKey: "deepSeekModel") ?? "deepseek-chat"

        self.ollamaEndpoint = defaults.string(forKey: "ollamaEndpoint") ?? "http://localhost:11434"
        self.ollamaModel = defaults.string(forKey: "ollamaModel") ?? "llama3.1:8b"

        let defaultWhisperDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Transcrita/whisper")
        let defaultBin = defaultWhisperDir.appendingPathComponent("whisper-cli").path
        let defaultModel = defaultWhisperDir.appendingPathComponent("ggml-small.bin").path

        self.whisperBinaryPath = defaults.string(forKey: "whisperBinaryPath") ?? defaultBin
        self.whisperModelPath = defaults.string(forKey: "whisperModelPath") ?? defaultModel

        if let savedEngine = defaults.string(forKey: "transcriptionEngine"),
           let parsed = TranscriptionEngineKind(rawValue: savedEngine) {
            self.transcriptionEngine = parsed
        } else {
            let whisperReady = FileManager.default.isExecutableFile(atPath: defaultBin)
                && FileManager.default.fileExists(atPath: defaultModel)
            self.transcriptionEngine = whisperReady ? .whisperCpp : .appleSpeech
        }

        let savedLang = defaults.string(forKey: "meetingLanguage") ?? MeetingLanguage.portuguese.rawValue
        self.language = MeetingLanguage(rawValue: savedLang) ?? .portuguese

        if defaults.object(forKey: "autoGenerateQuestions") == nil {
            self.autoGenerateQuestions = true
        } else {
            self.autoGenerateQuestions = defaults.bool(forKey: "autoGenerateQuestions")
        }

        // V2 key: default is now 10 minutes (old key stored the previous 60s default).
        let interval = defaults.integer(forKey: "questionIntervalSecondsV2")
        self.questionIntervalSeconds = interval > 0 ? interval : 600

        if defaults.object(forKey: "captureMicrophone") == nil {
            self.captureMicrophone = true
        } else {
            self.captureMicrophone = defaults.bool(forKey: "captureMicrophone")
        }

        self.echoSuppression = defaults.object(forKey: "echoSuppression") == nil ? true : defaults.bool(forKey: "echoSuppression")

        if defaults.object(forKey: "captureSystemAudio") == nil {
            self.captureSystemAudio = true
        } else {
            self.captureSystemAudio = defaults.bool(forKey: "captureSystemAudio")
        }

        self.selectedMicrophoneUID = defaults.string(forKey: "selectedMicrophoneUID") ?? ""
        let savedTargetMode = defaults.string(forKey: "systemAudioTargetMode") ?? SystemAudioTargetMode.all.rawValue
        self.systemAudioTargetMode = SystemAudioTargetMode(rawValue: savedTargetMode) ?? .all
        self.selectedDisplayID = defaults.string(forKey: "selectedDisplayID") ?? ""
        self.selectedAppBundleID = defaults.string(forKey: "selectedAppBundleID") ?? ""
        self.selectedWindowID = defaults.string(forKey: "selectedWindowID") ?? ""
        self.autoDetectMeetings = defaults.object(forKey: "autoDetectMeetings") == nil ? true : defaults.bool(forKey: "autoDetectMeetings")

        let savedWsMode = defaults.string(forKey: "workspaceUsageMode") ?? WorkspaceUsageMode.work.rawValue
        self.workspaceUsageMode = WorkspaceUsageMode(rawValue: savedWsMode) ?? .work
        self.workspaceProfession = defaults.string(forKey: "workspaceProfession") ?? ""
        let savedStudyLvl = defaults.string(forKey: "workspaceStudyLevel") ?? StudyEducationLevel.college.rawValue
        self.workspaceStudyLevel = StudyEducationLevel(rawValue: savedStudyLvl) ?? .college
        self.workspaceStudyCourse = defaults.string(forKey: "workspaceStudyCourse") ?? ""
        self.workspaceDetails = defaults.string(forKey: "workspaceDetails") ?? ""

        let savedAppearance = defaults.string(forKey: "appearanceMode") ?? AppAppearanceMode.system.rawValue
        self.appearanceMode = AppAppearanceMode(rawValue: savedAppearance) ?? .system
        self.dataStoragePath = defaults.string(forKey: "dataStoragePath") ?? ""

        refreshLaunchAtLoginStatus()
    }

    static var defaultDataDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport.appendingPathComponent("Transcrita", isDirectory: true)
    }

    var workspaceProfileSummary: String {
        var parts: [String] = []
        switch workspaceUsageMode {
        case .work:
            let prof = workspaceProfession.trimmingCharacters(in: .whitespacesAndNewlines)
            if !prof.isEmpty {
                parts.append("Uso do aplicativo: Trabalho — Profissão/atuação do usuário: \(prof)")
            }
        case .study:
            let course = workspaceStudyCourse.trimmingCharacters(in: .whitespacesAndNewlines)
            var line = "Uso do aplicativo: Estudo — Nível: \(workspaceStudyLevel.rawValue)"
            if !course.isEmpty { line += " — Curso/área: \(course)" }
            parts.append(line)
        }
        let extra = workspaceDetails.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty {
            parts.append("Detalhes do perfil: \(extra)")
        }
        return parts.joined(separator: "\n")
    }

    var effectiveDataDirectory: URL {
        let clean = dataStoragePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return Self.defaultDataDirectory }
        return URL(fileURLWithPath: clean, isDirectory: true)
    }

    var isUsingCustomDataDirectory: Bool {
        !dataStoragePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func refreshLaunchAtLoginStatus() {
        let status = SMAppService.mainApp.status
        launchAtLogin = (status == .enabled)
        launchAtLoginNeedsApproval = (status == .requiresApproval)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            launchAtLoginError = error.localizedDescription
        }
        refreshLaunchAtLoginStatus()
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    var isWhisperConfigured: Bool {
        FileManager.default.isExecutableFile(atPath: whisperBinaryPath) &&
        FileManager.default.fileExists(atPath: whisperModelPath)
    }

    func isProviderConfigured(_ provider: AIProvider) -> Bool {
        switch provider {
        case .gemini:
            return !geminiApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .claude:
            return !claudeApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .openAI:
            return !openAIApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .deepSeek:
            return !deepSeekApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .ollama:
            return ollamaEnabled && !ollamaEndpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var connectedProviders: [AIProvider] {
        AIProvider.allCases.filter { isProviderConfigured($0) }
    }

    var hasValidAIConfig: Bool {
        if autoRouteAI {
            return !connectedProviders.isEmpty
        }
        return isProviderConfigured(aiProvider)
    }

    func availableModelOptions(for provider: AIProvider) -> [AIModelPreset] {
        if let fetched = fetchedModels[provider.rawValue], !fetched.isEmpty {
            return fetched
        }
        switch provider {
        case .gemini:
            return [
                AIModelPreset(id: "gemini-3.5-flash-lite", name: "Gemini 3.5 Flash-Lite", performance: "⚡ Rápido", bestFor: "Perguntas rápidas"),
                AIModelPreset(id: "gemini-3.5-flash", name: "Gemini 3.5 Flash", performance: "⚖️ Equilibrado", bestFor: "Uso geral"),
                AIModelPreset(id: "gemini-3.8-flash", name: "Gemini 3.8 Flash", performance: "🧠 Máxima Qualidade", bestFor: "Análises complexas")
            ]
        case .claude:
            return [
                AIModelPreset(id: "claude-sonnet-4-20250514", name: "Claude Sonnet 4", performance: "🧠 Alta Qualidade", bestFor: "Resumos e código"),
                AIModelPreset(id: "claude-opus-4-20250514", name: "Claude Opus 4", performance: "🧠 Máxima Qualidade", bestFor: "Estratégia"),
                AIModelPreset(id: "claude-3-5-haiku-latest", name: "Claude 3.5 Haiku", performance: "⚡ Rápido", bestFor: "Respostas diretas")
            ]
        case .openAI:
            return [
                AIModelPreset(id: "gpt-4o-mini", name: "GPT-4o Mini", performance: "⚡ Rápido", bestFor: "Triagem e dúvidas"),
                AIModelPreset(id: "gpt-4o", name: "GPT-4o", performance: "⚖️ Equilibrado", bestFor: "Resumos e tabelas"),
                AIModelPreset(id: "o3-mini", name: "o3-mini", performance: "🧠 Raciocínio", bestFor: "Análises técnicas")
            ]
        case .deepSeek:
            return [
                AIModelPreset(id: "deepseek-chat", name: "DeepSeek V3 (Chat)", performance: "⚡ Econômico", bestFor: "Chat e tabelas"),
                AIModelPreset(id: "deepseek-reasoner", name: "DeepSeek R1 (Reasoner)", performance: "🧠 Raciocínio", bestFor: "Análises profundas")
            ]
        case .ollama:
            return [
                AIModelPreset(id: ollamaModel, name: ollamaModel, performance: "⚡ Local", bestFor: "Offline")
            ]
        }
    }
}
