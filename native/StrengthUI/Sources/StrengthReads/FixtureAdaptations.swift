// The demo's one waiting change, from today, answered in memory. Made up.

import Foundation

extension FixtureReads: AdaptationReads {
    public func adaptations() async -> Cached<[Adaptation]>? { wrap(await FixtureAdaptations.shared.waiting) }

    public func decideAdaptation(id: String, accept: Bool) async throws {
        if stale == .offline { throw RunningPlanError.offline }
        try await FixtureAdaptations.shared.decide(id)
    }
}

actor FixtureAdaptations {
    static let shared = FixtureAdaptations()

    private(set) var waiting: [Adaptation]

    init(today: String = FixtureRunningPlan.deviceDay()) {
        waiting = [Adaptation(
            id: "fixture-adaptation-1", kind: "deload", modality: "strength", startsOn: today,
            endsOn: PostgRESTAnalysisReads.day(today, plus: 6) ?? today, change: Adaptation.Change(volumePct: -40, intensity: "held"),
            explanation: "Your squat’s estimated max was down in two sessions in a row, and this is your sixth week without a lighter one.",
            evidence: Adaptation.Evidence(asOf: PostgRESTAnalysisReads.day(today, plus: -1) ?? today, count: 4),
            guardrail: Adaptation.Guardrail(status: "passed"))]
    }

    func decide(_ id: String) throws {
        guard waiting.contains(where: { $0.id == id }) else { throw RunningPlanError.refused("This no longer waits for an answer.") }
        waiting.removeAll { $0.id == id }
    }
}
