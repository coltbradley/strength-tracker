// The exercise library on the phone (ST-156): the whole list for search, one
// exercise's demo, and adding a private one. data.ts getExercises,
// getExerciseDemo and addCustomExercise are the reference.
//
// The SERVER makes a custom exercise's id and claims it for the caller, in
// one transaction (`add_custom_exercise`, 20261209250000). Nothing here picks
// an id, and it is online only: a workout logged against an exercise the
// server never created would be refused.

import CoreBridge
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StrengthStore

/// How to do a movement: photo paths and numbered steps. A custom exercise has neither.
public struct ExerciseDemo: Codable, Equatable, Sendable {
    public var images: [String]
    public var instructions: [String]
    /// nil: a copy saved before they were read.
    public var secondaryMuscles: [String]?
    enum CodingKeys: String, CodingKey {
        case images, instructions
        case secondaryMuscles = "secondary_muscles"
    }
    public init(images: [String], instructions: [String], secondaryMuscles: [String]? = nil) {
        self.images = images
        self.instructions = instructions
        self.secondaryMuscles = secondaryMuscles
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        images = try c.decodeIfPresent([String].self, forKey: .images) ?? []
        instructions = try c.decodeIfPresent([String].self, forKey: .instructions) ?? []
        secondaryMuscles = try c.decodeIfPresent([String].self, forKey: .secondaryMuscles)
    }

    /// `exercises.images` holds paths, never URLs; the host is this constant
    /// (exerciseMedia.ts).
    public static let imageBase = "https://raw.githubusercontent.com/yuhonas/free-exercise-db/main/exercises/"

    /// A bare path becomes a URL; anything else becomes nothing.
    public static func imageURL(_ path: String) -> URL? {
        guard path.range(of: #"\A[0-9A-Za-z_-]+/[0-9]+\.jpg\z"#, options: .regularExpression) != nil else { return nil }
        return URL(string: imageBase + path)
    }

    public var photos: [URL] { images.compactMap(Self.imageURL) }
}

/// A new private exercise, as the form holds it.
public struct NewExercise: Equatable, Sendable {
    /// The seed's own words, so a custom row reads like the rest (NewExerciseSheet.tsx).
    public static let equipmentChoices = ["barbell", "dumbbell", "machine", "cable", "kettlebells", "bands", "body only", "other"]
    public static let muscles = ["quadriceps", "hamstrings", "glutes", "calves", "chest", "lats", "middle back", "lower back",
                                 "shoulders", "biceps", "triceps", "forearms", "abdominals", "adductors", "abductors", "traps", "neck"]

    public var name: String
    public var equipment: String?
    public var muscle: String?
    public var compound: Bool
    public init(name: String, equipment: String? = nil, muscle: String? = nil, compound: Bool = false) {
        self.name = name
        self.equipment = equipment
        self.muscle = muscle
        self.compound = compound
    }

    public var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Why the database would refuse this name (`exercises_name_plain`), or nil.
    public var nameProblem: String? {
        let scalars = trimmedName.unicodeScalars
        if scalars.isEmpty { return "An exercise needs a name." }
        if scalars.count > 80 { return "Keep the name to 80 characters." }
        return scalars.contains(where: Self.isRefused) ? "Use plain text on one line for the name." : nil
    }

    static func isRefused(_ c: Unicode.Scalar) -> Bool {
        switch c.value {
        case 0...0x1F, 0x7F...0x9F, 0xAD, 0x200B...0x200F, 0x2028...0x202E, 0x2060...0x2064, 0x2066...0x206F, 0xFEFF,
             0xFFF9...0xFFFB: true
        default: false
        }
    }

    public var isComplete: Bool { nameProblem == nil && equipment != nil && muscle != nil }

    var storedEquipment: String? { equipment == "other" ? nil : equipment }
}

public enum NewExerciseError: LocalizedError, Equatable {
    case incomplete(String)
    /// No answer arrived, so it may have been added: every try makes a new id.
    case noAnswer
    case refused(String)

