// The lifts and downhill pistes of an area, asked of OpenStreetMap by its
// Overpass servers: the street tiles leave them out. The rules for what counts
// are scripts/map-pack/ski.py's.

import Foundation

enum AreaSki {
    /// Run by volunteers, and each is busy at times: the next is asked then.
    static let servers = ["https://overpass-api.de/api/interpreter", "https://overpass.openstreetmap.fr/api/interpreter", "https://overpass.private.coffee/api/interpreter"]
    /// Seconds. A busy one asks for ten before it is asked again.
    static let pause = 12.0

    static let lifts: Set<String> = ["cable_car", "chair_lift", "drag_lift", "gondola", "j-bar", "magic_carpet", "mixed_lift", "platter", "rope_tow", "t-bar"]
    static let grades: Set<String> = ["novice", "easy", "intermediate", "advanced", "expert", "freeride", "extreme"]
    static let gone: Set<String> = ["abandoned", "disused", "closed", "planned", "proposed", "construction", "demolished", "dismantled", "razed", "removed"]

    static func questions(_ area: MapArea) -> [URL] {
        let b = area.bbox, box = [b[1], b[0], b[3], b[2]].map { String(format: "%.4f", $0) }.joined(separator: ",")
        let ask = "[out:json][timeout:60];(way[\"piste:type\"~\"downhill\"](\(box));way[\"aerialway\"](\(box)););out tags geom;"
        // Every mark but the plainest: a server may read `;` or `+` as its own.
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        guard let data = ask.addingPercentEncoding(withAllowedCharacters: plain) else { return [] }
        return servers.compactMap { URL(string: "\($0)?data=\(data)") }
    }

    struct Answer: Decodable {
        struct Way: Decodable {
            struct Point: Decodable { var lat, lon: Double }
            var tags: [String: String]?
            var geometry: [Point?]?
        }
        var elements: [Way]
        /// What went wrong on the server, in an answer that looks whole.
        var remark: String?
    }

    /// Nil where the area has none.
    static func archive(_ area: MapArea, _ answer: Answer, detail: Int) throws -> Data? {
        var tiles = VectorTiles(area), count = 0
        for way in answer.elements {
            guard let tags = way.tags, let points = way.geometry, let (layer, about) = read(tags) else { continue }
            let line = points.compactMap { $0 }.map { SIMD2(Mercator.x($0.lon), Mercator.y($0.lat)) }
            guard line.count > 1 else { continue }
            tiles.add(layer, lines: [line], about.mapValues { .text($0) }, zooms: 10...detail)
            count += 1
        }
        return count > 0 ? try tiles.archive() : nil
    }

    static func read(_ tags: [String: String]) -> (layer: String, tags: [String: String])? {
        guard !isGone(tags) else { return nil }
        if let kind = tags["aerialway"], lifts.contains(kind) {
            var out = called(tags["name"], names(tags, "name:"))
            out["kind"] = kind
            return ("lifts", out)
        }
        guard (tags["piste:type"] ?? "").split(separator: ";").contains(where: { $0.trimmingCharacters(in: .whitespaces) == "downhill" }), tags["area"] != "yes" else { return nil }
        // A piste along a road has the road's name and number unless it says its own.
        let isRoad = tags["highway"] != nil
        var names = isRoad ? [:] : Self.names(tags, "name:")
        names.merge(Self.names(tags, "piste:name:")) { $1 }
        var out = called(tags["piste:name"] ?? (isRoad ? nil : tags["name"]), names)
        out["ref"] = clean(tags["piste:ref"] ?? (isRoad ? nil : tags["ref"]))
        out["difficulty"] = tags["piste:difficulty"].flatMap { grades.contains($0) ? $0 : nil }
        out["grooming"] = clean(tags["piste:grooming"])
        return ("pistes", out)
    }

    /// Not there to ride: a flag of its own, before the tag it switches off, or
    /// as a status. `abandoned:highway` is only the road.
    private static func isGone(_ tags: [String: String]) -> Bool {
        tags.contains { key, value in
            let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
            if let first = parts.first, gone.contains(first), value != "no", parts.count == 1 || parts[1].hasPrefix("aerialway") || parts[1].hasPrefix("piste") { return true }
            return ["status", "piste:status", "aerialway:status", "operational_status"].contains(key) && gone.contains(value)
        }
    }

    private static func names(_ tags: [String: String], _ start: String) -> [String: String] {
        Dictionary(uniqueKeysWithValues: tags.filter { $0.key.hasPrefix(start) }.map { (String($0.key.dropFirst(start.count)), $0.value) })
    }

    /// One line, or nil: the name is somebody else's words.
    static func clean(_ text: String?) -> String? {
        guard let text else { return nil }
        let line = String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(80))
        return line.isEmpty ? nil : line
    }

    private static func isLatin(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { !$0.properties.isAlphabetic || $0.value < 0x250 || (0x1e00..<0x1f00).contains($0.value) }
    }

    /// In Latin letters when the map has that, and `name_local` when that is another name.
    private static func called(_ primary: String?, _ names: [String: String]) -> [String: String] {
        guard let primary = clean(primary) else { return [:] }
        if isLatin(primary) { return ["name": primary] }
        let others = names.sorted { ($0.key == "en" ? 0 : 1, $0.key) < ($1.key == "en" ? 0 : 1, $1.key) }.compactMap { clean($0.value) }
        guard let name = others.first(where: isLatin) else { return ["name": primary] }
        return ["name": name, "name_local": primary]
    }
}
