import Foundation
import Observation
import PocketKit

/// Tracks when the hub's provisioning profile expires (7 days with a free Apple ID)
/// and keeps two local reminders scheduled before that moment.
@MainActor
@Observable
final class SigningMonitor {
    /// Hub-owned notifications use the same scoped notifier as modules,
    /// under an id no module can take (tools/pocket.py rejects it).
    static let notifierID = "pocket-hub"

    /// Shows the in-app warning this long before expiry.
    static let warningInterval: TimeInterval = 2 * 24 * 3600

    private(set) var expirationDate: Date?

    @ObservationIgnored private let notifier = ModuleNotifier(
        moduleID: SigningMonitor.notifierID,
        moduleName: String(localized: "hub.title")
    )
    @ObservationIgnored private var didAskForPermission = false

    init() {
        expirationDate = Self.readExpirationDate()
    }

    var isExpiringSoon: Bool {
        guard let expirationDate else { return false }
        return expirationDate.timeIntervalSinceNow < Self.warningInterval
    }

    func refresh() async {
        expirationDate = Self.readExpirationDate()
        guard let expirationDate else { return }
        if !didAskForPermission {
            didAskForPermission = true
            await notifier.requestAuthorization()
        }
        await scheduleReminders(before: expirationDate)
    }

    private func scheduleReminders(before expiry: Date) async {
        let reminders: [(id: String, date: Date, body: String)] = [
            ("signing.day", expiry.addingTimeInterval(-24 * 3600), String(localized: "signing.notification.day")),
            ("signing.hours", expiry.addingTimeInterval(-3 * 3600), String(localized: "signing.notification.hours")),
        ]
        notifier.cancel(ids: reminders.map(\.id))
        for reminder in reminders where reminder.date > .now {
            let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.date)
            try? await notifier.schedule(
                id: reminder.id,
                title: String(localized: "signing.notification.title"),
                body: reminder.body,
                trigger: .calendar(components, repeats: false)
            )
        }
    }

    /// Reads `ExpirationDate` from the embedded provisioning profile. The profile is a
    /// CMS-signed blob with a plain XML plist inside; nil on the simulator and for App Store builds.
    nonisolated static func readExpirationDate(bundle: Bundle = .main) -> Date? {
        guard let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex)
        else { return nil }
        let plistData = data.subdata(in: start.lowerBound..<end.upperBound)
        let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any]
        return plist?["ExpirationDate"] as? Date
    }
}
