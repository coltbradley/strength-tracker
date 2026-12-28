// Skiing on the phone's map (ST-179): the region's own ski file when the map on
// this phone has one, and one run brought out of a ski day. The layers are
// decided in StrengthPresentation (SkiStyle.swift).

import CoreLocation
import MapLibre
import StrengthPresentation
import UIKit

enum SkiGround {
    /// The lifts and pistes of a map on this phone, or nil: most have none.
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

    /// What was skied and what was climbed, as features of the route's source.
    static func legs(_ route: RouteDrawing) -> [[String: Any]] {
        route.legs.filter { $0.kind != .lift }.map { leg in
            let lines = leg.lines.map { $0.map { p -> [Double] in
                let at = route.place(p)
                return [at.lon, at.lat]
            } }
            return ["type": "Feature", "properties": ["leg": leg.kind.rawValue], "geometry": ["type": "MultiLineString", "coordinates": lines] as [String: Any]]
        }
    }

    /// Draws one run over the day, which fades behind it; nil shows the whole day again.
    @MainActor static func bring(out picked: Int?, of route: RouteDrawing?, in style: MLNStyle) {
        guard let source = style.source(withIdentifier: SkiStyle.pick) as? MLNShapeSource else { return }
        let leg = route?.legs.first { $0.id == picked }
        let lines = (leg?.lines ?? []).map { line -> MLNPolylineFeature in
            let at = line.compactMap { p in route?.place(p) }.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
            return MLNPolylineFeature(coordinates: at, count: UInt(at.count))
        }
        source.shape = lines.isEmpty ? nil : MLNShapeCollectionFeature(shapes: lines)
        for id in SkiStyle.dayLayers {
            (style.layer(withIdentifier: id) as? MLNLineStyleLayer)?.lineOpacity = NSExpression(forConstantValue: lines.isEmpty ? 1 : 0.35)
        }
    }

    /// The trail signs the style asks for by name.
    @MainActor static func addMarks(_ signs: SkiSigns, to style: MLNStyle) {
        for d in SkiDifficulty.allCases {
            if let sign = signs.sign(d) { style.setImage(picture(sign), forName: SkiStyle.image(d)) }
        }
    }

    @MainActor private static func picture(_ d: SkiSign) -> UIImage {
        let edge: CGFloat = 1.5, high: CGFloat = 14, wide = high * d.aspect
        let size = CGSize(width: wide + edge * 2, height: high + edge * 2)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let path = UIBezierPath()
            if d.corners.isEmpty { path.append(UIBezierPath(ovalIn: CGRect(x: edge, y: edge, width: wide, height: high))) }
            for corners in d.corners {
                for (i, c) in corners.enumerated() {
                    let at = CGPoint(x: edge + c.x * wide, y: edge + c.y * high)
                    if i == 0 { path.move(to: at) } else { path.addLine(to: at) }
                }
                path.close()
            }
            path.lineWidth = edge
            path.lineJoinStyle = .round
            color(d.hex).setFill()
            path.fill()
            color(SkiSign.edge).setStroke()
            path.stroke()
            if d.mark == .ring {
                let dot = high * SkiSign.dot
                color(SkiSign.edge).setFill()
                UIBezierPath(ovalIn: CGRect(x: (size.width - dot) / 2, y: (size.height - dot) / 2, width: dot, height: dot)).fill()
            }
        }
    }

    private static func color(_ hex: String) -> UIColor {
        let c = SkiSign.colour(hex) ?? .zero
        return UIColor(red: c.x, green: c.y, blue: c.z, alpha: 1)
    }
}
