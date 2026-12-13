import Combine
import Foundation
import Sparkle
import SwiftUI

/// Owns the app's single Sparkle updater and mirrors the state the UI shows.
/// The feed URL, public EdDSA key and check schedule come from Info.plist.
@MainActor
final class AppUpdater: ObservableObject {
    private let controller: SPUStandardUpdaterController

    /// False while a check or update is in progress, or when the updater isn't running.
    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var automaticallyChecksForUpdates = false
    @Published private(set) var automaticallyDownloadsUpdates = false
    /// False when the binary runs outside a configured .app bundle (e.g. `swift run`),
    /// where starting Sparkle would only show a "failed to start" alert.
    let isAvailable: Bool

    private var observers: [AnyCancellable] = []

    init(bundle: Bundle = .main) {
        isAvailable = bundle.bundleURL.pathExtension == "app"
            && bundle.object(forInfoDictionaryKey: "SUFeedURL") != nil
            && bundle.object(forInfoDictionaryKey: "SUPublicEDKey") != nil
        controller = SPUStandardUpdaterController(startingUpdater: isAvailable, updaterDelegate: nil, userDriverDelegate: nil)
        guard isAvailable else { return }

        let updater = controller.updater
        observe(updater.publisher(for: \.canCheckForUpdates)) { $0.canCheckForUpdates = $1 }
        observe(updater.publisher(for: \.automaticallyChecksForUpdates)) { $0.automaticallyChecksForUpdates = $1 }
        observe(updater.publisher(for: \.automaticallyDownloadsUpdates)) { $0.automaticallyDownloadsUpdates = $1 }
    }

    private func observe(_ publisher: NSObject.KeyValueObservingPublisher<SPUUpdater, Bool>,
                         _ apply: @escaping @MainActor (AppUpdater, Bool) -> Void) {
        publisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    apply(self, value)
                }
            }
            .store(in: &observers)
    }

    func checkForUpdates() {
        guard isAvailable, canCheckForUpdates else { return }
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }

    func setAutomaticallyChecks(_ on: Bool) {
        guard isAvailable else { return }
        controller.updater.automaticallyChecksForUpdates = on
    }

    func setAutomaticallyDownloads(_ on: Bool) {
        guard isAvailable else { return }
        controller.updater.automaticallyDownloadsUpdates = on
    }
}

/// "Check for Updates…" for the app menu, disabled while a check can't start.
struct CheckForUpdatesCommand: View {
    @ObservedObject var updater: AppUpdater

    var body: some View {
        Button("Check for Updates…") { updater.checkForUpdates() }
            .disabled(!updater.canCheckForUpdates)
    }
}
