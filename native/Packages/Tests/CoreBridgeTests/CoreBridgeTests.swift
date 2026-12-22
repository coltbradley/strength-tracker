import Testing
import CoreBridge

// The rules themselves are tested against the shared vectors in
// native/StrengthCore; this only proves the bridge forwards to them.
@Test func bridgeForwardsToStrengthCore() throws {
    let b = try buildSetLoad(typedValue: 225, typedUnit: .lb, loadEntry: .total)
    #expect(b.loadKg == 102.06)
    #expect(isAcceptedAuthoredLoad(loadKg: 100, loadEntry: "total", enteredLoad: 225, enteredUnit: "lb") != .ok)
    #expect(formatLoad(102.06, .kg) == "102.1")
    #expect(toTypedDisplay(61.235, .kg) == 61.24)
    #expect(defaultLoadEntry(equipment: "dumbbell", name: "Seated Dumbbell Press") == .perSide)
    #expect(jsNumberText(225) == "225")
}
