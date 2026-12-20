import AppKit
import SwiftUI

private enum AIModelCatalog {
    static let gemini: [AIModelPreset] = [
        AIModelPreset(
            id: "gemini-3.5-flash-lite",
            name: "Gemini 3.5 Flash-Lite",
            performance: "⚡ Muito Rápido · Econômico",
            bestFor: "Perguntas ao vivo, dúvidas rápidas e alto volume"
        ),
        AIModelPreset(
            id: "gemini-3.5-flash",
            name: "Gemini 3.5 Flash",
            performance: "⚖️ Equilibrado · Versátil",
            bestFor: "Resumos de reunião e chat NotebookLM geral"
        ),
        AIModelPreset(
            id: "gemini-3.8-flash",
            name: "Gemini 3.8 Flash",
            performance: "🧠 Máxima Qualidade · Raciocínio",
            bestFor: "Resumos consolidados, tabelas, gráficos e documentos"
        )
    ]

    static let claude: [AIModelPreset] = [
        AIModelPreset(
            id: "claude-sonnet-4-20250514",
            name: "Claude Sonnet 4",
            performance: "🧠 Alta Qualidade · Equilibrado",
            bestFor: "Resumos profundos, backlog, arquitetura e escrita"
        ),
        AIModelPreset(
            id: "claude-opus-4-20250514",
            name: "Claude Opus 4",
            performance: "🧠 Máxima Qualidade · Estratégico",
            bestFor: "Análises complexas de múltiplos projetos e documentos"
        ),
        AIModelPreset(
            id: "claude-3-5-haiku-latest",
            name: "Claude 3.5 Haiku",
            performance: "⚡ Rápido · Econômico",
            bestFor: "Perguntas ao vivo e respostas diretas"
        )
    ]

    static let openAI: [AIModelPreset] = [
        AIModelPreset(
            id: "gpt-4o-mini",
            name: "GPT-4o Mini",
            performance: "⚡ Muito Rápido · Econômico",
            bestFor: "Perguntas ao vivo, resumos curtos e triagem"
        ),
        AIModelPreset(
            id: "gpt-4o",
            name: "GPT-4o",
            performance: "⚖️ Equilibrado · Alta Qualidade",
            bestFor: "Resumos completos, tabelas e chat NotebookLM"
        ),
        AIModelPreset(
            id: "o3-mini",
            name: "o3-mini",
            performance: "🧠 Raciocínio Lógico",
            bestFor: "Análises técnicas, backlog e comparações complexas"
        )
    ]

    static let deepSeek: [AIModelPreset] = [
        AIModelPreset(
            id: "deepseek-chat",
            name: "DeepSeek V3 (Chat)",
            performance: "⚡ Rápido · Super Econômico",
            bestFor: "Resumos, perguntas ao vivo, tabelas e chat geral"
        ),
        AIModelPreset(
            id: "deepseek-reasoner",
            name: "DeepSeek R1 (Reasoner)",
            performance: "🧠 Máxima Qualidade · Raciocínio",
            bestFor: "Análises profundas, backlog e documentação técnica"
        )
    ]

    static let ollama: [AIModelPreset] = [
        AIModelPreset(
            id: "llama3.1:8b",
            name: "Llama 3.1 (8B)",
            performance: "⚡ Rápido · Offline",
            bestFor: "Uso geral offline e perguntas rápidas"
        ),
        AIModelPreset(
            id: "qwen2.5:14b",
            name: "Qwen 2.5 (14B)",
            performance: "⚖️ Equilibrado · Offline",
            bestFor: "Resumos em português e extração de tarefas offline"
        ),
        AIModelPreset(
            id: "deepseek-r1:14b",
            name: "DeepSeek R1 (14B)",
            performance: "🧠 Raciocínio · Offline",
            bestFor: "Análises profundas 100% offline"
        )
    ]
}

