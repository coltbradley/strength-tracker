// The five ranges of the Body page, from one source's nights: the sentences
// and what is drawn, down to where a name stands in a chart. The views only
// draw it.

import Foundation
import StrengthCore
import StrengthReads

struct Nights {
    typealias I = BodyInsights
    let signals: [String: WellnessSignal]
    let series: [String: [Int: Double]]
    let end: Int

    func side(_ span: BodySpan, _ context: BodyContext?) -> BodySide {
        let hearts = [I.hrvItem, I.hrItem].compactMap { signals[$0].map { part($0, span) } }
        let sleep = signals[I.sleepItem].map { part($0, span) }
        let logged = LoggedDays(context, end: end, days: max(30, span.days))
        var side = BodySide(reading: reading(span), use: use(span), logged: nil, hearts: hearts, sleep: sleep)
        switch span {
        case .today:
            if I.items.contains(where: { series[$0]?[end] != nil }) { side.logged = logged.near(end).map { "Logged: \($0)." } }
        case .month:
            standouts(&side, logged)
            side.beside = beside(logged, days(span))
        case .quarter:
            side.beside = beside(logged, days(span))
        case .week, .year: break
        }
        return side
    }

    func days(_ span: BodySpan) -> ClosedRange<Int> { (end - span.days + 1)...end }
    static func date(_ day: Int) -> String { Dates.shortDay(Dates.day(fromNumber: day)) }

    // MARK: The sentence at the top

    /// Where each of the two stands: last night, or the 7-day average.
    func reading(_ span: BodySpan) -> String {
        guard let hrv = signals[I.hrvItem] else { return noHrv(span) }
        guard I.weekRange(hrv) != nil else {
            let why = "HRV is coming in, but there is no usual range to hold it against yet. \(I.whyNoRange(hrv))"
            return [why, heartOnly(span)].compactMap { $0 }.joined(separator: " ")
        }
        switch span {
        case .today: return night(place(I.hrvItem), place(I.hrItem))
        case .week: return week(I.weekPlace(hrv), signals[I.hrItem].flatMap(I.weekPlace))
        case .month: return month(hrv)
        case .quarter, .year: return long(span)
        }
    }

    func place(_ item: String, on day: Int? = nil) -> UsualPlace? {
        guard let s = signals[item], let r = I.nightRange(s), let v = series[item]?[day ?? end] else { return nil }
        return I.place(v, r, item)
    }

    func noHrv(_ span: BodySpan) -> String {
        let name = signals.values.first.map { $0.attribution ?? Origin.label(origin: $0.origin, source: $0.source) } ?? "your watch"
        let first = "No HRV has come from \(name) yet. It takes a watch that measures HRV overnight, worn to sleep, and 6 weeks of nights for a usual range."
        return [first, heartOnly(span)].compactMap { $0 }.joined(separator: " ")
    }

    func heartOnly(_ span: BodySpan) -> String? {
        let p = span == .today ? place(I.hrItem) : signals[I.hrItem].flatMap(I.weekPlace)
        return p.map { "Resting heart rate \(span == .today ? "last night" : "over the last 7 days") was \(I.words($0))." }
    }

    static let often = "That often follows hard training, a late dinner, alcohol, poor sleep or illness."

    func night(_ hrv: UsualPlace?, _ hr: UsualPlace?) -> String {
        guard let hrv else {
            let latest = series[I.hrvItem]?.keys.max()
            let newest = latest.map { " The newest is from \(Self.date($0))." } ?? ""
            return ["No HRV for last night yet.\(newest)", heartOnly(.today)].compactMap { $0 }.joined(separator: " ")
        }
        guard let hr else { return "HRV last night was \(I.words(hrv)). There is no resting heart rate to hold beside it." }
        switch (hrv, hr) {
        case (.within, .within): return "HRV and resting heart rate were both in your usual range. An ordinary night for you."
        case (.below, .above): return "HRV was lower than usual and resting heart rate higher, so the two agree. \(Self.often)"
        case (.above, .below): return "HRV was higher than usual and resting heart rate lower, so the two agree. Higher is not better, only unusual."
        case (.below, .below), (.above, .above):
            return "HRV and resting heart rate were both \(hrv.rawValue) your usual range. They normally move opposite ways, so this night doesn't tell one story."
        case (.within, _): return "Resting heart rate was \(I.words(hr)) and HRV was not. On a single night that is common."
        case (_, .within): return "HRV was \(I.words(hrv)) and resting heart rate was not. On a single night that is common."
        }
    }

