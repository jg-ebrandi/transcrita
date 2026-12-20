import SwiftUI

enum ProjectTab: String, CaseIterable, Identifiable {
    case overview = "Visão Geral"
    case documents = "Documentos"
    case chat = "Chat NotebookLM"

    var id: String { rawValue }
}

@MainActor
private final class ProjectDetailUIState: ObservableObject {
    @Published var selectedTab: ProjectTab = .overview
    @Published var showingEditor: Bool = false
    @Published var notesDraft: String = ""
    @Published var loadedProjectID: UUID?
    @Published var confirmingDelete: Bool = false
}

struct ProjectDetailView: View {
    @ObservedObject var viewModel: MeetingSessionViewModel
    let project: Project
    let onImportMedia: () -> Void

    @StateObject private var ui = ProjectDetailUIState()

    private var projectMeetings: [Meeting] {
        viewModel.store.meetings(inProject: project.id)
    }

    private var projectDocuments: [KnowledgeDocument] {
        viewModel.documents(forProject: project.id)
    }

    private var openTasksCount: Int {
        project.summary?.openTasks.filter { !$0.isCompleted }.count ?? 0
    }

    private var backlogCount: Int {
        project.summary?.backlog.count ?? 0
    }

    var body: some View {
        VStack(spacing: 0) {
            heroHeader
            Divider()
            tabStrip
            Divider()

            switch ui.selectedTab {
            case .overview:
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        statsRow
                        tagsAndNotesSection

                        if let summary = project.summary {
                            projectSummaryContent(summary)
                        } else {
                            emptySummaryCard
                        }
                    }
                    .padding(22)
                }
                .background(AppTheme.canvasBg)
            case .documents:
                NotebookDocumentsView(
                    viewModel: viewModel,
                    documents: projectDocuments,
                    targetProjectID: project.id,
                    targetScopeKey: nil
                )
                .background(AppTheme.canvasBg)
            case .chat:
                NotebookChatView(
                    viewModel: viewModel,
                    scopeKey: "proj:\(project.id.uuidString)",
                    scopeName: project.name,
                    scopeKind: "Projeto",
                    meetings: projectMeetings,
                    projects: [project],
                    documents: projectDocuments
                )
                .background(AppTheme.canvasBg)
            }
        }
        .background(AppTheme.canvasBg)
        .sheet(isPresented: $ui.showingEditor) {
            ProjectEditorSheet(viewModel: viewModel, existingProject: project)
        }
        .alert("Excluir projeto \"\(project.name)\"?", isPresented: $ui.confirmingDelete) {
            if projectMeetings.isEmpty {
                Button("Excluir Projeto", role: .destructive) {
                    viewModel.deleteProject(project, deleteMeetings: true)
                }
            } else {
                Button("Excluir só a pasta (manter reuniões)") {
                    viewModel.deleteProject(project, deleteMeetings: false)
                }
                Button("Excluir pasta e reuniões", role: .destructive) {
                    viewModel.deleteProject(project, deleteMeetings: true)
                }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            if projectMeetings.isEmpty {
                Text("Esta ação removerá o projeto permanentemente.")
            } else {
                Text("O projeto \"\(project.name)\" possui \(projectMeetings.count) reunião(ões) vinculada(s).")
            }
        }
        .onAppear { syncNotes() }
        .onChange(of: project.id) { _, _ in syncNotes() }
    }

    private func syncNotes() {
        ui.loadedProjectID = project.id
        ui.notesDraft = project.notes
    }

    private var tabStrip: some View {
        HStack(spacing: 22) {
            tabButton(.overview, label: "Visão Geral", icon: "list.bullet.rectangle")
            tabButton(.documents, label: "Documentos (\(projectDocuments.count))", icon: "doc.text")
            tabButton(.chat, label: "Ask AI · Notebook", icon: "sparkles")
            Spacer()
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .background(AppTheme.cardBg)
    }

    private func tabButton(_ tab: ProjectTab, label: String, icon: String) -> some View {
        let active = ui.selectedTab == tab
        return Button {
            ui.selectedTab = tab
        } label: {
            VStack(spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.caption)
                    Text(label)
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

    private var heroHeader: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    if !project.breadcrumb.isEmpty {
                        Text(project.breadcrumb.uppercased())
                            .font(.caption2.weight(.bold))
                            .tracking(0.8)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 10) {
                        Text(project.name)
                            .font(.system(size: 24, weight: .bold))

                        Menu {
                            ForEach(ProjectStatus.allCases) { status in
                                Button {
                                    var updated = project
                                    updated.status = status
                                    viewModel.updateProject(updated)
                                } label: {
                                    Label(status.rawValue, systemImage: status.icon)
                                }
                            }
                        } label: {
                            ProjectStatusBadge(status: project.status)
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                }

                Spacer()

                HStack(spacing: 8) {
                    Button {
                        ui.showingEditor = true
                    } label: {
                        Label("Editar", systemImage: "pencil")
                    }
                    .buttonStyle(.bordered)

                    Menu {
                        Button("Exportar Tudo em ZIP (.zip)...") {
                            viewModel.exportProjectZip(project)
                        }
                        Button("Exportar Pacote Importável (.transcrita)...") {
                            viewModel.exportProjectPackage(project)
                        }
                        Divider()
                        Button("Copiar Texto Formatado") { viewModel.copyProjectMarkdown(project) }
                        Button("Salvar Arquivo de Texto (.md)") { viewModel.exportProjectMarkdown(project) }
                    } label: {
                        Label("Exportar", systemImage: "square.and.arrow.up")
                    }
                    .menuStyle(.borderedButton)
                    .fixedSize()

                    Button(role: .destructive) {
                        ui.confirmingDelete = true
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                    .help("Excluir projeto")
                }
            }

            // Primary action bar
            HStack(spacing: 10) {
                Button {
                    Task { await viewModel.startNewMeeting(inProject: project.id) }
                } label: {
                    Label("Nova Reunião", systemImage: "record.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.recordRed)
                .disabled(viewModel.sessionState != .idle)

                Button {
                    onImportMedia()
                } label: {
                    Label("Importar Vídeo / Texto", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.sessionState != .idle)

                Spacer()

                Button {
                    Task { await viewModel.generateProjectSummary(for: project) }
                } label: {
                    if viewModel.isGeneratingProjectSummary {
                        ProgressView().controlSize(.small)
                    } else {
                        Label(
                            project.summary == nil ? "Gerar Resumo Total" : "Atualizar Resumo Total",
                            systemImage: "sparkles"
                        )
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isGeneratingProjectSummary || !viewModel.settings.hasValidAIConfig)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
        .background(AppTheme.cardBg)
    }

    private var statsRow: some View {
        HStack(spacing: 12) {
            StatPillCard(
                title: "Reuniões / Fontes",
                value: "\(projectMeetings.count)",
                icon: "waveform.path.ecg",
                tint: AppTheme.brandIndigo
            )
            StatPillCard(
                title: "Tarefas em Aberto",
                value: "\(openTasksCount)",
                icon: "checklist",
                tint: AppTheme.softAmber
            )
            StatPillCard(
                title: "Itens de Backlog",
                value: "\(backlogCount)",
                icon: "tray.full.fill",
                tint: AppTheme.brandViolet
            )
        }
    }

    private var tagsAndNotesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !project.userIntent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                SectionCard(title: "Seu intuito / papel neste projeto", icon: "person.text.rectangle", tint: AppTheme.brandIndigo) {
                    Text(project.userIntent)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            TagChipsView(
                tags: project.tags,
                suggestions: viewModel.store.allTags,
                onAdd: { tag in
                    var updated = project
                    if !updated.tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
                        updated.tags.append(tag)
                        viewModel.updateProject(updated)
                    }
                },
                onRemove: { tag in
                    var updated = project
                    updated.tags.removeAll { $0 == tag }
                    viewModel.updateProject(updated)
                }
            )

            SectionCard(title: "Anotações do Projeto", icon: "note.text", tint: .indigo) {
                VStack(alignment: .trailing, spacing: 8) {
                    TextEditor(text: $ui.notesDraft)
                        .font(.body)
                        .frame(minHeight: 88, maxHeight: 160)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
                    HStack {
                        Text("Suas anotações também entram no resumo total do projeto.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if ui.notesDraft != project.notes {
                            Button("Salvar Anotações") {
                                var updated = project
                                updated.notes = ui.notesDraft
                                viewModel.updateProject(updated)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func projectSummaryContent(_ summary: ProjectSummary) -> some View {
        SectionCard(title: "Resumo Executivo do Projeto", icon: "doc.richtext", tint: .indigo) {
            VStack(alignment: .leading, spacing: 8) {
                Text(summary.executiveSummary)
                    .font(.body)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                Text("Consolidado de \(summary.meetingCount) reuniões em \(summary.generatedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }

        if !summary.currentSituation.isEmpty {
            SectionCard(title: "Situação Atual", icon: "location.fill", tint: .blue) {
                Text(summary.currentSituation)
                    .font(.body)
                    .lineSpacing(3)
                    .textSelection(.enabled)
            }
        }

        if !summary.progress.isEmpty {
            bulletCard(title: "Avanços", icon: "chart.line.uptrend.xyaxis", items: summary.progress, tint: .green)
        }

        if !summary.decisions.isEmpty {
            bulletCard(title: "Decisões", icon: "checkmark.seal", items: summary.decisions, tint: .blue)
        }

        if !summary.risks.isEmpty {
            bulletCard(title: "Riscos e Bloqueios", icon: "exclamationmark.triangle", items: summary.risks, tint: .orange)
        }

        if !summary.openTasks.isEmpty {
            SectionCard(title: "Tarefas em Aberto (\(summary.openTasks.count))", icon: "checklist", tint: .orange) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(summary.openTasks) { task in
                        HStack(alignment: .top, spacing: 10) {
                            Button {
                                viewModel.toggleProjectTask(task.id, in: project)
                            } label: {
                                Image(systemName: task.isCompleted ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(task.isCompleted ? .green : .secondary)
                                    .font(.title3)
                            }
                            .buttonStyle(.plain)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(task.title)
                                    .strikethrough(task.isCompleted)
                                    .foregroundStyle(task.isCompleted ? .secondary : .primary)
                                    .textSelection(.enabled)
                                HStack(spacing: 10) {
                                    Label(task.owner, systemImage: "person")
                                    Text("Prioridade: \(task.priority)")
                                    if !task.dueDate.isEmpty {
                                        Label(task.dueDate, systemImage: "calendar")
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }

        if !summary.backlog.isEmpty {
            SectionCard(title: "Backlog do Projeto (\(summary.backlog.count))", icon: "tray.full", tint: .purple) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(summary.backlog) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(item.category)
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                                Text(item.title)
                                    .font(.headline)
                            }
                            if !item.description.isEmpty {
                                Text(item.description)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }

        if !summary.nextSteps.isEmpty {
            bulletCard(title: "Próximos Passos", icon: "arrow.right.circle", items: summary.nextSteps, tint: .purple)
        }

        if !summary.timeline.isEmpty {
            bulletCard(title: "Linha do Tempo", icon: "clock.arrow.circlepath", items: summary.timeline, tint: .secondary)
        }
    }

    private func bulletCard(title: String, icon: String, items: [String], tint: Color) -> some View {
        SectionCard(title: title, icon: icon, tint: tint) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(items, id: \.self) { item in
                    HStack(alignment: .top, spacing: 8) {
                        Text("•").foregroundStyle(tint)
                        Text(item).textSelection(.enabled)
                    }
                }
            }
        }
    }

    private var emptySummaryCard: some View {
        SectionCard(title: "Resumo Total do Projeto", icon: "sparkles", tint: .purple) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Gere uma visão consolidada considerando todas as reuniões, transcrições e anotações deste projeto.")
                    .foregroundStyle(.secondary)
                Button {
                    Task { await viewModel.generateProjectSummary(for: project) }
                } label: {
                    Label("Gerar Resumo Total Agora", systemImage: "sparkles")
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isGeneratingProjectSummary || !viewModel.settings.hasValidAIConfig)
            }
        }
    }
}
