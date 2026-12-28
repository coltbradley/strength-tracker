// Bodyweight (ST-154): the PWA's BodyweightRow and data.ts recordBodyweight /
// correctBodyweight / removeBodyweight. docs/rules/record.md, "Bodyweight":
// two homes, one read. A weigh-in on a session is `sessions.bodyweight_kg`
// (through the session's patch at Finish, SessionWrites.finish); a weigh-in
// on any other day is a `bodyweight_log` row with a client id. Both are read
// back through `v_bodyweight` only, never one table.
//
// Writes go through the mutation log as `log_bodyweight`, `edit_bodyweight`
// and `delete_bodyweight` (20261207070100, all `queued`): `bodyweight_log` is
// the one body table with update and delete policies. An edit or a removal of
// a weigh-in still in this phone's queue waits behind it.

import Foundation
import CoreBridge

/// `bodyweight_log` insert, the args of `log_bodyweight` v1.
public struct BodyweightInsert: Codable, Equatable, Sendable {
    public var id: String
    public var measuredAt: String
    public var weightKg: Double
    enum CodingKeys: String, CodingKey { case id, measuredAt = "measured_at", weightKg = "weight_kg" }
    public init(id: String, measuredAt: String, weightKg: Double) {
        self.id = id
        self.measuredAt = measuredAt
        self.weightKg = weightKg
    }
}

/// The args of `edit_bodyweight` v1.
public struct BodyweightEdit: Codable, Equatable, Sendable {
    public var id: String
    public var weightKg: Double
    enum CodingKeys: String, CodingKey { case id, weightKg = "weight_kg" }
    public init(id: String, weightKg: Double) {
        self.id = id
        self.weightKg = weightKg
    }
}

/// The args of `delete_bodyweight` v1.
public struct BodyweightDelete: Codable, Equatable, Sendable {
    public var id: String
    public init(id: String) { self.id = id }
}

/// One figure in the series, as `v_bodyweight` returns it.
public struct BodyweightPoint: Codable, Equatable, Sendable, Identifiable {
    public enum Source: String, Codable, Sendable { case log, session }
    public var measuredAt: String
    public var weightKg: Double
    /// Which home it came from; "before training" is said off this.
    public var source: Source
    /// The row's id in its home (a `bodyweight_log` id, or a session id).
    public var sourceId: String?
    /// Not yet confirmed by the server: this phone's queue holds it.
    public var pending: Bool = false

    public var id: String { "\(source.rawValue):\(sourceId ?? measuredAt)" }

    enum CodingKeys: String, CodingKey {
        case measuredAt = "measured_at", weightKg = "weight_kg", source, sourceId = "source_id"
    }

    public init(measuredAt: String, weightKg: Double, source: Source, sourceId: String?, pending: Bool = false) {
        self.measuredAt = measuredAt
        self.weightKg = weightKg
        self.source = source
        self.sourceId = sourceId
        self.pending = pending
    }

    /// numeric(5,2) may arrive as a number or a string.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        measuredAt = try c.decode(String.self, forKey: .measuredAt)
        if let d = try? c.decode(Double.self, forKey: .weightKg) {
            weightKg = d
        } else {
            weightKg = Double(try c.decode(String.self, forKey: .weightKg)) ?? .nan
        }
        source = try c.decode(Source.self, forKey: .source)
        sourceId = try c.decodeIfPresent(String.self, forKey: .sourceId)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(measuredAt, forKey: .measuredAt)
        try c.encode(weightKg, forKey: .weightKg)
        try c.encode(source, forKey: .source)
        try c.encodeIfPresent(sourceId, forKey: .sourceId)
    }
}

public enum Bodyweight {
    /// units.ts MAX_BODYWEIGHT_KG.
    public static let maxKg: Double = 400
    /// How many figures the series shows (data.ts BODYWEIGHT_WINDOW).
    public static let window = 60

    /// A bodyweight as `bodyweight_log.weight_kg` stores it: numeric(5,2),
    /// TWO decimals (units.ts toStoredKg). A lb figure converts here, once.
    public static func storedKg(typed value: Double, unit: LoadUnit) -> Double {
        let kg = unit == .kg ? value : value * kgPerLb
        return (kg * 100).rounded() / 100
    }

    /// Whether a figure is one the server takes (1 to 400 kg).
    public static func isValid(_ kg: Double) -> Bool { kg.isFinite && kg >= 1 && kg <= maxKg }

