// Made-up running form for the demo, previews and tests: the long trail run
// with a strap, tired at the end; the treadmill run with a plain wrist watch;
// and earlier runs of each kind. No real person's data.

import Foundation

extension FixtureReads: RunFormReads {
    public func runForm(id: String) async -> Cached<RunFormData>? {
        guard let detail = await activity(id: id)?.value, let a = detail.activity,
              ["run", "trail_run", "treadmill_run", "track"].contains(a.sport) else { return wrap(RunFormData(run: nil)) }
        let run = FormRun(id: a.id, sport: a.sport, startedAt: a.startedAt, distanceM: a.distanceM)
        guard !detail.streams.isEmpty else { return wrap(RunFormData(run: run)) }
        let isTrail = a.sport == "trail_run"
        return wrap(RunFormData(run: run, streams: Self.form(detail.streams, tired: isTrail ? 1 : 0, day: 0, strap: isTrail, wrist: a.sport == "treadmill_run"),
                                hasBeats: isTrail, hrSource: detail.note?.hrSource))
    }

    public func earlierRunForms(sports: [String], before: String?, limit: Int, digest: @escaping RunFormDigester) async -> RunFormHistory? {
        var runs: [(FormRun, [ActivityStream])] = []
        if sports.contains("trail_run") || sports.contains("treadmill_run") {
            let isTrail = sports.contains("trail_run")
            for k in 1...16 {
                let metres = Double(9_000 + (k * 7 % 5) * 1_500), seconds = Int(metres / 2.6)
                let at = "\(PostgRESTAnalysisReads.day("2026-12-04", minus: k * 9))T07:30:00+00:00"
                let streams = Self.streams(seconds, hilly: isTrail, metres: metres)
                runs.append((FormRun(id: "form-\(k)", sport: sports[0], startedAt: at, distanceM: metres),
                             Self.form(streams, tired: 0.2, day: k, strap: isTrail, wrist: !isTrail)))
            }
        }
        for id in ["a-trail", "a-tread", "a-track", "a-track-before"] {
            if let d = await runForm(id: id)?.value, let run = d.run, sports.contains(run.sport) { runs.append((run, d.streams)) }
        }
        let wanted = runs.filter { r in before.map { r.0.startedAt < $0 } ?? true }.sorted { $0.0.startedAt > $1.0.startedAt }.prefix(limit)
        return RunFormHistory(digests: wanted.map { digest($0.0, $0.1) })
    }

    /// Form that follows the speed and the ground of the samples given: walking
    /// where it is steep, `day` for how runs differ, `tired` for how it ends.
    static func form(_ streams: [ActivityStream], tired: Double, day: Int, strap: Bool, wrist: Bool) -> [ActivityStream] {
        func samples(_ name: String) -> [Double?] { streams.first { $0.channel == name }?.samples ?? [] }
        let time = samples("time"), speed = samples("speed"), metres = samples("distance"), height = samples("altitude")
        let off = day == 0 ? 0.4 : sin(Double(day) * 2.4)
        var cadence: [Double?] = [], contact: [Double?] = [], length: [Double?] = [], ratio: [Double?] = [], bounce: [Double?] = [], balance: [Double?] = []
        for i in time.indices {
            let v = speed[i] ?? 2.6, t = time[i] ?? 0, share = Double(i) / Double(time.count)
            let a = max(0, i - 4), b = min(time.count - 1, i + 4)
            var grade = 0.0
            if metres.count == time.count, height.count == time.count, let x = metres[a], let y = metres[b], let low = height[a], let high = height[b], y > x {
                grade = (high - low) / (y - x)
            }
            // Small and never the same twice, but the same every time it is made.
            func ripple(_ k: Double) -> Double { sin(t / 31 * k + Double(day)) * 0.6 + sin(t / 7.3 * k) * 0.4 }
            let fade = tired * max(0, (share - 0.45) / 0.55), isWalk = grade > 0.17
            let steps = isWalk ? 116 + 3 * ripple(1) : 170 + 9 * (v - 2.6) + 18 * grade + 1.6 * off - 5 * fade + 1.5 * ripple(1.3)
            let step = v * 60_000 / steps, vr = 8.2 - 0.6 * (v - 2.6) - 5 * grade + 0.15 * off + 0.25 * fade + 0.12 * ripple(0.7)
            cadence.append(steps)
            length.append(step)
            contact.append(isWalk ? nil : 248 - 36 * (v - 2.6) + 45 * grade + 3 * off + 13 * fade + 2.5 * ripple(0.9))
            ratio.append(isWalk ? nil : vr)
            bounce.append(isWalk ? nil : step * vr / 100)
            balance.append(isWalk ? nil : 50.4 + 0.2 * off + 2.5 * max(-0.1, min(0.1, -grade)) + 0.3 * ripple(1.1))
        }
        var out = streams + [ActivityStream(channel: "cadence", samples: cadence), ActivityStream(channel: "step_length", samples: length)]
        if !wrist {
            out += [ActivityStream(channel: "gct", samples: contact), ActivityStream(channel: "vertical_ratio", samples: ratio),
                    ActivityStream(channel: "vertical_oscillation", samples: bounce)]
        }
        if strap { out.append(ActivityStream(channel: "gct_balance", samples: balance)) }
        return out
    }
}
