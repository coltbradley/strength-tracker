// `RunFormReads` over PostgREST: the same client, token, cache and error rules
// as the other reads, under the owner's own RLS. No place is read here.

import Foundation

extension PostgRESTAnalysisReads: RunFormReads {
    /// Another way of making digests needs another number, or old ones are kept.
    static let formDigestsKey = "mac:run-form-digests:1"
    /// About a year of runs; the oldest go first.
    static let formDigestsKept = 250
    private static let runSports: Set<String> = ["run", "trail_run", "treadmill_run", "track"]

    public func runForm(id: String) async -> Cached<RunFormData>? {
        await cached("run_form", "mac:run-form:\(id)") {
            let found = try await get([FormRun].self, "v_live_activities", [
                ("select", "id,sport,started_at,distance_m"), ("id", "eq.\(id)"), ("limit", "1"),
            ])
            guard let run = found.first, Self.runSports.contains(run.sport) else { return RunFormData(run: nil) }
            async let streams = formStreams(of: id)
            // Only that they are there: an hour of beats is as big as a channel, and none is shown.
            async let beats = get([FormChannel].self, "activity_streams", [
                ("select", "activity_id"), ("activity_id", "eq.\(id)"), ("channel", "eq.rr"), ("sample_count", "gt.0"),
            ])
            async let said = get([FormHeartSource].self, "v_activity_annotations", [
                ("select", "hr_source"), ("activity_id", "eq.\(id)"),
            ])
            return try await RunFormData(run: run, streams: streams, hasBeats: !beats.isEmpty, hrSource: said.first?.hrSource)
        }
    }

    private func formStreams(of id: String) async throws -> [ActivityStream] {
        try await get([ActivityStream].self, "activity_streams", [
            ("select", "channel,samples"), ("activity_id", "eq.\(id)"),
            ("channel", "in.(time,distance,speed,altitude,heart_rate,cadence,gct,gct_balance,vertical_oscillation,vertical_ratio,step_length)"),
        ])
    }

    public func earlierRunForms(sports: [String], before: String?, limit: Int, digest: @escaping RunFormDigester) async -> RunFormHistory? {
        let saved = savedDigests()
        // Of the runs there are, only those with something to read: many have no file.
        let listed = await cached("run_form_list", "mac:run-form-list:\(sports.joined(separator: "+")):\(limit):\(before ?? "newest")") {
            let runs = try await get([FormRun].self, "v_live_activities", [
                ("select", "id,sport,started_at,distance_m"), ("sport", Self.inList(sports)),
                ("order", "started_at.desc,id.desc"), ("limit", String(limit * 3)),
            ] + (before.map { [("started_at", "lt.\($0)")] } ?? []))
            let read = Set(try await getByIds(runs.map(\.id)) { ids in
                try await self.get([FormChannel].self, "activity_streams", [
                    ("select", "activity_id"), ("activity_id", ids), ("channel", "eq.cadence"),
                ])
            }.map(\.activityId))
            return Array(runs.filter { read.contains($0.id) }.prefix(limit))
        }
        guard let listed else {
            // Without the list, what is kept of them, said not to be all.
            let kept = saved.values.filter { sports.contains($0.sport) && before.map(Self.isBefore($0.startedAt)) ?? true }
                .sorted { ($0.startedAt, $0.id) > ($1.startedAt, $1.id) }
            return kept.isEmpty ? nil : RunFormHistory(digests: Array(kept.prefix(limit)), isPartial: true)
        }
        let wanted = listed.value, missing = wanted.filter { saved[$0.id] == nil }
        guard !missing.isEmpty, !SavedCopy.isOn else {
            return RunFormHistory(digests: wanted.compactMap { saved[$0.id] }, isPartial: !missing.isEmpty)
        }
        // A few at a time, each kept as soon as it is made: leaving the page loses at most those under way.
        var made: [String: RunFormDigest] = [:]
        await withTaskGroup(of: RunFormDigest?.self) { group in
            var next = missing.makeIterator()
            func start() {
                guard !Task.isCancelled, let run = next.next() else { return }
                group.addTask {
                    guard let streams = try? await self.formStreams(of: run.id), !streams.isEmpty else { return nil }
                    return digest(run, streams)
                }
            }
            for _ in 0..<3 { start() }
            var unsaved = 0
            while let answer = await group.next() {
                // Without an answer the rest would only wait for theirs.
                guard let answer else { continue }
                made[answer.id] = answer
                unsaved += 1
                if unsaved == 5 {
                    keepDigests(made)
                    unsaved = 0
                }
                start()
            }
        }
        if !made.isEmpty { keepDigests(made) }
        let digests = wanted.compactMap { made[$0.id] ?? saved[$0.id] }
        return RunFormHistory(digests: digests, isPartial: digests.count < wanted.count)
    }

    /// The server writes every instant the same way, in UTC, so the texts sort as the times do.
    private static func isBefore(_ start: String) -> (String) -> Bool { { start < $0 } }

    private func savedDigests() -> [String: RunFormDigest] {
        guard let (data, _) = try? cache.get(Self.formDigestsKey), let all = try? JSONDecoder().decode([RunFormDigest].self, from: data) else { return [:] }
        return Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private func keepDigests(_ made: [String: RunFormDigest]) {
        // Read again: another page may have kept some meanwhile.
        let all = savedDigests().merging(made) { _, new in new }.values.sorted { ($0.startedAt, $0.id) > ($1.startedAt, $1.id) }
        if let data = try? JSONEncoder().encode(Array(all.prefix(Self.formDigestsKept))) { try? cache.put(Self.formDigestsKey, data, at: now()) }
    }
}

private struct FormChannel: Decodable, Sendable {
    var activityId: String
    enum CodingKeys: String, CodingKey { case activityId = "activity_id" }
}

private struct FormHeartSource: Decodable, Sendable {
    var hrSource: String?
    enum CodingKeys: String, CodingKey { case hrSource = "hr_source" }
}
