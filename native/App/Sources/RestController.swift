// One rest timer API. The Live Activity counts down with Text(timerInterval:)
// and needs no updates; the end-of-rest notification is scheduled ONCE per
// rest, keyed by its start, and never for "End rest now" (AGENTS).

import ActivityKit
import CoreBridge
import Foundation
import Observation
import UserNotifications

struct RestState: Codable, Equatable {
    var sessionId: String
    var startedAt: Date
    var endsAt: Date
    var exerciseName: String
    var next: String?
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
               startedAt now: Date = Date()) {
        stop(cancelNotification: true)
        let r = RestState(sessionId: sessionId, startedAt: now, endsAt: now.addingTimeInterval(TimeInterval(seconds)),
                          exerciseName: exerciseName, next: next, shown: shown && seconds > 0, sound: sound)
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
        scheduleNotification(r) // the same identifier: it replaces the one before
        let state = RestActivityAttributes.ContentState(startedAt: r.startedAt, endsAt: r.endsAt,
                                                        exerciseName: r.exerciseName, next: r.next)
        let a = activity
        Task { await a?.update(ActivityContent(state: state, staleDate: r.endsAt)) }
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
        }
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
        let content = UNMutableNotificationContent()
        content.title = "Rest over"
        content.body = r.next.map { "Next: \($0)" } ?? r.exerciseName
        content.sound = r.sound == false ? nil : .default
        // Time Sensitive: breaks through Focus. Needs the entitlement in project.yml (A-11).
        content.interruptionLevel = .timeSensitive
        let interval = max(1, r.endsAt.timeIntervalSinceNow)
        let request = UNNotificationRequest(
            identifier: r.notificationId, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false))
        UNUserNotificationCenter.current().add(request)
    }

    private func startActivity(_ r: RestState) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = RestActivityAttributes.ContentState(startedAt: r.startedAt, endsAt: r.endsAt,
                                                        exerciseName: r.exerciseName, next: r.next)
        activity = try? Activity.request(
            attributes: RestActivityAttributes(sessionId: r.sessionId),
            content: ActivityContent(state: state, staleDate: r.endsAt.addingTimeInterval(60)))
    }
}
