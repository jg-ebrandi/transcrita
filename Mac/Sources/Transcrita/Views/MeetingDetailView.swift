import SwiftUI

enum DetailTab: String, CaseIterable, Identifiable {
    case summary = "Resumo"
    case tasks = "Lista"
    case notes = "Docs"
    case questions = "Perguntas"
    case transcript = "Transcrição"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .summary: return "sparkles"
        case .tasks: return "list.bullet.rectangle"
        case .notes: return "doc.text"
        case .questions: return "questionmark.circle"
        case .transcript: return "waveform"
        }
    }
}

@MainActor
private final class MeetingDetailUIState: ObservableObject {
    @Published var selectedTab: DetailTab = .summary
    @Published var isEditingTitle: Bool = false
    @Published var titleDraft: String = ""
    @Published var notesDraft: String = ""
    @Published var confirmingDelete: Bool = false
    @Published var showingSpeakers: Bool = false
    @Published var showingOriginalTranscript: Bool = false
}

struct MeetingDetailView: View {
    @ObservedObject var viewModel: MeetingSessionViewModel
    let meeting: Meeting

    @StateObject private var ui = MeetingDetailUIState()

    var body: some View {
        VStack(spacing: 0) {
            topHeader
            Divider()
            tabStrip
            Divider()

            Group {
                switch ui.selectedTab {
                case .summary:
                    summaryTab
                case .tasks:
                    tasksAndBacklogTab
                case .notes:
                    notesTab
                case .questions:
                    questionsTab
                case .transcript:
                    transcriptTab
                }
            }
            .background(AppTheme.canvasBg)
        }
        .onAppear { ui.notesDraft = meeting.notes }
        .sheet(isPresented: $ui.showingSpeakers) {
            SpeakersSheet(viewModel: viewModel, meetingID: meeting.id)
        }
        .onChange(of: meeting.id) { _, _ in ui.notesDraft = meeting.notes }
        .confirmationDialog("Excluir esta reunião?", isPresented: $ui.confirmingDelete) {
            Button("Excluir Reunião", role: .destructive) {
                viewModel.deleteMeeting(meeting)
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("A transcrição, resumo e anotações de \"\(meeting.title)\" serão removidos permanentemente.")
        }
    }

    private var topHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    if ui.isEditingTitle {
                        HStack {
                            TextField("Título da reunião", text: $ui.titleDraft)
                                .textFieldStyle(.roundedBorder)
                                .frame(maxWidth: 380)
                                .onSubmit {
                                    viewModel.renameMeeting(meeting, newTitle: ui.titleDraft)
                                    ui.isEditingTitle = false
                                }
                            Button("Salvar") {
                                viewModel.renameMeeting(meeting, newTitle: ui.titleDraft)
                                ui.isEditingTitle = false
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    } else {
                        HStack(spacing: 8) {
                            Text(meeting.title)
                                .font(.title3.weight(.bold))
                            MeetingKindBadge(kind: meeting.kind)
                                .fixedSize()
                            Button {
                                ui.titleDraft = meeting.title
                                ui.isEditingTitle = true
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    HStack(spacing: 12) {
                        Label(meeting.startedAt.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar")
                        if meeting.durationSeconds > 0 {
                            Label(formatDuration(meeting.durationSeconds), systemImage: "clock")
                        }
                        Label("\(meeting.segments.count) trechos", systemImage: "text.quote")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Spacer()

                Button(role: .destructive) {
                    ui.confirmingDelete = true
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.bordered)
                .tint(AppTheme.recordRed)
                .help("Excluir reunião")
            }

            HStack(spacing: 8) {
                if viewModel.sessionState == .summarizing || viewModel.isRefiningTranscript {
                    ProgressView(viewModel.isRefiningTranscript ? "Refinando..." : "Gerando...")
                        .controlSize(.small)
                } else {
                    Button {
                        ui.showingSpeakers = true
                    } label: {
                        Label("Falantes", systemImage: "person.wave.2")
                    }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .help("Nomear as vozes identificadas e salvar para reconhecer depois")
                    .disabled(!meeting.hasTranscript)

                    Button {
                        Task { await viewModel.refineTranscript(meetingID: meeting.id, manual: true) }
                    } label: {
                        Label("Refinar Transcrição", systemImage: "text.badge.checkmark")
                    }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .help("A IA corrige acentuação, pontuação e termos usando o contexto da reunião")
                    .disabled(!viewModel.settings.hasValidAIConfig || !meeting.hasTranscript)

                    Button {
                        Task { await viewModel.regenerateSummary(for: meeting) }
                    } label: {
                        Label(
                            meeting.summary == nil ? "Gerar Resumo" : "Regerar",
                            systemImage: "sparkles"
                        )
                    }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .disabled(!viewModel.settings.hasValidAIConfig || !meeting.hasTranscript)
                }

                Spacer()

                Menu {
                    Button("Copiar Texto Formatado") { viewModel.copyMarkdown(meeting) }
                    Button("Salvar Arquivo de Texto (.md)") { viewModel.exportMarkdown(meeting) }
                } label: {
                    Text("Exportar")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(AppTheme.inkDark, in: RoundedRectangle(cornerRadius: 8))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            HStack(spacing: 10) {
                Menu {
                    Button("Sem Projeto") {
                        viewModel.moveMeeting(meeting.id, to: nil, scopeKey: nil)
                    }
                    let folders = viewModel.store.allFolderTargets
                    if !folders.isEmpty {
                        Divider()
                        ForEach(folders) { target in
                            Button(target.label) {
                                viewModel.moveMeeting(meeting.id, to: target.projectID, scopeKey: target.scopeKey)
                            }
                        }
                    }
                } label: {
                    Label(viewModel.folderDisplayName(for: meeting), systemImage: "folder.fill")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                TagChipsView(
                    tags: meeting.tags,
                    suggestions: viewModel.store.allTags,
                    onAdd: { tag in viewModel.addTag(tag, to: meeting.id) },
                    onRemove: { tag in viewModel.removeTag(tag, from: meeting.id) }
                )
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
        .background(AppTheme.cardBg)
    }

    // ClickUp-style underline tab bar
    private var tabStrip: some View {
        HStack(spacing: 20) {
            ForEach(DetailTab.allCases) { tab in
                let active = ui.selectedTab == tab
                Button {
                    ui.selectedTab = tab
                } label: {
                    VStack(spacing: 7) {
                        HStack(spacing: 6) {
                            Image(systemName: tab.icon)
                                .font(.caption)
                            Text(tab.rawValue)
                                .font(.subheadline.weight(active ? .semibold : .regular))
                        }
                        .foregroundStyle(active ? AppTheme.brandIndigo : .secondary)

                        Rectangle()
                            .fill(active ? AppTheme.brandIndigo : Color.clear)
                            .frame(height: 2)
                    }
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .background(AppTheme.cardBg)
    }

    private var summaryTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let summary = meeting.summary {
                    SectionCard(title: "Resumo Executivo", icon: "text.alignleft", tint: AppTheme.brandIndigo) {
                        Text(summary.executiveSummary)
                            .font(.body)
                            .lineSpacing(3)
                            .textSelection(.enabled)
                    }

                    if !summary.decisions.isEmpty {
                        SectionCard(title: "Decisões", icon: "checkmark.seal.fill", tint: .green) {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(summary.decisions, id: \.self) { item in
                                    Label(item, systemImage: "checkmark.circle.fill")
                                        .foregroundStyle(.primary, .green)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                    }

                    if !summary.observations.isEmpty {
                        SectionCard(title: "Observações e Pontos de Atenção", icon: "exclamationmark.triangle.fill", tint: .orange) {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(summary.observations, id: \.self) { item in
                                    HStack(alignment: .top, spacing: 8) {
                                        Text("•").foregroundStyle(.orange)
                                        Text(item).textSelection(.enabled)
                                    }
                                }
                            }
                        }
                    }
                } else {
                    emptySummaryPlaceholder
                }
            }
            .padding(20)
        }
    }

    // ClickUp-style grouped task list
    private var tasksAndBacklogTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let summary = meeting.summary {
                    let openTasks = summary.tasks.filter { !$0.isCompleted }
                    let doneTasks = summary.tasks.filter { $0.isCompleted }

                    taskGroupCard(label: "EM ABERTO", color: .orange, tasks: openTasks)
                    if !doneTasks.isEmpty {
                        taskGroupCard(label: "CONCLUÍDAS", color: .green, tasks: doneTasks)
                    }

                    if !summary.backlog.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("BACKLOG")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(AppTheme.brandViolet, in: RoundedRectangle(cornerRadius: 5))
                                .foregroundStyle(.white)

                            VStack(spacing: 0) {
                                ForEach(summary.backlog.indices, id: \.self) { idx in
                                    let item = summary.backlog[idx]
                                    HStack(alignment: .top, spacing: 12) {
                                        Text(item.category.uppercased())
                                            .font(.caption2.weight(.bold))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3)
                                            .background(AppTheme.brandViolet.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                                            .foregroundStyle(AppTheme.brandViolet)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.title)
                                                .font(.subheadline.weight(.semibold))
                                                .textSelection(.enabled)
                                            if !item.description.isEmpty {
                                                Text(item.description)
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                                    .textSelection(.enabled)
                                            }
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    if idx < summary.backlog.count - 1 { Divider() }
                                }
                            }
                            .background(AppTheme.cardBg, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
                        }
                    }
                } else {
                    emptySummaryPlaceholder
                }
            }
            .padding(20)
        }
    }

    private func taskGroupCard(label: String, color: Color, tasks: [ActionTask]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(label)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(color, in: RoundedRectangle(cornerRadius: 5))
                    .foregroundStyle(.white)
                Spacer()
                Text("RESPONSÁVEL · PRIORIDADE · PRAZO")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }

            if tasks.isEmpty {
                Text("Nenhuma tarefa neste grupo.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppTheme.cardBg, in: RoundedRectangle(cornerRadius: 10))
            } else {
                VStack(spacing: 0) {
                    ForEach(tasks.indices, id: \.self) { idx in
                        let task = tasks[idx]
                        HStack(spacing: 12) {
                            Button {
                                viewModel.toggleTask(task.id, in: meeting)
                            } label: {
                                Image(systemName: task.isCompleted ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(task.isCompleted ? .green : .secondary)
                                    .font(.body)
                            }
                            .buttonStyle(.plain)

                            Text(task.title)
                                .font(.subheadline)
                                .strikethrough(task.isCompleted)
                                .foregroundStyle(task.isCompleted ? .secondary : .primary)
                                .textSelection(.enabled)

                            Spacer()

                            Text(task.owner)
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            Text(task.priority.uppercased())
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))

                            if !task.dueDate.isEmpty {
                                Text(task.dueDate)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        if idx < tasks.count - 1 { Divider() }
                    }
                }
                .background(AppTheme.cardBg, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
            }
        }
    }

    private var notesTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Meeting Notes")
                    .font(.title2.weight(.bold))
                Spacer()
                if ui.notesDraft != meeting.notes {
                    Button("Salvar Anotações") {
                        viewModel.updateMeetingNotes(ui.notesDraft, for: meeting.id)
                    }
                    .buttonStyle(SolidDarkButtonStyle())
                }
            }
            Text("Essas anotações ficam salvas na reunião e também entram no resumo consolidado do projeto.")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextEditor(text: $ui.notesDraft)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(14)
                .background(AppTheme.cardBg, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius))
                .overlay(RoundedRectangle(cornerRadius: AppTheme.cardRadius).stroke(Color.primary.opacity(0.08), lineWidth: 1))
        }
        .padding(20)
    }

    private var questionsTab: some View {
        ScrollView {
            let visible = meeting.keyQuestions.filter { !$0.isDismissed }
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Perguntas-Chave da Reunião")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if viewModel.isGeneratingQuestions {
                        ProgressView("Gerando perguntas...")
                            .controlSize(.small)
                    } else {
                        Button {
                            Task { await viewModel.generateQuestions(for: meeting) }
                        } label: {
                            Label(visible.isEmpty ? "Gerar Perguntas com IA" : "Gerar Mais Perguntas", systemImage: "sparkles")
                        }
                        .buttonStyle(.bordered)
                        .disabled(!viewModel.settings.hasValidAIConfig || !meeting.hasTranscript)
                    }
                }

                if visible.isEmpty {
                    Text("Nenhuma pergunta-chave registrada nesta reunião.")
                        .foregroundStyle(.secondary)
                        .padding(32)
                        .frame(maxWidth: .infinity)
                        .background(AppTheme.cardBg, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius))
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(visible) { question in
                            QuestionCard(
                                question: question,
                                onPin: { viewModel.togglePinQuestion(question.id, in: meeting) },
                                onDismiss: { viewModel.dismissQuestion(question.id, in: meeting) }
                            )
                        }
                    }
                }
            }
            .padding(20)
        }
    }

    // Print 1 style TRANSCRIPT card
    private var transcriptTab: some View {
        let displayedSegments = ui.showingOriginalTranscript ? meeting.rawOriginalSegments : meeting.segments
        return VStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Text("TRANSCRIÇÃO")
                        .font(.caption.weight(.bold))
                        .tracking(0.8)
                        .foregroundStyle(.secondary)

                    if meeting.hasRefinedTranscript {
                        Picker("", selection: $ui.showingOriginalTranscript) {
                            Text("Revisada").tag(false)
                            Text("Original (sem correção)").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: 270)

                        if ui.showingOriginalTranscript {
                            Button("Restaurar original") {
                                viewModel.restoreOriginalTranscript(meetingID: meeting.id)
                                ui.showingOriginalTranscript = false
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    } else {
                        Text("Original (sem correção)")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(AppTheme.brandIndigo.opacity(0.10), in: Capsule())
                            .foregroundStyle(AppTheme.brandIndigo)
                    }

                    Spacer()
                    if meeting.hasRefinedTranscript {
                        Button {
                            viewModel.copyOriginalTranscript(of: meeting)
                        } label: {
                            Label("Copiar original", systemImage: "doc.on.doc")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    TranscriptCopyMenu(viewModel: viewModel, meeting: meeting)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)

                Divider()

                ScrollView {
                    if displayedSegments.isEmpty {
                        Text("Nenhuma transcrição registrada.")
                            .foregroundStyle(.secondary)
                            .padding(40)
                            .frame(maxWidth: .infinity)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(displayedSegments) { segment in
                                TranscriptRow(segment: segment)
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .background(AppTheme.cardBg, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.08), lineWidth: 1))
            .padding(20)
        }
    }

    private var emptySummaryPlaceholder: some View {
        SectionCard(title: "Resumo ainda não gerado", icon: "sparkles", tint: AppTheme.brandIndigo) {
            Text("Clique em \"Gerar Resumo\" acima para extrair resumo executivo, observações, decisões, tarefas e backlog.")
                .foregroundStyle(.secondary)
        }
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let m = total / 60
        let s = total % 60
        return String(format: "%02d:%02d", m, s)
    }
}
