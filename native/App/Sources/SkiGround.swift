// Skiing on the phone's flat map (ST-179): one run brought out of a ski day,
// and the trail signs. The layers are decided in StrengthPresentation
// (SkiStyle.swift).

import CoreLocation
import MapLibre
import StrengthPresentation
import UIKit

extension SkiGround {
    /// What was skied and what was climbed, as features of the route's source.
    static func legs(_ route: RouteDrawing) -> [[String: Any]] {
        route.legs.filter { $0.kind != .lift }.flatMap { leg in leg.pieces(route).map { ($0, leg.kind.rawValue) } }.map { piece, kind in
            let line = piece.line.map { p -> [Double] in
                let at = route.place(p)
                return [at.lon, at.lat]
            }
            return ["type": "Feature", "properties": piece.properties.merging(["leg": kind]) { $1 },
                    "geometry": ["type": "LineString", "coordinates": line] as [String: Any]]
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
    }

    /// How strongly the route's lines show: a ski day stands back behind the run brought out of it, and
    /// the other times over the same ground behind the one the playhead is on.
    @MainActor static func fade(picked: Bool, pass: RoutePass?, of route: RouteDrawing?, in style: MLNStyle) {
        let isDay = route?.legs.isEmpty == false
        guard isDay || route?.strands != nil else { return }
        let shown = NSExpression(mglJSONObject: picked ? RouteStrands.behind(latitude: route?.corners.southWest.lat ?? 0) : RouteStrands.faded(pass))
        for id in (isDay ? SkiStyle.dayLayers : ["route-edge", "route"]) + TintKind.allCases.flatMap(TintLayer.ids) {
            (style.layer(withIdentifier: id) as? MLNLineStyleLayer)?.lineOpacity = shown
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
