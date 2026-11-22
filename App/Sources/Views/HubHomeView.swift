import SwiftUI
import PocketKit

/// The hub's only real screen, styled like an open iOS home-screen folder:
/// a blurred backdrop, the folder name and a translucent panel with app icons.
/// Opening a module zooms it out of its icon.
struct HubHomeView: View {
    @Environment(HubModel.self) private var model
    @Environment(SigningMonitor.self) private var signing
    @Namespace private var zoom

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.path) {
            ZStack {
                FolderBackdrop()
                ScrollView {
                    VStack(spacing: 24) {
                        if signing.isExpiringSoon, let expiry = signing.expirationDate {
                            SigningBanner(expirationDate: expiry)
                                .padding(16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                        }
                        Text("hub.title")
                            .font(.system(size: 34, weight: .bold))
                            .foregroundStyle(.primary)
                            .padding(.top, 8)
                        if model.modules.isEmpty {
                            ContentUnavailableView(
                                "hub.empty.title",
                                systemImage: "square.grid.3x3.square",
                                description: Text("hub.empty.message")
                            )
                        } else {
                            FolderPanel(zoom: zoom)
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.top, 56)
                    .padding(.bottom, 32)
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .toolbar(.hidden, for: .navigationBar)
            .overlay(alignment: .topTrailing) {
                Button { model.isHubSettingsPresented = true } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .background(.thinMaterial, in: Circle())
                }
                .accessibilityLabel(Text("hub.settings"))
                .padding(.trailing, 16)
                .padding(.top, 4)
            }
            .navigationDestination(for: ModuleRoute.self) { route in
                ModuleScreen(route: route)
                    .navigationTransition(.zoom(sourceID: route.moduleID, in: zoom))
            }
        }
        .fullScreenCover(item: $model.fullScreenModule) { route in
            if let registration = model.module(route.moduleID) {
                registration.makeRootView(context: model.context(for: route.moduleID))
                    .moduleSettingsSheet()
                    .navigationTransition(.zoom(sourceID: route.moduleID, in: zoom))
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

/// Blurred, softly colored backdrop standing in for the home-screen wallpaper.
private struct FolderBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Color(.systemBackground)
            Circle().fill(Color.accentColor.opacity(0.55)).frame(width: 360).offset(x: -140, y: -260)
            Circle().fill(Color.teal.opacity(0.45)).frame(width: 320).offset(x: 160, y: 40)
            Circle().fill(Color.indigo.opacity(0.40)).frame(width: 380).offset(x: -80, y: 360)
        }
        .blur(radius: 90)
        .overlay(colorScheme == .dark ? Color.black.opacity(0.35) : Color.white.opacity(0.15))
        .ignoresSafeArea()
    }
}

/// The translucent folder panel with a 3-column icon grid. Long-press an icon for
/// its settings; drag it onto another icon to reorder.
private struct FolderPanel: View {
    @Environment(HubModel.self) private var model
    let zoom: Namespace.ID

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 3)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 22) {
            ForEach(model.orderedModules) { registration in
                FolderIcon(registration: registration, zoom: zoom)
                    .draggable(registration.id)
                    .dropDestination(for: String.self) { items, _ in
                        guard let dragged = items.first else { return false }
                        withAnimation(.snappy) { model.move(dragged, before: registration.id) }
                        return true
                    }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 26)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 38, style: .continuous))
        .shadow(color: .black.opacity(0.08), radius: 20, y: 8)
    }
}

private struct FolderIcon: View {
    @Environment(HubModel.self) private var model
    let registration: ModuleRegistration
    let zoom: Namespace.ID

    var body: some View {
        let manifest = registration.manifest
        Button { model.open(registration.id) } label: {
            VStack(spacing: 6) {
                ModuleIconView(icon: manifest.icon, size: 64)
                    .matchedTransitionSource(id: registration.id, in: zoom) { source in
                        source.clipShape(RoundedRectangle(cornerRadius: 64 * 0.225, style: .continuous))
                    }
                Text(manifest.name)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(IconPressStyle())
        .accessibilityLabel(Text(manifest.name))
        .accessibilityHint(Text(manifest.summary))
        .contextMenu {
            Button { model.settingsModule = ModuleRoute(moduleID: registration.id) } label: {
                Label("module.settings.title", systemImage: "slider.horizontal.3")
            }
        } preview: {
            HStack(spacing: 14) {
                ModuleIconView(icon: manifest.icon, size: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(manifest.name).font(.headline)
                    if !manifest.summary.isEmpty {
                        Text(manifest.summary).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(16)
        }
    }
}

/// Slight shrink while pressed, like home-screen icons.
private struct IconPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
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

/// A module icon with the iOS app-icon shape: the module's own image when it has
/// one, otherwise its SF Symbol on a tinted square.
struct ModuleIconView: View {
    let icon: ModuleIcon
    var size: CGFloat = 44

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
        Group {
            if let image = Self.image(for: icon) {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                shape
                    .fill(icon.tint.gradient)
                    .overlay {
                        Image(systemName: icon.symbol)
                            .font(.system(size: size * 0.5, weight: .semibold))
                            .foregroundStyle(.white)
                    }
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.08), lineWidth: 0.5))
        .accessibilityHidden(true)
    }

    private static func image(for icon: ModuleIcon) -> UIImage? {
        guard let name = icon.imageName, let bundle = icon.imageBundle else { return nil }
        return UIImage(named: name, in: bundle, compatibleWith: nil)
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
