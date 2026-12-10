import BackgroundTasks
import SwiftUI
import UserNotifications
import PocketKit

@main
struct PocketApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = HubModel.shared
    @State private var signing = SigningMonitor()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            HubHomeView()
                .environment(model)
                .environment(signing)
                .task { model.restoreLastModuleIfNeeded() }
                .onOpenURL { model.handleOpenedURL($0) }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                Task {
                    await signing.refresh()
                    await model.refreshModules()
                }
            case .background:
                BackgroundRefresh.schedule()
            default:
                break
            }
        }
    }
}

/// Owns the notification-center delegate: shows banners in the foreground and
/// routes taps to the module that scheduled the notification.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        MainActor.assumeIsolated {
            HubModel.shared.launchModulesIfNeeded()
        }
        BackgroundRefresh.register()
        // A module posts this after renaming things its Siri phrases name (e.g. Glow scenes).
        NotificationCenter.default.addObserver(
            forName: Notification.Name("PocketAppShortcutsChanged"), object: nil, queue: .main
        ) { _ in GeneratedModules.refreshAppShortcuts() }
        return true
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    /// The completion-handler form on purpose: with the `async` form the bridged completion
    /// handler ran off the main thread, UIKit asserted and the app quit to the home screen
    /// on every notification tap. Here routing and the completion both run on the main thread.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let payload = ModuleNotifier.stringPayload(response.notification.request.content.userInfo)
        let actionID: String?
        let dismissed = response.actionIdentifier == UNNotificationDismissActionIdentifier
        switch response.actionIdentifier {
        case UNNotificationDefaultActionIdentifier, UNNotificationDismissActionIdentifier: actionID = nil
        default: actionID = response.actionIdentifier
        }
        nonisolated(unsafe) let complete = completionHandler
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if !dismissed {
                    HubModel.shared.handleNotificationResponse(payload, actionID: actionID)
                }
                complete()
            }
        }
    }
}

/// One opportunistic background refresh task for the whole hub; it runs every
/// module's `onRefresh` handler. iOS decides when (and whether) it runs.
enum BackgroundRefresh {
    static var identifier: String { (Bundle.main.bundleIdentifier ?? "pocket") + ".refresh" }

    /// Must be called before the app finishes launching.
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            schedule()
            let handle = TaskHandle(task: task)
            let work = Task { @MainActor in
                await HubModel.shared.refreshModules()
                handle.task.setTaskCompleted(success: true)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    /// BGTask is not Sendable; it is only touched on the main queue (see `using: .main`).
    private struct TaskHandle: @unchecked Sendable {
        let task: BGTask
    }

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}
