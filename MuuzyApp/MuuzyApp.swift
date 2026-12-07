import SwiftUI
import UIKit

@main
struct MuuzyApp: App {
    @UIApplicationDelegateAdaptor(MuuzyAppDelegate.self) private var delegate


    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}


final class MuuzyAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == OfflineMusicDownloads.identifier else {
            completionHandler()
            return
        }
        OfflineMusicDownloads.shared.backgroundCompletion = completionHandler
        OfflineMusicDownloads.shared.reconnect()
    }
}
