// How a run was run (docs/decisions.md, 2026-12-28): its running in ten-second
// blocks, each with its speed, its slope and what the watch read of the form.
// Pauses, standing and walking are in none of them. Form follows speed and
// slope, so nothing is compared but at like speed and like slope (`FormCell`).

import Foundation
import StrengthReads

/// Ten seconds of a run.
struct FormBlock: Equatable, Sendable {
    enum State: Sendable { case running, walking, stopped }
    var state: State
    /// Its middle, in seconds since the start, and how much of it was recorded.
    var t: Double
    var seconds: Double
    var metres: Double?
    var speed: Double
    /// Rise over distance; nil where it is not known.
    var grade: Double?
    var altitude: Double?
    /// One for each `FormMeasure`, in their order; nil where nothing was read.
    var values: [Double?]
    /// Blocks either side of a break in the recording have different parts.
    var part: Int
    /// Running before and after it: neither setting off nor slowing to a stop.
    var isSteady = false
    /// The same speed and slope for a minute and a half, which a heart needs to follow.
    var isSettled = false

    subscript(_ m: FormMeasure) -> Double? { values[m.index] }
    var bin: FormCell? { grade.map { FormCell(grade: FormSlope.bin($0), speed: Int(speed / FormCell.width)) } }
}

/// About one speed on about one slope.
struct FormCell: Hashable, Sendable {
    var grade: Int
    var speed: Int
    /// In metres a second. What is left of it inside is taken out by the slopes.
    static let width = 0.25
}

public struct RunForm: Equatable, Sendable {
    public let run: FormRun
    /// Which of the measures the watch recorded at all.
    public let recorded: [FormMeasure]
    /// Seconds of running, and of what is left out.
    public let running: Double
    public let walking: Double
    public let standing: Double
    /// Seconds from the start to the last sample, and metres.
    public let end: Double
    public let length: Double?
    /// Where the heart rate came from, as far as can be told.
    public let heart: HeartFrom
    /// Balance was recorded, which takes a strap or a pod.
    public let hasPod: Bool
    let blocks: [FormBlock]

    public enum HeartFrom: Sendable, Equatable { case strap, wrist, other, unknown }

    static let blockLength = 10.0
    /// Fewer steps a minute than this is walking, for anyone and on any slope.
    static let walks = 140.0

    /// nil when it is no run, or neither speed nor distance was recorded, or nothing of the form.
    public static func build(_ data: RunFormData) -> RunForm? {
        guard let run = data.run else { return nil }
        let form = RunForm(run, data.streams, heart: heartFrom(data))
        return form.map { $0.recorded.contains { $0 != .heart } } == true ? form : nil
    }

    /// The athlete's word first, then what only a strap can record.
    static func heartFrom(_ d: RunFormData) -> HeartFrom {
        switch d.hrSource {
        case "chest_strap": return .strap
        case "wrist": return .wrist
        case .some: return .other
        case nil: break
        }
        let pod = d.streams.contains { $0.channel == FormMeasure.balance.channel && $0.samples.contains { $0 != nil } }
        return d.hasBeats || pod ? .strap : .unknown
    }

