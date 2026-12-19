import SwiftUI

struct LiveMeetingView: View {
    @ObservedObject var viewModel: MeetingSessionViewModel
    let meeting: Meeting

    var body: some View {
        VStack(spacing: 0) {
            recordingBar
            Divider()
            HSplitView {
                transcriptCardPane
                    .frame(minWidth: 420)
                questionsSidePane
                    .frame(minWidth: 290, idealWidth: 340, maxWidth: 420)
            }
        }
        .background(AppTheme.canvasBg)
    }

    private var recordingBar: some View {
        HStack(spacing: 14) {
            // Print 1 circular play/pause button
            Button {
                viewModel.togglePause()
            } label: {
                ZStack {
                    Circle()
                        .fill(viewModel.sessionState == .paused ? Color.orange : AppTheme.brandIndigo)
                        .frame(width: 36, height: 36)
                    Image(systemName: viewModel.sessionState == .paused ? "play.fill" : "pause.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                }
            }
            .buttonStyle(.plain)
            .help(viewModel.sessionState == .paused ? "Retomar gravação" : "Pausar gravação")

            if viewModel.settings.captureMicrophone {
                HStack(spacing: 8) {
                    Text("Você")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.blue)
                    WaveformStripView(level: viewModel.audioService.micLevel, tint: AppTheme.brandIndigo, barCount: 18)
                }
            }

            if viewModel.settings.captureSystemAudio {
                HStack(spacing: 8) {
                    Text("Sistema")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.purple)
                    WaveformStripView(level: viewModel.audioService.systemLevel, tint: AppTheme.brandViolet, barCount: 18)
                }
            }

            Text(formatDuration(viewModel.elapsedSeconds))
                .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                .foregroundStyle(.secondary)

            Spacer()

            Button {
                Task { await viewModel.finishMeeting() }
            } label: {
                Label("Finalizar Reunião", systemImage: "stop.circle.fill")
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.recordRed)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(AppTheme.cardBg)
    }

    private var transcriptCardPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 0) {
                HStack {
                    Text("TRANSCRIPT")
                        .font(.caption.weight(.bold))
                        .tracking(0.8)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(viewModel.settings.transcriptionEngine.rawValue)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    TranscriptCopyMenu(viewModel: viewModel, meeting: meeting)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)

                Divider()

                if meeting.segments.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "waveform")
                            .font(.system(size: 32))
                            .foregroundStyle(AppTheme.brandIndigo)
                        Text("Ouvindo microfone e áudio do sistema...")
                            .font(.headline)
                        Text("As falas aparecerão aqui automaticamente assim que houver voz.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 10) {
                                ForEach(meeting.segments) { segment in
                                    TranscriptRow(segment: segment)
                                        .id(segment.id)
                                }
                            }
                            .padding(16)
                        }
                        .onChange(of: meeting.segments.count) { _, _ in
                            if let last = meeting.segments.last {
                                withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                            }
                        }
                    }
                }
            }
            .background(AppTheme.cardBg, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.08), lineWidth: 1))
            .padding(16)
        }
    }

    private var questionsSidePane: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Ask AI · Perguntas", systemImage: "sparkles")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(AppTheme.brandIndigo)
                    Spacer()
                    Button {
                        Task { await viewModel.generateQuestionsNow() }
                    } label: {
                        if viewModel.isGeneratingQuestions {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Gerar Agora")
                                .font(.caption.weight(.semibold))
                        }
                    }
                    .buttonStyle(SolidDarkButtonStyle(disabled: viewModel.isGeneratingQuestions || !viewModel.settings.hasValidAIConfig))
                    .disabled(viewModel.isGeneratingQuestions || !viewModel.settings.hasValidAIConfig)
                }

                HStack(spacing: 8) {
                    Button {
                        viewModel.toggleAutoQuestions()
                    } label: {
                        Label(
                            viewModel.autoQuestionsPaused ? "Retomar auto" : "Pausar auto",
                            systemImage: viewModel.autoQuestionsPaused ? "play.circle.fill" : "pause.circle.fill"
                        )
                        .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(viewModel.autoQuestionsPaused ? .gray : .green)
                    .disabled(!viewModel.settings.hasValidAIConfig)

                    Group {
                        if viewModel.autoQuestionsPaused {
                            Text("Automático pausado")
                        } else if let remaining = viewModel.secondsUntilAutoQuestions {
                            Text("Próxima em \(String(format: "%02d:%02d", remaining / 60, remaining % 60))")
                                .monospacedDigit()
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    Spacer()
                }
            }
            .padding(14)

            Divider()

            let visibleQuestions = meeting.keyQuestions
                .filter { !$0.isDismissed }
                .sorted { ($0.isPinned ? 0 : 1) < ($1.isPinned ? 0 : 1) }

            if visibleQuestions.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "lightbulb")
                        .font(.system(size: 26))
                        .foregroundStyle(.secondary)
                    Text(viewModel.settings.hasValidAIConfig
                         ? "Clique em \"Gerar Agora\" ou ative o automático para receber perguntas estratégicas."
                         : "Configure uma API de IA nas Configurações.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(visibleQuestions) { question in
                            QuestionCard(
                                question: question,
                                onPin: { viewModel.togglePinQuestion(question.id, in: meeting) },
                                onDismiss: { viewModel.dismissQuestion(question.id, in: meeting) }
                            )
                        }
                    }
                    .padding(12)
                }
            }
        }
        .background(AppTheme.cardBg)
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%02d:%02d:%02d", h, m, s) }
        return String(format: "%02d:%02d", m, s)
    }
}

