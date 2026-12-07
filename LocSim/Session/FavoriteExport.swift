import Foundation
import LocSimCore
import UIKit

/// Writes favorites into a GPX file for the share sheet. The share sheet does not say when the
/// receiving app has read the file, so the files stay in the temporary folder until the next
/// export or the next launch.
enum FavoriteExport {
    private static let folderPrefix = "Export-"

    static func all(_ favorites: [Favorite]) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return try write(favorites, title: "LocSim Favorites",
                         fileName: "LocSim Favorites \(formatter.string(from: .now))")
    }

    static func one(_ favorite: Favorite) throws -> URL {
        try write([favorite], title: favorite.name, fileName: favorite.name)
    }

    static func removeOldFiles() {
        let manager = FileManager.default
        guard let items = try? manager.contentsOfDirectory(
            at: manager.temporaryDirectory, includingPropertiesForKeys: nil) else { return }
        for item in items where item.lastPathComponent.hasPrefix(folderPrefix) {
            try? manager.removeItem(at: item)
        }
    }

    private static func write(_ favorites: [Favorite], title: String, fileName: String) throws -> URL {
        removeOldFiles()
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(folderPrefix + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(ExportFileName.make(fileName, fallback: "Favorite") + ".gpx")
        // GPX files hold GPS positions; see MapOffset.
        let places = favorites.map {
            let c = MapOffset.device($0.coordinate)
            return GPXWriter.Place(name: $0.name, latitude: c.latitude, longitude: c.longitude)
        }
        try Data(GPXWriter.document(title: title, places: places).utf8).write(to: url, options: .atomic)
        return url
    }
}

/// Presents the system share sheet above whatever is on screen, including other sheets.
enum ShareSheet {
    @MainActor
    static func present(_ url: URL) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        guard var top = scene?.keyWindow?.rootViewController else { return }
        while let next = top.presentedViewController, !next.isBeingDismissed {
            top = next
        }
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        // Only used where the sheet shows as a popover, such as an iPad window.
        if let popover = controller.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        top.present(controller, animated: true)
    }
}