    func week(_ hrv: UsualPlace?, _ hr: UsualPlace?) -> String {
        guard let hrv else {
            let n = signals[I.hrvItem]?.recentN ?? 0
            let first = "\(n == 0 ? "No nights" : "Only \(TrendsText.count(n, "night"))") of HRV in the last 7 days. An average needs 3, so \(3 - n) more."
            return [first, heartOnly(.week)].compactMap { $0 }.joined(separator: " ")
        }
        switch (hrv, hr) {
        case (.within, .within?): return "Over 7 days, HRV and resting heart rate were both in your usual range. An ordinary week for you."
        case (.within, nil): return "Over 7 days, HRV was in your usual range."
        case (.within, let hr?): return "Over 7 days, HRV was in your usual range and resting heart rate was \(hr.rawValue) it."
        case (.below, .above?): return "Over 7 days, HRV was lower than usual and resting heart rate higher, so the two agree. \(Self.often)"
        case (.above, .below?): return "Over 7 days, HRV was higher than usual and resting heart rate lower, so the two agree. Higher is not better, only unusual."
        default:
            let other = hr.map { $0 == .within ? " Resting heart rate was as usual." : " Resting heart rate was \($0.rawValue) its range too." } ?? ""
            return "Over 7 days, HRV was \(I.words(hrv)).\(other)"
        }
    }

    /// On how many days each 7-day average was outside, and on how many both agreed.
    func month(_ s: WellnessSignal) -> String {
        func places(_ item: String) -> [Int: UsualPlace] {
            guard let s = signals[item], let r = I.weekRange(s) else { return [:] }
            return Dictionary(uniqueKeysWithValues: averages(item, days(.month)).map { ($0.day, I.place($0.value, r, item)) })
        }
        let hrv = places(I.hrvItem), hr = places(I.hrItem)
        if hrv.isEmpty { return "Too few nights of HRV in these 30 days for a 7-day average, which needs 3." }
        let low = hrv.filter { $0.value == .below }.count, high = hrv.filter { $0.value == .above }.count
        let hrOut = hr.filter { $0.value != .within }.count
        let agreed = hrv.filter { $0.value == .below && hr[$0.key] == .above }.count
        let first = low + high == 0 ? "Your 7-day HRV average stayed in your usual range on all \(hrv.count) days."
            : low == 0 || high == 0 ? "Your 7-day HRV average was \(low > 0 ? "below" : "above") your usual range on \(low + high) of \(hrv.count) days."
            : "Your 7-day HRV average was below your usual range on \(low) and above it on \(high) of \(hrv.count) days."
        if agreed > 0 { return "\(first) On \(agreed) of them resting heart rate was up as well. \(Self.often)" }
        if hr.isEmpty { return first }
        if hrOut == 0 { return "\(first) Resting heart rate stayed in its range\(low + high == 0 ? " too" : "")." }
        return "\(first) Resting heart rate was outside its range on \(hrOut)."
    }