    init?(_ run: FormRun, _ streams: [ActivityStream], heart: HeartFrom) {
        self.run = run
        self.heart = heart
        let by = Dictionary(streams.map { ($0.channel, $0.samples) }, uniquingKeysWith: { a, _ in a })
        guard let times = by["time"] else { return nil }
        var kept: [Int] = [], last = -1.0
        for (i, t) in times.enumerated() {
            if let t, t.isFinite, t >= 0, t > last {
                kept.append(i)
                last = t
            }
        }
        guard kept.count > 1 else { return nil }
        /// A channel that does not line up with the time is not believed.
        func channel(_ name: String) -> [Double?]? {
            guard let s = by[name], s.count == times.count else { return nil }
            return kept.map { s[$0].flatMap { $0.isFinite ? $0 : nil } }
        }
        let time = kept.map { times[$0]! }
        let walked = RunDistance(streams, distanceM: run.distanceM)?.metres ?? []
        let metres = kept.map { walked.indices.contains($0) ? walked[$0] : nil }
        var speed = channel("speed") ?? []
        if !speed.contains(where: { $0 != nil }) { speed = RouteTimeline.speed(time, metres) }
        guard speed.contains(where: { $0 != nil }) else { return nil }
        let altitude = channel("altitude"), indoor = Sport.isIndoor(run.sport)
        let measured = FormMeasure.allCases.map { m in channel(m.channel) }

        let steps = zip(time, time.dropFirst()).map { $1 - $0 }.sorted()
        let step = steps[steps.count / 2], reach = max(10, step * 3), long = max(Self.blockLength, step)
        let profile = indoor ? nil : GradeProfile(streams, distanceM: run.distanceM)
        var near = 0
        /// The slope there; the blocks come in order, so the steps are gone through once.
        func grade(_ m: Double?) -> Double? {
            // Its own estimate of a level belt, and only ever beside other treadmills.
            if indoor { return 0 }
            guard let m, let profile, !profile.steps.isEmpty else { return nil }
            while near + 1 < profile.steps.count, abs(profile.steps[near + 1].metres - m) <= abs(profile.steps[near].metres - m) { near += 1 }
            return abs(profile.steps[near].metres - m) <= GradeProfile.reach ? profile.grade(near) : nil
        }

        var out: [FormBlock] = [], part = 0, paused = 0.0
        var from = 0
        func close(_ to: Int, _ until: Double) {
            guard to > from else { return }
            var all = 0.0, moving = 0.0, far = 0.0, steps = 0.0, stepped = 0.0
            var sums = [Double](repeating: 0, count: measured.count), n = sums
            for i in from..<to {
                let dt = min(reach, (i + 1 < to ? time[i + 1] : until) - time[i])
                all += dt
                guard let v = speed[i], v >= 0.5 else { continue }
                moving += dt
                far += v * dt
                if let c = measured[FormMeasure.cadence.index]?[i], c > 0 {
                    steps += c * dt
                    stepped += dt
                }
                for m in FormMeasure.allCases {
                    if let x = measured[m.index]?[i], m.range.contains(x) {
                        sums[m.index] += x * dt
                        n[m.index] += dt
                    }
                }
            }
            guard all > 0 else { return }
            let v = moving > 0 ? far / moving : 0
            let state: FormBlock.State = moving < all / 2 ? .stopped
                : (stepped > 0 ? steps / stepped >= Self.walks : v >= 2) ? .running : .walking
            let mid = (from + to - 1) / 2, m = metres[mid]
            out.append(FormBlock(
                state: state, t: (time[from] + until) / 2, seconds: state == .stopped ? all : moving, metres: m, speed: v,
                grade: grade(m), altitude: altitude?[mid], values: sums.indices.map { n[$0] >= moving / 2 && n[$0] > 0 ? sums[$0] / n[$0] : nil }, part: part
            ))
        }
        for i in time.indices.dropFirst() {
            let gap = time[i] - time[i - 1]
            if gap > reach {
                close(i, time[i - 1] + step)
                paused += gap - step
                part += 1
                from = i
            } else if time[i] - time[from] >= long - step / 4 {
                close(i, time[i])
                from = i
            }
        }
        close(time.count, last + step)

        for i in out.indices where out[i].state == .running {
            func joins(_ j: Int) -> Bool { out.indices.contains(j) && out[j].state == .running && out[j].part == out[i].part }
            out[i].isSteady = joins(i - 1) && joins(i + 1)
            var j = i, before = 0.0
            while joins(j - 1), before < 90, out[j - 1].grade.map({ FormSlope.of(bin: FormSlope.bin($0)) }) == out[i].grade.map({ FormSlope.of(bin: FormSlope.bin($0)) }),
                  abs(out[j - 1].speed - out[i].speed) < 0.5 {
                j -= 1
                before += out[j].seconds
            }
            out[i].isSettled = out[i].isSteady && before >= 90
        }
        blocks = out
        end = last
        length = metres.last { $0 != nil } ?? nil
        func total(_ s: FormBlock.State) -> Double { out.reduce(0) { $0 + ($1.state == s ? $1.seconds : 0) } }
        (running, walking) = (total(.running), total(.walking))
        standing = total(.stopped) + paused
        recorded = FormMeasure.allCases.filter { m in out.contains { $0.state == .running && $0[m] != nil } }
        hasPod = recorded.contains(.balance)
        guard running > 0 else { return nil }
    }

    /// Over all of the running.
    public func mean(_ m: FormMeasure) -> Double? {
        var sum = 0.0, n = 0.0
        for b in blocks where b.state == .running {
            if let v = b[m] {
                sum += v * b.seconds
                n += b.seconds
            }
        }
        return n > 0 ? sum / n : nil
    }

