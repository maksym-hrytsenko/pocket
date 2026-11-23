import SwiftUI
import PocketKit

/// Renders each module's icon to a PNG that `ModuleNotifier` attaches to the
/// module's notifications. iOS always draws the hub's own icon in a notification's
/// header; the attachment thumbnail is the closest supported way to show which
/// embedded app a notification comes from.
@MainActor
enum NotificationIcons {
    /// Edge of the rendered PNG in pixels; iOS shows the thumbnail at about 40 pt.
    private static let pixelSize: CGFloat = 180

    static var directory: URL {
        URL.cachesDirectory.appendingPathComponent("NotificationIcons", isDirectory: true)
    }

    /// Where the icon of a module lives. The file may not exist yet: the notifier
    /// then sends the notification without a thumbnail.
    static func fileURL(for moduleID: String) -> URL {
        directory.appendingPathComponent("\(moduleID).png")
    }

    /// Writes the icon of every module. Cheap (a handful of small images) and run
    /// on each launch, so icons follow module updates.
    static func renderAll(_ modules: [ModuleRegistration]) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for registration in modules {
            let renderer = ImageRenderer(content: ModuleIconView(icon: registration.manifest.icon, size: pixelSize))
            renderer.scale = 1
            guard let data = renderer.uiImage?.pngData() else { continue }
            let url = fileURL(for: registration.id)
            if (try? Data(contentsOf: url)) != data {
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}
