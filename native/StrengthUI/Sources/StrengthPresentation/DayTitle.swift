// What a planned day is called. `day_index` counts from 0; people count from 1.

import Foundation

public enum DayTitle {
    public static func of(_ label: String?, index: Int?) -> String {
        let name = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "Day \((index ?? 0) + 1)" : name
    }
}
