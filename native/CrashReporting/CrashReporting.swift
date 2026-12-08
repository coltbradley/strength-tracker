// Crash and error reporting for the iPhone and Mac apps (ST-159, audit A-4):
// Sentry, the same project as the Edge Functions (ST-143). One file, compiled
// into each app target (native/project.yml, native/Mac/project.yml); what an
// event may CONTAIN is decided in StrengthUI's ErrorReports, where it is tested.
//
// Inert without a DSN: `start` returns NoErrorReporter and never touches the
// SDK, so a build with no SENTRY_DSN (CI, a fresh checkout, fixture mode)
// behaves exactly as before. The DSN comes from the build: SENTRY_DSN in the
// gitignored Secrets.xcconfig, surfaced as Info.plist `SentryDSN`.
//
// Nothing that identifies a person or quotes what they typed goes up (the
// server's rule, audit D-7):
//   - no user, no IP, no device name, no request, no extra data;
//   - no breadcrumbs of any kind (network ones carry URLs, and PostgREST URLs
//     carry ids and dates in their queries), no screenshots, no view hierarchy
//     (it can hold typed text), no performance tracing, no failed-request capture;
//   - crash and exception text goes through ErrorScrub.scrubMessage, the
//     server's scrub;
//   - our own events are ErrorReports' ErrorEvent: a fixed title, name, code
//     and status tags.

import ErrorReports
import Foundation
import Sentry

enum CrashReporting {
    /// Starts Sentry when `dsn` is a real DSN; otherwise reports go nowhere.
    static func start(dsn: String?) -> ErrorReporter {
        guard let dsn = dsn?.trimmingCharacters(in: .whitespacesAndNewlines), !dsn.isEmpty, !dsn.hasPrefix("$(")
        else { return NoErrorReporter() }
        SentrySDK.start { o in
            o.dsn = dsn
            o.sendDefaultPii = false
            o.maxBreadcrumbs = 0
            o.enableAutoBreadcrumbTracking = false
            o.enableNetworkBreadcrumbs = false
            o.enableNetworkTracking = false
            o.enableCaptureFailedRequests = false
            o.enableAutoPerformanceTracing = false
            o.enableFileIOTracing = false
            o.enableCoreDataTracing = false
            o.tracesSampleRate = 0
            #if canImport(UIKit)
            // iOS only in the SDK; the Mac has no screenshot or view-hierarchy capture.
            o.enableUIViewControllerTracing = false
            o.enableUserInteractionTracing = false
            o.attachScreenshot = false
            o.attachViewHierarchy = false
            #endif
            // Release-health sessions identify an install; crashes do not need them.
            o.enableAutoSessionTracking = false
            o.beforeSend = { scrub($0) }
        }
        return SentryErrorReporter()
    }

    /// The last look at every event, crashes included.
    static func scrub(_ event: Event) -> Event? {
        event.user = nil
        event.request = nil
        event.breadcrumbs = nil
        event.extra = nil
        event.serverName = nil
        if var context = event.context, var device = context["device"] {
            device.removeValue(forKey: "name")
            context["device"] = device
            event.context = context
        }
        if let message = event.message {
            event.message = SentryMessage(formatted: ErrorScrub.scrubMessage(message.formatted))
        }
        for exception in event.exceptions ?? [] {
            if let value = exception.value { exception.value = ErrorScrub.scrubMessage(value) }
        }
        return event
    }
}

/// Our own events (dead mutations, failed reads) as Sentry events.
final class SentryErrorReporter: ErrorReporter {
    func report(_ e: ErrorEvent) {
        let event = Event(level: .error)
        event.message = SentryMessage(formatted: e.title)
        event.tags = e.tags
        event.fingerprint = e.fingerprint
        SentrySDK.capture(event: event)
    }
}
