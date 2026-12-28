import Testing
import CoreBridge

// One scenario per load-presentation mode (docs/rules/loads.md, "Load
// presentation modes"), checked against what the PWA's session screen shows
// for the same exercise (Session.tsx `viewFor`, lib/loadPicture.ts). The rules
// underneath are StrengthCore's and are held to vectors/loadStyle.json,
// loadEntry.json, plates.json and displayLoad.json there.

private let kg = GymInventory.defaults(.kg)
private let lb = GymInventory.defaults(.lb)

private func view(_ equipment: String?, _ name: String, prescribed: LoadEntryMode? = nil,
                  _ o: LoadOverrides = LoadOverrides(), unit: LoadUnit = .kg) -> LoadPresentation {
    LoadPresentation.resolve(equipment: equipment, name: name, prescribed: prescribed, overrides: o, unit: unit,
                             gym: unit == .kg ? kg : lb)
}

@Suite struct LoadPresentationModeTests {
    @Test func barbellIsPlatesOnTheSelectedBar() throws {
        let v = view("barbell", "Barbell Squat")
        #expect(v.picture == .plates)
        #expect(v.mode == .total)
        #expect(!v.canToggleEntry)
        #expect(!v.canSwitchStyle)
        #expect(v.baseKg == 20 && v.baseKnown && v.baseName == .bar)
        let split = try #require(v.plateSplit(totalKg: 100, inventoryKg: kg.platesKg, unit: .kg))
        #expect(LoadPictureText.plateText(split, baseKg: v.baseKg, unit: .kg, baseName: v.baseName) == "25 + 15 per side")
        #expect(LoadPictureText.baseText(v, unit: .kg) == "Bar 20 kg")
        // The lifter's own bar (a 15 kg bar) is the base, in either unit.
        let own = view("barbell", "Barbell Squat", LoadOverrides(barKg: 15))
        let s15 = try #require(own.plateSplit(totalKg: 100, inventoryKg: kg.platesKg, unit: .kg))
        #expect(LoadPictureText.plateText(s15, baseKg: 15, unit: .kg) == "25 + 15 + 2.5 per side")
        let inLb = view("barbell", "Barbell Bench Press", unit: .lb)
        let s225 = try #require(inLb.plateSplit(totalKg: 225 * kgPerLb, inventoryKg: lb.platesKg, unit: .lb))
        #expect(LoadPictureText.plateText(s225, baseKg: inLb.baseKg, unit: .lb) == "45 + 45 per side")
        #expect(LoadPictureText.baseText(inLb, unit: .lb) == "Bar 45 lb")
    }

    @Test func aPlateLoadedMachineAsksForItsSledBeforeDrawingIt() throws {
        let v = view("machine", "Leg Press")
        #expect(v.picture == .plates)
        #expect(v.baseName == .sled)
        #expect(!v.baseKnown)
        #expect(v.plateSplit(totalKg: 140, inventoryKg: kg.platesKg, unit: .kg) == nil)
        #expect(LoadPictureText.baseText(v, unit: .kg) == "Sled weight not set")
        #expect(v.canSwitchStyle)
        let set = view("machine", "Leg Press", LoadOverrides(barKg: 40))
        let split = try #require(set.plateSplit(totalKg: 140, inventoryKg: kg.platesKg, unit: .kg))
        #expect(LoadPictureText.plateText(split, baseKg: 40, unit: .kg, baseName: .sled) == "25 + 25 per side")
        let empty = try #require(set.plateSplit(totalKg: 40, inventoryKg: kg.platesKg, unit: .kg))
        #expect(LoadPictureText.plateText(empty, baseKg: 40, unit: .kg, baseName: .sled) == "Sled only")
    }

