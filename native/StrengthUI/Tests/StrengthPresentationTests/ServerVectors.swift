import Foundation

/// vectors/server/*.json: what the server is held to by scripts/run-status.test.mjs.
enum ServerVectors {
    static func data(_ name: String) throws -> Data {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return try Data(contentsOf: url.appendingPathComponent("vectors/server/\(name).json"))
    }
}
