import AppKit
import CoreGraphics
import Foundation
import SwiftUI

struct DetectedMeetingInfo: Equatable, Sendable {
    let key: String
    let platform: String
    let detail: String
}

/// Detecta automaticamente quando o usuário entra em uma reunião (Teams, Google Meet, Zoom, Webex, etc. — app ou navegador)
/// e exibe um banner flutuante centralizado no topo da tela por 10 segundos com botão para iniciar a gravação.
@MainActor
final class MeetingDetectorService {
    private var timer: Timer?
    private var recentCooldowns: [String: Date] = [:]
    private let cooldownSeconds: TimeInterval = 300 // 5 minutos para o mesmo título/janela
    private var alertController: MeetingAlertPanelController?

    private weak var settings: AppSettings?
    private var isRecordingProvider: (() -> Bool)?
    private var onStartRecording: ((DetectedMeetingInfo) -> Void)?

    func start(
        settings: AppSettings,
        isRecording: @escaping () -> Bool,
        onStartRecording: @escaping (DetectedMeetingInfo) -> Void
    ) {
        self.settings = settings
        self.isRecordingProvider = isRecording
        self.onStartRecording = onStartRecording

        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pollForMeetings()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        alertController?.dismiss()
        alertController = nil
    }

    func showTestAlert() {
        let sample = DetectedMeetingInfo(
            key: "preview-\(UUID().uuidString)",
            platform: "Microsoft Teams / Google Meet",
            detail: "Reunião ativa detectada"
        )
        presentBanner(for: sample)
    }

    private func pollForMeetings() {
        guard let settings, settings.autoDetectMeetings else { return }
        if isRecordingProvider?() == true { return }
        if alertController?.isVisible == true { return }

        guard let detected = detectActiveMeetingWindow() else { return }

        let now = Date()
        if let until = recentCooldowns[detected.key], until > now {
            return
        }
        recentCooldowns[detected.key] = now.addingTimeInterval(cooldownSeconds)
        presentBanner(for: detected)
    }

    private func presentBanner(for info: DetectedMeetingInfo) {
        alertController?.dismiss()
        let controller = MeetingAlertPanelController(
            info: info,
            onStart: { [weak self] in
                self?.alertController = nil
                NSApp.activate(ignoringOtherApps: true)
                self?.onStartRecording?(info)
            },
            onDismiss: { [weak self] in
                self?.alertController = nil
            }
        )
        alertController = controller
        controller.show()
    }

