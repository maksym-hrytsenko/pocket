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
                .onOpenURL { model.handleOpenedFile($0) }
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
        return true
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let payload = ModuleNotifier.stringPayload(response.notification.request.content.userInfo)
        let actionID: String?
        switch response.actionIdentifier {
        case UNNotificationDefaultActionIdentifier: actionID = nil
        case UNNotificationDismissActionIdentifier: return
        default: actionID = response.actionIdentifier
        }
        await MainActor.run {
            HubModel.shared.handleNotificationResponse(payload, actionID: actionID)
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
