import SwiftUI
import PocketKit

/// Hub-rendered settings of one module: the settings declared in its manifest,
/// its notifications and where its code came from.
struct ModuleSettingsView: View {
    @Environment(HubModel.self) private var model
    let moduleID: String

    @State private var pendingNotifications: Int?
    @State private var isResetConfirmationPresented = false
    @State private var resetCount = 0

    var body: some View {
        if let registration = model.module(moduleID) {
            let manifest = registration.manifest
            let context = model.context(for: moduleID)
            Form {
                Section {
                    HStack(spacing: 14) {
                        ModuleIconView(icon: manifest.icon, size: 52)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(manifest.name).font(.title3.weight(.semibold))
                            if !manifest.summary.isEmpty {
                                Text(manifest.summary).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                if manifest.settings.isEmpty {
                    Section { Text("module.settings.empty").foregroundStyle(.secondary) }
                } else {
                    ForEach(manifest.settings) { setting in
                        Section {
                            SettingControl(setting: setting, defaults: context.defaults)
                        } footer: {
                            if let footer = setting.footer { Text(footer) }
                        }
                    }
                    .id(resetCount)
                }

                Section("module.notifications") {
                    LabeledContent("module.notifications.pending") {
                        Text(pendingNotifications.map(String.init) ?? "…")
                    }
                    Button("module.notifications.cancelAll", role: .destructive) {
                        Task {
                            await context.notifier.cancelAll()
                            pendingNotifications = await context.notifier.pendingIDs().count
                        }
                    }
                    .disabled((pendingNotifications ?? 0) == 0)
                }

                Section("module.info") {
                    LabeledContent("module.info.id", value: registration.id)
                    LabeledContent("module.info.commit", value: registration.source.commit)
                    LabeledContent("module.info.ref", value: registration.source.ref)
                    LabeledContent("module.info.date", value: registration.source.date)
                    if !registration.permissions.isEmpty {
                        LabeledContent("module.info.permissions") {
                            Text(registration.permissions.map(\.localizedName).joined(separator: ", "))
                        }
                    }
                    Text(registration.source.repo)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                if !manifest.settings.isEmpty {
                    Section {
                        Button("module.settings.reset", role: .destructive) {
                            isResetConfirmationPresented = true
                        }
                    }
                }
            }
            .navigationTitle("module.settings.title")
            .navigationBarTitleDisplayMode(.inline)
            .task { pendingNotifications = await context.notifier.pendingIDs().count }
            .confirmationDialog("module.settings.reset.confirm", isPresented: $isResetConfirmationPresented, titleVisibility: .visible) {
                Button("module.settings.reset", role: .destructive) {
                    model.resetSettings(of: moduleID)
                    resetCount += 1
                }
            }
        }
    }
}

/// One declared setting bound straight to the module's `UserDefaults` suite.
private struct SettingControl: View {
    let setting: ModuleSetting
    let defaults: UserDefaults

    var body: some View {
        switch setting.kind {
        case .toggle(let defaultValue):
            ToggleSetting(title: setting.title, storage: AppStorage(wrappedValue: defaultValue, setting.key, store: defaults))
        case .stepper(let range, let step, let defaultValue, let valueLabel):
            StepperSetting(title: setting.title, range: range, step: step, valueLabel: valueLabel,
                           storage: AppStorage(wrappedValue: defaultValue, setting.key, store: defaults))
        case .choice(let options, let defaultValue):
            ChoiceSetting(title: setting.title, options: options,
                          storage: AppStorage(wrappedValue: defaultValue, setting.key, store: defaults))
        case .text(let defaultValue, let placeholder):
            TextSetting(title: setting.title, placeholder: placeholder,
                        storage: AppStorage(wrappedValue: defaultValue, setting.key, store: defaults))
        }
    }
}

private struct ToggleSetting: View {
    let title: String
    @AppStorage var value: Bool

    init(title: String, storage: AppStorage<Bool>) {
        self.title = title
        _value = storage
    }

    var body: some View { Toggle(title, isOn: $value) }
}

private struct StepperSetting: View {
    let title: String
    let range: ClosedRange<Int>
    let step: Int
    let valueLabel: @Sendable (Int) -> String
    @AppStorage var value: Int

    init(title: String, range: ClosedRange<Int>, step: Int, valueLabel: @escaping @Sendable (Int) -> String, storage: AppStorage<Int>) {
        self.title = title
        self.range = range
        self.step = step
        self.valueLabel = valueLabel
        _value = storage
    }

    var body: some View {
        Stepper(value: $value, in: range, step: step) {
            LabeledContent(title, value: valueLabel(value))
        }
    }
}

private struct ChoiceSetting: View {
    let title: String
    let options: [ModuleSetting.Option]
    @AppStorage var value: String

    init(title: String, options: [ModuleSetting.Option], storage: AppStorage<String>) {
        self.title = title
        self.options = options
        _value = storage
    }

    var body: some View {
        Picker(title, selection: $value) {
            ForEach(options, id: \.value) { Text($0.title).tag($0.value) }
        }
    }
}

private struct TextSetting: View {
    let title: String
    let placeholder: String
    @AppStorage var value: String

    init(title: String, placeholder: String, storage: AppStorage<String>) {
        self.title = title
        self.placeholder = placeholder
        _value = storage
    }

    var body: some View {
        LabeledContent(title) {
            TextField(placeholder, text: $value)
                .multilineTextAlignment(.trailing)
        }
    }
}

extension ModulePermission {
    var localizedName: String {
        switch self {
        case .notifications: String(localized: "permission.notifications")
        case .camera: String(localized: "permission.camera")
        case .microphone: String(localized: "permission.microphone")
        case .photos: String(localized: "permission.photos")
        case .photosAdd: String(localized: "permission.photosAdd")
        case .location: String(localized: "permission.location")
        case .contacts: String(localized: "permission.contacts")
        case .calendar: String(localized: "permission.calendar")
        case .reminders: String(localized: "permission.reminders")
        case .motion: String(localized: "permission.motion")
        case .health: String(localized: "permission.health")
        case .speech: String(localized: "permission.speech")
        case .faceID: String(localized: "permission.faceID")
        case .bluetooth: String(localized: "permission.bluetooth")
        case .localNetwork: String(localized: "permission.localNetwork")
        case .mediaLibrary: String(localized: "permission.mediaLibrary")
        }
    }
}
