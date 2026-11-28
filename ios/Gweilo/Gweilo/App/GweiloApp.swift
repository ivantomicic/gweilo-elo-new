import AVFAudio
import OSLog
import SwiftUI

@main
struct GweiloApp: App {
    @UIApplicationDelegateAdaptor(NotificationAppDelegate.self)
    private var notificationDelegate

    init() {
        // Muted decorative videos still use the audio session. Allow other
        // apps' music to continue when those videos begin playing.
        do {
            try AVAudioSession.sharedInstance().setCategory(.ambient)
        } catch {
            Logger(subsystem: "com.ivantomicic.gweilo", category: "Audio")
                .error("Failed to configure ambient audio session: \(error.localizedDescription, privacy: .public)")
        }

        IPhoneWatchSyncService.shared.activate()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .task {
                    await WidgetPreviewSeeder.seedIfRequested()
                }
        }
    }
}
