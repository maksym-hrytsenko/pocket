import SwiftUI
import PocketKit

/// The hub's only real screen: the list of embedded modules.
struct HubHomeView: View {
    @Environment(HubModel.self) private var model
    @Environment(SigningMonitor.self) private var signing

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.path) {
            List {
                if signing.isExpiringSoon, let expiry = signing.expirationDate {
                    Section { SigningBanner(expirationDate: expiry) }
                }
                Section {
                    ForEach(model.orderedModules) { registration in
                        ModuleRow(registration: registration)
                    }
                    .onMove { model.move(from: $0, to: $1) }
                }
            }
            .overlay {
                if model.modules.isEmpty {
                    ContentUnavailableView(
                        "hub.empty.title",
                        systemImage: "square.grid.3x3.square",
                        description: Text("hub.empty.message")
                    )
                }
            }
            .navigationTitle("hub.title")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { model.isHubSettingsPresented = true } label: {
                        Label("hub.settings", systemImage: "gearshape")
                    }
                }
                if model.modules.count > 1 {
                    ToolbarItem(placement: .topBarLeading) { EditButton() }
                }
            }
            .navigationDestination(for: ModuleRoute.self) { route in
                ModuleScreen(route: route)
            }
        }
        .fullScreenCover(item: $model.fullScreenModule) { route in
            if let registration = model.module(route.moduleID) {
                registration.makeRootView(context: model.context(for: route.moduleID))
                    .moduleSettingsSheet()
            }
        }
        .sheet(isPresented: $model.isHubSettingsPresented) {
            HubSettingsView()
        }
        .moduleSettingsSheet(when: model.fullScreenModule == nil)
    }
}

extension ModuleRoute: Identifiable {
    var id: String { moduleID }
}

private struct ModuleRow: View {
    @Environment(HubModel.self) private var model
    let registration: ModuleRegistration

    var body: some View {
        let manifest = registration.manifest
        Button { model.open(registration.id) } label: {
            HStack(spacing: 14) {
                ModuleIconView(icon: manifest.icon, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(manifest.name)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    if !manifest.summary.isEmpty {
                        Text(manifest.summary)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { model.settingsModule = ModuleRoute(moduleID: registration.id) } label: {
                Label("module.settings.title", systemImage: "slider.horizontal.3")
            }
        }
    }
}

/// A module opened inside the hub navigation stack (`.hubNavigation` presentation).
private struct ModuleScreen: View {
    @Environment(HubModel.self) private var model
    let route: ModuleRoute

    var body: some View {
        if let registration = model.module(route.moduleID) {
            let manifest = registration.manifest
            registration.makeRootView(context: model.context(for: route.moduleID))
                .navigationTitle(manifest.name)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { model.settingsModule = route } label: {
                            Label("module.settings.title", systemImage: "slider.horizontal.3")
                        }
                    }
                }
        }
    }
}

struct ModuleIconView: View {
    let icon: ModuleIcon
    var size: CGFloat = 44

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(icon.tint.gradient)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: icon.symbol)
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}

private struct SigningBanner: View {
    let expirationDate: Date

    var body: some View {
        let expired = expirationDate < .now
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(expired ? "signing.banner.expired" : "signing.banner.soon")
                    .font(.headline)
                if !expired {
                    Text(expirationDate, style: .relative)
                        .font(.subheadline.monospacedDigit())
                }
                Text("signing.banner.hint")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: expired ? "xmark.seal.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(expired ? .red : .orange)
        }
    }
}

private extension View {
    /// Presents the settings sheet of `HubModel.settingsModule`. Attached both to the
    /// hub (when no full-screen module is shown) and inside a full-screen module.
    func moduleSettingsSheet(when enabled: Bool = true) -> some View {
        modifier(ModuleSettingsSheet(enabled: enabled))
    }
}

private struct ModuleSettingsSheet: ViewModifier {
    @Environment(HubModel.self) private var model
    let enabled: Bool

    func body(content: Content) -> some View {
        @Bindable var model = model
        content.sheet(item: enabled ? $model.settingsModule : .constant(nil)) { route in
            NavigationStack {
                ModuleSettingsView(moduleID: route.moduleID)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("hub.done") { model.settingsModule = nil }
                        }
                    }
            }
        }
    }
}
