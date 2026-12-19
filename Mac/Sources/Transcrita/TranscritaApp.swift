import AppKit
import SwiftUI

@main
struct TranscritaApp: App {
    @StateObject private var settings: AppSettings
    @StateObject private var store: MeetingStore
    @StateObject private var viewModel: MeetingSessionViewModel

    init() {
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--echotest"), idx + 2 < args.count {
            let sys = args[idx + 1]
            let mode = args[idx + 2]
            Task.detached {
                await SelfTest.runEcho(systemPath: sys, micMode: mode)
                exit(0)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 60) { exit(2) }
        }

        if let idx = args.firstIndex(of: "--selftest"), idx + 1 < args.count {
            let path = args[idx + 1]
            let gain = (idx + 2 < args.count ? Float(args[idx + 2]) : nil) ?? 1.0
            Task.detached {
                await SelfTest.run(path: path, gain: gain)
                exit(0)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 120) { exit(2) }
        }

        let appSettings = AppSettings()
        SpeakerProfileStore.shared.setStorageDirectory(appSettings.effectiveDataDirectory, migrateExisting: false)
        let meetingStore = MeetingStore(rootDirectory: appSettings.effectiveDataDirectory)
        _settings = StateObject(wrappedValue: appSettings)
        _store = StateObject(wrappedValue: meetingStore)
        _viewModel = StateObject(wrappedValue: MeetingSessionViewModel(settings: appSettings, store: meetingStore))

        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup {
            ContentView(viewModel: viewModel)
                .frame(minWidth: 1020, minHeight: 620)
                .preferredColorScheme(preferredScheme)
        }
        .windowStyle(.hiddenTitleBar)
    }

    private var preferredScheme: ColorScheme? {
        switch settings.appearanceMode {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}