    /// The last four weeks against the first four on screen.
    func ends(_ item: String, _ span: BodySpan) -> (first: Double, last: Double, moved: UsualPlace)? {
        guard let s = signals[item], let values = series[item]?.filter({ days(span).contains($0.key) }), let start = values.keys.min() else { return nil }
        let from = values.filter { $0.key < start + 28 }.map(\.value), to = values.filter { $0.key > end - 28 }.map(\.value)
        guard start + 28 <= end - 27, from.count >= 10, to.count >= 10 else { return nil }
        let a = I.mean(from), b = I.mean(to)
        // Half the width of the 7-day range: less than that is the usual coming and going.
        let least = I.weekRange(s).map { ($0.upperBound - $0.lowerBound) / 2 } ?? .infinity
        return (a, b, abs(a - b) < least || I.printed(a, item) == I.printed(b, item) ? .within : b < a ? .below : .above)
    }

    func long(_ span: BodySpan) -> String {
        guard let hrv = ends(I.hrvItem, span) else {
            let first = series[I.hrvItem]?.keys.min()
            return "Too few nights of HRV to compare the start with now. That needs about 8 weeks.\(first.map { " The first night here is \(Self.date($0))." } ?? "")"
        }
        let than = span == .year && !isShort(span) ? "a year ago" : span == .quarter && !isShort(span) ? "3 months ago" : "at the start"
        func word(_ p: UsualPlace) -> String { p == .below ? "lower" : p == .above ? "higher" : "about the same" }
        guard let hr = ends(I.hrItem, span) else {
            return "HRV is \(hrv.moved == .within ? "about the same as" : "\(word(hrv.moved)) than") \(than)."
        }
        switch (hrv.moved, hr.moved) {
        case (.within, .within): return "HRV and resting heart rate are about where they were \(than)."
        case (.below, .above): return "HRV is lower and resting heart rate higher than \(than). Strain moves them this way, and so can poor sleep, stress and heat."
        case (.above, .below): return "HRV is higher and resting heart rate lower than \(than). Strain moves them the other way. Higher is not better by itself."
        default:
            return "Against \(than == "at the start" ? "the start" : than), HRV is \(word(hrv.moved)) and resting heart rate \(word(hr.moved)). They did not move together, so this says little by itself."
        }
    }

    /// The nights begin more than a week inside the range.
    func isShort(_ span: BodySpan) -> Bool { (series[I.hrvItem]?.keys.min() ?? end) > days(span).lowerBound + 6 }

    // MARK: What it can be used for

    func use(_ span: BodySpan) -> String? {
        guard let s = signals[I.hrvItem], I.weekRange(s) != nil else { return nil }
        switch span {
        case .today:
            return place(I.hrvItem) == nil ? nil : "One night is a weak sign. About one in three falls outside the range for no reason. The 7 days say more, and how you feel counts too."
        case .week:
            guard let p = I.weekPlace(s) else { return nil }
            return p == .within ? "In the studies, runners and cyclists went ahead with hard sessions in a week like this. How you feel counts too."
                : "In the studies, that is when a hard session was swapped for an easy one, above the range as well as below. How you feel counts too."
        case .month:
            return "In the studies, hard sessions were swapped for easy ones while the 7-day average was outside the range, above or below."
        case .quarter, .year:
            return "This shows slow changes. For one hard session the studies went by the last 7 days."
        }
    }

    // MARK: Each signal

    static func about(_ item: String) -> String {
        switch item {
        case I.sleepItem: "Hours asleep."
        case I.hrItem: "Heartbeats a minute (bpm) at rest."
        default: "How much the time between heartbeats varies overnight, in thousandths of a second (ms)."
        }
    }

    func part(_ s: WellnessSignal, _ span: BodySpan) -> BodyPart {
        span == .today ? tonight(s) : over(s, span)
    }

    func noRange(_ s: WellnessSignal) -> String {
        // The sentence at the top has already said why, for HRV.
        "No usual range yet.\(s.item == I.hrvItem ? "" : " \(I.whyNoRange(s))")"
    }

