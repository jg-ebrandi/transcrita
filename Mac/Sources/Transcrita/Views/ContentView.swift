import SwiftUI

@MainActor
private final class ContentUIState: ObservableObject {
    @Published var showingSettings: Bool = false
    @Published var showingNewProject: Bool = false
    @Published var editingProject: Project?
    @Published var showingImport: Bool = false
    @Published var projectPendingDelete: Project?
    @Published var scopePendingDelete: ScopeDescriptor?
    @Published var meetingPendingDelete: Meeting?
    @Published var isSelectionMode: Bool = false
    @Published var bulkSelectedIDs: Set<UUID> = []
    @Published var confirmingBulkDelete: Bool = false
}

struct ContentView: View {
    @ObservedObject var viewModel: MeetingSessionViewModel
    @StateObject private var ui = ContentUIState()

    var body: some View {
        HSplitView {
            sidebar
            meetingsColumn
            detailArea
                .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
        }
        .sheet(isPresented: $ui.showingSettings) {
            SettingsView(settings: viewModel.settings, store: viewModel.store)
        }
        .sheet(isPresented: $ui.showingNewProject) {
            ProjectEditorSheet(viewModel: viewModel, existingProject: nil)
        }
        .sheet(item: $ui.editingProject) { project in
            ProjectEditorSheet(viewModel: viewModel, existingProject: project)
        }
        .sheet(isPresented: $ui.showingImport) {
            let defaultPID: UUID? = {
                if case .project(let pid) = viewModel.sidebarSelection { return pid }
                return nil
            }()
            ImportMediaSheet(
                viewModel: viewModel,
                defaultProjectID: defaultPID,
                defaultScopeKey: viewModel.selectedScope?.key
            )
        }
        .alert(
            "Excluir pasta?",
            isPresented: Binding(
                get: { ui.scopePendingDelete != nil },
                set: { if !$0 { ui.scopePendingDelete = nil } }
            ),
            presenting: ui.scopePendingDelete
        ) { scope in
            if scope.projects.isEmpty {
                Button("Excluir", role: .destructive) {
                    viewModel.deleteScope(scope, deleteAllContents: true)
                    ui.scopePendingDelete = nil
                }
            } else {
                Button("Remover só a pasta (manter projetos e reuniões)") {
                    viewModel.deleteScope(scope, deleteAllContents: false)
                    ui.scopePendingDelete = nil
                }
                Button("Excluir tudo (projetos e reuniões)", role: .destructive) {
                    viewModel.deleteScope(scope, deleteAllContents: true)
                    ui.scopePendingDelete = nil
                }
            }
            Button("Cancelar", role: .cancel) {
                ui.scopePendingDelete = nil
            }
        } message: { scope in
            Text("\"\(scope.title)\" possui \(scope.projects.count) projeto(s).")
        }
        .alert(
            "Excluir projeto?",
            isPresented: Binding(
                get: { ui.projectPendingDelete != nil },
                set: { if !$0 { ui.projectPendingDelete = nil } }
            ),
            presenting: ui.projectPendingDelete
        ) { project in
            let count = viewModel.store.meetings(inProject: project.id).count
            if count == 0 {
                Button("Excluir Projeto", role: .destructive) {
                    viewModel.deleteProject(project, deleteMeetings: true)
                    ui.projectPendingDelete = nil
                }
            } else {
                Button("Excluir só a pasta (manter reuniões)") {
                    viewModel.deleteProject(project, deleteMeetings: false)
                    ui.projectPendingDelete = nil
                }
                Button("Excluir pasta e reuniões", role: .destructive) {
                    viewModel.deleteProject(project, deleteMeetings: true)
                    ui.projectPendingDelete = nil
                }
            }
            Button("Cancelar", role: .cancel) {
                ui.projectPendingDelete = nil
            }
        } message: { project in
            let count = viewModel.store.meetings(inProject: project.id).count
            Text(count == 0
                 ? "O projeto \"\(project.name)\" será removido permanentemente."
                 : "O projeto \"\(project.name)\" possui \(count) reunião(ões) vinculada(s).")
        }
        .confirmationDialog(
            "Excluir reunião?",
            isPresented: Binding(
                get: { ui.meetingPendingDelete != nil },
                set: { if !$0 { ui.meetingPendingDelete = nil } }
            ),
            presenting: ui.meetingPendingDelete
        ) { meeting in
            Button("Excluir Reunião", role: .destructive) {
                viewModel.deleteMeeting(meeting)
                ui.meetingPendingDelete = nil
            }
            Button("Cancelar", role: .cancel) {
                ui.meetingPendingDelete = nil
            }
        } message: { meeting in
            Text("A transcrição e o resumo de \"\(meeting.title)\" serão removidos permanentemente.")
        }
        .confirmationDialog(
            "Excluir \(ui.bulkSelectedIDs.count) reunião(ões)?",
            isPresented: $ui.confirmingBulkDelete
        ) {
            Button("Excluir \(ui.bulkSelectedIDs.count) Reunião(ões)", role: .destructive) {
                viewModel.deleteMeetings(ui.bulkSelectedIDs)
                ui.bulkSelectedIDs.removeAll()
                ui.isSelectionMode = false
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("As transcrições, resumos e anotações selecionadas serão removidos permanentemente.")
        }
        .alert("Aviso", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            if viewModel.errorMessage?.contains("Ajustes do Sistema") == true {
                Button("Abrir Ajustes do Sistema") {
                    AudioCaptureService.openScreenRecordingSettings()
                    viewModel.errorMessage = nil
                }
            }
            Button("OK", role: .cancel) {
                viewModel.errorMessage = nil
            }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }

    // MARK: - Column 1: Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            // Brand header on top + action buttons below
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9)
                            .fill(AppTheme.brandGradient)
                            .frame(width: 28, height: 28)
                        Image(systemName: "waveform.and.mic")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    Text("Transcrita")
                        .font(.headline.weight(.bold))
                        .lineLimit(1)
                    Spacer()
                }

