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

    var notificationId: String { "rest-\(Int(startedAt.timeIntervalSince1970 * 1000))" }
}

@MainActor @Observable
final class RestController {
    private(set) var rest: RestState?
    private var activity: Activity<RestActivityAttributes>?
    private static let key = "rest_state_v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let r = try? JSONDecoder().decode(RestState.self, from: data) {
            rest = r
            activity = Activity<RestActivityAttributes>.activities.first { $0.attributes.sessionId == r.sessionId }
        }
    }

    /// Seconds since this rest began, if one is running for `sessionId`.
    func elapsed(sessionId: String, now: Date = Date()) -> Int? {
        guard let rest, rest.sessionId == sessionId else { return nil }
        let s = now.timeIntervalSince(rest.startedAt)
        guard s >= 0, s <= 3600 else { return nil }
        return Int(s.rounded())
    }

    func start(sessionId: String, seconds: Int, exerciseName: String, next: String?) {
        stop(cancelNotification: true)
        let now = Date()
        let r = RestState(sessionId: sessionId, startedAt: now, endsAt: now.addingTimeInterval(TimeInterval(seconds)),
                          exerciseName: exerciseName, next: next)
        rest = r
        persist()
        scheduleNotification(r)
        startActivity(r)
    }

    /// Ends the rest. `cancelNotification` is true for "End rest now" and for a
    /// new set: the tone must not fire for a rest that is already over.
    func stop(cancelNotification: Bool = true) {
        if let r = rest, cancelNotification {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [r.notificationId])
        }
        rest = nil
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
        rest = r
        persist()
        scheduleNotification(r)
        let state = RestActivityAttributes.ContentState(startedAt: r.startedAt, endsAt: r.endsAt,
                                                        exerciseName: r.exerciseName, next: r.next)
        let a = activity
        Task { await a?.update(ActivityContent(state: state, staleDate: r.endsAt)) }
    }

    private func persist() {
        if let rest, let data = try? JSONEncoder().encode(rest) {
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
        content.sound = .default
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
