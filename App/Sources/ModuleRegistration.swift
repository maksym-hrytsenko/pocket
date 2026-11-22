import SwiftUI
import PocketKit

/// Where a compiled-in module came from. Filled in by `tools/pocket.py generate`.
struct ModuleSource: Sendable {
    /// Git remote of the module repository.
    var repo: String
    /// Branch or tag that was synced.
    var ref: String
    /// Short commit hash; ends with "+local" when built from a working copy.
    var commit: String
    /// Commit date (ISO 8601) or sync date for local copies.
    var date: String
}

/// Type-erased handle to one `HubModule`. The generated `GeneratedModules.all`
/// is the only place that creates these; the rest of the hub works with them only.
@MainActor
struct ModuleRegistration: Identifiable {
    let id: String
    let permissions: [ModulePermission]
    /// Extensions of files this module opens (from `documentTypes` in pocket-module.json).
    let fileExtensions: [String]
    let source: ModuleSource
    private let manifestProvider: @MainActor () -> ModuleManifest
    private let rootViewBuilder: @MainActor (ModuleContext) -> AnyView
    private let launchHandler: @MainActor (ModuleContext) -> Void

    init<Module: HubModule>(
        _ module: Module.Type,
        id: String,
        permissions: [ModulePermission],
        fileExtensions: [String] = [],
        source: ModuleSource
    ) {
        self.id = id
        self.permissions = permissions
        self.fileExtensions = fileExtensions
        self.source = source
        self.manifestProvider = { Module.manifest }
        self.rootViewBuilder = { AnyView(Module.makeRootView(context: $0)) }
        self.launchHandler = { Module.didLaunch(context: $0) }
    }

    var manifest: ModuleManifest { manifestProvider() }

    func makeRootView(context: ModuleContext) -> AnyView {
        rootViewBuilder(context)
    }

    func didLaunch(context: ModuleContext) {
        launchHandler(context)
    }
}

/// Navigation value that opens a module inside the hub navigation stack.
struct ModuleRoute: Hashable {
    let moduleID: String
}
