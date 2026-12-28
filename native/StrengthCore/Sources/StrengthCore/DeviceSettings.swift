// Device-local settings: a port of the registry in pwa/src/lib/settings.ts.
//
// A key holds its default and its parser. A stored value the parser refuses
// reads as the default; a per-unit pair falls back half by half, so one bad
// half never costs the other. `vectors/settings.json` holds both apps to the
// same answer for the same stored value.
//
// The envelope is `{v, values}`. A new key with a default needs no version
// bump; a value that changes SHAPE needs a migration below.
//
// Not here on purpose: `exercisePrefs` (synced, one per account: StrengthStore's
// ExercisePrefStore) and a session's own unit and order (never settings).
// None of this reaches `load_kg`: loads come from `SetLoad.buildSetLoad`.

import Foundation

/// One value per display unit, always kg when it is a load.
public struct PerUnit<Value: Equatable & Sendable>: Equatable, Sendable {
    public var kg: Value
    public var lb: Value

    public init(kg: Value, lb: Value) {
        self.kg = kg
        self.lb = lb
    }

    public subscript(_ unit: LoadUnit) -> Value {
        get { unit == .kg ? kg : lb }
        set { if unit == .kg { kg = newValue } else { lb = newValue } }
    }
}

/// What distances, heights, speeds and paces are shown in. Everything stored
/// stays metric; StrengthPresentation's `DistanceUnit` words it.
public enum DistanceUnit: String, CaseIterable, Sendable { case km, mi }

public enum Appearance: String, CaseIterable, Sendable { case light, dark, system }

public struct SettingKey<Value: Equatable & Sendable>: Sendable {
    public let name: String
    public let defaultValue: Value
    /// A valid value, or nil to use the default.
    let parse: @Sendable (SettingJSON) -> Value?
    let encode: @Sendable (Value) -> SettingJSON

    /// What the app uses for a stored value; nil means nothing is stored.
    public func read(_ stored: SettingJSON?) -> Value { stored.flatMap(parse) ?? defaultValue }
}

public enum SettingKeys {
    public static let maxPlateKg: Double = 100
    public static let maxBarKg: Double = 500
    public static let maxRestSeconds = 3600
    public static let maxFallbackLoadKg: Double = 999
    static let eps = 1e-6