    func tonight(_ s: WellnessSignal) -> BodyPart {
        let item = s.item, v = series[item]?[end], r = I.nightRange(s), isSleep = item == I.sleepItem
        let value = v.map { "\(WellnessModel.text($0, item)) last night" } ?? "No reading for last night"
        let whole = max(10, (v ?? 0) + 1, (r?.upperBound ?? 0) + 1)
        func across(_ v: Double, _ r: ClosedRange<Double>?) -> Double? { isSleep ? v / whole : r.map { I.across(v, $0) } }
        let band = r.map { r in isSleep ? max(0, r.lowerBound / whole)...(r.upperBound / whole) : I.track }
        let ruler = BodyRuler(value: value, at: v.flatMap { across($0, r) }, band: band,
                              low: r.map { WellnessModel.text($0.lowerBound, item) } ?? "", high: r.map { WellnessModel.text($0.upperBound, item) } ?? "", isBar: isSleep)
        let words = r.map { r in
            let known = "from \(TrendsText.count(s.baselineN, "night"))"
            return v.map { "\(Self.capital(I.words(I.place($0, r, item)))), \(known)." } ?? "Your usual range is \(known)."
        } ?? noRange(s)
        let title = WellnessModel.title(item)
        let usual = r.map { "Usual for one night: \(I.span($0, item))." }
        return BodyPart(id: "\(item):\(s.origin)", title: title, about: Self.about(item), figure: nil,
                        drawing: v == nil && r == nil ? .none : .ruler(ruler), words: v == nil && r == nil ? "\(value). \(words)" : words,
                        spoken: ["\(title).", "\(value).", usual, words].compactMap { $0 }.joined(separator: " "),
                        reading: v.map { WellnessModel.text($0, item) }, place: place(item))
    }