    /// Inspeciona janelas visíveis (apps nativos e navegadores) procurando padrões de reunião ativa.
    private func detectActiveMeetingWindow() -> DetectedMeetingInfo? {
        guard let rawList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        let selfName = ProcessInfo.processInfo.processName.lowercased()
        let browsers = ["google chrome", "safari", "microsoft edge", "brave browser", "arc", "firefox", "opera", "vivaldi"]

        for win in rawList {
            let layer = (win[kCGWindowLayer as String] as? Int) ?? 0
            guard layer == 0 else { continue }
            let owner = ((win[kCGWindowOwnerName as String] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let title = ((win[kCGWindowName as String] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !owner.isEmpty, owner.lowercased() != selfName else { continue }

            let ownerLow = owner.lowercased()
            let titleLow = title.lowercased()
            let isBrowser = browsers.contains { ownerLow.contains($0) }

            // 1. Google Meet (navegador ou PWA)
            if titleLow.contains("meet - ") || titleLow.contains("meet – ") || titleLow.contains("google meet") || titleLow.contains("meet.google.com") {
                if !titleLow.contains("landing") && !titleLow.contains("página inicial") {
                    let cleanTitle = cleanWindowTitle(title, defaultText: "Google Meet")
                    return DetectedMeetingInfo(key: "meet:\(cleanTitle.lowercased())", platform: "Google Meet", detail: cleanTitle)
                }
            }

            // 2. Microsoft Teams (app nativo ou navegador)
            if ownerLow.contains("teams") || titleLow.contains("microsoft teams") {
                let ignoredLobby = ["chat | microsoft teams", "activity | microsoft teams", "atividade | microsoft teams", "equipes | microsoft teams", "calendário | microsoft teams", "calendar | microsoft teams"]
                let isIgnored = ignoredLobby.contains { titleLow.hasPrefix($0) }
                let hasCallHint = titleLow.contains("meeting") || titleLow.contains("reunião") || titleLow.contains("reuniao")
                    || titleLow.contains("call") || titleLow.contains("chamada") || titleLow.contains("daily")
                    || titleLow.contains("compact view") || (titleLow.contains("| microsoft teams") && !isIgnored && !title.isEmpty)
                if hasCallHint && !isIgnored {
                    let cleanTitle = cleanWindowTitle(title, defaultText: "Microsoft Teams")
                    return DetectedMeetingInfo(key: "teams:\(cleanTitle.lowercased())", platform: "Microsoft Teams", detail: cleanTitle)
                }
            }

            // 3. Zoom
            if ownerLow.contains("zoom") || titleLow.contains("zoom meeting") || titleLow.contains("reunião do zoom") {
                if titleLow.contains("zoom meeting") || titleLow.contains("reunião do zoom") || titleLow.contains("webinar") {
                    let cleanTitle = cleanWindowTitle(title, defaultText: "Zoom")
                    return DetectedMeetingInfo(key: "zoom:\(cleanTitle.lowercased())", platform: "Zoom", detail: cleanTitle)
                }
            }

            // 4. Webex / Slack Huddle / Jitsi / Whereby / Discord Call
            if (ownerLow.contains("webex") || titleLow.contains("webex")) && (titleLow.contains("meeting") || titleLow.contains("reunião") || !isBrowser) {
                if !title.isEmpty && !titleLow.hasPrefix("webex") {
                    return DetectedMeetingInfo(key: "webex:\(titleLow)", platform: "Webex", detail: cleanWindowTitle(title, defaultText: "Webex"))
                }
            }
            if (ownerLow.contains("slack") || isBrowser) && (titleLow.contains("huddle") || titleLow.contains("círculo")) {
                return DetectedMeetingInfo(key: "slack:\(titleLow)", platform: "Slack Huddle", detail: cleanWindowTitle(title, defaultText: "Slack Huddle"))
            }
            if titleLow.contains("jitsi meet") || titleLow.contains("whereby") {
                let plat = titleLow.contains("whereby") ? "Whereby" : "Jitsi Meet"
                return DetectedMeetingInfo(key: "\(plat.lowercased()):\(titleLow)", platform: plat, detail: cleanWindowTitle(title, defaultText: plat))
            }
        }
        return nil
    }

    private func cleanWindowTitle(_ raw: String, defaultText: String) -> String {
        let trimmed = raw
            .replacingOccurrences(of: " - Google Chrome", with: "")
            .replacingOccurrences(of: " - Microsoft Edge", with: "")
            .replacingOccurrences(of: " - Brave", with: "")
            .replacingOccurrences(of: " — Mozilla Firefox", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultText : String(trimmed.prefix(56))
    }
}

// MARK: - Top-Center Floating 10s Banner Panel

@MainActor
private final class MeetingAlertPanelController {
    private var panel: NSPanel?
    private var autoCloseWork: DispatchWorkItem?
    private let info: DetectedMeetingInfo
    private let onStart: () -> Void
    private let onDismiss: () -> Void

    var isVisible: Bool { panel?.isVisible == true }

    init(info: DetectedMeetingInfo, onStart: @escaping () -> Void, onDismiss: @escaping () -> Void) {
        self.info = info
        self.onStart = onStart
        self.onDismiss = onDismiss
    }

    func show() {
        let width: CGFloat = 460
        let height: CGFloat = 76

        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.level = .floating
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.hidesOnDeactivate = false

        let rootView = MeetingDetectedBannerView(
            info: info,
            durationSeconds: 10,
            onStart: { [weak self] in
                self?.closeInternal(invokeDismiss: false)
                self?.onStart()
            },
            onClose: { [weak self] in
                self?.closeInternal(invokeDismiss: true)
            }
        )
        p.contentView = NSHostingView(rootView: rootView)

        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let vf = screen.visibleFrame
            let x = vf.midX - (width / 2)
            let y = vf.maxY - height - 14
            p.setFrameOrigin(NSPoint(x: x, y: y))
        }

        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            p.animator().alphaValue = 1
        }
        panel = p

        let work = DispatchWorkItem { [weak self] in
            self?.closeInternal(invokeDismiss: true)
        }
        autoCloseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 10.0, execute: work)
    }

    func dismiss() {
        closeInternal(invokeDismiss: false)
    }

    private func closeInternal(invokeDismiss: Bool) {
        autoCloseWork?.cancel()
        autoCloseWork = nil
        guard let p = panel else { return }
        panel = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.20
            p.animator().alphaValue = 0
        }, completionHandler: {
            Task { @MainActor in
                p.orderOut(nil)
                if invokeDismiss { self.onDismiss() }
            }
        })
    }
}

@MainActor
private final class BannerProgressModel: ObservableObject {
    @Published var progress: CGFloat = 1.0
}

private struct MeetingDetectedBannerView: View {
    let info: DetectedMeetingInfo
    let durationSeconds: Double
    let onStart: () -> Void
    let onClose: () -> Void

    @StateObject private var model = BannerProgressModel()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9)
                        .fill(AppTheme.brandGradient)
                        .frame(width: 34, height: 34)
                    Image(systemName: "waveform.and.mic")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Reunião identificada")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.primary)
                    Text("\(info.platform) · \(info.detail)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                Button(action: onStart) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(.white)
                            .frame(width: 6.5, height: 6.5)
                        Text("Gravar")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color(red: 0.71, green: 0.25, blue: 0.26), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Fechar")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            GeometryReader { geo in
                Rectangle()
                    .fill(AppTheme.brandIndigo.opacity(0.55))
                    .frame(width: max(0, geo.size.width * model.progress), height: 2.5)
            }
            .frame(height: 2.5)
        }
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .onAppear {
            withAnimation(.linear(duration: durationSeconds)) {
                model.progress = 0.0
            }
        }
    }
}
