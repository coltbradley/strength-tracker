// The Program pane: what is coming. For now the week the phone shows.

import StrengthCore
import StrengthReads
import StrengthUI
import SwiftUI

struct ProgramPane: View {
    let reads: any MacReads
    let account: MacAccount
    let timeZone: TimeZone
    let unit: LoadUnit
    /// The account's local date.
    let today: String
    let reload: Int

    var body: some View { WeekScreen(reads: reads, timeZone: timeZone, unit: unit, reload: reload) }
}