    static func capital(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    /// For each day, the mean of the nights in the 7 days it ends, from 3 nights.
    func averages(_ item: String, _ days: ClosedRange<Int>) -> [(day: Int, value: Double)] {
        let values = series[item] ?? [:]
        return days.compactMap { day in
            let week = (day - 6...day).compactMap { values[$0] }
            return week.count >= 3 ? (day, I.mean(week)) : nil
        }
    }

    func over(_ s: WellnessSignal, _ span: BodySpan) -> BodyPart {
        let item = s.item, values = series[item] ?? [:], days = days(span)
        let shown = days.compactMap { values[$0] }
        // A single night is held against the wider range, an average against the narrow one.
        let isSleep = item == I.sleepItem
        let isNightly = span == .week || (span == .month && isSleep), isWeekly = span == .year || (span == .quarter && isSleep)
        let r = isNightly ? I.nightRange(s) : I.weekRange(s)
        var marks: [BodyChart.Mark] = []
        if isNightly {
            marks = days.compactMap { d in values[d].map { v in
                BodyChart.Mark(from: d, to: d, value: v, text: Self.number(v, item), said: "\(Self.date(d)): \(WellnessModel.text(v, item))")
            } }
        } else {
            let step = isWeekly ? 7 : 1
            for a in averages(item, days) where (end - a.day) % step == 0 {
                let part = marks.last.map { a.day - $0.to > step ? $0.part + 1 : $0.part } ?? 0
                let mean = WellnessModel.text(a.value, item)
                let night = values[a.day].map { "night \(WellnessModel.text($0, item))" } ?? "no reading"
                marks.append(BodyChart.Mark(from: a.day - step + 1, to: a.day, value: a.value, text: Self.number(a.value, item),
                                            said: isWeekly ? "Week to \(Self.date(a.day)): \(mean) on average" : "\(Self.date(a.day)): \(night), 7-day average \(mean)",
                                            part: part))
            }
        }
        let bandName = r.map { r in
            (span == .week ? ["usual for", "one night"] : span == .month ? (isSleep ? ["usual for", "one night"] : ["your usual"]) : ["your usual", "now"])
                + (isSleep ? [WellnessModel.text(r.lowerBound, item), "to \(WellnessModel.text(r.upperBound, item))"] : [I.span(r, item)])
        } ?? []
        let each = isNightly ? "one night" : isWeekly ? "the average of one week" : "a 7-day average"
        let look: BodyChart.Look = isSleep ? .bars : span == .week ? .numbers : .line
        let chart = BodyChart.make(look, marks, missing: span == .week ? days.filter { values[$0] == nil } : [], band: r, bandName: bandName,
                                   lineName: isWeekly ? "average of each week" : "7-day average", days: days, span: span,
                                   key: "Each \(look == .bars ? "bar" : look == .line ? "point of the line" : "number") is \(each)." + (r.map { " Grey: \(isNightly ? "usual for one night" : "your usual range"), \(I.span($0, item))." } ?? ""),
                                   one: isWeekly ? "one week" : "one night", narrowest: item == I.hrvItem ? 12 : 6, upText: { isSleep ? "\(Int($0)) h" : "\(Int($0))" })
        let title = WellnessModel.title(item), about = Self.about(item) + (look == .bars ? " Each bar is \(each)." : look == .numbers ? " Each number is one night." : "")
        let (figure, words) = said(s, span, shown, marks, r)
        let first = values.keys.filter(days.contains).min()
        let late = span.days > 30 ? first.flatMap { $0 > days.lowerBound + 6 ? " The first night here is \(Self.date($0))." : nil } : nil
        let nights = span == .week ? marks.map(\.said) + chart.missing.map { "\(Self.date($0)): no reading" } : Self.extremes(marks)
        return BodyPart(id: "\(item):\(s.origin)", title: title, about: about, figure: figure, drawing: marks.isEmpty ? .none : .chart(chart),
                        words: words + (late ?? ""),
                        spoken: (["\(title).", "\(figure).", words + (late ?? "")] + nights.map { "\($0)." }).joined(separator: " "))
    }

    static func extremes(_ marks: [BodyChart.Mark]) -> [String] {
        guard marks.count > 1, let low = marks.min(by: { $0.value < $1.value }), let high = marks.max(by: { $0.value < $1.value }) else { return marks.map(\.said) }
        return ["Lowest, \(low.said)", "Highest, \(high.said)"]
    }

    /// The figure of the range, and it against the usual.
    func said(_ s: WellnessSignal, _ span: BodySpan, _ shown: [Double], _ marks: [BodyChart.Mark], _ r: ClosedRange<Double>?) -> (String, String) {
        let item = s.item, n = TrendsText.count(shown.count, "night")
        let mean = shown.count >= 3 ? "Average \(WellnessModel.text(I.mean(shown), item))" : "No average"
        switch span {
        case .today, .week:
            guard s.recentN >= 3, let recent = s.recentMean else {
                return ("No average yet", "\(TrendsText.count(s.recentN, "night")) in the last 7 days. An average needs 3.")
            }
            let place = I.weekPlace(s), week = I.weekRange(s)
            let usual = place.flatMap { p in week.map {
                "\(p == .within ? "Within" : p == .below ? "Below" : "Above") your usual for a 7-day average, \(I.span($0, item))."
            } } ?? noRange(s)
            let varied = item == I.hrvItem ? varied(s, shown) : nil
            return ("Average \(WellnessModel.text(recent, item)), \(TrendsText.count(s.recentN, "night"))", [usual, varied].compactMap { $0 }.joined(separator: " "))
        case .month:
            guard let r else { return ("\(mean), \(n)", noRange(s)) }
            let isSleep = item == I.sleepItem
            let outside = marks.filter { I.place($0.value, r, item) != .within }.count
            let what = isSleep ? "nights" : "days"
            return ("\(mean), \(n)", marks.isEmpty ? "Too few nights for a 7-day average."
                : outside == 0 ? "\(isSleep ? "Every night was" : "The 7-day average stayed") in your usual range."
                : "\(isSleep ? "Outside your usual range" : "The 7-day average was outside your usual range") on \(outside) of \(marks.count) \(what).")
        case .quarter, .year:
            guard let e = ends(item, span) else { return ("\(mean), \(n)", r == nil ? noRange(s) : "Too few nights to compare the start with now.") }
            let same = e.moved == .within ? "About the same as at the start" : e.moved == .below ? "Lower than at the start" : "Higher than at the start"
            return ("\(mean), \(n)", "\(same): \(WellnessModel.text(e.first, item)) in the first 4 weeks, \(WellnessModel.text(e.last, item)) in the last 4.")
        }
    }

    /// The night-to-night spread, from 5 nights or more: with fewer it is not reliable.
    func varied(_ s: WellnessSignal, _ week: [Double]) -> String? {
        guard week.count >= 5, let now = I.sd(week), let r = I.weekRange(s) else { return nil }
        // The range is half an SD either way, so its width is the usual SD.
        return "Nights varied by about \(Int(now.rounded())) ms either way, usually \(Int((r.upperBound - r.lowerBound).rounded())) ms."
    }

    /// The number alone, drawn as a mark; its unit is beside the band and in the words.
    static func number(_ v: Double, _ item: String) -> String {
        guard item == I.sleepItem else { return "\(Int(v.rounded()))" }
        let m = Int((v * 60).rounded())
        return "\(m / 60)h\(m % 60 < 10 ? "0" : "")\(m % 60)"
    }

    // MARK: Single nights

    func standouts(_ side: inout BodySide, _ logged: LoggedDays) {
        // One night in three leaves its range for no reason, and either signal
        // can. A night stands out when the two agree, or one is twice as far out.
        func far(_ item: String, _ day: Int) -> Bool {
            guard let s = signals[item], let r = I.nightRange(s), let v = series[item]?[day] else { return false }
            let half = (r.upperBound - r.lowerBound) / 2
            return v < r.lowerBound - half || v > r.upperBound + half
        }
        let two = [I.hrvItem, I.hrItem]
        let out = days(.month).reversed().filter { day in
            switch (place(I.hrvItem, on: day), place(I.hrItem, on: day)) {
            case (.below?, .above?), (.above?, .below?): true
            default: two.contains { far($0, day) }
            }
        }
        side.standouts = out.prefix(I.shownNights).map { day in
            let said = two.compactMap { item -> String? in
                guard let p = place(item, on: day), p != .within, let v = series[item]?[day] else { return nil }
                return "\(Self.short(item)) \(WellnessModel.text(v, item)), \(p.rawValue) usual"
            }
            return BodyNight(id: Dates.day(fromNumber: day), title: Self.date(day), text: said.joined(separator: "\n"),
                             logged: logged.near(day).map { "Logged: \($0)" } ?? (logged.known ? "Nothing logged near it" : ""))
        }
        side.moreStandouts = out.count > I.shownNights ? "and \(TrendsText.count(out.count - I.shownNights, "more night", "more nights"))" : nil
        let usual = two.compactMap { item in signals[item].flatMap(I.nightRange).map { "\(item == I.hrvItem ? "HRV" : "heart rate") \(I.span($0, item))" } }
        side.standoutNote = "HRV and heart rate both moved, or one moved a lot. Usual for one night: \(usual.joined(separator: ", "))."
    }

    static func short(_ item: String) -> String { item == I.hrItem ? "Heart rate" : "HRV" }

    func beside(_ logged: LoggedDays, _ days: ClosedRange<Int>) -> [BodyBeside] {
        guard logged.known else { return [] }
        return logged.factors(days, sleep: series[I.sleepItem] ?? [:]).compactMap { f in
            let said = [I.hrvItem, I.hrItem].compactMap { item -> String? in
                let v = (series[item] ?? [:]).filter { days.contains($0.key) }
                let with = v.filter { f.nights.contains($0.key) }.map(\.value)
                let rest = v.filter { !f.nights.contains($0.key) && !f.unknown.contains($0.key) }.map(\.value)
                // Fewer than 3 on either side is an anecdote.
                guard with.count >= 3, rest.count >= 3, let sd = I.sd(v.map(\.value)) else { return nil }
                let a = I.mean(with), b = I.mean(rest)
                guard abs(a - b) >= sd / 2, Int(a.rounded()) != Int(b.rounded()) else {
                    return "\(Self.short(item)): about the same on these \(with.count) nights as on the other \(rest.count)."
                }
                return "\(Self.short(item)): \(WellnessModel.text(a, item)) on average on these \(with.count) nights, \(WellnessModel.text(b, item)) on the other \(rest.count)."
            }
            return said.isEmpty ? nil : BodyBeside(title: f.title, text: said.joined(separator: "\n"))
        }
    }
}

// MARK: Where things stand in a chart

extension BodyChart {
    static func make(_ look: Look, _ marks: [Mark], missing: [Int] = [], band: ClosedRange<Double>?, bandName: [String], lineName: String?,
                     days: ClosedRange<Int>, span: BodySpan, key: String, one: String = "one night", least: Double = 1, narrowest: Double = 0, upText: (Double) -> String) -> BodyChart {
        let all = marks.map(\.value) + (band.map { [$0.lowerBound, $0.upperBound] } ?? [])
        // Never so close that nothing much looks like a cliff.
        let spare = max(0, narrowest - ((all.max() ?? 1) - (all.min() ?? 0))) / 2
        let low = (all.min() ?? 0) - spare, high = (all.max() ?? 1) + spare, size = max(high - low, 0.1)
        let values: ClosedRange<Double>
        switch look {
        case .bars: values = 0...(max(high, 8) * 1.15)
        case .numbers: values = (low - size * 0.2)...(high + size * 0.2)
        // Room at the top for the line's name.
        case .line: values = (low - size * 0.12)...(high + size * 0.32)
        }
        return BodyChart(look: look, marks: marks, missing: missing, band: band, bandName: bandName, lineName: look == .line ? lineName : nil,
                         nameAt: look == .line ? nameAt(marks, days) : nil, nameHeight: high + size * 0.12, days: days, values: values,
                         up: span == .week ? [] : look == .bars ? stride(from: 0, through: values.upperBound, by: 4).map { Tick(at: $0, text: upText($0)) } : up(values.lowerBound...(high + size * 0.12), least, upText),
                         along: along(days, span), key: key, hint: "Press on the chart to read \(one).")
    }

