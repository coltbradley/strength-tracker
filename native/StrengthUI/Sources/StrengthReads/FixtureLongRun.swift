// Made-up long runs over made-up hills, for the demo and for the tests that
// count how often "How it went" is wrong. Seeded, so each comes out the same
// every time. No real person's data, and no real place.

import Foundation

struct MadeUpRun: Sendable {
    /// Metres and rise over distance, one piece of ground after the other.
    typealias Ground = [(length: Double, grade: Double)]

    var ground: Ground
    /// Metres a second on the flat, fresh.
    var pace = 2.75
    /// How much longer each metre takes at the end; it grows from `turn` on.
    var fadeUp = 0.0, fadeFlat = 0.0, fadeDown = 0.0
    /// Share of the run where the fading begins.
    var turn = 0.5
    /// Metres into the run, and seconds stood still.
    var stops: [(at: Double, seconds: Double)] = []
    /// Seconds of walking in every ten minutes, all the way.
    var walkBreaks = 0.0
    /// A slow line of people from here to there.
    var queue: ClosedRange<Double>?
    /// Beats a minute gained by the end at the same effort, or lost.
    var heartDrift = 0.0
    var hasHeart = true
    /// How rough and smooth ground alternate: the spread of pace over a few hundred metres.
    var rough = 0.09
    /// The same over a kilometre or two: a stony ridge, a smooth road.
    var stony = 0.04
    /// Metres the barometer is off from one second to the next.
    var barometer = 0.3
    /// Seconds between samples.
    var every = 1
    /// Share of the samples lost in gaps of a minute or two.
    var gaps = 0.0
    var seed: UInt64 = 1

    /// SplitMix64.
    struct Chance: RandomNumberGenerator, Sendable {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9e37_79b9_7f4a_7c15
            var z = state
            z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
            z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
            return z ^ (z >> 31)
        }
        mutating func bell() -> Double {
            let a = Double.random(in: 1e-12..<1, using: &self), b = Double.random(in: 0..<1, using: &self)
            return (-2 * log(a)).squareRoot() * cos(2 * .pi * b)
        }
    }

    /// Hills one after the other until `metres` are full.
    static func hills(_ metres: Double, steep: Double, seed: UInt64) -> Ground {
        var chance = Chance(state: seed), out: Ground = [], done = 0.0, up = true, high = 0.0
        while done < metres {
            if Double.random(in: 0..<1, using: &chance) < 0.35 {
                let flat = Double.random(in: 300...1_800, using: &chance)
                out.append((flat, Double.random(in: -0.02...0.02, using: &chance)))
                done += flat
            }
            let grade = Double.random(in: steep * 0.35...steep, using: &chance)
            // What was climbed is come down again.
            let length = up ? Double.random(in: 400...3_000, using: &chance) : max(200, high / grade)
            // No hill is one slope from foot to top.
            var left = length
            while left > 0 {
                let part = min(left, Double.random(in: 120...450, using: &chance))
                out.append((part, (up ? grade : -grade) * Double.random(in: 0.4...1.6, using: &chance)))
                left -= part
            }
            high = up ? length * grade : 0
            up.toggle()
            done += length
        }
        return out
    }

    /// J/kg/m (Minetti 2002); descents held at 80% of flat, as `pace-plan.mjs` has it.
    private static func cost(_ i: Double) -> Double {
        let i = min(0.45, max(-0.45, i))
        let c = 155.4 * pow(i, 5) - 30.4 * pow(i, 4) - 43.3 * pow(i, 3) + 46.3 * i * i + 19.5 * i + 3.6
        return max(c, 2.88) / 3.6
    }

    var streams: [ActivityStream] {
        var chance = Chance(state: seed &* 7_919 &+ 17)
        let whole = ground.reduce(0) { $0 + $1.length }
        var t = 0.0, m = 0.0, high = 400.0, piece = 0, left = ground[0].length, grade = 0.0
        var slow = 0.0, quick = 0.0, long = 0.0, off = 0.0, stopsLeft = stops.sorted { $0.at < $1.at }, standing = 0.0
        var heart = 95.0, missing = 0.0
        var time: [Double] = [], distance: [Double?] = [], altitude: [Double?] = [], hr: [Double?] = []
        var speed: [Double?] = [], cadence: [Double?] = [], contact: [Double?] = [], power: [Double?] = []
        while m < whole {
            // The ground turns over some 40 m, never with a corner.
            grade += (ground[piece].grade - grade) * 0.07
            let share = m / whole, tired = share <= turn ? 0 : (share - turn) / (1 - turn)
            let fade = grade > 0.03 ? fadeUp : grade < -0.03 ? fadeDown : fadeFlat
            slow += (-slow * 0.008 + chance.bell() * rough * 0.126)
            long += (-long * 0.0015 + chance.bell() * stony * 0.0548)
            quick += (-quick * 0.08 + chance.bell() * 0.05 * 0.39)
            var v = pace / Self.cost(grade) * exp(slow + quick + long) / (1 + fade * tired)
            // Steep ground is walked.
            var walks = grade > 0.13 || v < 1.75
            if walks { v = min(v, 1.75) }
            if walkBreaks > 0, t.truncatingRemainder(dividingBy: 600) > 600 - walkBreaks { (v, walks) = (min(v, 1.5), true) }
            if queue?.contains(m) == true { (v, walks) = (0.7, true) }
            if let next = stopsLeft.first, m >= next.at {
                standing = next.seconds
                stopsLeft.removeFirst()
            }
            if standing > 0 { (v, standing) = (0, standing - 1) }
            let effort = v == 0 ? 0 : min(1.15, v * Self.cost(grade) / pace)
            heart += (88 + 62 * effort + heartDrift * tired - heart) * 0.025
            off += -off * 0.002 + chance.bell() * 0.02
            if missing <= 0, gaps > 0, Double.random(in: 0..<1, using: &chance) < gaps / 90 { missing = Double.random(in: 60...120, using: &chance) }
            missing -= 1
            if Int(t) % every == 0, missing <= 0 {
                time.append(t)
                distance.append((m * 10).rounded() / 10)
                speed.append(v)
                altitude.append(((high + off + chance.bell() * barometer) * 5).rounded() / 5)
                hr.append(hasHeart ? (heart + chance.bell()).rounded() : nil)
                cadence.append(v == 0 ? 0 : (walks ? 116 : 172 - 12 * tired * max(fadeFlat, 0) / 0.2 + chance.bell() * 2).rounded())
                contact.append(v == 0 || walks ? nil : (240 + 25 * tired * max(fadeFlat, 0) / 0.2 + chance.bell() * 4).rounded())
                power.append(v == 0 ? 0 : (v * Self.cost(grade) * 88 + chance.bell() * 10).rounded())
            }
            m += v
            high += v * grade
            left -= v
            while left <= 0, piece + 1 < ground.count {
                piece += 1
                left += ground[piece].length
            }
            t += 1
        }
        return [ActivityStream(channel: "time", samples: time), ActivityStream(channel: "distance", samples: distance), ActivityStream(channel: "speed", samples: speed),
                ActivityStream(channel: "altitude", samples: altitude), ActivityStream(channel: "cadence", samples: cadence), ActivityStream(channel: "gct", samples: contact),
                ActivityStream(channel: "power", samples: power, powerSource: "native")] + (hasHeart ? [ActivityStream(channel: "heart_rate", samples: hr)] : [])
    }
}
