// `FuelReads` over PostgREST. The rates, and which runs are asked about, are
// the server's views': nothing is worked out here.

import Foundation

extension PostgRESTAnalysisReads: FuelReads {
    public func runFuel(id: String) async -> Cached<RunFuel>? {
        await cached("run_fuel", "phone:run-fuel:\(id)") {
            struct Ask: Decodable, Sendable { var prompt_status: String }
            async let notes = get([FuelNote].self, "v_activity_annotations", [
                ("select", "annotation_id,carbs_g,carbs_g_per_h,fluid_ml,fluid_ml_per_h,sodium_mg,sodium_mg_per_h,gi_symptoms"),
                ("activity_id", "eq.\(id)"),
            ])
            async let asks = get([Ask].self, "v_fuel_history", [("select", "prompt_status"), ("activity_id", "eq.\(id)")])
            return try await RunFuel(note: notes.first, promptStatus: asks.first?.prompt_status)
        }
    }

    public func fuelProducts() async -> Cached<[FuelProduct]>? {
        await cached("fuel_products", "phone:fuel-products") {
            try await get([FuelProduct].self, "fuel_presets", [
                ("select", "id,label,carbs_g,fluid_ml,sodium_mg"), ("retired_at", "is.null"), ("order", "created_at.asc,id.asc"),
            ])
        }
    }

    public func fuelHistory() async -> Cached<[FuelRun]>? {
        await cached("fuel_history", "phone:fuel-history") {
            try await get([FuelRun].self, "v_fuel_history", [
                ("select", "activity_id,local_date,duration_s,duration_basis,race,carbs_g,carbs_g_per_h,gi_symptoms,prompt_status"),
                ("order", "started_at.desc,activity_id.desc"), ("limit", "100"),
            ])
        }
    }
}
