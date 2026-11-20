import SwiftUI
import UserNotifications

/// Settings of the hub itself: language, startup, notifications, signing, module list.
struct HubSettingsView: View {
    @Environment(HubModel.self) private var model
    @Environment(SigningMonitor.self) private var signing
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    @State private var notificationStatus: UNAuthorizationStatus?

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    Button { openSystemSettings() } label: {
                        LabeledContent("settings.language", value: currentLanguageName)
                    }
                    .foregroundStyle(.primary)
                    Toggle("settings.reopenLast", isOn: $model.reopenLastModule)
                } header: {
                    Text("settings.general")
                } footer: {
                    Text("settings.language.footer")
                }

                Section("settings.notifications") {
                    LabeledContent("settings.notifications.status", value: notificationStatusText)
                    if notificationStatus == .notDetermined {
                        Button("settings.notifications.request") {
                            Task {
                                _ = try? await UNUserNotificationCenter.current()
                                    .requestAuthorization(options: [.alert, .sound, .badge])
                                await loadNotificationStatus()
                            }
                        }
                    } else {
                        Button("settings.openSystemSettings") { openSystemSettings() }
                    }
                }

                Section {
                    if let expiry = signing.expirationDate {
                        LabeledContent("settings.signing.validUntil") {
                            Text(expiry, format: .dateTime.day().month().hour().minute())
                                .foregroundStyle(signing.isExpiringSoon ? .orange : .secondary)
                        }
                    } else {
                        Text("settings.signing.unknown").foregroundStyle(.secondary)
                    }
                } header: {
                    Text("settings.signing")
                } footer: {
                    Text("settings.signing.footer")
                }

                if !model.modules.isEmpty {
                    Section("settings.modules") {
                        ForEach(model.orderedModules) { registration in
                            NavigationLink {
                                ModuleSettingsView(moduleID: registration.id)
                            } label: {
                                Label {
                                    Text(registration.manifest.name)
                                } icon: {
                                    ModuleIconView(icon: registration.manifest.icon, size: 28)
                                }
                            }
                        }
                    }
                }

                Section("settings.about") {
                    LabeledContent("settings.about.version", value: appVersion)
                    LabeledContent("settings.about.built", value: GeneratedModules.buildDate)
                    LabeledContent("settings.about.source", value: GeneratedModules.syncMode)
                }
            }
            .navigationTitle("hub.settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("hub.done") { dismiss() }
                }
            }
            .task { await loadNotificationStatus() }
        }
    }

    private var currentLanguageName: String {
        let code = Bundle.main.preferredLocalizations.first ?? "uk"
        return Locale.current.localizedString(forLanguageCode: code)?.capitalized ?? code
    }

    private var notificationStatusText: String {
        switch notificationStatus {
        case .authorized, .provisional, .ephemeral: String(localized: "settings.notifications.allowed")
        case .denied: String(localized: "settings.notifications.denied")
        case .notDetermined: String(localized: "settings.notifications.notDetermined")
        case nil: "…"
        @unknown default: "…"
        }
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    private func loadNotificationStatus() async {
        notificationStatus = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    private func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            openURL(url)
        }
    }
}