    @Test func aPinStackShowsThePinNeverAComputedPosition() {
        let v = view("cable", "Seated Cable Row")
        #expect(v.picture == .stack)
        #expect(!v.canSwitchStyle) // a cable has no plate sled to switch to
        #expect(v.plateSplit(totalKg: 60, inventoryKg: kg.platesKg, unit: .kg) == nil)
        #expect(LoadPictureText.stackText(totalKg: 40 * kgPerLb, unit: .lb) == "Pin at 40 lb")
        // A chest press guesses stack but may have a plate-loaded sibling.
        let chest = view("machine", "Machine Chest Press")
        #expect(chest.picture == .stack && chest.canSwitchStyle)
        // The lifter's switch to plates is honoured, and stays switchable back.
        let switched = view("machine", "Machine Chest Press", LoadOverrides(loadStyle: .plates))
        #expect(switched.picture == .plates && switched.canSwitchStyle)
    }

    @Test func aPairOfDumbbellsIsTypedPerHand() {
        let v = view("dumbbell", "Dumbbell Bench Press")
        #expect(v.picture == .pair)
        #expect(v.perSide && v.canToggleEntry)
        #expect(v.style == nil)
        #expect(v.stepKg == 1)
        #expect(LoadPictureText.bellText(implementKg: 25 * kgPerLb, pair: true, unit: .lb, shown: 25)
                == "25 + 25 = 50 lb total")
        // The lifter's own step wins over the per-hand grid.
        #expect(view("dumbbell", "Dumbbell Bench Press", LoadOverrides(stepKg: 2)).stepKg == 2)
    }

    @Test func oneImplementIsTheWholeSystem() {
        let row = view("dumbbell", "One-Arm Dumbbell Row")
        #expect(row.picture == .single)
        #expect(row.mode == .total && row.canToggleEntry)
        #expect(row.stepKg == 2.5)
        #expect(LoadPictureText.bellText(implementKg: 30, pair: false, unit: .kg) == "30 kg · one dumbbell is the total")
        let swing = view("kettlebells", "Kettlebell Swing")
        #expect(swing.picture == .single && swing.bellWord == "kettlebell")
        #expect(LoadPictureText.bellText(implementKg: 24, pair: false, unit: .kg, word: "kettlebell")
                == "24 kg · one kettlebell is the total")
        // Two bells is one tap away, and the tap is the lifter's: it beats the guess.
        #expect(view("kettlebells", "Kettlebell Swing", LoadOverrides(loadEntry: .perSide)).picture == .pair)
    }

    @Test func bodyweightHasNoImplementToDraw() {
        let v = view("body only", "Pull-Up")
        #expect(v.picture == .bodyweight)
        #expect(v.bodyweight && !v.canToggleEntry)
        #expect(v.style == nil)
        // A missing equipment string is not the claim "no load".
        #expect(view(nil, "Custom Move").picture == .plain)
    }
}

@Suite struct LoadPresentationOrderTests {
    @Test func theLiftersChoiceBeatsThePrescriptionWhichBeatsTheGuess() {
        // The guess: a dumbbell press is a pair.
        #expect(view("dumbbell", "Dumbbell Shoulder Press").mode == .perSide)
        // The coach says total.
        #expect(view("dumbbell", "Dumbbell Shoulder Press", prescribed: .total).mode == .total)
        // The lifter, holding the weights, says per side: that wins.
        #expect(view("dumbbell", "Dumbbell Shoulder Press", prescribed: .total, LoadOverrides(loadEntry: .perSide)).mode
                == .perSide)
        // A barbell never grows a per-side toggle; a prescription saying per side does.
        #expect(!view("barbell", "Barbell Curl").canToggleEntry)
        #expect(view("cable", "Cable Curl", prescribed: .perSide).canToggleEntry)
    }

    @Test func thePresentationNeverChangesTheStoredTotal() throws {
        // The same 50 kg pair, typed per hand, is a 100 kg load_kg whatever is drawn.
        let pair = view("dumbbell", "Dumbbell Bench Press")
        let built = try buildSetLoad(typedValue: 50, typedUnit: .kg, loadEntry: pair.mode)
        #expect(built.loadKg == 100)
        // A sled's base only changes the plates, never the total.
        let sled = view("machine", "Leg Press", LoadOverrides(barKg: 40))
        let total = try buildSetLoad(typedValue: 140, typedUnit: .kg, loadEntry: sled.mode)
        #expect(total.loadKg == 140)
    }
}
