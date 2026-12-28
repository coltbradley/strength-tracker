// What the athlete took during a run: the read contract, and the writes that
// carry it. The server's own tables and views (20261209100000, 20261228100000):
// totals live on the run's annotation, per-hour rates and which runs are asked
// about are its views', and a product is a `fuel_presets` row, fixed once
// written. nil is "not said", which is never the same as 0.

import Foundation

public protocol FuelReads: Sendable {
    /// What was said about one run, and whether its rule asks.
    func runFuel(id: String) async -> Cached<RunFuel>?
    /// The athlete's own products, the first made first.
    func fuelProducts() async -> Cached<[FuelProduct]>?
    /// The runs the server's rule asks about (over 90 minutes, and races), newest first.
    func fuelHistory() async -> Cached<[FuelRun]>?
}

/// One thing the athlete carries. What it holds never changes: a change is a new product.
public struct FuelProduct: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var label: String
    public var carbsG: Int
    public var fluidMl: Int?
    public var sodiumMg: Int?

    public init(id: String, label: String, carbsG: Int, fluidMl: Int? = nil, sodiumMg: Int? = nil) {
        self.id = id
        self.label = label
        self.carbsG = carbsG
        self.fluidMl = fluidMl
        self.sodiumMg = sodiumMg
    }

    enum CodingKeys: String, CodingKey { case id, label, carbsG = "carbs_g", fluidMl = "fluid_ml", sodiumMg = "sodium_mg" }
}

/// The run's live annotation, its fuel half, with the server's per-hour rates.
public struct FuelNote: Codable, Hashable, Sendable {
    public var annotationId: String
    public var carbsG: Int?
    public var carbsGPerH: Double?
    public var fluidMl: Int?
    public var fluidMlPerH: Double?
    public var sodiumMg: Int?
    public var sodiumMgPerH: Double?
    /// 0 none to 3 severe.
    public var giSymptoms: Int?

    public init(annotationId: String, carbsG: Int? = nil, carbsGPerH: Double? = nil, fluidMl: Int? = nil, fluidMlPerH: Double? = nil,
                sodiumMg: Int? = nil, sodiumMgPerH: Double? = nil, giSymptoms: Int? = nil) {
        self.annotationId = annotationId
        self.carbsG = carbsG
        self.carbsGPerH = carbsGPerH
        self.fluidMl = fluidMl
        self.fluidMlPerH = fluidMlPerH
        self.sodiumMg = sodiumMg
        self.sodiumMgPerH = sodiumMgPerH
        self.giSymptoms = giSymptoms
    }

    enum CodingKeys: String, CodingKey {
        case annotationId = "annotation_id", carbsG = "carbs_g", carbsGPerH = "carbs_g_per_h", fluidMl = "fluid_ml"
        case fluidMlPerH = "fluid_ml_per_h", sodiumMg = "sodium_mg", sodiumMgPerH = "sodium_mg_per_h", giSymptoms = "gi_symptoms"
    }
}

public struct RunFuel: Codable, Hashable, Sendable {
    /// nil: nothing said.
    public var note: FuelNote?
    /// `v_fuel_history`'s answered, skipped, asked, due or not_asked. nil: not a run its rule is about.
    public var promptStatus: String?

    public init(note: FuelNote? = nil, promptStatus: String? = nil) {
        self.note = note
        self.promptStatus = promptStatus
    }
}

/// One `v_fuel_history` row.
public struct FuelRun: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var localDate: String
    public var durationS: Int
    /// "moving", or "elapsed" when the watch gave no moving time.
    public var durationBasis: String
    public var isRace: Bool
    public var carbsG: Int?
    public var carbsGPerH: Double?
    public var giSymptoms: Int?
    public var promptStatus: String

    public init(id: String, localDate: String, durationS: Int, durationBasis: String = "moving", isRace: Bool = false, carbsG: Int? = nil, carbsGPerH: Double? = nil,
                giSymptoms: Int? = nil, promptStatus: String) {
        self.id = id
        self.localDate = localDate
        self.durationS = durationS
        self.durationBasis = durationBasis
        self.isRace = isRace
        self.carbsG = carbsG
        self.carbsGPerH = carbsGPerH
        self.giSymptoms = giSymptoms
        self.promptStatus = promptStatus
    }

    enum CodingKeys: String, CodingKey {
        case id = "activity_id", localDate = "local_date", durationS = "duration_s", durationBasis = "duration_basis", isRace = "race"
        case carbsG = "carbs_g", carbsGPerH = "carbs_g_per_h", giSymptoms = "gi_symptoms", promptStatus = "prompt_status"
    }
}

