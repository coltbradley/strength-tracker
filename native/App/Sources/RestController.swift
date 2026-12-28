// One rest timer API. The Live Activity counts down with Text(timerInterval:)
// and needs no updates; the end-of-rest notification is scheduled ONCE per
// rest, keyed by its start, and never for "End rest now" (AGENTS).
// A timed hold's target is announced the same way.

import ActivityKit
import CoreBridge
import Foundation
import Observation
import UIKit
import UserNotifications

struct RestState: Codable, Equatable {
    var sessionId: String
    var startedAt: Date
    var endsAt: Date
    var exerciseName: String
    var next: String?
    /// What the plan asks of the next set. nil from older builds.
    var nextPlan: String?
    /// false: the clock only measures (automatic rest is off). nil from older builds.
    var shown: Bool?
    var sound: Bool?

    var notificationId: String { "rest-\(Int(startedAt.timeIntervalSince1970 * 1000))" }
}

@MainActor @Observable
final class RestController {
    /// The clock since the last set, whether or not a rest is on screen: the
    /// next set records its real rest either way.
    private var clock: RestState?
    /// The rest to show, if any.
    var rest: RestState? { clock?.shown == false ? nil : clock }
    /// The countdown has run out; the clock goes on, for the next set's rest.
    private(set) var isOver = false
    @ObservationIgnored private var ending: Task<Void, Never>?
    /// Until the hold being timed reaches its target.
    @ObservationIgnored private var holding: Task<Void, Never>?
    private static let holdId = "hold"
    private var activity: Activity<RestActivityAttributes>?
    private static let key = "rest_state_v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let r = try? JSONDecoder().decode(RestState.self, from: data) {
            clock = r
            activity = Activity<RestActivityAttributes>.activities.first { $0.attributes.sessionId == r.sessionId }
            watchForTheEnd()
        }
    }

    /// Seconds since this rest began, if one is running for `sessionId`.
    func elapsed(sessionId: String, now: Date = Date()) -> Int? {
        guard let clock, clock.sessionId == sessionId else { return nil }
        let s = now.timeIntervalSince(clock.startedAt)
        guard s >= 0, s <= 3600 else { return nil }
        return Int(s.rounded())
    }

    func start(sessionId: String, seconds: Int, shown: Bool, sound: Bool, exerciseName: String, next: String?,
               nextPlan: String? = nil, startedAt now: Date = Date()) {
        stop(cancelNotification: true)
        let r = RestState(sessionId: sessionId, startedAt: now, endsAt: now.addingTimeInterval(TimeInterval(seconds)),
                          exerciseName: exerciseName, next: next, nextPlan: nextPlan, shown: shown && seconds > 0, sound: sound)
        clock = r
        persist()
        watchForTheEnd()
        guard rest != nil, !isOver else { return }
        scheduleNotification(r)
        startActivity(r)
    }

    /// Ends the rest. `cancelNotification` is true for "End rest now" and for a
    /// new set: the tone must not fire for a rest that is already over.
    func stop(cancelNotification: Bool = true) {
        if let r = clock, cancelNotification {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [r.notificationId])
        }
        clock = nil
        persist()
        watchForTheEnd()
        endActivity()
    }

    /// "End rest now": the countdown and its alert go, the clock stays, so the
    /// next set still records how long the rest really was.
    func endEarly() {
        guard var r = clock else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [r.notificationId])
        r.shown = false
        clock = r
        persist()
        watchForTheEnd()
        endActivity()
    }

    private func endActivity() {
        let current = activity
        activity = nil
        let all = Activity<RestActivityAttributes>.activities
        Task {
            await current?.end(nil, dismissalPolicy: .immediate)
            for a in all { await a.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// −30 and +30, while the rest runs. Once it is over its alert has fired,
    /// and moving the end would fire it again.
    func add(seconds: Int) {
        let now = Date()
        guard var r = rest, r.endsAt > now else { return }
        r.endsAt = RestRules.moved(r.endsAt, by: seconds, now: now)
        guard r.endsAt > now else {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [r.notificationId])
            clock = r
            persist()
            watchForTheEnd()
            endActivity()
            return
        }
        clock = r
        persist()
        watchForTheEnd()
        announce(r)
    }

    /// Another lift comes after this rest now. The clock and its end do not move.
    func rename(sessionId: String, next: String, nextPlan: String?) {
        guard var r = rest, r.sessionId == sessionId, r.endsAt > Date() else { return }
        r.next = next
        r.nextPlan = nextPlan
        clock = r
        persist()
        announce(r)
    }

    /// Say a running rest afresh, in its alert and on the lock screen.
    private func announce(_ r: RestState) {
        scheduleNotification(r) // the same identifier: it replaces the one before
        let content = content(r), a = activity
        Task { await a?.update(content) }
    }

    /// Flips `isOver` once, at the end, so a screen need not ask every second.
    private func watchForTheEnd() {
        ending?.cancel()
        ending = nil
        guard let r = rest else {
            isOver = false
            return
        }
        let left = r.endsAt.timeIntervalSinceNow
        isOver = left <= 0
        guard left > 0 else { return }
        ending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(left))
            guard !Task.isCancelled else { return }
            self?.isOver = true
            Self.buzz(for: r.endsAt)
        }
    }

    /// Not on the way back to the app: the alert has said it by then.
    private static func buzz(for end: Date) {
        if UIApplication.shared.applicationState == .active, end.timeIntervalSinceNow > -2 { Haptics.timeIsUp() }
    }

    // MARK: a timed hold

    /// Say once when `hold` reaches its target. Asked again for the same hold it
    /// replaces its own alert, and past the target it says nothing.
    func announce(_ hold: HoldClock, sound: Bool) {
        endHold()
        guard let left = hold.left(at: Date()) else { return }
        notify(id: Self.holdId, title: "Hold done", body: "\(hold.name), \(hold.target) seconds", sound: sound, at: hold.reachesTarget)
        holding = Task {
            try? await Task.sleep(for: .seconds(left))
            guard !Task.isCancelled else { return }
            Self.buzz(for: hold.reachesTarget)
        }
    }

    /// The hold ended, whether or not it got there.
    func endHold() {
        holding?.cancel()
        holding = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.holdId])
    }

    private func persist() {
        if let clock, let data = try? JSONEncoder().encode(clock) {
            UserDefaults.standard.set(data, forKey: Self.key)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.key)
        }
    }

    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func scheduleNotification(_ r: RestState) {
        notify(id: r.notificationId, title: "Rest over", body: r.next.map { "Next: \($0)" } ?? r.exerciseName, sound: r.sound != false, at: r.endsAt)
    }

    /// The one tone. The same identifier replaces the alert before.
    private func notify(id: String, title: String, body: String, sound: Bool, at end: Date) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = sound ? .default : nil
        // Time Sensitive: breaks through Focus. Needs the entitlement in project.yml (A-11).
        content.interruptionLevel = .timeSensitive
        let interval = max(1, end.timeIntervalSinceNow)
        let request = UNNotificationRequest(
            identifier: id, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false))
        UNUserNotificationCenter.current().add(request)
    }

    private func startActivity(_ r: RestState) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        activity = try? Activity.request(attributes: RestActivityAttributes(sessionId: r.sessionId), content: content(r))
    }

    /// Stale at the end of the rest: that is when the system draws it again, as "Rest over".
    private func content(_ r: RestState) -> ActivityContent<RestActivityAttributes.ContentState> {
        ActivityContent(state: .init(startedAt: r.startedAt, endsAt: r.endsAt, exerciseName: r.exerciseName, next: r.next, plan: r.nextPlan),
                        staleDate: r.endsAt)
    }
}

extension SessionModel {
    /// "3-5 @ 112.5 kg": what the plan asks of the next set, in this session's unit.
    func nextSetPlan(_ e: Entry) -> String? {
        let kind = nextKind(e)
        guard let b = e.bracket(kind, after: count(e, kind)) else { return nil }
        return PlanWords.oneSet(plannedLine(b), unit)
    }
}
