import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
private final class ImportMediaUIState: ObservableObject {
    @Published var title: String = ""
    @Published var selectedFolderID: String = "none"
    @Published var tagsText: String = ""
    @Published var videoURL: URL?
    @Published var transcriptURL: URL?
    @Published var pastedTranscript: String = ""
    @Published var generateSummary: Bool = true
    @Published var transcribeVideoAudio: Bool = true
}

struct ImportMediaSheet: View {
    @ObservedObject var viewModel: MeetingSessionViewModel
    let defaultProjectID: UUID?
    var defaultScopeKey: String? = nil
    @Environment(\.dismiss) private var dismiss

    @StateObject private var ui = ImportMediaUIState()

    private var hasTranscriptInput: Bool {
        ui.transcriptURL != nil ||
        !ui.pastedTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var hasAnyInput: Bool {
        ui.videoURL != nil || hasTranscriptInput
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(AppTheme.brandIndigo.opacity(0.12))
                        .frame(width: 38, height: 38)
                    Image(systemName: "tray.and.arrow.down.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(AppTheme.brandIndigo)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Importar Vídeo e/ou Transcrição")
                        .font(.title3.weight(.semibold))
                    Text("Envie um vídeo, um arquivo de transcrição, ou os dois juntos para gerar o resumo.")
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
                    // Card 1: Organização
                    SectionCard(title: "Organização", icon: "folder", tint: AppTheme.brandIndigo) {
                        VStack(alignment: .leading, spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Título (opcional — a IA pode sugerir)")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                TextField("Ex: Reunião de Alinhamento", text: $ui.title)
                                    .textFieldStyle(.roundedBorder)
                            }

                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Pasta / Projeto")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                    Picker("", selection: $ui.selectedFolderID) {
                                        Text("Sem Projeto").tag("none")
                                        ForEach(viewModel.store.allFolderTargets) { target in
                                            Text(target.label).tag(target.id)
                                        }
                                    }
                                    .labelsHidden()
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }

                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Tags (separadas por vírgula)")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                    TextField("Ex: daily, revisão", text: $ui.tagsText)
                                        .textFieldStyle(.roundedBorder)
                                }
                            }
                        }
                    }

                    // Card 2: Vídeo ou Áudio
                    SectionCard(title: "1. Vídeo ou Áudio (opcional)", icon: "film", tint: AppTheme.brandViolet) {
                        VStack(alignment: .leading, spacing: 10) {
                            if let url = ui.videoURL {
                                HStack(spacing: 10) {
                                    Image(systemName: "film.fill")
                                        .foregroundStyle(AppTheme.brandViolet)
                                    Text(url.lastPathComponent)
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(1)
                                    Spacer()
                                    Button("Trocar") { pickVideoFile() }
                                        .controlSize(.small)
                                    Button("Remover") { ui.videoURL = nil }
                                        .controlSize(.small)
                                        .foregroundStyle(AppTheme.recordRed)
                                }
                                .padding(10)
                                .background(AppTheme.canvasBg, in: RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(AppTheme.brandViolet.opacity(0.25), lineWidth: 1))
                            } else {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Nenhum vídeo ou áudio selecionado")
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                        Text("Formatos: MP4, MOV, M4V, MP3, WAV, M4A")
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }
                                    Spacer()
                                    Button {
                                        pickVideoFile()
                                    } label: {
                                        Label("Escolher Vídeo/Áudio", systemImage: "plus.circle")
                                    }
                                    .buttonStyle(.bordered)
                                }
                                .padding(12)
                                .background(AppTheme.canvasBg, in: RoundedRectangle(cornerRadius: 8))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5]))
                                        .foregroundStyle(Color.primary.opacity(0.14))
                                )
                            }

                            if ui.videoURL != nil && hasTranscriptInput {
                                VStack(alignment: .leading, spacing: 3) {
                                    Toggle("Transcrever também o áudio do vídeo", isOn: $ui.transcribeVideoAudio)
                                        .font(.subheadline)
                                    Text("Desmarcado por padrão quando você já enviou a transcrição — assim o resumo sai muito mais rápido.")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.top, 2)
                            }
                        }
                    }

                    // Card 3: Transcrição em Texto / Arquivo
                    SectionCard(title: "2. Transcrição em Texto ou Arquivo (opcional)", icon: "doc.text", tint: AppTheme.softTeal) {
                        VStack(alignment: .leading, spacing: 10) {
                            if let url = ui.transcriptURL {
                                HStack(spacing: 10) {
                                    Image(systemName: "doc.text.fill")
                                        .foregroundStyle(AppTheme.softTeal)
                                    Text(url.lastPathComponent)
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(1)
                                    Spacer()
                                    Button("Trocar") { pickTranscriptFile() }
                                        .controlSize(.small)
                                    Button("Remover") { ui.transcriptURL = nil }
                                        .controlSize(.small)
                                        .foregroundStyle(AppTheme.recordRed)
                                }
                                .padding(10)
                                .background(AppTheme.canvasBg, in: RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(AppTheme.softTeal.opacity(0.25), lineWidth: 1))
                            } else {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Nenhum arquivo selecionado")
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                        Text("Suporta .docx, .doc, .pdf, .txt, .srt, .vtt e outros")
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }
                                    Spacer()
                                    Button {
                                        pickTranscriptFile()
                                    } label: {
                                        Label("Escolher Arquivo", systemImage: "doc.badge.plus")
                                    }
                                    .buttonStyle(.bordered)
                                }
                                .padding(12)
                                .background(AppTheme.canvasBg, in: RoundedRectangle(cornerRadius: 8))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5]))
                                        .foregroundStyle(Color.primary.opacity(0.14))
                                )
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Ou cole a transcrição abaixo:")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                TextEditor(text: $ui.pastedTranscript)
                                    .font(.body)
                                    .scrollContentBackground(.hidden)
                                    .padding(8)
                                    .frame(minHeight: 88)
                                    .background(AppTheme.canvasBg, in: RoundedRectangle(cornerRadius: 8))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                                    )
                            }
                        }
                    }

                    // Card 4: Resumo com IA
                    SectionCard(title: "Resumo com IA", icon: "sparkles", tint: AppTheme.softSage) {
                        VStack(alignment: .leading, spacing: 4) {
                            Toggle("Gerar Resumo Executivo, Observações, Tarefas e Backlog", isOn: $ui.generateSummary)
                                .disabled(!viewModel.settings.hasValidAIConfig)
                            if !viewModel.settings.hasValidAIConfig {
                                Text("Configure uma chave de IA em Configurações para gerar o resumo automaticamente.")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.softAmber)
                            }
                        }
                    }
                }
                .padding(18)
            }
            .background(AppTheme.canvasBg)

            if let err = viewModel.errorMessage, !err.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(AppTheme.recordRed)
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(AppTheme.recordRed)
                        .textSelection(.enabled)
                    Spacer()
                    Button("Fechar") { viewModel.errorMessage = nil }
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(AppTheme.recordRed.opacity(0.08))
            }

            if viewModel.isImporting {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: viewModel.importProgress)
                        .tint(AppTheme.brandIndigo)
                    Text(viewModel.importStatusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(AppTheme.cardBg)
            }

            Divider()

            // Footer
            HStack {
                Button("Cancelar") {
                    viewModel.errorMessage = nil
                    dismiss()
                }
                .disabled(viewModel.isImporting)
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button {
                    Task {
                        let tags = ui.tagsText
                            .split(separator: ",")
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "") }
                            .filter { !$0.isEmpty }

                        let chosen = viewModel.store.allFolderTargets.first { $0.id == ui.selectedFolderID }
                        await viewModel.importAndSummarize(
                            videoURL: ui.videoURL,
                            transcriptURL: ui.transcriptURL,
                            pastedTranscript: ui.pastedTranscript,
                            title: ui.title,
                            projectID: chosen?.projectID,
                            scopeKey: chosen?.scopeKey,
                            tags: tags,
                            generateSummary: ui.generateSummary,
                            transcribeVideoAudio: ui.transcribeVideoAudio
                        )
                        if viewModel.errorMessage == nil {
                            dismiss()
                        }
                    }
                } label: {
                    if viewModel.isImporting {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Processando...")
                        }
                    } else {
                        Label("Processar e Resumir", systemImage: "sparkles")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.brandIndigo)
                .disabled(!hasAnyInput || viewModel.isImporting)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(AppTheme.cardBg)
        }
        .frame(width: 610, height: 670)
        .onAppear {
            if let pid = defaultProjectID {
                ui.selectedFolderID = "proj:\(pid.uuidString)"
            } else if let sk = defaultScopeKey {
                ui.selectedFolderID = "scope:\(sk)"
            } else {
                ui.selectedFolderID = "none"
            }
        }
    }

    private func pickVideoFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie, .audio, .mp3, .wav]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK {
            ui.videoURL = panel.url
            if hasTranscriptInput {
                ui.transcribeVideoAudio = false
            }
        }
    }

    private func pickTranscriptFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = []
        panel.allowsOtherFileTypes = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK {
            ui.transcriptURL = panel.url
            if ui.videoURL != nil {
                ui.transcribeVideoAudio = false
            }
        }
    }
}