    /// "Recorded for 32 of 58 min.", when it was not nearly all of it.
    public func coverage(_ m: FormMeasure) -> String? {
        let n = blocks.reduce(0) { $0 + ($1.state == .running && $1[m] != nil ? $1.seconds : 0) }
        guard n > 0, n < running * 0.8 else { return nil }
        return "Recorded for \(EnduranceText.minutes(Int(n))) of \(EnduranceText.minutes(Int(running))) running."
    }

    /// What none of this counts.
    public var leftOut: String? {
        let parts = [(walking, "walking"), (standing, "standing or paused")].filter { $0.0 >= 30 }
            .map { "\(EnduranceText.duration($0.0)) \($0.1)" }
        return parts.isEmpty ? nil : "Running only: \(parts.joined(separator: " and ")) left out."
    }

    // MARK: speed and slope

    /// How much each measure changes for a metre a second and for a slope of 1,
    /// among blocks of about one slope. Little to go on is drawn towards nothing.
    func slopes(_ m: FormMeasure) -> [Double] {
        struct Sums { var n = 0.0, v = 0.0, g = 0.0, y = 0.0 }
        var bins: [Int: Sums] = [:]
        let used = blocks.compactMap { b -> (bin: Int, w: Double, v: Double, g: Double, y: Double)? in
            guard b.counts(m), let g = b.grade, let y = b[m] else { return nil }
            return (FormSlope.bin(g), b.seconds / Self.blockLength, b.speed, g, y)
        }
        for u in used {
            bins[u.bin, default: Sums()].n += u.w
            bins[u.bin]!.v += u.w * u.v
            bins[u.bin]!.g += u.w * u.g
            bins[u.bin]!.y += u.w * u.y
        }
        var vv = 0.2, gg = 0.008, vg = 0.0, vy = 0.0, gy = 0.0
        for u in used {
            let b = bins[u.bin]!, v = u.v - b.v / b.n, g = u.g - b.g / b.n, y = u.y - b.y / b.n
            vv += u.w * v * v
            gg += u.w * g * g
            vg += u.w * v * g
            vy += u.w * v * y
            gy += u.w * g * y
        }
        let det = vv * gg - vg * vg
        return [(vy * gg - gy * vg) / det, (gy * vv - vy * vg) / det]
    }

    /// A few kilobytes that say all another run is compared with.
    public static func digest(_ run: FormRun, _ streams: [ActivityStream]) -> RunFormDigest {
        guard let form = RunForm(run, streams, heart: .unknown) else {
            return RunFormDigest(id: run.id, sport: run.sport, startedAt: run.startedAt, hasPod: false, cells: [], slopes: [:])
        }
        return form.digest()
    }

    func digest() -> RunFormDigest {
        struct Sums {
            var n = 0.0, v = 0.0, g = 0.0
            var sums = [Double](repeating: 0, count: FormMeasure.allCases.count), ns = [Double](repeating: 0, count: FormMeasure.allCases.count)
        }
        var cells: [FormCell: Sums] = [:]
        for b in blocks where b.isSteady {
            guard let c = b.bin, let g = b.grade else { continue }
            var s = cells[c] ?? Sums()
            s.n += b.seconds
            s.v += b.seconds * b.speed
            s.g += b.seconds * g
            for m in FormMeasure.form {
                if let y = b[m] {
                    s.sums[m.index] += b.seconds * y
                    s.ns[m.index] += b.seconds
                }
            }
            cells[c] = s
        }
        func round(_ x: Double, _ to: Double) -> Double { (x * to).rounded() / to }
        let measures = FormMeasure.form.filter(recorded.contains)
        return RunFormDigest(
            id: run.id, sport: run.sport, startedAt: run.startedAt, hasPod: hasPod,
            cells: cells.filter { $0.value.n >= 20 }.sorted { ($0.key.grade, $0.key.speed) < ($1.key.grade, $1.key.speed) }.map { c, s in
                RunFormDigest.Cell(grade: c.grade, speed: c.speed, v: round(s.v / s.n, 1000), g: round(s.g / s.n, 10_000), means: Dictionary(uniqueKeysWithValues: measures.compactMap { m in
                    s.ns[m.index] < 20 ? nil : (m.channel, RunFormDigest.Mean(s: Foundation.round(s.ns[m.index]), m: round(s.sums[m.index] / s.ns[m.index], 1000)))
                }))
            },
            slopes: Dictionary(uniqueKeysWithValues: measures.map { ($0.channel, slopes($0).map { round($0, 1000) }) })
        )
    }
}

extension FormBlock {
    /// Fit to be compared.
    func counts(_ m: FormMeasure) -> Bool { m == .heart ? isSettled : isSteady }
}
