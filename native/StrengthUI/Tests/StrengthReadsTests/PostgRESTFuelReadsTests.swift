import Foundation
import Testing
@testable import StrengthReads

@Suite("Fuel reads and writes")
struct PostgRESTFuelReadsTests {
    @Test("a run's fuel is the server's note, its rates and whether it asks")
    func runFuel() async throws {
        let server = StubServer()
        server.route("v_activity_annotations", 200, #"[{"annotation_id":"n1","carbs_g":180,"carbs_g_per_h":71.2,"fluid_ml":null,"fluid_ml_per_h":null,"sodium_mg":0,"sodium_mg_per_h":0,"gi_symptoms":null}]"#)
        server.route("v_fuel_history", 200, #"[{"prompt_status":"answered"}]"#)
        let got = try #require(await makeReads(server).runFuel(id: "a1"))
        #expect(got.value == RunFuel(note: FuelNote(annotationId: "n1", carbsG: 180, carbsGPerH: 71.2, sodiumMg: 0, sodiumMgPerH: 0), promptStatus: "answered"))
        #expect(server.query("v_activity_annotations")["activity_id"] == ["eq.a1"])

        server.route("v_activity_annotations", 200, "[]")
        server.route("v_fuel_history", 200, "[]")
        #expect(await makeReads(server).runFuel(id: "a1")?.value == RunFuel())
    }

    @Test("products leave out those put away; history keeps unknown apart from zero")
    func lists() async throws {
        let server = StubServer()
        server.route("fuel_presets", 200, #"[{"id":"p1","label":"Bottle","carbs_g":40,"fluid_ml":500,"sodium_mg":null}]"#)
        server.route("v_fuel_history", 200, #"[{"activity_id":"a","local_date":"2026-12-05","duration_s":9100,"duration_basis":"moving","race":false,"carbs_g":0,"carbs_g_per_h":0.0,"gi_symptoms":null,"prompt_status":"answered"},{"activity_id":"b","local_date":"2026-11-05","duration_s":6000,"duration_basis":"elapsed","race":true,"carbs_g":null,"carbs_g_per_h":null,"gi_symptoms":2,"prompt_status":"answered"}]"#)
        let reads = makeReads(server)
        #expect(await reads.fuelProducts()?.value == [FuelProduct(id: "p1", label: "Bottle", carbsG: 40, fluidMl: 500)])
        #expect(server.query("fuel_presets")["retired_at"] == ["is.null"])
        let runs = try #require(await reads.fuelHistory()?.value)
        #expect(runs.map(\.carbsG) == [0, nil] && runs.map(\.durationBasis) == ["moving", "elapsed"])
    }

    @Test("the call names only what changed, with a null for what was taken back, and never the taps")
    func call() throws {
        let write = RunFuelWrite(id: "w1", activityId: "a1", said: ["carbs_g": 75, "fluid_ml": Int?.none],
                                 taps: [FuelTap(product: FuelProduct(id: "p1", label: "Gel", carbsG: 25), count: 3)])
        #expect(String(decoding: try write.call(), as: UTF8.self) == #"{"p_activity_id":"a1","p_id":"w1","p_said":{"carbs_g":75,"fluid_ml":null}}"#)
        // The phone's log gives all of it back.
        #expect(try JSONDecoder().decode(RunFuelWrite.self, from: JSONEncoder().encode(write)) == write)
    }

    @Test("a product is sent with every column; the skip is an in-app one")
    func rows() throws {
        let product = FuelProductInsert(product: FuelProduct(id: "p1", label: "Water", carbsG: 0, fluidMl: 500), userId: "u")
        let sent = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(product)) as? [String: Any])
        #expect(Set(sent.keys) == ["id", "user_id", "label", "carbs_g", "fluid_ml", "sodium_mg"] && sent["sodium_mg"] is NSNull)
        #expect(try JSONDecoder().decode(FuelProductInsert.self, from: JSONEncoder().encode(product)) == product)
        let skip = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(
            FuelPromptSkip(id: "s", userId: "u", scheduledFor: "2026-12-28T10:00:00.000Z", activityId: "a"))) as? [String: Any])
        #expect(Set(skip.keys) == ["id", "user_id", "kind", "scheduled_for", "channel", "skipped", "activity_id"])
        #expect(skip["kind"] as? String == "fuel" && skip["channel"] as? String == "in_app" && skip["skipped"] as? Bool == true)
    }
}
