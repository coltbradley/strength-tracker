// Linux only, so `swift test` runs there as it does for the other packages:
// swift-corelibs-foundation has no `URLSession.bytes(for:)`. This one buffers
// the whole answer first. No Apple build compiles this file's body, so the
// coach still streams on a phone.

#if canImport(FoundationNetworking)
import Foundation
import FoundationNetworking

extension URLSession {
    func bytes(for request: URLRequest) async throws -> (AsyncStream<UInt8>, URLResponse) {
        let (data, response) = try await data(for: request)
        return (AsyncStream { c in
            for b in data { c.yield(b) }
            c.finish()
        }, response)
    }
}
#endif