    static func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < eps }
    private static func lb(_ values: [Double]) -> [Double] { values.map(Units.lbToKg) }

    // MARK: keys

    public static let unit = choice("unit", LoadUnit.kg)
    /// Not part of `unit`: plenty of people lift in lb and run in km.
    public static let distance = choice("distance", DistanceUnit.km)
    public static let plates = loads("plates", max: maxPlateKg, emptyAllowed: true,
                                     PerUnit(kg: [25, 20, 15, 10, 5, 2.5, 1.25], lb: lb([45, 35, 25, 10, 5, 2.5])))
    /// Never empty, unlike plates: the plate calculator needs a bar to exist.
    public static let bars = loads("bars", max: maxBarKg, emptyAllowed: false,
                                   PerUnit(kg: [20, 15, 10], lb: lb([45, 35, 15])))
    /// The selected bar as stored. Read `DeviceSettings.barKg`, which repairs it.
    public static let bar = load("bar", 0...maxBarKg, PerUnit(kg: 20, lb: Units.lbToKg(45)))
    public static let loadStepCoarse = load("loadStepCoarse", eps...maxPlateKg, PerUnit(kg: 2.5, lb: Units.lbToKg(5)))
    public static let loadStepFine = load("loadStepFine", eps...maxPlateKg, PerUnit(kg: 0.5, lb: Units.lbToKg(1)))
    /// The empty bar in each system, not a conversion of the other.
    public static let fallbackLoad = load("fallbackLoad", 0...maxFallbackLoadKg, PerUnit(kg: 20, lb: Units.lbToKg(45)))
    public static let fallbackReps = whole("fallbackReps", 1...100, 8)
    public static let defaultRest = whole("defaultRest", 0...maxRestSeconds, 120)
    public static let autoStartRest = flag("autoStartRest", true)
    public static let restSound = flag("restSound", true)
    /// Light unless chosen otherwise (owner decision, 2026-10-01).
    public static let appearance = choice("appearance", Appearance.light)
    /// 0 = Sunday ... 6 = Saturday. All seven parse; screens offer three.
    public static let weekStartsOn = whole("weekStartsOn", 0...6, 1)

    /// Every key "Reset settings" clears. Keys outside this list stay.
    static let names: [String] = [
        unit.name, plates.name, bars.name, bar.name, loadStepCoarse.name, loadStepFine.name, fallbackLoad.name,
        fallbackReps.name, defaultRest.name, autoStartRest.name, restSound.name, appearance.name, weekStartsOn.name,
        distance.name,
    ]

    // MARK: key builders

    private static func choice<V: RawRepresentable & Equatable & Sendable>(_ name: String, _ d: V) -> SettingKey<V>
    where V.RawValue == String {
        SettingKey(name: name, defaultValue: d, parse: { raw in
            if case let .string(s) = raw { return V(rawValue: s) }
            return nil
        }, encode: { .string($0.rawValue) })
    }

    private static func flag(_ name: String, _ d: Bool) -> SettingKey<Bool> {
        SettingKey(name: name, defaultValue: d, parse: { raw in
            if case let .bool(b) = raw { return b }
            return nil
        }, encode: { .bool($0) })
    }

    private static func whole(_ name: String, _ range: ClosedRange<Int>, _ d: Int) -> SettingKey<Int> {
        SettingKey(name: name, defaultValue: d,
                   parse: { $0.integer(Double(range.lowerBound), Double(range.upperBound)) },
                   encode: { .number(Double($0)) })
    }

    private static func perUnit<V>(_ name: String, _ d: PerUnit<V>, one: @escaping @Sendable (SettingJSON) -> V?,
                                   encode: @escaping @Sendable (V) -> SettingJSON) -> SettingKey<PerUnit<V>> {
        SettingKey(name: name, defaultValue: d, parse: { raw in
            guard let o = raw.object else { return nil }
            let kg = o["kg"].flatMap(one), lb = o["lb"].flatMap(one)
            if kg == nil && lb == nil { return nil }
            return PerUnit(kg: kg ?? d.kg, lb: lb ?? d.lb)
        }, encode: { .object(["kg": encode($0.kg), "lb": encode($0.lb)]) })
    }

    private static func load(_ name: String, _ range: ClosedRange<Double>, _ d: PerUnit<Double>) -> SettingKey<PerUnit<Double>> {
        perUnit(name, d, one: { $0.number(range.lowerBound, range.upperBound) }, encode: { .number($0) })
    }

    /// kg values, deduped, heaviest first. A value out of range is dropped.
    private static func loads(_ name: String, max: Double, emptyAllowed: Bool,
                              _ d: PerUnit<[Double]>) -> SettingKey<PerUnit<[Double]>> {
        perUnit(name, d, one: { raw in
            guard case let .array(items) = raw else { return nil }
            var out: [Double] = []
            for item in items {
                guard let n = item.number(eps, max), !out.contains(where: { near($0, n) }) else { continue }
                out.append(n)
            }
            return out.isEmpty && !emptyAllowed ? nil : out.sorted(by: >)
        }, encode: { .array($0.map { .number($0) }) })
    }

    // MARK: migrations

    public static let version: Double = 2

    /// Bring a stored envelope's values to the current shape. The step to v1
    /// folded the PWA's loose localStorage keys, which a phone never had.
    static func migrate(_ values: [String: SettingJSON], from v: Double) -> [String: SettingJSON] {
        var next = values
        if v <= 1, v == v.rounded(), case let .number(old)? = values["fallbackLoadKg"], old.isFinite, old >= 0 {
            // v1 -> v2: one kg number became one value per unit. The old key
            // stays, so the release before still finds its own.
            next[fallbackLoad.name] = .object(["kg": .number(old), "lb": .number(fallbackLoad.defaultValue.lb)])
        }
        return next
    }
}

