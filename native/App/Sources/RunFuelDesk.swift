// Fuel on a run's page, kept in this account's write log (RunFuelLog.swift):
// safe before anything is shown as saved, and sent when there is a signal.

import StrengthPresentation
import StrengthReads
import StrengthStore
import StrengthUI
import SwiftUI

struct FuelDeskModifier: ViewModifier {
    @Environment(AppModel.self) private var model: AppModel?

    func body(content: Content) -> some View {
        content.environment(\.fuelDesk, model?.fuelDesk)
    }
}

/// The sheet by itself, from Today.
struct RunFuelSheet: View {
    let run: FuelSubject
    @Environment(AppModel.self) private var model

    var body: some View {
        if let reads = RunReads.source(for: model) { FuelSheet(subject: run, reads: reads).modifier(FuelDeskModifier()) }
    }
}

extension AppModel {
    /// nil when nobody is signed in: then fuel is read and not entered.
    var fuelDesk: FuelDesk? {
        guard let log = account?.log else { return nil }
        return FuelDesk(
            book: fuelBook,
            save: { [weak self] made in
                try RunFuelLog.save(log, made.write, replaces: made.replaces, newProducts: made.newProducts, skipsAsk: made.skipsAsk)
                self?.fuelSaved()
            },
            change: { [weak self] retire, add in
                try RunFuelLog.change(log, retire: retire, add: add)
                self?.fuelSaved()
            })
    }

    /// What this phone holds about fuel. Read again whenever the log changes.
    var fuelBook: FuelBook {
        _ = logRevision
        guard let log = account?.log else { return FuelBook() }
        do { return try RunFuelLog.book(log) } catch {
            return FuelBook(refused: "This phone’s own log could not be read: \(error.localizedDescription)")
        }
    }

    func skipFuel(_ activityId: String) throws {
        guard let log = account?.log else { return }
        try RunFuelLog.skip(log, activityId: activityId)
        fuelSaved()
    }

    /// Drawn at once, and sent if it can be.
    private func fuelSaved() {
        refreshLocal()
        flush()
    }
}
