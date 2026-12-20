import SwiftUI

@MainActor
private final class ProjectEditorUIState: ObservableObject {
    @Published var consultancy: String = ""
    @Published var client: String = ""
    @Published var area: String = ""
    @Published var name: String = ""
    @Published var status: ProjectStatus = .development
    @Published var tagsText: String = ""
    @Published var userIntent: String = ""
    @Published var notes: String = ""
    @Published var confirmingDelete: Bool = false
}

struct ProjectEditorSheet: View {
    @ObservedObject var viewModel: MeetingSessionViewModel
    let existingProject: Project?
    @Environment(\.dismiss) private var dismiss

    @StateObject private var ui = ProjectEditorUIState()

    private var breadcrumbPreview: String {
        let parts = [ui.consultancy, ui.client, ui.area, ui.name]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? "Novo Projeto" : parts.joined(separator: " › ")
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(AppTheme.brandIndigo.opacity(0.12))
                        .frame(width: 38, height: 38)
                    Image(systemName: existingProject == nil ? "folder.badge.plus" : "folder.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(AppTheme.brandIndigo)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(existingProject == nil ? "Novo Projeto" : "Editar Projeto")
                        .font(.title3.weight(.semibold))
                    Text("Organize suas reuniões e documentos dentro da estrutura da consultoria.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(AppTheme.cardBg)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Card 1: Estrutura
                    SectionCard(title: "Estrutura (Guarda-Chuva)", icon: "folder.fill.badge.gearshape", tint: AppTheme.brandIndigo) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 6) {
                                Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.brandIndigo)
                                Text(breadcrumbPreview)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(AppTheme.brandIndigo)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(AppTheme.brandIndigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))

                            HStack(spacing: 12) {
                                fieldWithMenu(
                                    label: "Consultoria",
                                    placeholder: "Ex: Consultoria Alpha",
                                    text: $ui.consultancy,
                                    options: viewModel.store.consultancies
                                )
                                fieldWithMenu(
                                    label: "Cliente",
                                    placeholder: "Ex: Empresa Exemplo",
                                    text: $ui.client,
                                    options: viewModel.store.clients(forConsultancy: ui.consultancy)
                                )
                            }

                            HStack(spacing: 12) {
                                fieldWithMenu(
                                    label: "Área / Demanda (opcional)",
                                    placeholder: "Ex: Operações",
                                    text: $ui.area,
                                    options: viewModel.store.areas(forConsultancy: ui.consultancy, client: ui.client),
                                    allowClear: true
                                )

                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Nome do Projeto *")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                    TextField("Ex: Portal de Clientes", text: $ui.name)
                                        .textFieldStyle(.roundedBorder)
                                }
                            }
                        }
                    }

                    // Card 2: Status e Tags
                    SectionCard(title: "Status e Tags", icon: "tag.fill", tint: AppTheme.brandViolet) {
                        VStack(alignment: .leading, spacing: 12) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Status do Projeto")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                LazyVGrid(
                                    columns: [
                                        GridItem(.flexible(), spacing: 8),
                                        GridItem(.flexible(), spacing: 8)
                                    ],
                                    spacing: 8
                                ) {
                                    ForEach(ProjectStatus.allCases) { st in
                                        let active = ui.status == st
                                        Button {
                                            ui.status = st
                                        } label: {
                                            HStack(spacing: 6) {
                                                Image(systemName: st.icon)
                                                    .font(.caption)
                                                Text(st.rawValue)
                                                    .font(.caption.weight(.semibold))
                                                    .lineLimit(1)
                                            }
                                            .padding(.horizontal, 12)
                                            .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 34)
                                            .background(
                                                active ? st.color.opacity(0.15) : AppTheme.canvasBg,
                                                in: RoundedRectangle(cornerRadius: 8)
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 8)
                                                    .stroke(active ? st.color.opacity(0.5) : Color.primary.opacity(0.08), lineWidth: 1)
                                            )
                                            .foregroundStyle(active ? st.color : .secondary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Tags (separadas por vírgula)")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                TextField("Ex: planejamento, fase1, revisão", text: $ui.tagsText)
                                    .textFieldStyle(.roundedBorder)
                            }
                        }
                    }

                    // Card 3: Intuito do Usuário no Projeto
                    SectionCard(title: "Seu intuito / papel neste projeto", icon: "person.text.rectangle", tint: AppTheme.brandIndigo) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Informe qual é o seu papel ou objetivo aqui para a IA adaptar perguntas ao vivo e resumos.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField("Ex: Atuar como Engenheiro de Dados nos pipelines / Acompanhar paciente / Estudar para prova final", text: $ui.userIntent)
                                .textFieldStyle(.roundedBorder)
                        }
                    }

                    // Card 4: Anotações
                    SectionCard(title: "Anotações do Projeto", icon: "note.text", tint: AppTheme.softTeal) {
                        TextEditor(text: $ui.notes)
                            .font(.body)
                            .scrollContentBackground(.hidden)
                            .padding(8)
                            .frame(minHeight: 96)
                            .background(AppTheme.canvasBg, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                            )
                    }

                    if existingProject != nil {
                        HStack {
                            Button(role: .destructive) {
                                ui.confirmingDelete = true
                            } label: {
                                Label("Excluir Pasta do Projeto", systemImage: "trash")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(AppTheme.recordRed)
                            }
                            .buttonStyle(.bordered)
                            .tint(AppTheme.recordRed)
                            Spacer()
                        }
                        .padding(.top, 2)
                    }
                }
                .padding(18)
            }
            .background(AppTheme.canvasBg)

            Divider()

            // Footer
            HStack {
                Button("Cancelar") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button {
                    save()
                } label: {
                    Label(existingProject == nil ? "Criar Projeto" : "Salvar Alterações", systemImage: "checkmark")
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.brandIndigo)
                .disabled(ui.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(AppTheme.cardBg)
        }
        .frame(width: 600, height: 630)
        .onAppear {
            if let p = existingProject {
                ui.consultancy = p.consultancy
                ui.client = p.client
                ui.area = p.area
                ui.name = p.name
                ui.status = p.status
                ui.tagsText = p.tags.joined(separator: ", ")
                ui.userIntent = p.userIntent
                ui.notes = p.notes
            } else {
                switch viewModel.sidebarSelection {
                case .consultancy(let c):
                    ui.consultancy = c
                case .client(let c, let cl):
                    ui.consultancy = c
                    ui.client = cl
                case .area(let c, let cl, let ar):
                    ui.consultancy = c
                    ui.client = cl
                    ui.area = ar
                case .project(let pid):
                    if let p = viewModel.store.project(pid) {
                        ui.consultancy = p.consultancy
                        ui.client = p.client
                        ui.area = p.area
                    }
                default:
                    break
                }
            }
        }
        .alert("Excluir projeto?", isPresented: $ui.confirmingDelete) {
            if let p = existingProject {
                let count = viewModel.store.meetings(inProject: p.id).count
                if count == 0 {
                    Button("Excluir Projeto", role: .destructive) {
                        viewModel.deleteProject(p, deleteMeetings: true)
                        dismiss()
                    }
                } else {
                    Button("Excluir só a pasta (manter reuniões)") {
                        viewModel.deleteProject(p, deleteMeetings: false)
                        dismiss()
                    }
                    Button("Excluir pasta e reuniões", role: .destructive) {
                        viewModel.deleteProject(p, deleteMeetings: true)
                        dismiss()
                    }
                }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            if let p = existingProject {
                let count = viewModel.store.meetings(inProject: p.id).count
                Text(count == 0
                     ? "O projeto \"\(p.name)\" será removido permanentemente."
                     : "O projeto \"\(p.name)\" possui \(count) reunião(ões) vinculada(s).")
            }
        }
    }

    @ViewBuilder
    private func fieldWithMenu(
        label: String,
        placeholder: String,
        text: Binding<String>,
        options: [String],
        allowClear: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            HStack(spacing: 4) {
                TextField(placeholder, text: text)
                    .textFieldStyle(.roundedBorder)
                if !options.isEmpty {
                    Menu {
                        if allowClear {
                            Button("Sem área específica") { text.wrappedValue = "" }
                            Divider()
                        }
                        ForEach(options, id: \.self) { opt in
                            Button(opt) { text.wrappedValue = opt }
                        }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                            .background(AppTheme.canvasBg, in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.08), lineWidth: 1))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
        }
    }

    private func save() {
        let tags = ui.tagsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "") }
            .filter { !$0.isEmpty }

        if var existing = existingProject {
            existing.consultancy = ui.consultancy.trimmingCharacters(in: .whitespacesAndNewlines)
            existing.client = ui.client.trimmingCharacters(in: .whitespacesAndNewlines)
            existing.area = ui.area.trimmingCharacters(in: .whitespacesAndNewlines)
            existing.name = ui.name.trimmingCharacters(in: .whitespacesAndNewlines)
            existing.status = ui.status
            existing.tags = tags
            existing.userIntent = ui.userIntent.trimmingCharacters(in: .whitespacesAndNewlines)
            existing.notes = ui.notes
            viewModel.updateProject(existing)
        } else {
            _ = viewModel.createProject(
                name: ui.name,
                client: ui.client,
                consultancy: ui.consultancy,
                area: ui.area,
                status: ui.status,
                tags: tags,
                userIntent: ui.userIntent,
                notes: ui.notes
            )
        }
        dismiss()
    }
}
