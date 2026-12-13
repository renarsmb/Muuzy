import SwiftUI
import UIKit

@main
struct MuuzyApp: App {
    @UIApplicationDelegateAdaptor(MuuzyAppDelegate.self) private var delegate


    var body: some Scene {
        WindowGroup {
            MuuzyLaunchView()
        }
    }
}

private struct MuuzyLaunchView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingIntro = true
    @State private var rotating = false

    var body: some View {
        ZStack {
            ContentView()
                .allowsHitTesting(!showingIntro)
                .accessibilityHidden(showingIntro)
            if showingIntro {
                ZStack {
                    PlayerGlassBackdrop()
                    VStack(spacing: 24) {
                        ZStack {
                            Circle().strokeBorder(.primary.opacity(0.13), lineWidth: 2)
                            Circle().trim(from: 0, to: 0.32)
                                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                .rotationEffect(.degrees(rotating ? 270 : -90))
                            Image(systemName: "waveform")
                                .font(.system(size: 28, weight: .semibold))
                        }
                        .frame(width: 76, height: 76)
                        .accessibilityHidden(true)
                        Image("MuuzyWordmark")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 136)
                            .accessibilityLabel("Muuzy")
                    }
                }
                .ignoresSafeArea()
                .transition(.opacity)
                .zIndex(1)
            }
        }
        .task {
            guard showingIntro else { return }
            if !reduceMotion {
                withAnimation(.easeOut(duration: 0.65)) { rotating = true }
                do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
            }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { showingIntro = false }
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
