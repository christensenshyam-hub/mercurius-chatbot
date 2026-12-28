import SwiftUI
import UIKit
import UserNotifications
import AppFeature
import DesignSystem
import EngagementFeature

@main
struct MercuriusApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var environment = AppEnvironment(environment: .production)

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(environment)
                // The look's own style (`BrandAppearance`) for the whole
                // window, so alerts, the keyboard and the system's sheets have
                // it too, also where `-BrandLook` asks for the other look than
                // Info.plist's `UIUserInterfaceStyle`. The scheme is
                // `RootView`'s to set: one out here would win over it, and
                // First Light needs a light clock over its night sky.
                .background(WindowStyle())
        }
    }
}

/// Gives the window it is in the look's style.
private struct WindowStyle: UIViewRepresentable {
    final class Marker: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            window?.overrideUserInterfaceStyle = BrandAppearance.interfaceStyle
        }
    }

    func makeUIView(context: Context) -> Marker {
        let marker = Marker()
        marker.isUserInteractionEnabled = false
        marker.isAccessibilityElement = false
        return marker
    }

    func updateUIView(_ marker: Marker, context: Context) {}
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // The delegate must be in place before launch finishes, or the tap
        // that cold-launched the app is never delivered to the router.
        UNUserNotificationCenter.current().delegate = NotificationRouter.shared
        return true
    }

    /// Before the first view exists: whether a link, a reminder or a shortcut
    /// opened the app. The opening of a first launch stays out of its way.
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if !options.urlContexts.isEmpty || !options.userActivities.isEmpty || options.notificationResponse != nil
            || options.shortcutItem != nil {
            LaunchRoute.isRouted = true
        }
        return UISceneConfiguration(name: nil, sessionRole: session.role)
    }
}
