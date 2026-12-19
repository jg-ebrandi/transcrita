import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Documents Tab

struct NotebookDocumentsView: View {
    @ObservedObject var viewModel: MeetingSessionViewModel
    let documents: [KnowledgeDocument]
    let targetProjectID: UUID?
    let targetScopeKey: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Documentos e Apresentações")
                            .font(.headline)
                        Text("Anexe qualquer arquivo: PDF, Excel (.xlsx), PowerPoint (.pptx), Word (.docx), CSV, TXT, etc. Eles complementam os resumos e o Chat.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        pickGitFolder()
                    } label: {
                        Label("Vincular Pasta de Código", systemImage: "folder.badge.gearshape")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        pickDocument()
                    } label: {
                        Label("Adicionar Arquivo", systemImage: "doc.badge.plus")
                    }
                    .buttonStyle(.borderedProminent)
                }

                if documents.isEmpty {
                    SectionCard(title: "Nenhum documento anexado", icon: "doc.text.magnifyingglass", tint: .indigo) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Formatos com extração de conteúdo: PDF, XLSX, PPTX, DOCX, DOC, RTF, CSV, TXT, MD, HTML, JSON, etc. Qualquer arquivo pode ser anexado.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Button {
                                pickDocument()
                            } label: {
                                Label("Selecionar Documento ou Apresentação", systemImage: "plus")
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(documents) { doc in
                            documentRow(doc)
                        }
                    }
                }
            }
            .padding(22)
        }
    }

    private func documentRow(_ doc: KnowledgeDocument) -> some View {
        let icon: String = {
            switch doc.fileExtension {
            case "pdf": return "doc.richtext.fill"
            case "pptx": return "play.rectangle.fill"
            case "docx", "doc": return "doc.text.fill"
            case "xlsx", "xls", "csv": return "tablecells.fill"
            case "git": return "chevron.left.forwardslash.chevron.right"
            default: return "doc.plaintext.fill"
            }
        }()

        return HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9)
                    .fill(Color.indigo.opacity(0.12))
                    .frame(width: 38, height: 38)
                Image(systemName: icon)
                    .foregroundStyle(.indigo)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(doc.fileName)
                        .font(.subheadline.weight(.semibold))
                    Text(doc.fileExtension.uppercased())
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.12), in: Capsule())
                }
                Text("\(doc.charCount) caracteres extraídos · \(doc.addedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(String(doc.extractedText.prefix(180)).replacingOccurrences(of: "\n", with: " "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer()

            if doc.fileExtension == "git", doc.sourcePath != nil {
                Button {
                    viewModel.refreshGitRepository(doc)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .foregroundStyle(.indigo)
                }
                .buttonStyle(.plain)
                .help("Reindexar commits e arquivos do repositório")
            }

            Button(role: .destructive) {
                viewModel.deleteDocument(doc)
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Remover documento")
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: AppTheme.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.cardRadius)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    private func pickGitFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Vincular Pasta / Repo"
        if panel.runModal() == .OK, let url = panel.url {
            viewModel.addGitRepository(url: url, projectID: targetProjectID, scopeKey: targetScopeKey)
        }
    }

    private func pickDocument() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = []
        panel.allowsOtherFileTypes = true
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            for url in panel.urls {
                viewModel.addDocument(url: url, projectID: targetProjectID, scopeKey: targetScopeKey)
            }
        }
    }
}

// MARK: - NotebookLM Chat Tab

@MainActor
private final class NotebookChatUIState: ObservableObject {
    @Published var inputDraft: String = ""
    @Published var allowWebSearch: Bool = false
    @Published var selectedProvider: AIProvider? = nil
    @Published var selectedModelID: String? = nil

    var selectionLabel: String {
        if let p = selectedProvider, let m = selectedModelID {
            return "\(p.rawValue) · \(m)"
        }
        return "Automático"
    }
}

struct NotebookChatView: View {
    @ObservedObject var viewModel: MeetingSessionViewModel
    let scopeKey: String
    let scopeName: String
    let scopeKind: String
    let meetings: [Meeting]
    let projects: [Project]
    let documents: [KnowledgeDocument]

    @StateObject private var ui = NotebookChatUIState()

