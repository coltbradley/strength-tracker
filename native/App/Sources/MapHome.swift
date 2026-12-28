// What the maps ask of the device they run on. The files that make, keep and
// draw them are the same ones in the iPhone and the Mac app; the Mac's own
// project lists them (Mac/project.yml).

import Foundation
#if os(iOS)
import UIKit

typealias PlatformImage = UIImage
#else
import AppKit

typealias PlatformImage = NSImage
#endif

enum MapHome {
    #if os(iOS)
    static let device = "phone"
    nonisolated static var dataDirectory: URL { AppModel.dataDirectory }
    #if DEBUG
    @MainActor static var isFixture: Bool { AppModel.isFixture }
    #endif

    /// Asks for the time to end what was begun when the phone is put away; call what it returns when it is done.
    @MainActor static func hold(_ name: String) -> @MainActor () -> Void {
        let left = UIApplication.shared.beginBackgroundTask(withName: name)
        return { if left != .invalid { UIApplication.shared.endBackgroundTask(left) } }
    }
    #else
    static let device = "Mac"
    nonisolated static var dataDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Strength", isDirectory: true)
    }
    #if DEBUG
    @MainActor static var isFixture: Bool { ProcessInfo.processInfo.arguments.contains("-sample-data") }
    #endif

    @MainActor static func hold(_ name: String) -> @MainActor () -> Void {
        let doing = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: name)
        return { ProcessInfo.processInfo.endActivity(doing) }
    }
    #endif
}

#if os(macOS)
extension NSImage {
    /// A point to a pixel, as UIKit makes them.
    convenience init(cgImage: CGImage) { self.init(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height)) }

    var cgImage: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) }

    func jpegData(compressionQuality: CGFloat) -> Data? {
        cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: compressionQuality]) }
    }
}
#endif
