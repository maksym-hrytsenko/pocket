import SwiftUI
import PocketKit

/// Hub state: which modules exist, their contexts, navigation and hub preferences.
/// Holds no module-specific logic.
@MainActor
@Observable
final class HubModel {
    static let shared = HubModel(modules: GeneratedModules.all)

    private enum Keys {
        static let order = "hub.moduleOrder"
        static let reopenLast = "hub.reopenLastModule"
        static let lastModule = "hub.lastModuleID"
    }

    let modules: [ModuleRegistration]

    /// Hub navigation path. Holds a `ModuleRoute` for an open module plus whatever
    /// the module pushes on top of it.
    var path = NavigationPath()
    /// Module shown with `.fullScreen` presentation.
    var fullScreenModule: ModuleRoute?
    /// Module whose settings sheet is visible.
    var settingsModule: ModuleRoute?
    var isHubSettingsPresented = false

    private(set) var order: [String]
    var reopenLastModule: Bool {
        didSet { hubDefaults.set(reopenLastModule, forKey: Keys.reopenLast) }
    }

    @ObservationIgnored private let hubDefaults: UserDefaults
    @ObservationIgnored private var contexts: [String: ModuleContext] = [:]
    @ObservationIgnored private var didRestoreLastModule = false
    @ObservationIgnored private var didLaunchModules = false

    init(modules: [ModuleRegistration], hubDefaults: UserDefaults = .standard) {
        self.modules = modules
        self.hubDefaults = hubDefaults
        self.order = hubDefaults.stringArray(forKey: Keys.order) ?? []
        self.reopenLastModule = hubDefaults.bool(forKey: Keys.reopenLast)
    }

    // MARK: Modules

    /// Modules in the user's order; modules added later go to the end in apps.json order.
    var orderedModules: [ModuleRegistration] {
        let known = order.compactMap { id in modules.first { $0.id == id } }
        let rest = modules.filter { !order.contains($0.id) }
        return known + rest
    }

    func module(_ id: String) -> ModuleRegistration? {
        modules.first { $0.id == id }
    }

    /// Drag-and-drop reorder: puts `id` where `target` is.
    func move(_ id: String, before target: String) {
        var ids = orderedModules.map(\.id)
        guard id != target, let from = ids.firstIndex(of: id), let to = ids.firstIndex(of: target) else { return }
        ids.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        order = ids
        hubDefaults.set(ids, forKey: Keys.order)
    }

    func move(from source: IndexSet, to destination: Int) {
        var ids = orderedModules.map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        order = ids
        hubDefaults.set(ids, forKey: Keys.order)
    }

    /// The single context of a module, created on first use.
    func context(for id: String) -> ModuleContext {
        if let context = contexts[id] { return context }
        let defaults = UserDefaults(suiteName: ModuleContext.defaultsSuiteName(for: id)) ?? .standard
        let support = URL.applicationSupportDirectory.appendingPathComponent("Modules/\(id)", isDirectory: true)
        let context = ModuleContext(
            moduleID: id,
            defaults: defaults,
            storageDirectory: support,
            exitToHub: { [weak self] in self?.closeModules() },
            showSettings: { [weak self] in self?.settingsModule = ModuleRoute(moduleID: id) }
        )
        module(id)?.manifest.settings.registerDefaults(in: defaults)
        contexts[id] = context
        return context
    }

    // MARK: Navigation

    func open(_ id: String) {
        guard let registration = module(id) else { return }
        _ = context(for: id)
        hubDefaults.set(id, forKey: Keys.lastModule)
        settingsModule = nil
        isHubSettingsPresented = false
        let route = ModuleRoute(moduleID: id)
        switch registration.manifest.presentation {
        case .hubNavigation:
            fullScreenModule = nil
            path = NavigationPath([route])
        case .fullScreen:
            path = NavigationPath()
            fullScreenModule = route
        }
    }

    func closeModules() {
        fullScreenModule = nil
        path = NavigationPath()
    }

    /// Opens the last used module once per launch if the user enabled it.
    func restoreLastModuleIfNeeded() {
        guard !didRestoreLastModule else { return }
        didRestoreLastModule = true
        #if DEBUG
        // Development/screenshots: `-openModule <id>` opens a module right after launch.
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-openModule"), index + 1 < arguments.count {
            open(arguments[index + 1])
            return
        }
        #endif
        guard reopenLastModule, path.isEmpty, fullScreenModule == nil,
              let id = hubDefaults.string(forKey: Keys.lastModule) else { return }
        open(id)
    }

    /// Routes a notification response to its module (see `ModuleNotifier.moduleKey`).
    /// A plain tap opens the module; an action button is handled without navigation.
    func handleNotificationResponse(_ payload: [String: String], actionID: String?) {
        guard let id = payload[ModuleNotifier.moduleKey], module(id) != nil else { return }
        var modulePayload = payload
        modulePayload[ModuleNotifier.moduleKey] = nil
        if let actionID {
            guard let localAction = context(for: id).notifier.localID(from: actionID) else { return }
            modulePayload[ModuleNotifier.actionKey] = localAction
        } else {
            didRestoreLastModule = true
            open(id)
        }
        context(for: id).deliverNotificationTap(modulePayload)
    }

    /// Opens the module that declared the file's extension and hands it the file.
    func handleOpenedFile(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        guard let registration = modules.first(where: { $0.fileExtensions.contains(ext) }) else { return }
        didRestoreLastModule = true
        open(registration.id)
        context(for: registration.id).deliverOpenFile(url)
    }

    // MARK: Lifecycle

    /// Gives every module its once-per-launch `didLaunch` call.
    func launchModulesIfNeeded() {
        guard !didLaunchModules else { return }
        didLaunchModules = true
        for registration in modules {
            registration.didLaunch(context: context(for: registration.id))
        }
    }

    /// Runs every module's `onRefresh` handler (app became active, background refresh).
    func refreshModules() async {
        launchModulesIfNeeded()
        for registration in modules {
            await context(for: registration.id).performRefresh()
        }
    }

    /// Clears a module's preferences and re-applies its declared defaults.
    func resetSettings(of id: String) {
        let defaults = context(for: id).defaults
        defaults.removePersistentDomain(forName: ModuleContext.defaultsSuiteName(for: id))
        module(id)?.manifest.settings.registerDefaults(in: defaults)
    }
}
