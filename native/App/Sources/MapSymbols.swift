// The trail map's symbols: water, toilets, trailheads and the like. The style
// (scripts/map-pack/style.mjs) asks for each by its kind; they are drawn here
// from the phone's own symbols, so the pack needs no pictures.

import MapLibre
import UIKit

enum MapSymbols {
    static let names = [
        "drinking_water": "drop.fill", "spring": "drop", "toilets": "toilet.fill", "trailhead": "figure.hiking",
        "ranger_station": "house.fill", "viewpoint": "binoculars.fill", "camp_site": "tent.fill", "parking": "parkingsign",
    ]

    /// Water is blue; the rest share one quiet colour.
    @MainActor static func add(to style: MLNStyle, dark: Bool) {
        let traits = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
        for (kind, symbol) in names {
            let fill: UIColor = kind == "drinking_water" || kind == "spring" ? .systemBlue : .systemGray
            style.setImage(badge(symbol, fill: fill.resolvedColor(with: traits), edge: dark ? .black : .white), forName: kind)
        }
    }

    @MainActor private static func badge(_ symbol: String, fill: UIColor, edge: UIColor) -> UIImage {
        let size = CGSize(width: 24, height: 24)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let circle = UIBezierPath(ovalIn: CGRect(origin: .zero, size: size).insetBy(dx: 1.5, dy: 1.5))
            fill.setFill()
            circle.fill()
            edge.setStroke()
            circle.lineWidth = 1.5
            circle.stroke()
            let config = UIImage.SymbolConfiguration(pointSize: 11, weight: .bold)
            // A symbol this iOS does not have leaves the plain dot, never a gap.
            guard let mark = UIImage(systemName: symbol, withConfiguration: config)?.withTintColor(.white, renderingMode: .alwaysOriginal) else { return }
            mark.draw(at: CGPoint(x: (size.width - mark.size.width) / 2, y: (size.height - mark.size.height) / 2))
        }
    }
}
