import Foundation

/// Vozes cadastradas, salvas localmente em ~/Library/Application Support/Transcrita/speakers.json
@MainActor
final class SpeakerProfileStore: ObservableObject {
    static let shared = SpeakerProfileStore()

    @Published private(set) var profiles: [SpeakerProfile] = []

    private var fileURL: URL

    private init() {
        let dir = AppSettings.defaultDataDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("speakers.json")
        reload()
    }

    func setStorageDirectory(_ root: URL, migrateExisting: Bool) {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let target = root.appendingPathComponent("speakers.json")
        if migrateExisting, target != fileURL, FileManager.default.fileExists(atPath: fileURL.path) {
            if !FileManager.default.fileExists(atPath: target.path) {
                try? FileManager.default.copyItem(at: fileURL, to: target)
            }
        }
        fileURL = target
        reload()
    }

    private func reload() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([SpeakerProfile].self, from: data) {
            profiles = decoded
        } else {
            profiles = []
        }
    }

    /// Cria ou atualiza (média ponderada) a voz de uma pessoa.
    func upsert(name: String, centroid: [Float], count: Int) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, centroid.count == VoiceFeatures.dimension else { return }
        if let i = profiles.firstIndex(where: { $0.name.caseInsensitiveCompare(clean) == .orderedSame }) {
            let old = Float(min(profiles[i].count, 40))
            let add = Float(max(count, 1))
            for k in 0..<centroid.count {
                profiles[i].centroid[k] = (profiles[i].centroid[k] * old + centroid[k] * add) / (old + add)
            }
            profiles[i].count += count
        } else {
            profiles.append(SpeakerProfile(name: clean, centroid: centroid, count: max(count, 1)))
        }
        save()
    }

    func delete(_ id: UUID) {
        profiles.removeAll { $0.id == id }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(profiles) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