    public var errorDescription: String? {
        switch self {
        case .incomplete(let m): m
        case .noAnswer: "No answer from the server, so it may already have been added. Search for it before you add it again."
        case .refused(let m): "Couldn’t add the exercise: \(m)"
        }
    }
}

public enum ExerciseLibrary {
    /// One row per exercise the caller can see, for the picker (30 at most).
    public static func search(_ library: [ExerciseInfo], _ query: String, limit: Int = 30) -> [ExerciseInfo] {
        Array(Fuzzy.rank(library, query) { $0.name }.prefix(limit))
    }
}

public extension SupabaseReads {
    static let libraryKey = "exercise-library"

    func exerciseLibrary() async -> Cached<[ExerciseInfo]>? {
        await cached("exercise_library", Self.libraryKey) {
            // PostgREST returns at most 1000 rows a page.
            let page = 1000
            var rows: [ExerciseInfo] = []
            for n in 0..<10 {
                let got = try decode([ExerciseInfo].self, try await get("exercises", [
                    ("select", "id,name,equipment,primary_muscles,mechanic,force,category,level"), ("order", "name.asc,id.asc"), ("limit", "\(page)"), ("offset", "\(n * page)"),
                ]))
                rows += got
                if got.count < page { break }
            }
            return rows
        }
    }

    func heldLibrary() -> [ExerciseInfo]? {
        guard let (data, _) = try? cache.get(Self.libraryKey) else { return nil }
        return try? JSONDecoder().decode([ExerciseInfo].self, from: data)
    }

    /// Read one at a time and kept, so the steps survive a basement.
    func exerciseDemo(id: String) async -> Cached<ExerciseDemo>? {
        await cached("exercise_demo", "exercise-demo:\(id)") {
            let rows = try decode([ExerciseDemo].self, try await get("exercises", [
                ("select", "images,instructions,secondary_muscles"), ("id", "eq.\(id)"), ("limit", "1"),
            ]))
            return rows.first ?? ExerciseDemo(images: [], instructions: [])
        }
    }

    func addExercise(_ new: NewExercise, ownerId: String) async throws -> ExerciseInfo {
        if let problem = new.nameProblem { throw NewExerciseError.incomplete(problem) }
        guard new.equipment != nil, let muscle = new.muscle else {
            throw NewExerciseError.incomplete("Choose what it uses and its main muscle.")
        }
        let none = NSNull()
        let body: [String: Any] = [
            // null: the owner is the signed-in caller, never a choice.
            "p_owner_id": none, "p_name": new.trimmedName, "p_primary_muscles": [muscle], "p_secondary_muscles": [String](),
            "p_equipment": new.storedEquipment ?? none, "p_mechanic": new.compound ? "compound" : "isolation", "p_force": none,
            "p_category": "strength", "p_level": "intermediate", "p_instructions": [String](),
        ]
        var req = URLRequest(url: config.url.appendingPathComponent("rest/v1/rpc/add_custom_exercise"))
        req.httpMethod = "POST"
        req.timeoutInterval = 12
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        switch await http.send(req, owner: ownerId) {
        case .network: throw NewExerciseError.noAnswer
        case .token(.noAnswer): throw NewExerciseError.refused("the server can’t be reached right now")
        case .token(.signedOut): throw NewExerciseError.refused("you’re signed out")
        case .otherAccount: throw NewExerciseError.refused("another account is signed in")
        case .response(let data, let status):
            guard (200..<300).contains(status) else {
                // A gateway's 5xx says nothing about whether the row landed.
                let e = postgrestError(data, status: status)
                throw status >= 500 && e.code == nil ? NewExerciseError.noAnswer : NewExerciseError.refused(e.message)
            }
            guard let id = try? JSONDecoder().decode(String.self, from: data), !id.isEmpty else { throw NewExerciseError.noAnswer }
            let made = ExerciseInfo(id: id, name: new.trimmedName, equipment: new.storedEquipment, primaryMuscles: [muscle],
                                    mechanic: new.compound ? "compound" : "isolation", category: "strength", level: "intermediate")
            remember(made)
            return made
        }
    }

    /// The saved list gains the new row at once, so an offline search finds it.
    internal func remember(_ made: ExerciseInfo) {
        guard let (data, at) = try? cache.get(Self.libraryKey),
              var rows = try? JSONDecoder().decode([ExerciseInfo].self, from: data) else { return }
        rows.append(made)
        if let data = try? JSONEncoder().encode(rows) { try? cache.put(Self.libraryKey, data, at: at) }
    }
}