private enum SettingsSection: String, CaseIterable, Identifiable {
    case preferences = "Preferências"
    case workspace = "Workspace"
    case audio = "Fontes de Áudio"
    case transcription = "Transcrição & Vozes"
    case questions = "Perguntas ao Vivo"
    case aiRouting = "IA & Economia"
    case aiProviders = "Contas de IA"

    var id: String { rawValue }

    var group: String {
        switch self {
        case .preferences, .workspace: return "Sistema"
        case .audio, .transcription, .questions: return "Reunião & Áudio"
        case .aiRouting, .aiProviders: return "Inteligência Artificial"
        }
    }

    var icon: String {
        switch self {
        case .preferences: return "slider.horizontal.3"
        case .workspace: return "briefcase"
        case .audio: return "mic"
        case .transcription: return "waveform"
        case .questions: return "questionmark.circle"
        case .aiRouting: return "sparkles"
        case .aiProviders: return "key"
        }
    }

    var subtitle: String {
        switch self {
        case .preferences: return "Comportamento do aplicativo, inicialização com o Mac e idioma."
        case .workspace: return "Defina sua profissão ou área de estudo para adaptar resumos e perguntas ao seu contexto."
        case .audio: return "Microfone, som do computador e proteção contra eco."
        case .transcription: return "Reconhecimento de voz, nomes dos participantes, revisão de texto e palavras personalizadas."
        case .questions: return "Intervalo automático para gerar perguntas-chave durante a reunião."
        case .aiRouting: return "Economia de uso, limite de segurança e escolha automática da melhor IA."
        case .aiProviders: return "Conecte suas contas de IA (Gemini, Claude, OpenAI, DeepSeek ou local) e escolha o nível desejado."
        }
    }

    var searchKeywords: String {
        switch self {
        case .preferences: return "preferências iniciar ligar mac login idioma sistema tema claro escuro"
        case .workspace: return "workspace trabalho profissão estudo faculdade ensino médio curso perfil papel intuito"
        case .audio: return "audio microfone sistema eco fone som"
        case .transcription: return "transcrição voz falantes glossário palavras acento revisão"
        case .questions: return "perguntas ao vivo intervalo automático"
        case .aiRouting: return "ia economia créditos limite segurança automático modelos"
        case .aiProviders: return "gemini claude openai deepseek ollama chave conta acesso"
        }
    }
}

