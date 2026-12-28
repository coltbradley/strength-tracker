// Made-up fuel for the demo and the tests: the long trail run is answered, the
// session on the track is not a run anybody is asked about.

import Foundation

extension FixtureReads: FuelReads {
    public func runFuel(id: String) async -> Cached<RunFuel>? {
        wrap(id == "a-trail"
            ? RunFuel(note: FuelNote(annotationId: "n-trail", carbsG: 180, carbsGPerH: 71.2, fluidMl: 1_500, fluidMlPerH: 593,
                                     sodiumMg: 900, sodiumMgPerH: 356, giSymptoms: 1), promptStatus: "answered")
            : RunFuel())
    }

    public func fuelProducts() async -> Cached<[FuelProduct]>? { wrap(Self.fuelProducts) }
    public func fuelHistory() async -> Cached<[FuelRun]>? { wrap(Self.fuelHistory) }

    public static let fuelProducts = [
        FuelProduct(id: "p-gel", label: "Gel", carbsG: 25, sodiumMg: 50),
        FuelProduct(id: "p-bottle", label: "Bottle, drink mix", carbsG: 40, fluidMl: 500, sodiumMg: 300),
        FuelProduct(id: "p-water", label: "Water", carbsG: 0, fluidMl: 500),
    ]

    public static let fuelHistory = [
        FuelRun(id: "a-trail", localDate: "2026-12-05", durationS: 9_100, carbsG: 180, carbsGPerH: 71.2, giSymptoms: 1, promptStatus: "answered"),
        FuelRun(id: "f-2", localDate: "2026-11-22", durationS: 8_400, carbsG: 125, carbsGPerH: 53.6, giSymptoms: 0, promptStatus: "answered"),
        FuelRun(id: "f-3", localDate: "2026-11-08", durationS: 7_500, promptStatus: "not_asked"),
        FuelRun(id: "f-4", localDate: "2026-10-18", durationS: 10_800, isRace: true, carbsG: 240, carbsGPerH: 80, giSymptoms: 2, promptStatus: "answered"),
        FuelRun(id: "f-5", localDate: "2026-10-04", durationS: 6_300, carbsG: 0, carbsGPerH: 0, promptStatus: "answered"),
        FuelRun(id: "f-6", localDate: "2026-09-20", durationS: 7_200, carbsG: 75, carbsGPerH: 37.5, giSymptoms: 0, promptStatus: "answered"),
    ]
}