/// This device's settings: the envelope plus the rules that span two keys.
public struct DeviceSettings: Equatable, Sendable {
    /// The version read from storage. A newer app's number is kept on save.
    private var version = SettingKeys.version
    private var values: [String: SettingJSON] = [:]

    public init() {}

    public subscript<V>(_ key: SettingKey<V>) -> V { key.read(values[key.name]) }

    /// false when the value is refused; nothing changes then.
    @discardableResult
    public mutating func set<V>(_ key: SettingKey<V>, _ value: V) -> Bool {
        guard let clean = key.parse(key.encode(value)) else { return false }
        values[key.name] = key.encode(clean)
        return true
    }

    /// Every setting back to its default. Unknown keys and the mutation
    /// switch (support's, not a preference) stay.
    public mutating func resetAll() { for name in SettingKeys.names { values[name] = nil } }

    // MARK: storage

    private struct Envelope: Codable {
        var v: Double
        var values: [String: SettingJSON]
    }

    /// A corrupt envelope reads as defaults, as the PWA's does.
    public init(envelope data: Data) {
        guard let env = try? JSONDecoder().decode(Envelope.self, from: data) else { return }
        version = max(env.v, SettingKeys.version)
        values = SettingKeys.migrate(env.values, from: env.v)
    }

    public func envelope() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(Envelope(v: version, values: values))
    }

    /// The flat record builds 10 to 13 saved, one optional map per setting.
    public init(firstBuilds data: Data) {
        guard let old = (try? JSONDecoder().decode(SettingJSON.self, from: data))?.object else { return }
        for (from, to) in [("unit", SettingKeys.unit.name), ("defaultRestSeconds", SettingKeys.defaultRest.name),
                           ("platesKg", SettingKeys.plates.name), ("barKg", SettingKeys.bar.name),
                           ("barsKg", SettingKeys.bars.name), ("stepKg", SettingKeys.loadStepCoarse.name)] {
            if let v = old[from], v != .null { values[to] = v }
        }
        if old["mutationsOff"] == .bool(true) { mutationsOn = false }
    }

    // MARK: rules over two keys

    public var unit: LoadUnit { self[SettingKeys.unit] }
    public var distance: DistanceUnit { self[SettingKeys.distance] }

    /// Change the unit, moving a selected bar the new unit's list does not
    /// hold to the nearest one it does.
    public mutating func setUnit(_ unit: LoadUnit) {
        set(SettingKeys.unit, unit)
        var bar = self[SettingKeys.bar]
        bar[unit] = barKg(unit)
        set(SettingKeys.bar, bar)
    }

    public func plates(_ unit: LoadUnit) -> [Double] { self[SettingKeys.plates][unit] }
    public func bars(_ unit: LoadUnit) -> [Double] { self[SettingKeys.bars][unit] }

    /// The selected bar, repaired against the bars on hand.
    public func barKg(_ unit: LoadUnit) -> Double {
        let selected = self[SettingKeys.bar][unit]
        let list = bars(unit)
        if list.contains(where: { SettingKeys.near($0, selected) }) { return selected }
        return Self.nearest(list, selected) ?? 0
    }

    public mutating func setBar(_ unit: LoadUnit, _ kg: Double) { change(SettingKeys.bar, unit, kg) }

    /// false when out of range or already on the list.
    @discardableResult
    public mutating func addPlate(_ unit: LoadUnit, _ kg: Double) -> Bool {
        guard kg.isFinite, kg > 0, kg <= SettingKeys.maxPlateKg,
              !plates(unit).contains(where: { SettingKeys.near($0, kg) }) else { return false }
        return change(SettingKeys.plates, unit, plates(unit) + [kg])
    }

    public mutating func removePlate(_ unit: LoadUnit, _ kg: Double) {
        change(SettingKeys.plates, unit, plates(unit).filter { !SettingKeys.near($0, kg) })
    }

    /// Adds the bar and selects it. false when out of range or already there.
    @discardableResult
    public mutating func addBar(_ unit: LoadUnit, _ kg: Double) -> Bool {
        guard kg.isFinite, kg > 0, kg <= SettingKeys.maxBarKg,
              !bars(unit).contains(where: { SettingKeys.near($0, kg) }),
              change(SettingKeys.bars, unit, bars(unit) + [kg]) else { return false }
        setBar(unit, kg)
        return true
    }

    /// The last bar cannot be removed.
    @discardableResult
    public mutating func removeBar(_ unit: LoadUnit, _ kg: Double) -> Bool {
        let left = bars(unit).filter { !SettingKeys.near($0, kg) }
        guard !left.isEmpty, change(SettingKeys.bars, unit, left) else { return false }
        if SettingKeys.near(self[SettingKeys.bar][unit], kg) { setBar(unit, left[0]) }
        return true
    }

    public func stepKg(_ unit: LoadUnit, fine: Bool = false) -> Double {
        self[fine ? SettingKeys.loadStepFine : SettingKeys.loadStepCoarse][unit]
    }

    /// Set one unit's half of a per-unit setting; false when it is refused.
    /// The parser would quietly give a refused half its default instead.
    @discardableResult
    public mutating func change<V>(_ key: SettingKey<PerUnit<V>>, _ unit: LoadUnit, _ value: V) -> Bool {
        var pair = self[key]
        pair[unit] = value
        let raw = key.encode(pair)
        let half = unit == .kg ? "kg" : "lb"
        guard let one = raw.object?[half], key.parse(.object([half: one])) != nil else { return false }
        return set(key, pair)
    }

    /// Where one exercise's own bar goes when the display unit becomes `unit`,
    /// or nil to leave it. Only a bar from the other unit's list moves: 0
    /// means no bar, and a weight in neither list is a machine's own base.
    public func remappedExerciseBar(_ kg: Double?, to unit: LoadUnit) -> Double? {
        guard let kg, kg != 0 else { return nil }
        let other: LoadUnit = unit == .kg ? .lb : .kg
        func same(_ list: [Double], _ u: LoadUnit) -> Bool {
            list.contains { Plates.plateDisplayValue($0, u) == Plates.plateDisplayValue(kg, u) }
        }
        guard !same(bars(unit), unit), same(bars(other), other) else { return nil }
        return Self.nearest(bars(unit), kg)
    }

    static func nearest(_ list: [Double], _ kg: Double) -> Double? {
        guard var best = list.first else { return nil }
        for v in list where abs(v - kg) < abs(best - kg) { best = v }
        return best
    }

    // MARK: the mutation switch

    /// This device's kill switch for the mutation contract (the PWA keeps its
    /// own under `strength-log.mutations`). On unless turned off.
    public var mutationsOn: Bool {
        get { values["native.mutationsOff"] != .bool(true) }
        set { values["native.mutationsOff"] = newValue ? nil : .bool(true) }
    }

    // MARK: the local store

    /// Screens read what this phone has synced (ST-167). Off until it has been
    /// used on a real phone, and like the switch above "Reset settings" leaves
    /// it alone.
    public var localStoreOn: Bool {
        get { values["native.localStore"] == .bool(true) }
        set { values["native.localStore"] = newValue ? .bool(true) : nil }
    }

    // MARK: Apple Health

    /// Save finished workouts to Apple Health (ST-162). Off unless turned on.
    public var appleHealthOn: Bool {
        get { values["native.appleHealth"] == .bool(true) }
        set { values["native.appleHealth"] = newValue ? .bool(true) : nil }
    }
}