    private var messages: [NotebookChatMessage] {
        viewModel.chatMessages(forKey: scopeKey)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Print 2 style "Ask AI" header bar
            HStack(spacing: 10) {
                Label("Ask AI", systemImage: "sparkles")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.brandIndigo)

                Text("\(scopeName) · \(meetings.count) reun. · \(documents.count) doc(s)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer()

                Menu {
                    Button {
                        ui.selectedProvider = nil
                        ui.selectedModelID = nil
                    } label: {
                        if ui.selectedProvider == nil {
                            Label("Automático (melhor para cada pergunta)", systemImage: "checkmark")
                        } else {
                            Text("Automático (melhor para cada pergunta)")
                        }
                    }

                    let connected = viewModel.settings.connectedProviders
                    if !connected.isEmpty {
                        Divider()
                        ForEach(connected) { provider in
                            Menu(provider.rawValue) {
                                ForEach(viewModel.settings.availableModelOptions(for: provider)) { preset in
                                    Button {
                                        ui.selectedProvider = provider
                                        ui.selectedModelID = preset.id
                                    } label: {
                                        let isSel = ui.selectedProvider == provider && ui.selectedModelID == preset.id
                                        Text("\(isSel ? "✓ " : "")\(preset.name) (\(preset.performance))")
                                    }
                                }
                            }
                        }
                    }
                } label: {
                    Label(ui.selectionLabel, systemImage: ui.selectedProvider == nil ? "wand.and.stars" : "cpu")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.secondary.opacity(0.12), in: Capsule())
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Escolher modelo de IA para este chat ou deixar Automático")

                if viewModel.settings.economicMode {
                    Button {
                        viewModel.toggleEconomicMode()
                    } label: {
                        Label("Eco ON", systemImage: "leaf.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .tint(.green)
                    .help("Modo Econômico ativo (clique para desativar)")
                } else {
                    Button {
                        viewModel.toggleEconomicMode()
                    } label: {
                        Label("Eco", systemImage: "leaf")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Ativar Modo Econômico (mínimo de créditos)")
                }

                Toggle("Internet", isOn: $ui.allowWebSearch)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .help("Consultar internet (complementar)")

                if !messages.isEmpty {
                    Button("Limpar") {
                        viewModel.clearChat(forKey: scopeKey)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            // Messages
            if messages.isEmpty {
                emptyChatState
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(messages) { msg in
                                chatBubble(msg)
                                    .id(msg.id)
                            }
                            if viewModel.isSendingChat {
                                HStack {
                                    ProgressView().controlSize(.small)
                                    Text("Analisando transcrições e documentos...")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                }
                                .padding(.horizontal, 6)
                            }
                        }
                        .padding(18)
                    }
                    .onChange(of: messages.count) { _, _ in
                        if let last = messages.last {
                            withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                        }
                    }
                }
            }

            Divider()

            // Print 2 style input card with solid dark Send button
            HStack(spacing: 10) {
                TextField("Pergunte qualquer coisa sobre \(scopeName)...", text: $ui.inputDraft)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(AppTheme.canvasBg, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08), lineWidth: 1))
                    .onSubmit { send() }
                    .disabled(viewModel.isSendingChat)

                Button {
                    send()
                } label: {
                    if viewModel.isSendingChat {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Enviar")
                    }
                }
                .buttonStyle(SolidDarkButtonStyle(disabled: ui.inputDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isSendingChat))
                .disabled(ui.inputDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isSendingChat)
            }
            .padding(14)
            .background(AppTheme.cardBg)
        }
    }

    private func send() {
        let q = ui.inputDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        ui.inputDraft = ""
        let forced: (provider: AIProvider, modelID: String)? = {
            if let p = ui.selectedProvider, let m = ui.selectedModelID {
                return (p, m)
            }
            return nil
        }()
        Task {
            await viewModel.sendChatMessage(
                question: q,
                scopeKey: scopeKey,
                scopeName: scopeName,
                scopeKind: scopeKind,
                meetings: meetings,
                projects: projects,
                documents: documents,
                allowWebSearch: ui.allowWebSearch,
                forcedSelection: forced
            )
        }
    }

    private var emptyChatState: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Olá! Como posso ajudar com os arquivos e reuniões de \(scopeName)?")
                .font(.subheadline)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(AppTheme.cardBg, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 1))

            VStack(alignment: .leading, spacing: 6) {
                askActionRow(icon: "exclamationmark.triangle.fill", color: .orange, text: "Quais os principais riscos e bloqueios?")
                askActionRow(icon: "text.alignleft", color: .blue, text: "Resuma o status das entregas")
                askActionRow(icon: "doc.richtext.fill", color: AppTheme.brandIndigo, text: "Gere documentação técnica do projeto")
                askActionRow(icon: "chart.bar.fill", color: .purple, text: "Gere uma tabela e gráfico resumo")
            }
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func askActionRow(icon: String, color: Color, text: String) -> some View {
        Button {
            ui.inputDraft = text
            send()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.subheadline)
                    .foregroundStyle(color)
                    .frame(width: 20)
                Text(text)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(AppTheme.cardBg, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.primary.opacity(0.06), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 420)
    }

    private func chatBubble(_ msg: NotebookChatMessage) -> some View {
        HStack {
            if msg.role == .user { Spacer(minLength: 90) }

            VStack(alignment: msg.role == .user ? .trailing : .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(msg.role == .user ? "Você" : "Notebook")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                    if let pName = msg.providerName, !pName.isEmpty, msg.role == .assistant {
                        Text(pName)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.indigo.opacity(0.12), in: Capsule())
                            .foregroundStyle(.indigo)
                    }
                    if msg.usedWebSearch {
                        Label("Base + Web", systemImage: "globe")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.teal)
                    }
                }

                Group {
                    if msg.role == .user {
                        Text(msg.text)
                            .font(.body)
                            .lineSpacing(3)
                            .textSelection(.enabled)
                    } else {
                        RichMarkdownView(markdown: msg.text)
                    }
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 14)
                        .fill(msg.role == .user ? Color.accentColor.opacity(0.14) : Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                )

                if msg.role == .assistant {
                    HStack(spacing: 6) {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(msg.text, forType: .string)
                        } label: {
                            Label("Copiar", systemImage: "doc.on.doc")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Button {
                            DocumentExportService.exportWithPanel(markdown: msg.text, suggestedName: "\(scopeName) - Notebook", format: .pdf)
                        } label: {
                            Label("PDF", systemImage: "doc.richtext")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Button {
                            DocumentExportService.exportWithPanel(markdown: msg.text, suggestedName: "\(scopeName) - Notebook", format: .docx)
                        } label: {
                            Label("Word", systemImage: "doc.text")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Button {
                            DocumentExportService.exportWithPanel(markdown: msg.text, suggestedName: "\(scopeName) - Notebook", format: .xlsx)
                        } label: {
                            Label("Excel", systemImage: "tablecells")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Button {
                            DocumentExportService.exportWithPanel(markdown: msg.text, suggestedName: "\(scopeName) - Notebook", format: .markdown)
                        } label: {
                            Label("MD", systemImage: "doc.plaintext")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    .font(.caption2)
                }
            }

            if msg.role == .assistant { Spacer(minLength: 40) }
        }
    }
}