                HStack(spacing: 6) {
                    Button {
                        ui.showingNewProject = true
                    } label: {
                        Label("Novo", systemImage: "folder.badge.plus")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Novo Projeto")

                    Button {
                        viewModel.importProjectPackage()
                    } label: {
                        Label("Importar", systemImage: "square.and.arrow.down")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Importar Projeto (.transcrita ou .zip)")

                    Spacer()

                    Button {
                        ui.showingSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Configurações")
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 78)

            Divider()

            List(selection: $viewModel.sidebarSelection) {
                Section("Biblioteca") {
                    Label {
                        HStack {
                            Text("Todas as Reuniões")
                            Spacer()
                            Text("\(viewModel.store.meetings.count)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "tray.2.fill")
                            .foregroundStyle(.indigo)
                    }
                    .tag(SidebarSelection.all)

                    Label {
                        HStack {
                            Text("Sem Projeto")
                            Spacer()
                            Text("\(viewModel.store.meetings(inProject: nil).count)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "tray.fill")
                            .foregroundStyle(.secondary)
                    }
                    .tag(SidebarSelection.unfiled)
                }

                let tree = buildHierarchy()
                if !tree.isEmpty {
                    Section("Espaços & Projetos") {
                        ForEach(tree, id: \.consultancy) { consNode in
                            if !consNode.consultancy.isEmpty {
                                HStack(spacing: 8) {
                                    SpaceLetterBadge(text: consNode.consultancy, color: AppTheme.brandIndigo, size: 18)
                                    Text(consNode.consultancy)
                                        .font(.subheadline.weight(.bold))
                                    Spacer()
                                }
                                .tag(SidebarSelection.consultancy(consNode.consultancy))
                                .contextMenu { consultancyContextMenu(consNode.consultancy) }
                            }

                            ForEach(consNode.clients, id: \.client) { clientNode in
                                if !clientNode.client.isEmpty {
                                    HStack(spacing: 8) {
                                        SpaceLetterBadge(text: clientNode.client, color: AppTheme.brandViolet, size: 17)
                                        Text(clientNode.client)
                                            .font(.subheadline.weight(.semibold))
                                        Spacer()
                                    }
                                    .padding(.leading, consNode.consultancy.isEmpty ? 0 : 10)
                                    .tag(SidebarSelection.client(consultancy: consNode.consultancy, client: clientNode.client))
                                    .contextMenu { clientContextMenu(consultancy: consNode.consultancy, client: clientNode.client) }
                                }

                                ForEach(clientNode.directProjects) { project in
                                    projectRow(project)
                                        .padding(.leading, (consNode.consultancy.isEmpty ? 0 : 10) + (clientNode.client.isEmpty ? 0 : 12))
                                        .tag(SidebarSelection.project(project.id))
                                        .contextMenu { projectContextMenu(project) }
                                }

                                ForEach(clientNode.areas, id: \.area) { areaNode in
                                    HStack(spacing: 7) {
                                        SpaceLetterBadge(text: areaNode.area, color: AppTheme.softTeal, size: 16)
                                        Text(areaNode.area)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                    }
                                    .padding(.leading, (consNode.consultancy.isEmpty ? 0 : 10) + (clientNode.client.isEmpty ? 0 : 12))
                                    .tag(SidebarSelection.area(consultancy: consNode.consultancy, client: clientNode.client, area: areaNode.area))
                                    .contextMenu { areaContextMenu(consultancy: consNode.consultancy, client: clientNode.client, area: areaNode.area) }

                                    ForEach(areaNode.projects) { project in
                                        projectRow(project)
                                            .padding(.leading, (consNode.consultancy.isEmpty ? 0 : 10) + (clientNode.client.isEmpty ? 0 : 12) + 12)
                                            .tag(SidebarSelection.project(project.id))
                                            .contextMenu { projectContextMenu(project) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .onChange(of: viewModel.sidebarSelection) { _, newSelection in
                switch newSelection {
                case .project, .consultancy, .client, .area:
                    viewModel.selectedMeetingID = nil
                case .all, .unfiled:
                    if let current = viewModel.selectedMeetingID,
                       !viewModel.filteredMeetings.contains(where: { $0.id == current }) {
                        viewModel.selectedMeetingID = viewModel.filteredMeetings.first?.id
                    } else if viewModel.selectedMeetingID == nil {
                        viewModel.selectedMeetingID = viewModel.filteredMeetings.first?.id
                    }
                }
            }
        }
        .frame(minWidth: 220, idealWidth: 250, maxWidth: 310, maxHeight: .infinity)
        .background(AppTheme.subtleSurface)
    }

    @ViewBuilder
    private func consultancyContextMenu(_ consultancy: String) -> some View {
        Button(role: .destructive) {
            let projects = viewModel.store.projects.filter { $0.consultancy == consultancy }
            ui.scopePendingDelete = ScopeDescriptor(
                key: "consultancy:\(consultancy)",
                kind: "Consultoria",
                title: consultancy,
                subtitle: "\(projects.count) projeto(s)",
                projects: projects
            )
        } label: {
            Label("Excluir Consultoria...", systemImage: "trash")
        }
    }

    @ViewBuilder
    private func clientContextMenu(consultancy: String, client: String) -> some View {
        Button(role: .destructive) {
            let projects = viewModel.store.projects.filter {
                $0.consultancy == consultancy && $0.client == client
            }
            ui.scopePendingDelete = ScopeDescriptor(
                key: "client:\(consultancy)|\(client)",
                kind: "Cliente",
                title: client,
                subtitle: "\(projects.count) projeto(s)",
                projects: projects
            )
        } label: {
            Label("Excluir Cliente...", systemImage: "trash")
        }
    }

    @ViewBuilder
    private func areaContextMenu(consultancy: String, client: String, area: String) -> some View {
        Button(role: .destructive) {
            let projects = viewModel.store.projects.filter {
                $0.consultancy == consultancy && $0.client == client && $0.area == area
            }
            ui.scopePendingDelete = ScopeDescriptor(
                key: "area:\(consultancy)|\(client)|\(area)",
                kind: "Área / Demanda",
                title: area,
                subtitle: "\(projects.count) projeto(s)",
                projects: projects
            )
        } label: {
            Label("Excluir Área...", systemImage: "trash")
        }
    }

    @ViewBuilder
    private func projectContextMenu(_ project: Project) -> some View {
        Button("Abrir Visão do Projeto") {
            viewModel.sidebarSelection = .project(project.id)
            viewModel.selectedMeetingID = nil
        }
        Button("Editar Projeto...") {
            ui.editingProject = project
        }
        Divider()
        Button("Excluir Pasta...", role: .destructive) {
            ui.projectPendingDelete = project
        }
    }

    private func projectRow(_ project: Project) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(project.status.color)
                .frame(width: 8, height: 8)

            Text(project.name)
                .font(.body.weight(.medium))
                .lineLimit(1)

            Spacer()

            Text("\(viewModel.store.meetings(inProject: project.id).count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private struct AreaNode {
        let area: String
        let projects: [Project]
    }
    private struct ClientNode {
        let client: String
        let directProjects: [Project]
        let areas: [AreaNode]
    }
    private struct ConsultancyNode {
        let consultancy: String
        let clients: [ClientNode]
    }

    private func buildHierarchy() -> [ConsultancyNode] {
        let byCons = Dictionary(grouping: viewModel.store.projects) { $0.consultancy }
        let consKeys = byCons.keys.sorted { a, b in
            if a.isEmpty { return false }
            if b.isEmpty { return true }
            return a.localizedCaseInsensitiveCompare(b) == .orderedAscending
        }

        return consKeys.map { cons in
            let consProjects = byCons[cons] ?? []
            let byClient = Dictionary(grouping: consProjects) { $0.client }
            let clientKeys = byClient.keys.sorted { a, b in
                if a.isEmpty { return false }
                if b.isEmpty { return true }
                return a.localizedCaseInsensitiveCompare(b) == .orderedAscending
            }

            let clientNodes: [ClientNode] = clientKeys.map { cl in
                let clProjects = byClient[cl] ?? []
                let direct = clProjects.filter { $0.area.isEmpty }
                let withArea = clProjects.filter { !$0.area.isEmpty }
                let byArea = Dictionary(grouping: withArea) { $0.area }
                let areaNodes = byArea.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
                    .map { AreaNode(area: $0, projects: byArea[$0] ?? []) }
                return ClientNode(client: cl, directProjects: direct, areas: areaNodes)
            }

            return ConsultancyNode(consultancy: cons, clients: clientNodes)
        }
    }

    // MARK: - Column 2: Meetings List

    private var meetingsColumnTitle: String {
        switch viewModel.sidebarSelection {
        case .all: return "Todas as Reuniões"
        case .unfiled: return "Sem Projeto"
        case .consultancy(let c): return c
        case .client(_, let cl): return cl
        case .area(_, _, let ar): return ar
        case .project(let pid): return viewModel.store.project(pid)?.name ?? "Projeto"
        }
    }

    private var meetingsColumn: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(meetingsColumnTitle)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer()
                    Button {
                        ui.showingImport = true
                    } label: {
                        Image(systemName: "square.and.arrow.down")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(viewModel.sessionState != .idle)
                    .help("Importar vídeo ou transcrição")

                    Button {
                        Task { await viewModel.startNewMeeting() }
                    } label: {
                        Label("Gravar", systemImage: "record.circle.fill")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppTheme.recordRed)
                    .controlSize(.small)
                    .disabled(viewModel.sessionState != .idle)
                    .help("Iniciar nova gravação e transcrição")
                }

                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                        TextField("Buscar reuniões...", text: $viewModel.searchText)
                            .textFieldStyle(.plain)
                        if !viewModel.searchText.isEmpty {
                            Button {
                                viewModel.searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                                    .font(.caption)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))

                    Menu {
                        Button("Todas as tags") { viewModel.selectedTagFilter = nil }
                        if !viewModel.store.allTags.isEmpty {
                            Divider()
                            ForEach(viewModel.store.allTags, id: \.self) { tag in
                                Button {
                                    viewModel.selectedTagFilter = tag
                                } label: {
                                    if viewModel.selectedTagFilter == tag {
                                        Label("#\(tag)", systemImage: "checkmark")
                                    } else {
                                        Text("#\(tag)")
                                    }
                                }
                            }
                        }
                    } label: {
                        Image(systemName: viewModel.selectedTagFilter == nil ? "tag" : "tag.fill")
                            .foregroundStyle(viewModel.selectedTagFilter == nil ? Color.secondary : AppTheme.brandIndigo)
                            .padding(6)
                            .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Filtrar por tag")

                    Button {
                        ui.isSelectionMode.toggle()
                        if !ui.isSelectionMode {
                            ui.bulkSelectedIDs.removeAll()
                        }
                    } label: {
                        Text(ui.isSelectionMode ? "Cancelar" : "Selecionar")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(viewModel.filteredMeetings.isEmpty)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 78)

            if ui.isSelectionMode {
                let visibleIDs = Set(viewModel.filteredMeetings.map(\.id))
                let allSelected = !visibleIDs.isEmpty && visibleIDs.isSubset(of: ui.bulkSelectedIDs)

                HStack(spacing: 8) {
                    Button {
                        if allSelected {
                            ui.bulkSelectedIDs.subtract(visibleIDs)
                        } else {
                            ui.bulkSelectedIDs.formUnion(visibleIDs)
                        }
                    } label: {
                        Label(
                            allSelected ? "Desmarcar Todas" : "Selecionar Todas",
                            systemImage: allSelected ? "checkmark.circle.fill" : "checkmark.circle"
                        )
                        .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)

                    Spacer()

                    Text("\(ui.bulkSelectedIDs.count) selecionada(s)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }

            if let project = viewModel.selectedProject {
                Button {
                    viewModel.selectedMeetingID = nil
                } label: {
                    HStack {
                        Image(systemName: "folder.fill")
                            .foregroundStyle(project.status.color)
                        Text("Visão e Resumo do Projeto")
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(project.status.color.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(project.status.color.opacity(0.22), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            } else if let scope = viewModel.selectedScope {
                Button {
                    viewModel.selectedMeetingID = nil
                } label: {
                    HStack {
                        Image(systemName: "square.stack.3d.up.fill")
                            .foregroundStyle(.indigo)
                        Text("Resumo: \(scope.title)")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color.indigo.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.indigo.opacity(0.22), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            }

            if let tag = viewModel.selectedTagFilter {
                HStack {
                    Text("Filtro: #\(tag)")
                        .font(.caption.weight(.medium))
                    Spacer()
                    Button("Limpar") { viewModel.selectedTagFilter = nil }
                        .font(.caption)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 6)
            }

            Divider()

            if viewModel.filteredMeetings.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "waveform.badge.plus")
                        .font(.title)
                        .foregroundStyle(.secondary)
                    Text("Nenhuma reunião aqui")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                    Button {
                        Task { await viewModel.startNewMeeting() }
                    } label: {
                        Label("Nova Reunião", systemImage: "record.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppTheme.recordRed)
                    .controlSize(.small)
                    .disabled(viewModel.sessionState != .idle)

                    Button {
                        ui.showingImport = true
                    } label: {
                        Label("Importar Vídeo/Texto", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(viewModel.sessionState != .idle)
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if ui.isSelectionMode {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(viewModel.filteredMeetings) { meeting in
                            let isChecked = ui.bulkSelectedIDs.contains(meeting.id)
                            Button {
                                if isChecked {
                                    ui.bulkSelectedIDs.remove(meeting.id)
                                } else {
                                    ui.bulkSelectedIDs.insert(meeting.id)
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(isChecked ? Color.accentColor : .secondary)
                                        .font(.title3)

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(meeting.title)
                                            .font(.body.weight(.medium))
                                            .lineLimit(1)
                                        HStack(spacing: 6) {
                                            Text(meeting.startedAt, format: .dateTime.day().month().hour().minute())
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                            MeetingKindBadge(kind: meeting.kind)
                                        }
                                    }
                                    Spacer()
                                }
                                .padding(10)
                                .background(
                                    RoundedRectangle(cornerRadius: 10)
                                        .fill(isChecked ? Color.accentColor.opacity(0.1) : Color(nsColor: .controlBackgroundColor))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(isChecked ? Color.accentColor.opacity(0.4) : Color.primary.opacity(0.06), lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(10)
                }

                if !ui.bulkSelectedIDs.isEmpty {
                    Divider()
                    HStack(spacing: 8) {
                        Menu {
                            Button("Sem Projeto") {
                                viewModel.moveMeetings(ui.bulkSelectedIDs, to: nil, scopeKey: nil)
                                ui.bulkSelectedIDs.removeAll()
                                ui.isSelectionMode = false
                            }
                            let folders = viewModel.store.allFolderTargets
                            if !folders.isEmpty {
                                Divider()
                                ForEach(folders) { target in
                                    Button(target.label) {
                                        viewModel.moveMeetings(ui.bulkSelectedIDs, to: target.projectID, scopeKey: target.scopeKey)
                                        ui.bulkSelectedIDs.removeAll()
                                        ui.isSelectionMode = false
                                    }
                                }
                            }
                        } label: {
                            Label("Mover (\(ui.bulkSelectedIDs.count))", systemImage: "folder")
                                .font(.caption.weight(.medium))
                        }
                        .menuStyle(.borderedButton)
                        .fixedSize()

                        Spacer()

                        Button(role: .destructive) {
                            ui.confirmingBulkDelete = true
                        } label: {
                            Label("Excluir (\(ui.bulkSelectedIDs.count))", systemImage: "trash")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                    }
                    .padding(10)
                    .background(.bar)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(viewModel.filteredMeetings) { meeting in
                            meetingCard(meeting)
                        }
                    }
                    .padding(10)
                }
            }
        }
        .frame(minWidth: 260, idealWidth: 300, maxWidth: 380, maxHeight: .infinity)
        .background(AppTheme.canvasBg)
    }

    private func meetingCard(_ meeting: Meeting) -> some View {
        let isSelected = viewModel.selectedMeetingID == meeting.id
        return Button {
            viewModel.selectedMeetingID = meeting.id
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(meeting.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer()
                    if meeting.summary != nil {
                        Image(systemName: "sparkles")
                            .font(.caption2)
                            .foregroundStyle(.purple)
                    }
                    Button {
                        ui.meetingPendingDelete = meeting
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Excluir reunião")
                }

                HStack(spacing: 6) {
                    Text(meeting.startedAt, format: .dateTime.day().month().hour().minute())
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    MeetingKindBadge(kind: meeting.kind)
                }

                if !meeting.tags.isEmpty {
                    Text(meeting.tags.map { "#\($0)" }.joined(separator: " "))
                        .font(.caption2)
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(1)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(isSelected ? Color.accentColor.opacity(0.11) : Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(isSelected ? Color.accentColor.opacity(0.5) : Color.primary.opacity(0.06), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Menu("Mover para Pasta / Projeto") {
                Button("Sem Projeto") {
                    viewModel.moveMeeting(meeting.id, to: nil, scopeKey: nil)
                }
                ForEach(viewModel.store.allFolderTargets) { target in
                    Button(target.label) {
                        viewModel.moveMeeting(meeting.id, to: target.projectID, scopeKey: target.scopeKey)
                    }
                }
            }
            Button("Copiar Texto Formatado") {
                viewModel.copyMarkdown(meeting)
            }
            Divider()
            Button("Excluir Reunião", role: .destructive) {
                ui.meetingPendingDelete = meeting
            }
        }
    }

    // MARK: - Column 3: Detail

    @ViewBuilder
    private var detailArea: some View {
        VStack(spacing: 0) {
            if let banner = viewModel.statusBanner {
                HStack {
                    ProgressView()
                        .controlSize(.small)
                    Text(banner)
                        .font(.callout)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.accentColor.opacity(0.12))
            }

            if viewModel.isRecordingActive, let meeting = viewModel.selectedMeeting, meeting.id == viewModel.activeMeetingID {
                LiveMeetingView(viewModel: viewModel, meeting: meeting)
            } else if let meeting = viewModel.selectedMeeting {
                MeetingDetailView(viewModel: viewModel, meeting: meeting)
            } else if let project = viewModel.selectedProject {
                ProjectDetailView(
                    viewModel: viewModel,
                    project: project,
                    onImportMedia: { ui.showingImport = true }
                )
            } else if let scope = viewModel.selectedScope {
                ScopeDetailView(
                    viewModel: viewModel,
                    scope: scope,
                    onCreateProject: { ui.showingNewProject = true },
                    onImportMedia: { ui.showingImport = true }
                )
            } else {
                emptyState
            }
        }
        .background(AppTheme.canvasBg)
    }

    private var emptyState: some View {
        VStack(spacing: 24) {
            ZStack {
                RoundedRectangle(cornerRadius: 20)
                    .fill(AppTheme.brandGradient)
                    .frame(width: 72, height: 72)
                    .shadow(color: Color.indigo.opacity(0.28), radius: 14, x: 0, y: 6)
                Image(systemName: "waveform.and.mic")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(spacing: 8) {
                Text("Transcrita")
                    .font(.system(size: 28, weight: .bold))
                Text("Grave reuniões com perguntas-chave ao vivo, organize por consultoria, cliente e projeto, e gere resumos consolidados de vídeos e transcrições.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 480)
            }

            HStack(spacing: 14) {
                quickActionCard(
                    title: "Nova Reunião",
                    subtitle: "Gravar áudio e microfone",
                    icon: "record.circle.fill",
                    tint: AppTheme.recordRed
                ) {
                    Task { await viewModel.startNewMeeting() }
                }

                quickActionCard(
                    title: "Importar Vídeo / Texto",
                    subtitle: "Resumir arquivo ou transcrição",
                    icon: "film.stack",
                    tint: .purple
                ) {
                    ui.showingImport = true
                }

                quickActionCard(
                    title: "Novo Projeto",
                    subtitle: "Consultoria, cliente e status",
                    icon: "folder.badge.plus",
                    tint: .indigo
                ) {
                    ui.showingNewProject = true
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func quickActionCard(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(tint.opacity(0.14))
                        .frame(width: 38, height: 38)
                    Image(systemName: icon)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(tint)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .frame(width: 185, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: AppTheme.cardRadius)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .shadow(color: Color.black.opacity(0.04), radius: 6, x: 0, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppTheme.cardRadius)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}
