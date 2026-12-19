import AppKit
import SwiftUI

enum AppTheme {
    private static func adaptive(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = isDark ? dark : light
            return NSColor(calibratedRed: c.0, green: c.1, blue: c.2, alpha: 1.0)
        })
    }

    // Paleta adaptativa suave para Modo Claro e Modo Escuro (sem neon e sem cinza pesado)
    static let brandIndigo = adaptive(light: (0.29, 0.37, 0.54), dark: (0.50, 0.60, 0.80))
    static let brandViolet = adaptive(light: (0.41, 0.39, 0.57), dark: (0.62, 0.60, 0.80))
    static let inkDark = adaptive(light: (0.16, 0.18, 0.22), dark: (0.24, 0.27, 0.33))
    static let recordRed = adaptive(light: (0.76, 0.28, 0.30), dark: (0.86, 0.45, 0.46))
    static let softSage = adaptive(light: (0.22, 0.50, 0.39), dark: (0.40, 0.70, 0.56))
    static let softAmber = adaptive(light: (0.68, 0.47, 0.20), dark: (0.84, 0.65, 0.38))
    static let softTeal = adaptive(light: (0.22, 0.47, 0.51), dark: (0.42, 0.68, 0.72))

    static let brandGradient = LinearGradient(
        colors: [brandIndigo, brandViolet],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let canvasBg = adaptive(light: (0.965, 0.969, 0.976), dark: (0.082, 0.086, 0.098))
    static let cardBg = adaptive(light: (1.000, 1.000, 1.000), dark: (0.118, 0.125, 0.145))
    static let subtleSurface = adaptive(light: (0.941, 0.949, 0.961), dark: (0.149, 0.161, 0.192))
    static let cardRadius: CGFloat = 12
}

extension ProjectStatus {
    var color: Color {
        switch self {
        case .development: return AppTheme.brandIndigo
        case .blocked: return AppTheme.recordRed
        case .delivered: return AppTheme.softSage
        case .cancelled: return .secondary
        }
    }

    var icon: String {
        switch self {
        case .development: return "hammer.fill"
        case .blocked: return "hand.raised.fill"
        case .delivered: return "checkmark.seal.fill"
        case .cancelled: return "xmark.octagon.fill"
        }
    }
}

/// ClickUp-style colored square letter badge (e.g. D, E, P)
struct SpaceLetterBadge: View {
    let text: String
    let color: Color
    var size: CGFloat = 20

    private var initial: String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(1)).uppercased().isEmpty ? "•" : String(trimmed.prefix(1)).uppercased()
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6)
                .fill(color.opacity(0.14))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(color.opacity(0.24), lineWidth: 1))
                .frame(width: size, height: size)
            Text(initial)
                .font(.system(size: size * 0.54, weight: .bold))
                .foregroundStyle(color)
        }
    }
}

/// Print 2 style solid dark primary action button ("Export", "Send")
struct SolidDarkButtonStyle: ButtonStyle {
    var disabled: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(disabled ? Color.gray.opacity(0.4) : AppTheme.inkDark.opacity(configuration.isPressed ? 0.8 : 1.0))
            )
    }
}

/// Print 1 style audio waveform strip
struct WaveformStripView: View {
    let level: Float
    let tint: Color
    var barCount: Int = 28

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(0..<barCount, id: \.self) { idx in
                let pattern = sin(Double(idx) * 0.65) * 0.5 + 0.5
                let activeThreshold = Double(idx) / Double(barCount)
                let isLit = Double(level) * 1.4 >= activeThreshold
                let height = max(4, CGFloat(6 + pattern * 16 * (isLit ? 1.0 : 0.45)))
                Capsule()
                    .fill(isLit ? tint : Color.secondary.opacity(0.25))
                    .frame(width: 2.5, height: height)
            }
        }
        .frame(height: 24)
    }
}

struct ProjectStatusBadge: View {
    let status: ProjectStatus

    var body: some View {
        Label(status.rawValue, systemImage: status.icon)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(status.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(status.color.opacity(0.25), lineWidth: 1))
            .foregroundStyle(status.color)
    }
}

struct MeetingKindBadge: View {
    let kind: MeetingKind

    private var info: (label: String, icon: String, color: Color) {
        switch kind {
        case .live: return ("Ao vivo", "mic.fill", AppTheme.brandIndigo)
        case .video: return ("Vídeo", "film", AppTheme.brandViolet)
        case .text: return ("Texto", "doc.text", AppTheme.softTeal)
        case .combined: return ("Combinado", "square.stack.3d.up.fill", AppTheme.softSage)
        }
    }

    var body: some View {
        Label(info.label, systemImage: info.icon)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(info.color.opacity(0.11), in: RoundedRectangle(cornerRadius: 5))
            .foregroundStyle(info.color)
    }
}

struct StatPillCard: View {
    let title: String
    let value: String
    let icon: String
    let tint: Color

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(tint.opacity(0.12))
                    .frame(width: 32, height: 32)
                Image(systemName: icon)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.headline.weight(.bold))
                    .monospacedDigit()
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(AppTheme.cardBg, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }
}

@MainActor
private final class TagEditorUIState: ObservableObject {
    @Published var isAdding: Bool = false
    @Published var draft: String = ""
}

struct TagChipsView: View {
    let tags: [String]
    var suggestions: [String] = []
    var onAdd: ((String) -> Void)?
    var onRemove: ((String) -> Void)?

    @StateObject private var ui = TagEditorUIState()

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(tags, id: \.self) { tag in
                    HStack(spacing: 4) {
                        Text("#\(tag)")
                            .font(.caption.weight(.medium))
                        if let onRemove {
                            Button {
                                onRemove(tag)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(AppTheme.brandIndigo.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                    .foregroundStyle(AppTheme.brandIndigo)
                }

                if let onAdd {
                    if ui.isAdding {
                        HStack(spacing: 4) {
                            TextField("nova tag", text: $ui.draft)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 110)
                                .controlSize(.small)
                                .onSubmit { commit(onAdd) }
                            Button("OK") { commit(onAdd) }
                                .controlSize(.small)
                            Button {
                                ui.draft = ""
                                ui.isAdding = false
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    } else {
                        Menu {
                            Button("+ Nova tag...") { ui.isAdding = true }
                            let available = suggestions.filter { s in
                                !tags.contains { $0.caseInsensitiveCompare(s) == .orderedSame }
                            }
                            if !available.isEmpty {
                                Divider()
                                ForEach(available, id: \.self) { s in
                                    Button("#\(s)") { onAdd(s) }
                                }
                            }
                        } label: {
                            Label("Tag", systemImage: "plus")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                }
            }
        }
    }

    private func commit(_ onAdd: (String) -> Void) {
        let clean = ui.draft.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        if !clean.isEmpty { onAdd(clean) }
        ui.draft = ""
        ui.isAdding = false
    }
}

struct SectionCard<Content: View>: View {
    let title: String
    let icon: String
    var tint: Color = AppTheme.brandIndigo
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.subheadline.weight(.bold))
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: AppTheme.cardRadius)
                .fill(AppTheme.cardBg)
                .shadow(color: Color.black.opacity(0.03), radius: 5, x: 0, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.cardRadius)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}