    static func refuse(_ kg: Double) throws {
        guard isValid(kg) else { throw SetWriteRefused("Bodyweight must be between 1 and 400 kg.") }
    }

    /// A weigh-in on a day with no session: queued under a client id.
    @discardableResult
    public static func record(_ log: MutationLog, weightKg: Double, measuredAt: Date = Date(),
                              id: String = UUID().uuidString.lowercased()) throws -> BodyweightPoint {
        let kg = (weightKg * 100).rounded() / 100
        try refuse(kg)
        let insert = BodyweightInsert(id: id, measuredAt: ISOTime.string(measuredAt), weightKg: kg)
        try log.append([NewMutation(name: .logBodyweight, payload: insert, sessionId: nil, entityId: id)],
                       now: measuredAt)
        return BodyweightPoint(measuredAt: insert.measuredAt, weightKg: kg, source: .log, sourceId: id, pending: true)
    }

    /// The parents an edit or removal must wait behind: this weigh-in's own
    /// queued insert (and any earlier edit of it) when not yet confirmed.
    static func parents(_ log: MutationLog, _ id: String) throws -> [String] {
        try log.all().filter {
            $0.entityId == id && [.logBodyweight, .editBodyweight].contains($0.name)
                && [.pending, .sending, .held].contains($0.state)
        }.map(\.mutationId)
    }

    /// Correct a mistyped weigh-in (the one body row that may be corrected).
    public static func edit(_ log: MutationLog, id: String, weightKg: Double) throws {
        let kg = (weightKg * 100).rounded() / 100
        try refuse(kg)
        try log.append([NewMutation(name: .editBodyweight, payload: BodyweightEdit(id: id, weightKg: kg),
                                    dependsOn: try parents(log, id), sessionId: nil, entityId: id)])
    }

    /// Remove a weigh-in. Never a session's: that one is part of the workout.
    public static func remove(_ log: MutationLog, id: String) throws {
        try log.append([NewMutation(name: .deleteBodyweight, payload: BodyweightDelete(id: id),
                                    dependsOn: try parents(log, id), sessionId: nil, entityId: id)])
    }

    /// The series as the lifter sees it: the server's `v_bodyweight` rows
    /// with this phone's queued weigh-ins, corrections and removals applied
    /// (the PWA's write-through cache), newest first. A dead write is not
    /// applied: it never happened on the server, and the queue sheet says so.
    /// A landed weigh-in is added only while the server read is a cached one
    /// (`serverFresh` false); a fresh read is the truth about landed rows.
    public static func series(server: [BodyweightPoint], serverFresh: Bool, log: MutationLog) throws -> [BodyweightPoint] {
        var points = server
        for m in try log.all() where [.pending, .sending, .held, .acked].contains(m.state) {
            let waiting = m.state != .acked
            switch m.name {
            case .logBodyweight where waiting || !serverFresh:
                guard let a = try? m.decodeArgs(BodyweightInsert.self),
                      !points.contains(where: { $0.source == .log && $0.sourceId == a.id }) else { continue }
                points.append(BodyweightPoint(measuredAt: a.measuredAt, weightKg: a.weightKg, source: .log,
                                              sourceId: a.id, pending: waiting))
            case .editBodyweight where waiting || !serverFresh:
                guard let a = try? m.decodeArgs(BodyweightEdit.self) else { continue }
                for i in points.indices where points[i].source == .log && points[i].sourceId == a.id {
                    points[i].weightKg = a.weightKg
                    points[i].pending = points[i].pending || waiting
                }
            case .deleteBodyweight:
                guard let a = try? m.decodeArgs(BodyweightDelete.self) else { continue }
                points.removeAll { $0.source == .log && $0.sourceId == a.id }
            default:
                continue
            }
        }
        let sorted = points.sorted {
            (ISOTime.date($0.measuredAt) ?? .distantPast) > (ISOTime.date($1.measuredAt) ?? .distantPast)
        }
        return Array(sorted.prefix(window))
    }

    /// "today", "yesterday", "3 days ago", "last week", "5 weeks ago": by
    /// calendar day, not 24-hour blocks (BodyweightRow agoLabel).
    public static func agoLabel(measuredAt: String, now: Date, calendar: Calendar = .current) -> String {
        guard let then = ISOTime.date(measuredAt) else { return "" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: then),
                                           to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 0 { return "today" }
        if days == 1 { return "yesterday" }
        if days < 7 { return "\(days) days ago" }
        if days < 14 { return "last week" }
        return "\(days / 7) weeks ago"
    }
}