struct TranscriptCopyMenu: View {
    @ObservedObject var viewModel: MeetingSessionViewModel
    let meeting: Meeting

    var body: some View {
        Menu {
            Button("Copiar com horário") { viewModel.copyTranscript(meeting, includeTimestamps: true) }
            Button("Copiar só o texto (por pessoa)") { viewModel.copyTranscript(meeting, includeTimestamps: false) }
            Divider()
            Button("Salvar como .txt…") { viewModel.exportTranscriptText(meeting, includeTimestamps: true) }
        } label: {
            Label("Copiar tudo", systemImage: "doc.on.doc")
                .font(.caption.weight(.medium))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(meeting.segments.isEmpty)
    }
}

/// Print 1 & 2 inspired transcript row: indigo monospace timestamp, colored speaker name, soft highlight on questions
struct TranscriptRow: View {
    let segment: TranscriptSegment

    private var speakerColor: Color {
        if let name = segment.speaker, !name.isEmpty {
            let palette: [Color] = [
                AppTheme.brandIndigo, AppTheme.softAmber,
                AppTheme.softTeal, AppTheme.brandViolet,
                AppTheme.softSage, AppTheme.recordRed
            ]
            let hash = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 9973 }
            return palette[hash % palette.count]
        }
        switch segment.source {
        case .microphone: return AppTheme.brandIndigo
        case .system: return AppTheme.softAmber
        case .video: return AppTheme.brandViolet
        case .imported: return AppTheme.softTeal
        }
    }

    private var isQuestion: Bool { segment.text.contains("?") }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            if !segment.formattedTimestamp.isEmpty {
                Text(segment.formattedTimestamp)
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .foregroundStyle(AppTheme.brandIndigo)
                    .frame(width: 44, alignment: .leading)
                    .padding(.top, 2)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(segment.speakerLabel.isEmpty ? segment.source.rawValue : segment.speakerLabel)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(speakerColor)
                    if isQuestion {
                        Label("Pergunta", systemImage: "questionmark.circle.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                }
                Text(segment.text)
                    .font(.body)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isQuestion ? AppTheme.brandIndigo.opacity(0.06) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isQuestion ? AppTheme.brandIndigo.opacity(0.35) : Color.clear, lineWidth: 1)
        )
    }
}

struct QuestionCard: View {
    let question: KeyQuestion
    let onPin: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Text(question.text)
                    .font(.callout.weight(.medium))
                    .textSelection(.enabled)
                Spacer(minLength: 4)
                HStack(spacing: 6) {
                    Button(action: onPin) {
                        Image(systemName: question.isPinned ? "pin.fill" : "pin")
                            .foregroundStyle(question.isPinned ? .orange : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Fixar pergunta")

                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Dispensar")
                }
            }

            if !question.rationale.isEmpty {
                Text(question.rationale)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(AppTheme.canvasBg))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(question.isPinned ? Color.orange.opacity(0.55) : Color.primary.opacity(0.07), lineWidth: 1)
        )
    }
}
