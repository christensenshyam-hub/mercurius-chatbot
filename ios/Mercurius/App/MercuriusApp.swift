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
                // Dark only (`BrandAppearance`): the same scheme `RootView`
                // applies, here at the window's root too. Info.plist's
                // `UIUserInterfaceStyle = Dark` covers the launch and the
                // system's own sheets and keyboard. (There is no student
                // choice any more for this to override.)
                .preferredColorScheme(BrandAppearance.colorScheme)
        }
    }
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

    // Home Screen quick actions. One that cold-launches the app arrives in
    // the connection options; the router holds it until the entry view is
    // listening. One chosen while the app is running reaches the scene
    // delegate below.
    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        if let item = options.shortcutItem {
            AppShortcutRouter.shared.open(shortcutItemType: item.type)
        }
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = QuickActionSceneDelegate.self
        return configuration
    }
}

/// Receives a quick action chosen while the app is already running. SwiftUI
/// still owns the window; this class only adds the quick-action callback.
final class QuickActionSceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(
        _ windowScene: UIWindowScene,
        performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(AppShortcutRouter.shared.open(shortcutItemType: shortcutItem.type))
    }
}
