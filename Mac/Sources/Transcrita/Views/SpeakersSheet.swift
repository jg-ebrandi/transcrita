import SwiftUI

@MainActor
private final class SpeakersUIState: ObservableObject {
    @Published var drafts: [String: String] = [:]
    @Published var saveVoice: [String: Bool] = [:]
}

/// Renomear/mesclar falantes de uma reunião e salvar a voz para reconhecer nas próximas.
struct SpeakersSheet: View {
    @ObservedObject var viewModel: MeetingSessionViewModel
    @ObservedObject private var profileStore = SpeakerProfileStore.shared
    let meetingID: UUID
    @Environment(\.dismiss) private var dismiss
    @StateObject private var ui = SpeakersUIState()

    private var speakers: [SpeakerSummary] {
        guard let meeting = viewModel.store.meeting(meetingID) else { return [] }
        return viewModel.speakers(in: meeting)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Falantes da reunião")
                        .font(.title2.weight(.semibold))
                    Text("Dê um nome a cada voz. Marque \"Salvar voz\" para reconhecer a pessoa automaticamente nas próximas reuniões. Dois falantes com o mesmo nome são mesclados.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if viewModel.isInferringSpeakers {
                    ProgressView("Analisando...")
                        .controlSize(.small)
                } else {
                    Button {
                        Task { await viewModel.inferSpeakersWithAI(meetingID: meetingID, manual: true) }
                    } label: {
                        Label("Identificar com IA", systemImage: "sparkles")
                    }
                    .buttonStyle(.bordered)
                    .disabled(!viewModel.settings.hasValidAIConfig || speakers.isEmpty)
                    .help("A IA analisa o diálogo (ex.: quem foi chamado pelo nome e respondeu) para sugerir os nomes")
                }
                Button("Fechar") { dismiss() }
            }
            .padding(16)
            Divider()

            if speakers.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "person.wave.2")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("Nenhum falante identificado nesta reunião.")
                        .foregroundStyle(.secondary)
                    Text("Ative \"Reconhecer falantes pela voz\" em Configurações antes de gravar ou importar.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(speakers) { speaker in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(speaker.label)
                                    .font(.headline)
                                Text("\(speaker.count) trecho(s)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                            Text("“\(speaker.sample)…”")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)

                            HStack {
                                TextField("Nome da pessoa", text: draftBinding(speaker.label))
                                    .textFieldStyle(.roundedBorder)
                                Toggle("Salvar voz", isOn: saveBinding(speaker.label, enabled: speaker.hasVoice))
                                    .toggleStyle(.checkbox)
                                    .disabled(!speaker.hasVoice)
                                Button("Aplicar") {
                                    let name = ui.drafts[speaker.label] ?? ""
                                    viewModel.renameSpeaker(
                                        meetingID: meetingID,
                                        from: speaker.label,
                                        to: name,
                                        saveVoice: ui.saveVoice[speaker.label] ?? speaker.hasVoice
                                    )
                                    ui.drafts[speaker.label] = nil
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled((ui.drafts[speaker.label] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    if !profileStore.profiles.isEmpty {
                        Section("Vozes cadastradas") {
                            ForEach(profileStore.profiles) { p in
                                HStack {
                                    Label(p.name, systemImage: "person.crop.circle.badge.checkmark")
                                    Spacer()
                                    Button(role: .destructive) {
                                        profileStore.delete(p.id)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                }
            }
        }
        .frame(width: 600, height: 560)
    }

    private func draftBinding(_ label: String) -> Binding<String> {
        Binding(get: { ui.drafts[label] ?? "" }, set: { ui.drafts[label] = $0 })
    }

    private func saveBinding(_ label: String, enabled: Bool) -> Binding<Bool> {
        Binding(get: { ui.saveVoice[label] ?? enabled }, set: { ui.saveVoice[label] = $0 })
    }
}
