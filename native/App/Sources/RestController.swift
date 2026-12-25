// One rest timer API. The Live Activity counts down with Text(timerInterval:)
// and needs no updates; the end-of-rest notification is scheduled ONCE per
// rest, keyed by its start, and never for "End rest now" (AGENTS).

import ActivityKit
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
    private var activity: Activity<RestActivityAttributes>?
    private static let key = "rest_state_v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let r = try? JSONDecoder().decode(RestState.self, from: data) {
            clock = r
            activity = Activity<RestActivityAttributes>.activities.first { $0.attributes.sessionId == r.sessionId }
        }
    }

    /// Seconds since this rest began, if one is running for `sessionId`.
    func elapsed(sessionId: String, now: Date = Date()) -> Int? {
        guard let clock, clock.sessionId == sessionId else { return nil }
        let s = now.timeIntervalSince(clock.startedAt)
        guard s >= 0, s <= 3600 else { return nil }
        return Int(s.rounded())
    }

    func start(sessionId: String, seconds: Int, shown: Bool, sound: Bool, exerciseName: String, next: String?) {
        stop(cancelNotification: true)
        let now = Date()
        let r = RestState(sessionId: sessionId, startedAt: now, endsAt: now.addingTimeInterval(TimeInterval(seconds)),
                          exerciseName: exerciseName, next: next, shown: shown && seconds > 0, sound: sound)
        clock = r
        persist()
        guard rest != nil else { return }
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
        let current = activity
        activity = nil
        let all = Activity<RestActivityAttributes>.activities
        Task {
            await current?.end(nil, dismissalPolicy: .immediate)
            for a in all { await a.end(nil, dismissalPolicy: .immediate) }
        }
    }

    func add(seconds: Int) {
        guard var r = rest else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [r.notificationId])
        r.endsAt = max(Date(), r.endsAt).addingTimeInterval(TimeInterval(seconds))
        clock = r
        persist()
        scheduleNotification(r)
        let state = RestActivityAttributes.ContentState(startedAt: r.startedAt, endsAt: r.endsAt,
                                                        exerciseName: r.exerciseName, next: r.next)
        let a = activity
        Task { await a?.update(ActivityContent(state: state, staleDate: r.endsAt)) }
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