@MainActor
private final class SettingsUIState: ObservableObject {
    @Published var selectedSection: SettingsSection = .preferences
    @Published var searchText: String = ""
    @Published var isRefreshingModels: Bool = false
    @Published var refreshStatus: String = ""
    @Published var storageStatus: String = ""
    @Published var storageError: String = ""
    @Published var microphones: [AudioDeviceOption] = []
    @Published var captureSources = AvailableCaptureSources(displays: [], apps: [], windows: [])
    @Published var isLoadingAudioSources: Bool = false
}

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var store: MeetingStore
    @ObservedObject private var aiGuard = AIGuard.shared
    @StateObject private var ui = SettingsUIState()
    @Environment(\.dismiss) private var dismiss

    private let aiService = AIService()

    private var filteredSections: [SettingsSection] {
        let q = ui.searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return SettingsSection.allCases }
        return SettingsSection.allCases.filter {
            $0.rawValue.lowercased().contains(q) ||
            $0.subtitle.lowercased().contains(q) ||
            $0.searchKeywords.lowercased().contains(q)
        }
    }

    private var sectionGroups: [(group: String, items: [SettingsSection])] {
        let order = ["Sistema", "Reunião & Áudio", "Inteligência Artificial"]
        return order.compactMap { g in
            let items = filteredSections.filter { $0.group == g }
            return items.isEmpty ? nil : (g, items)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            // Left sidebar (Notion style)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Buscar configurações", text: $ui.searchText)
                        .textFieldStyle(.plain)
                        .font(.subheadline)
                    if !ui.searchText.isEmpty {
                        Button {
                            ui.searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(AppTheme.cardBg, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08), lineWidth: 1))
                .padding(.horizontal, 12)
                .padding(.top, 14)

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(sectionGroups, id: \.group) { groupBlock in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(groupBlock.group)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 12)
                                    .padding(.bottom, 2)

                                ForEach(groupBlock.items) { section in
                                    let active = ui.selectedSection == section
                                    Button {
                                        ui.selectedSection = section
                                    } label: {
                                        HStack(spacing: 8) {
                                            Image(systemName: section.icon)
                                                .font(.subheadline)
                                                .frame(width: 18)
                                                .foregroundStyle(active ? AppTheme.brandIndigo : .secondary)
                                            Text(section.rawValue)
                                                .font(.subheadline.weight(active ? .semibold : .regular))
                                                .foregroundStyle(.primary)
                                            Spacer()
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6.5)
                                        .background(
                                            active ? Color.primary.opacity(0.07) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 7)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .padding(.horizontal, 8)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }

                Spacer()
            }
            .frame(width: 225)
            .background(AppTheme.subtleSurface)

            Divider()

            // Right content pane
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 28)
                            .background(Color.primary.opacity(0.05), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .help("Fechar")
                }
                .padding(.top, 12)
                .padding(.trailing, 16)

                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(ui.selectedSection.rawValue)
                                .font(.title2.weight(.bold))
                            Text(ui.selectedSection.subtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.bottom, 4)

                        switch ui.selectedSection {
                        case .preferences:
                            preferencesPane
                        case .workspace:
                            workspacePane
                        case .audio:
                            audioPane
                        case .transcription:
                            transcriptionPane
                        case .questions:
                            questionsPane
                        case .aiRouting:
                            aiRoutingPane
                        case .aiProviders:
                            aiProvidersPane
                        }
                    }
                    .padding(.horizontal, 32)
                    .padding(.bottom, 32)
                    .frame(maxWidth: 640, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppTheme.cardBg)
        }
        .frame(width: 860, height: 640)
        .onAppear {
            settings.refreshLaunchAtLoginStatus()
        }
    }

    // MARK: - Panes

    private var preferencesPane: some View {
        VStack(alignment: .leading, spacing: 18) {
            sectionHeader("Aparência")

            settingRow(
                title: "Tema",
                subtitle: "Escolha entre modo claro, modo escuro ou seguir a configuração do macOS."
            ) {
                Picker("", selection: $settings.appearanceMode) {
                    ForEach(AppAppearanceMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 230)
            }

            sectionHeader("Inicialização")

            settingRow(
                title: "Iniciar automaticamente ao ligar o Mac",
                subtitle: "Abre o Transcrita em segundo plano/automaticamente quando você fizer login no macOS."
            ) {
                Toggle("", isOn: Binding(
                    get: { settings.launchAtLogin },
                    set: { settings.setLaunchAtLogin($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }

            if settings.launchAtLoginNeedsApproval {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(AppTheme.softAmber)
                    Text("O macOS pediu sua confirmação em Ajustes do Sistema > Geral > Itens de Início.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Abrir Ajustes") {
                        settings.openLoginItemsSettings()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(10)
                .background(AppTheme.softAmber.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }

            if let err = settings.launchAtLoginError, !err.isEmpty {
                Text("Não foi possível alterar a inicialização automática: \(err)")
                    .font(.caption)
                    .foregroundStyle(AppTheme.recordRed)
            }

            sectionHeader("Idioma e região")

            settingRow(
                title: "Idioma principal das reuniões",
                subtitle: "Define o idioma usado pelo reconhecimento de fala local."
            ) {
                Picker("", selection: $settings.language) {
                    ForEach(MeetingLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                .labelsHidden()
                .frame(width: 190)
            }

            sectionHeader("Onde salvar os dados")

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("Pasta de armazenamento")
                                .font(.subheadline.weight(.medium))
                            Text(settings.isUsingCustomDataDirectory ? "Personalizada" : "Padrão do Mac")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(AppTheme.brandIndigo.opacity(0.12), in: Capsule())
                                .foregroundStyle(AppTheme.brandIndigo)
                        }
                        Text("Escolha qualquer pasta do computador, pendrive, HD externo, Google Drive ou iCloud para salvar reuniões, projetos e documentos.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                Text(settings.effectiveDataDirectory.path)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppTheme.subtleSurface, in: RoundedRectangle(cornerRadius: 7))

                HStack(spacing: 8) {
                    Button {
                        pickStorageFolder()
                    } label: {
                        Label("Escolher Pasta...", systemImage: "folder.badge.plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppTheme.brandIndigo)

                    Button {
                        NSWorkspace.shared.open(settings.effectiveDataDirectory)
                    } label: {
                        Label("Abrir no Finder", systemImage: "arrow.up.forward.app")
                    }
                    .buttonStyle(.bordered)

                    if settings.isUsingCustomDataDirectory {
                        Button("Voltar ao Padrão") {
                            relocateData(to: AppSettings.defaultDataDirectory, customPath: "")
                        }
                        .buttonStyle(.bordered)
                    }
                }

                if !ui.storageStatus.isEmpty {
                    Text(ui.storageStatus)
                        .font(.caption)
                        .foregroundStyle(AppTheme.softSage)
                }
                if !ui.storageError.isEmpty {
                    Text(ui.storageError)
                        .font(.caption)
                        .foregroundStyle(AppTheme.recordRed)
                }
            }
        }
    }

    private var workspacePane: some View {
        VStack(alignment: .leading, spacing: 18) {
            sectionHeader("Perfil de uso")

            settingRow(
                title: "Como você usa o Transcrita",
                subtitle: "A IA adapta as perguntas ao vivo e os resumos ao seu perfil, sempre respeitando o contexto da conversa e os arquivos do projeto."
            ) {
                Picker("", selection: $settings.workspaceUsageMode) {
                    ForEach(WorkspaceUsageMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 210)
            }

            Divider()

            if settings.workspaceUsageMode == .work {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Qual trabalho / profissão você faz?")
                        .font(.subheadline.weight(.medium))
                    Text("Ex.: Engenheiro de Dados, Psicólogo, Gerente de Projetos, Advogado, Médico, Consultor Comercial...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Digite sua profissão ou área de atuação", text: $settings.workspaceProfession)
                        .textFieldStyle(.roundedBorder)
                }
            } else {
                settingRow(
                    title: "Nível de ensino",
                    subtitle: "Escolha o nível atual dos seus estudos."
                ) {
                    Picker("", selection: $settings.workspaceStudyLevel) {
                        ForEach(StudyEducationLevel.allCases) { lvl in
                            Text(lvl.rawValue).tag(lvl)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 230)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Qual curso ou área você estuda?")
                        .font(.subheadline.weight(.medium))
                    Text("Ex.: Engenharia de Software, Psicologia, Medicina, Direito, Preparatório ENEM...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Digite seu curso ou matéria principal", text: $settings.workspaceStudyCourse)
                        .textFieldStyle(.roundedBorder)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Detalhes adicionais do seu perfil (opcional)")
                    .font(.subheadline.weight(.medium))
                Text("Ex.: foco em arquitetura de dados, atendimento clínico, revisão para provas, reuniões executivas...")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: $settings.workspaceDetails)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(minHeight: 72)
                    .background(AppTheme.canvasBg, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08), lineWidth: 1))
            }

            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "info.circle")
                    .foregroundStyle(AppTheme.brandIndigo)
                Text("Você também pode definir um intuito específico em cada projeto (clicando em Novo ou Editar Projeto) para personalizar ainda mais as perguntas e os resumos daquela pasta.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .background(AppTheme.brandIndigo.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func refreshAudioSources() {
        ui.microphones = AudioCaptureService.availableMicrophones()
        ui.isLoadingAudioSources = true
        Task {
            let sources = await AudioCaptureService.availableCaptureSources()
            ui.captureSources = sources
            ui.isLoadingAudioSources = false
        }
    }

    private var audioPane: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                sectionHeader("Microfone")
                Spacer()
                Button {
                    refreshAudioSources()
                } label: {
                    Label(ui.isLoadingAudioSources ? "Atualizando..." : "Atualizar fontes", systemImage: "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(ui.isLoadingAudioSources)
            }

            settingRow(
                title: "Capturar Microfone ([Você])",
                subtitle: "Grava e transcreve a sua voz durante a reunião."
            ) {
                Toggle("", isOn: $settings.captureMicrophone)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }

            if settings.captureMicrophone {
                settingRow(
                    title: "Microfone usado",
                    subtitle: "Escolha qual microfone conectado ao computador será gravado."
                ) {
                    Picker("", selection: $settings.selectedMicrophoneUID) {
                        Text("Padrão do computador").tag("")
                        ForEach(ui.microphones) { mic in
                            Text(mic.name).tag(mic.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 240)
                }
            }

            Divider()
            sectionHeader("Áudio do computador")

            settingRow(
                title: "Capturar Áudio do Sistema ([Sistema])",
                subtitle: "Captura as vozes dos outros participantes (Teams, Meet, Zoom, vídeos)."
            ) {
                Toggle("", isOn: $settings.captureSystemAudio)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }

            if settings.captureSystemAudio {
                settingRow(
                    title: "O que capturar do computador",
                    subtitle: "Capture todo o áudio do computador ou escolha uma tela, aplicativo ou janela específica."
                ) {
                    Picker("", selection: $settings.systemAudioTargetMode) {
                        ForEach(SystemAudioTargetMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 240)
                }

                if settings.systemAudioTargetMode == .display {
                    settingRow(
                        title: "Tela / Monitor",
                        subtitle: "Selecione qual monitor terá o áudio capturado."
                    ) {
                        Picker("", selection: $settings.selectedDisplayID) {
                            Text("Tela principal").tag("")
                            ForEach(ui.captureSources.displays) { d in
                                Text(d.name).tag(d.id)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 240)
                    }
                } else if settings.systemAudioTargetMode == .application {
                    settingRow(
                        title: "Aplicativo",
                        subtitle: "Selecione o aplicativo aberto (ex.: Teams, Chrome, Zoom)."
                    ) {
                        Picker("", selection: $settings.selectedAppBundleID) {
                            Text("Selecionar aplicativo...").tag("")
                            ForEach(ui.captureSources.apps) { app in
                                Text(app.name).tag(app.id)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 240)
                    }
                } else if settings.systemAudioTargetMode == .window {
                    settingRow(
                        title: "Janela específica",
                        subtitle: "Selecione exatamente a janela da reunião ou chamada."
                    ) {
                        Picker("", selection: $settings.selectedWindowID) {
                            Text("Selecionar janela...").tag("")
                            ForEach(ui.captureSources.windows) { w in
                                Text(w.name).tag(w.id)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 240)
                    }
                }
            }

            Divider()

            settingRow(
                title: "Filtro anti-eco",
                subtitle: "Ignora o som das caixas que vaza no microfone. Usar fones de ouvido continua sendo a forma mais eficaz."
            ) {
                Toggle("", isOn: $settings.echoSuppression)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }

            Divider()
            sectionHeader("Detecção automática de reuniões")

            settingRow(
                title: "Avisar quando eu entrar em uma reunião",
                subtitle: "Detecta chamadas no Teams, Google Meet, Zoom, Webex e navegadores e exibe um aviso de 10 segundos no topo da tela com botão para gravar."
            ) {
                Toggle("", isOn: $settings.autoDetectMeetings)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
        }
        .onAppear { refreshAudioSources() }
    }

    private var transcriptionPane: some View {
        VStack(alignment: .leading, spacing: 18) {
            sectionHeader("Como transcrever o áudio")

            settingRow(
                title: "Serviço de transcrição",
                subtitle: "O reconhecimento da Apple já vem pronto no Mac. O modo Offline avançado funciona sem internet."
            ) {
                Picker("", selection: $settings.transcriptionEngine) {
                    ForEach(TranscriptionEngineKind.allCases) { engine in
                        Text(engine.rawValue).tag(engine)
                    }
                }
                .labelsHidden()
                .frame(width: 210)
            }

            if settings.transcriptionEngine == .whisperCpp {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Programa do modo offline", text: $settings.whisperBinaryPath)
                        .textFieldStyle(.roundedBorder)
                    TextField("Arquivo de idioma offline", text: $settings.whisperModelPath)
                        .textFieldStyle(.roundedBorder)
                    HStack {
                        Image(systemName: settings.isWhisperConfigured ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(settings.isWhisperConfigured ? AppTheme.softSage : AppTheme.softAmber)
                        Text(settings.isWhisperConfigured
                             ? "Modo offline pronto para uso."
                             : "Arquivos do modo offline não encontrados. Use o reconhecimento da Apple.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                .background(AppTheme.canvasBg, in: RoundedRectangle(cornerRadius: 8))
            }

            sectionHeader("Qualidade e participantes")

            settingRow(
                title: "Identificar quem está falando pela voz",
                subtitle: "Separa Participante 1, 2… pelo tom da voz e permite salvar os nomes no botão Falantes."
            ) {
                Toggle("", isOn: $settings.identifySpeakers)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }

            Divider()

            settingRow(
                title: "Revisar acentos e pontuação com IA",
                subtitle: "Corrige acentuação, vírgulas e contexto ao finalizar reuniões ou vídeos (desligado no Modo Econômico)."
            ) {
                Toggle("", isOn: $settings.refineTranscriptWithAI)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }

            sectionHeader("Palavras personalizadas")

            VStack(alignment: .leading, spacing: 6) {
                Text("Siglas, nomes e termos técnicos da sua área (separados por vírgula)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: $settings.customVocabulary)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(minHeight: 74)
                    .background(AppTheme.canvasBg, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08), lineWidth: 1))
                Text("Ex.: ERP, KPI, SLA, Consultoria Alpha, Empresa Exemplo")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var questionsPane: some View {
        VStack(alignment: .leading, spacing: 18) {
            sectionHeader("Perguntas-Chave ao Vivo")

            settingRow(
                title: "Gerar automaticamente a cada",
                subtitle: "Toda reunião começa com a geração automática PAUSADA. Use \"Retomar automático\" na tela da reunião para ativar."
            ) {
                Picker("", selection: $settings.questionIntervalSeconds) {
                    Text("5 minutos").tag(300)
                    Text("10 minutos").tag(600)
                    Text("15 minutos").tag(900)
                    Text("20 minutos").tag(1200)
                    Text("30 minutos").tag(1800)
                }
                .labelsHidden()
                .frame(width: 150)
            }
        }
    }

    private var aiRoutingPane: some View {
        VStack(alignment: .leading, spacing: 18) {
            sectionHeader("Economia & Proteção")

            settingRow(
                title: "Modo Econômico",
                subtitle: settings.economicMode
                    ? "Ativo: escolhe sempre as opções mais rápidas e econômicas e envia textos mais curtos."
                    : "Desligado: usa a escolha automática por tarefa ou a sua IA principal."
            ) {
                Toggle("", isOn: $settings.economicMode)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }

            Divider()

            settingRow(
                title: "Limite de segurança por minuto",
                subtitle: "Evita que a IA faça muitas solicitações seguidas sem querer."
            ) {
                Stepper("\(settings.maxAICallsPerMinute) / min", value: $settings.maxAICallsPerMinute, in: 3...30, step: 1)
                    .frame(width: 130, alignment: .trailing)
            }

            HStack {
                Label("Uso nesta sessão: \(aiGuard.sessionCalls) pergunta(s) / resumo(s)", systemImage: "shield.checkered")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Zerar") { aiGuard.resetStats() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .padding(10)
            .background(AppTheme.canvasBg, in: RoundedRectangle(cornerRadius: 8))

            sectionHeader("Escolha automática de IA")

            settingRow(
                title: "Escolher automaticamente a melhor IA",
                subtitle: settings.autoRouteAI
                    ? "Tarefas simples usam respostas mais rápidas; resumos e análises usam a IA mais capaz."
                    : "Usará sempre a IA principal e o nível escolhidos nas contas."
            ) {
                Toggle("", isOn: $settings.autoRouteAI)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .disabled(settings.economicMode)
            }

            if !settings.autoRouteAI {
                Divider()
                settingRow(
                    title: "IA principal",
                    subtitle: "Usada quando a escolha automática está desligada."
                ) {
                    Picker("", selection: $settings.aiProvider) {
                        ForEach(AIProvider.allCases) { provider in
                            Text(provider.rawValue).tag(provider)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }
            }

            HStack(spacing: 10) {
                Button {
                    Task { await refreshAllModels() }
                } label: {
                    if ui.isRefreshingModels {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Atualizar Modelos de Todas as IAs", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.brandIndigo)
                .disabled(ui.isRefreshingModels || settings.connectedProviders.isEmpty)

                if !ui.refreshStatus.isEmpty {
                    Text(ui.refreshStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var aiProvidersPane: some View {
        VStack(alignment: .leading, spacing: 18) {
            providerCard(
                title: "Gemini (Google)",
                provider: .gemini,
                connected: settings.isProviderConfigured(.gemini)
            ) {
                SecureField("Chave de acesso do Gemini", text: $settings.geminiApiKey)
                    .textFieldStyle(.roundedBorder)
                modelPickerRow(
                    label: "Nível do Gemini",
                    selection: $settings.geminiModel,
                    presets: presets(for: .gemini, fallback: AIModelCatalog.gemini)
                )
            }

            providerCard(
                title: "Claude (Anthropic)",
                provider: .claude,
                connected: settings.isProviderConfigured(.claude)
            ) {
                SecureField("Chave de acesso do Claude", text: $settings.claudeApiKey)
                    .textFieldStyle(.roundedBorder)
                modelPickerRow(
                    label: "Nível do Claude",
                    selection: $settings.claudeModel,
                    presets: presets(for: .claude, fallback: AIModelCatalog.claude)
                )
            }

            providerCard(
                title: "OpenAI",
                provider: .openAI,
                connected: settings.isProviderConfigured(.openAI)
            ) {
                SecureField("Chave de acesso da OpenAI", text: $settings.openAIApiKey)
                    .textFieldStyle(.roundedBorder)
                modelPickerRow(
                    label: "Nível da OpenAI",
                    selection: $settings.openAIModel,
                    presets: presets(for: .openAI, fallback: AIModelCatalog.openAI)
                )
            }

            providerCard(
                title: "DeepSeek",
                provider: .deepSeek,
                connected: settings.isProviderConfigured(.deepSeek)
            ) {
                SecureField("Chave de acesso do DeepSeek", text: $settings.deepSeekApiKey)
                    .textFieldStyle(.roundedBorder)
                modelPickerRow(
                    label: "Nível do DeepSeek",
                    selection: $settings.deepSeekModel,
                    presets: presets(for: .deepSeek, fallback: AIModelCatalog.deepSeek)
                )
            }

            providerCard(
                title: "IA Local no Computador (Ollama)",
                provider: .ollama,
                connected: settings.isProviderConfigured(.ollama)
            ) {
                Toggle("Ativar IA local no computador", isOn: $settings.ollamaEnabled)
                TextField("Endereço local no computador", text: $settings.ollamaEndpoint)
                    .textFieldStyle(.roundedBorder)
                modelPickerRow(
                    label: "Nível da IA Local",
                    selection: $settings.ollamaModel,
                    presets: presets(for: .ollama, fallback: AIModelCatalog.ollama)
                )
            }
        }
    }

    // MARK: - Notion-style row & card helpers

    private func sectionHeader(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline.weight(.semibold))
            Divider()
        }
        .padding(.top, 4)
    }

    private func settingRow<Control: View>(
        title: String,
        subtitle: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 16)
            control()
        }
    }

    private func providerCard<Content: View>(
        title: String,
        provider: AIProvider,
        connected: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            providerHeader(title, provider: provider, connected: connected)
            Divider()
            content()
        }
        .padding(14)
        .background(AppTheme.subtleSurface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private func pickStorageFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Usar esta Pasta"
        panel.message = "Escolha onde o Transcrita deve salvar reuniões, projetos e documentos."
        if panel.runModal() == .OK, let url = panel.url {
            relocateData(to: url, customPath: url.path)
        }
    }

    private func relocateData(to newRoot: URL, customPath: String) {
        ui.storageStatus = ""
        ui.storageError = ""
        do {
            try store.relocateStorage(to: newRoot, migrateExisting: true)
            SpeakerProfileStore.shared.setStorageDirectory(newRoot, migrateExisting: true)
            settings.dataStoragePath = customPath
            ui.storageStatus = "Dados salvos e carregados a partir de: \(newRoot.path)"
        } catch {
            ui.storageError = "Não foi possível usar esta pasta: \(error.localizedDescription)"
        }
    }

    private func presets(for provider: AIProvider, fallback: [AIModelPreset]) -> [AIModelPreset] {
        if let live = settings.fetchedModels[provider.rawValue], !live.isEmpty {
            return live
        }
        return fallback
    }

    private func refreshAllModels() async {
        ui.isRefreshingModels = true
        ui.refreshStatus = "Consultando APIs..."
        defer { ui.isRefreshingModels = false }

        var summary: [String] = []
        for provider in settings.connectedProviders {
            do {
                let list = try await aiService.fetchAvailableModels(for: provider, settings: settings)
                if !list.isEmpty {
                    settings.fetchedModels[provider.rawValue] = list
                    summary.append("\(provider.rawValue) (\(list.count))")
                }
            } catch {
                summary.append("\(provider.rawValue): erro")
            }
        }
        ui.refreshStatus = summary.isEmpty ? "Nenhuma IA conectada." : "Atualizado: " + summary.joined(separator: ", ")
    }

    private func refreshProvider(_ provider: AIProvider) async {
        ui.isRefreshingModels = true
        defer { ui.isRefreshingModels = false }
        do {
            let list = try await aiService.fetchAvailableModels(for: provider, settings: settings)
            if !list.isEmpty {
                settings.fetchedModels[provider.rawValue] = list
                ui.refreshStatus = "\(provider.rawValue): \(list.count) modelos carregados"
            }
        } catch {
            ui.refreshStatus = "\(provider.rawValue): \(error.localizedDescription)"
        }
    }

    private func providerHeader(_ title: String, provider: AIProvider, connected: Bool) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            Spacer()
            if connected {
                Button {
                    Task { await refreshProvider(provider) }
                } label: {
                    Label("Atualizar", systemImage: "arrow.clockwise")
                        .font(.caption2)
                }
                .buttonStyle(.plain)
                .foregroundStyle(AppTheme.brandIndigo)
                .disabled(ui.isRefreshingModels)
            }
            Label(connected ? "Conectado" : "Não configurado", systemImage: connected ? "checkmark.circle.fill" : "circle")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(connected ? AppTheme.softSage : .secondary)
        }
    }

    @ViewBuilder
    private func modelPickerRow(
        label: String,
        selection: Binding<String>,
        presets: [AIModelPreset]
    ) -> some View {
        let matched = presets.first { $0.id == selection.wrappedValue }

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Menu {
                    ForEach(presets) { preset in
                        Button {
                            selection.wrappedValue = preset.id
                        } label: {
                            Text("\(preset.name)  —  \(preset.performance)")
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(matched?.name ?? selection.wrappedValue)
                            .font(.subheadline.weight(.medium))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            if let matched {
                VStack(alignment: .leading, spacing: 2) {
                    Text(matched.performance)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.brandIndigo)
                    Text("Indicado para: \(matched.bestFor)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.brandIndigo.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }
}