    /// The name stands over everything, with a thin line down to where the line is highest around it.
    static func nameAt(_ marks: [Mark], _ days: ClosedRange<Int>) -> Mark? {
        let whole = Double(days.count), start = Double(days.lowerBound)
        let inner = marks.filter { (0.3...0.7).contains(($0.middle - start) / whole) }
        func over(_ m: Mark) -> Double { (marks.filter { abs($0.middle - m.middle) <= whole * 0.24 }.map(\.value).max() ?? m.value) - m.value }
        return inner.min { over($0) < over($1) } ?? marks.min { abs($0.middle - start - whole / 2) < abs($1.middle - start - whole / 2) }
    }

    /// Two to four round numbers up the side.
    static func up(_ range: ClosedRange<Double>, _ least: Double, _ text: (Double) -> String) -> [Tick] {
        let size = range.upperBound - range.lowerBound
        let step = [0.5, 1, 2, 5, 10, 20, 50].first { $0 >= least && size / $0 <= 4 } ?? 100
        let first = (range.lowerBound / step).rounded(.up) * step
        return stride(from: first, through: range.upperBound, by: step).map { Tick(at: $0, text: text($0)) }
    }

    /// Weekdays, dates a week apart, or the names of months at their first day.
    static func along(_ days: ClosedRange<Int>, _ span: BodySpan) -> [Tick] {
        func date(_ d: Int) -> String { String(Dates.shortDay(Dates.day(fromNumber: d)).dropFirst(4)) }
        switch span {
        case .today, .week:
            return days.map { Tick(at: Double($0) + 0.5, text: String(Dates.shortDay(Dates.day(fromNumber: $0)).prefix(3))) }
        case .month:
            return stride(from: days.upperBound - 28, through: days.upperBound, by: 7).map { Tick(at: Double($0) + 0.5, text: date($0)) }
        case .quarter, .year:
            let firsts = days.filter { Dates.day(fromNumber: $0).hasSuffix("-01") }
            let shown = span == .year ? firsts.filter { ["01", "04", "07", "10"].contains(Dates.day(fromNumber: $0).dropFirst(5).prefix(2)) } : firsts
            return shown.map { Tick(at: Double($0), text: "\(date($0))") }
        }
    }
}

// MARK: Weight

extension BodyInsights {
    /// The weigh-ins of a range, the last one of a day. nil when there are none at all to speak of today.
    public static func weight(_ s: WellnessSnapshot, span: BodySpan, today: String, unit: LoadUnit, timeZone: TimeZone) -> BodyPart? {
        guard let end = Dates.dayNumber(today) else { return nil }
        // Today: the newest one of the last 30 days, with its date.
        let days = (end - (span == .today ? 30 : span.days) + 1)...end
        let dated = s.weighIns.compactMap { w -> (at: Date, day: Int, row: WeighIn)? in
            guard let at = Dates.instant(w.measuredAt), let day = Dates.dayNumber(Dates.localDate(at, timeZone)), days.contains(day) else { return nil }
            return (at, day, w)
        }.sorted { $0.at < $1.at }
        guard let last = dated.last, let first = dated.first else {
            return span == .today ? nil : BodyPart(id: "weight", title: "Weight", about: "", figure: nil, drawing: .none,
                                                   words: "No weigh-ins in \(days.count) days. They come from your scale when it syncs, or typed in the app.",
                                                   spoken: "Weight. No weigh-ins in \(days.count) days.")
        }
        func text(_ w: WeighIn) -> String { DisplayLoad.formatLoadWithUnit(w.weightKg, unit) }
        let newest = Dictionary(dated.map { ($0.day, $0.row) }, uniquingKeysWith: { _, b in b })
        let marks = newest.keys.sorted().map { d in
            BodyChart.Mark(from: d, to: d, value: DisplayLoad.convertedLoadValue(newest[d]!.weightKg, unit),
                           text: DisplayLoad.formatLoad(newest[d]!.weightKg, unit), said: "\(Nights.date(d)): \(text(newest[d]!))")
        }
        let typed = dated.filter { $0.row.origin == "manual" }.count, scale = dated.count - typed
        let counts = [scale > 0 ? "\(scale) from a scale" : nil, typed > 0 ? "\(typed) typed by you" : nil].compactMap { $0 }.joined(separator: ", ")
        let figure = "\(text(last.row)), \(Nights.date(last.day))"
        let words = span == .today ? "" : (marks.count > 1 ? "It was \(text(first.row)) on \(Nights.date(first.day)). " : "") + "\(TrendsText.count(dated.count, "weigh-in")): \(counts)."
        let isWeek = span == .week
        let chart = BodyChart.make(isWeek ? .numbers : .line, marks, band: nil, bandName: [], lineName: "your weigh-ins, joined", days: days, span: span,
                                   key: isWeek ? "Each number is one weigh-in." : "The line joins your weigh-ins.", one: "one weigh-in", least: 0.5, narrowest: 2,
                                   upText: { $0 == $0.rounded() ? "\(Int($0))" : String(format: "%.1f", $0) })
        return BodyPart(id: "weight", title: "Weight", about: span == .today ? "" : isWeek ? "In \(unit.rawValue). Each number is one weigh-in." : "In \(unit.rawValue).", figure: figure,
                        drawing: span == .today || marks.count < 2 ? .none : .chart(chart), words: words,
                        spoken: ["Weight.", "\(figure).", words].filter { !$0.isEmpty }.joined(separator: " "))
    }
}