// MARK: Writes

/// How many of one product, as it was when it was tapped.
public struct FuelTap: Codable, Hashable, Sendable {
    public var product: FuelProduct
    public var count: Int

    public init(product: FuelProduct, count: Int) {
        self.product = product
        self.count = count
    }
}

/// One saved answer, as this phone's log keeps it. The server takes the fields
/// that changed (`log_run_fuel`) and has no place for `taps`: they stay on this
/// phone, so that opening the run again here shows them.
public struct RunFuelWrite: Codable, Hashable, Sendable {
    /// The new annotation's id. A replay finds it and changes nothing.
    public var id: String
    public var activityId: String
    /// `carbs_g`, `fluid_ml`, `sodium_mg` or `gi_symptoms`: only what changed. nil takes back what was said.
    public var said: [String: Int?]
    public var taps: [FuelTap]

    public init(id: String, activityId: String, said: [String: Int?], taps: [FuelTap] = []) {
        self.id = id
        self.activityId = activityId
        self.said = said
        self.taps = taps
    }

    enum CodingKeys: String, CodingKey { case id, activityId = "activity_id", said, taps }

    private struct Call: Encodable {
        var p_id: String
        var p_activity_id: String
        var p_said: [String: Int?]
    }

    /// The body of `rpc/log_run_fuel`.
    public func call() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return try e.encode(Call(p_id: id, p_activity_id: activityId, p_said: said))
    }
}

/// `fuel_presets` insert: every column, with explicit nulls.
public struct FuelProductInsert: Codable, Hashable, Sendable {
    public var product: FuelProduct
    public var userId: String

    public init(product: FuelProduct, userId: String) {
        self.product = product
        self.userId = userId
    }

    enum CodingKeys: String, CodingKey { case id, label, carbsG = "carbs_g", fluidMl = "fluid_ml", sodiumMg = "sodium_mg", userId = "user_id" }

    public init(from decoder: Decoder) throws {
        product = try FuelProduct(from: decoder)
        userId = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .userId)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(product.id, forKey: .id)
        try c.encode(userId, forKey: .userId)
        try c.encode(product.label, forKey: .label)
        try c.encode(product.carbsG, forKey: .carbsG)
        try c.encode(product.fluidMl, forKey: .fluidMl)
        try c.encode(product.sodiumMg, forKey: .sodiumMg)
    }
}

/// `fuel_presets` update: the server stamps the time itself.
public struct FuelProductRetire: Codable, Hashable, Sendable {
    public var id: String
    public init(id: String) { self.id = id }
}

/// `report_prompts` insert: do not ask about this run.
public struct FuelPromptSkip: Codable, Hashable, Sendable {
    public var id: String
    public var userId: String
    public var kind = "fuel"
    public var scheduledFor: String
    public var channel = "in_app"
    public var skipped = true
    public var activityId: String

    public init(id: String, userId: String, scheduledFor: String, activityId: String) {
        self.id = id
        self.userId = userId
        self.scheduledFor = scheduledFor
        self.activityId = activityId
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, channel, skipped, userId = "user_id", scheduledFor = "scheduled_for", activityId = "activity_id"
    }
}

/// One answer in this phone's log and how far it got.
public struct FuelLocal: Hashable, Sendable {
    public enum State: Hashable, Sendable {
        case waiting
        case sent(Date)
        /// The server's own words for why not.
        case refused(String)
    }

    public var write: RunFuelWrite
    public var state: State

    public init(write: RunFuelWrite, state: State) {
        self.write = write
        self.state = state
    }
}

/// Everything about fuel this phone's log holds. The server does not know the
/// waiting part, and a read made before a row was sent does not show it.
public struct FuelBook: Hashable, Sendable {
    public struct Added: Hashable, Sendable {
        public var product: FuelProduct
        /// When it was sent. nil: not yet.
        public var at: Date?
        public init(product: FuelProduct, at: Date?) {
            self.product = product
            self.at = at
        }
    }

    /// Oldest first.
    public var answers: [FuelLocal]
    public var added: [Added]
    public var retired: Set<String>
    /// Runs not to ask about again.
    public var skipped: Set<String>
    /// Why the last change to a product was not saved.
    public var refused: String?

    public init(answers: [FuelLocal] = [], added: [Added] = [], retired: Set<String> = [], skipped: Set<String> = [], refused: String? = nil) {
        self.answers = answers
        self.added = added
        self.retired = retired
        self.skipped = skipped
        self.refused = refused
    }
}
