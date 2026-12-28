// The region's own ski file, when the map on this device has one. Shared with
// the Mac app.

import Foundation
import StrengthPresentation

enum SkiGround {
    /// The lifts and pistes of a map on this device, or nil: most have none.
    static func file(in folder: URL) -> URL? {
        let file = folder.appendingPathComponent(SkiMap.file)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    /// A ski day where the map has lifts or pistes is shown on the painted map.
    static func isPainted(_ route: RouteDrawing, _ folder: URL) -> Bool { !route.legs.isEmpty && file(in: folder) != nil }

    /// The same for the map that holds a whole route, with its signs.
    @MainActor static func pack(for route: RouteDrawing) -> SkiPack? {
        let packs = MapPacks.shared
        guard let region = packs.region(for: route),
              let folder = packs.folder(region) else { return nil }
        return file(in: folder).map { SkiPack(file: $0, signs: SkiSigns(region: region.skiSigns)) }
    }
}
