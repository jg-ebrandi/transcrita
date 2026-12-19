import SwiftUI

@MainActor
private final class ScopeDetailUIState: ObservableObject {
    @Published var selectedTab: ProjectTab = .overview
    @Published var confirmingDelete: Bool = false
}

struct ScopeDetailView: View {
    @ObservedObject var viewModel: MeetingSessionViewModel
    let scope: ScopeDescriptor
    let onCreateProject: () -> Void
    let onImportMedia: () -> Void

    @StateObject private var ui = ScopeDetailUIState()

    private var summary: ProjectSummary? {
        viewModel.store.scopeSummaries[scope.key]
    }

    private var scopeDocuments: [KnowledgeDocument] {
        viewModel.documents(forScope: scope)
    }

    private var scopeMeetings: [Meeting] {
        let pids = Set(scope.projects.map(\.id))
        return viewModel.store.meetings.filter { m in
            if let pid = m.projectID, pids.contains(pid) { return true }
            if let sk = m.scopeKey, !sk.isEmpty {
                if sk == scope.key { return true }
                if scope.key.hasPrefix("consultancy:") {
                    let c = String(scope.key.dropFirst("consultancy:".count))
                    return sk.hasPrefix("client:\(c)|") || sk.hasPrefix("area:\(c)|")
                }
                if scope.key.hasPrefix("client:") {
                    let rest = String(scope.key.dropFirst("client:".count))
                    return sk.hasPrefix("area:\(rest)|")
                }
            }
            return false
        }
    }

    private var totalMeetingsCount: Int {
        scopeMeetings.count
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
                        projectsGridCard

                        if let summary {
                            scopeSummaryContent(summary)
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
                    documents: scopeDocuments,
                    targetProjectID: nil,
                    targetScopeKey: scope.key
                )
                .background(AppTheme.canvasBg)
            case .chat:
                NotebookChatView(
                    viewModel: viewModel,
                    scopeKey: scope.key,
                    scopeName: scope.title,
                    scopeKind: scope.kind,
                    meetings: scopeMeetings,
                    projects: scope.projects,
                    documents: scopeDocuments
                )
                .background(AppTheme.canvasBg)
            }
        }
        .background(AppTheme.canvasBg)
        .alert("Excluir \"\(scope.title)\"?", isPresented: $ui.confirmingDelete) {
            if scope.projects.isEmpty && scopeMeetings.isEmpty {
                Button("Excluir", role: .destructive) {
                    viewModel.deleteScope(scope, deleteAllContents: true)
                }
            } else {
                Button("Remover só a pasta (manter projetos e reuniões)") {
                    viewModel.deleteScope(scope, deleteAllContents: false)
                }
                Button("Excluir tudo (projetos e reuniões)", role: .destructive) {
                    viewModel.deleteScope(scope, deleteAllContents: true)
                }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("\(scope.projects.count) projeto(s) e \(scopeMeetings.count) reunião(ões) vinculados.")
        }
    }

    private var tabStrip: some View {
        HStack(spacing: 22) {
            tabButton(.overview, label: "Visão Geral", icon: "list.bullet.rectangle")
            tabButton(.documents, label: "Documentos (\(scopeDocuments.count))", icon: "doc.text")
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
                    Text(scope.kind.uppercased())
                        .font(.caption2.weight(.bold))
                        .tracking(0.8)
                        .foregroundStyle(.indigo)
                    Text(scope.title)
                        .font(.system(size: 24, weight: .bold))
                    Text(scope.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    onCreateProject()
                } label: {
                    Label("Novo Projeto aqui", systemImage: "folder.badge.plus")
                }
                .buttonStyle(.bordered)

                Button {
                    viewModel.exportScopeZip(scope)
                } label: {
                    Label("Exportar ZIP", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .help("Exportar tudo desta pasta em um arquivo .zip para enviar")

                Button(role: .destructive) {
                    ui.confirmingDelete = true
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.bordered)
                .tint(AppTheme.recordRed)
                .help("Excluir \(scope.title)")
            }

            // Action bar for recording/importing meetings directly in this umbrella (e.g. Dailys)
            HStack(spacing: 10) {
                Button {
                    Task { await viewModel.startNewMeeting(inScopeKey: scope.key) }
                } label: {
                    Label("Nova Reunião em \(scope.title)", systemImage: "record.circle.fill")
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
                    Task { await viewModel.generateScopeSummary(for: scope) }
                } label: {
                    if viewModel.isGeneratingProjectSummary {
                        ProgressView().controlSize(.small)
                    } else {
                        Label(
                            summary == nil ? "Gerar Resumo Consolidado" : "Atualizar Resumo",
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
        let delivered = scope.projects.filter { $0.status == .delivered }.count
        let active = scope.projects.filter { $0.status == .development }.count
        let blocked = scope.projects.filter { $0.status == .blocked }.count

        return HStack(spacing: 12) {
            StatPillCard(title: "Projetos", value: "\(scope.projects.count)", icon: "folder.fill", tint: AppTheme.brandIndigo)
            StatPillCard(title: "Reuniões", value: "\(totalMeetingsCount)", icon: "waveform", tint: AppTheme.brandViolet)
            StatPillCard(title: "Em Desenv.", value: "\(active)", icon: "hammer.fill", tint: AppTheme.softTeal)
            StatPillCard(title: "Entregues", value: "\(delivered)", icon: "checkmark.seal.fill", tint: AppTheme.softSage)
            if blocked > 0 {
                StatPillCard(title: "Bloqueados", value: "\(blocked)", icon: "hand.raised.fill", tint: AppTheme.recordRed)
            }
        }
    }

    private var projectsGridCard: some View {
        SectionCard(title: "Projetos em \(scope.title)", icon: "folder.fill", tint: AppTheme.brandIndigo) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], spacing: 10) {
                ForEach(scope.projects) { project in
                    Button {
                        viewModel.sidebarSelection = .project(project.id)
                        viewModel.selectedMeetingID = nil
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(project.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if !project.area.isEmpty {
                                Text(project.area)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            HStack {
                                ProjectStatusBadge(status: project.status)
                                Spacer()
                                Text("\(viewModel.store.meetings(inProject: project.id).count) reun.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func scopeSummaryContent(_ summary: ProjectSummary) -> some View {
        SectionCard(title: "Resumo Executivo (\(scope.kind))", icon: "doc.richtext", tint: .indigo) {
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
            bulletCard(title: "Entregas e Avanços", icon: "chart.line.uptrend.xyaxis", items: summary.progress, tint: .green)
        }
        if !summary.decisions.isEmpty {
            bulletCard(title: "Decisões", icon: "checkmark.seal", items: summary.decisions, tint: .blue)
        }
        if !summary.risks.isEmpty {
            bulletCard(title: "Riscos e Bloqueios", icon: "exclamationmark.triangle", items: summary.risks, tint: .orange)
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
        SectionCard(title: "Resumo Consolidado — \(scope.title)", icon: "sparkles", tint: .purple) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Consolide todos os projetos, áreas e reuniões de \"\(scope.title)\" em uma única visão executiva.")
                    .foregroundStyle(.secondary)
                Button {
                    Task { await viewModel.generateScopeSummary(for: scope) }
                } label: {
                    Label("Gerar Resumo Consolidado", systemImage: "sparkles")
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isGeneratingProjectSummary || !viewModel.settings.hasValidAIConfig)
            }
        }
    }
}
