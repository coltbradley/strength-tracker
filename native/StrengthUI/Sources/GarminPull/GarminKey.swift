// The Garmin Personal API key as it was pasted, the tags of it that may be
// shared, and this phone's own token for the server.

import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

public enum GarminKey {
    /// How long Garmin's keys are. Only ever said, never required.
    public static let usualLength = 133

    /// The key in what was pasted, or nil when it cannot be one: a key is one
    /// run of printable characters.
    public static func clean(_ pasted: String) -> String? {
        let key = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (40...512).contains(key.count), key.unicodeScalars.allSatisfy({ (0x21...0x7e).contains($0.value) }) else { return nil }
        return key
    }

    /// `keyFingerprint` in garmin.ts: which key a cached bearer was made with.
    static func fingerprint(_ key: String) -> String { Digest.sha256("\(GarminClient.base)\0\(key)") }

    /// `rejectedKeyTag` in garmin.ts: says "the same key as the refused one"
    /// and nothing else. The only thing derived from the key that leaves the phone.
    static func rejectedTag(_ key: String) -> String {
        String(Digest.sha256("credential-rejected\0\(GarminClient.base)\0\(key)").prefix(16))
    }
}

enum IngestToken {
    /// `stgd_` and 32 bytes from the system's secure generator. Made here and
    /// kept here: registering sends only its SHA-256.
    static func make() -> String {
        var random = SystemRandomNumberGenerator()
        return "stgd_" + (0..<32).map { _ in Digest.hex(UInt8.random(in: .min ... .max, using: &random)) }.joined()
    }
}

/// The `exp` claim, unverified: this phone is the bearer's recipient, not its judge.
func jwtExpiry(_ token: String) -> Int? {
    let parts = token.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count > 1 else { return nil }
    var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
    return Data(base64Encoded: payload).flatMap(JSON.parse)?["exp"]?.number.map { Int($0) }
}

enum Digest {
    static func hex(_ byte: UInt8) -> String { (byte < 16 ? "0" : "") + String(byte, radix: 16) }

    static func sha256(_ text: String) -> String {
        #if canImport(CryptoKit)
        SHA256.hash(data: Data(text.utf8)).map(hex).joined()
        #else
        plain(Array(text.utf8)).map(hex).joined()
        #endif
    }

    #if !canImport(CryptoKit)
    /// FIPS 180-4, for the Linux tests only. The apps use CryptoKit.
    static func plain(_ message: [UInt8]) -> [UInt8] {
        // The first 32 bits of the fractional parts of the primes' square and cube roots.
        let primes = (2...311).filter { n in !(2..<n).contains { n % $0 == 0 } }
        func root(_ p: Int, _ power: Double) -> UInt32 {
            let r = pow(Double(p), power)
            return UInt32((r - r.rounded(.down)) * 4_294_967_296)
        }
        let k = primes.map { root($0, 1.0 / 3) }
        var h = primes.prefix(8).map { root($0, 0.5) }
        var m = message + [0x80]
        while m.count % 64 != 56 { m.append(0) }
        m += (0..<8).reversed().map { UInt8(truncatingIfNeeded: (message.count * 8) >> ($0 * 8)) }
        func rot(_ x: UInt32, _ n: UInt32) -> UInt32 { x >> n | x << (32 - n) }
        for at in stride(from: 0, to: m.count, by: 64) {
            var w = (0..<16).map { i in (0..<4).reduce(UInt32(0)) { $0 << 8 | UInt32(m[at + i * 4 + $1]) } }
            for i in 16..<64 {
                let a = w[i - 15], b = w[i - 2]
                w.append(w[i - 16] &+ (rot(a, 7) ^ rot(a, 18) ^ a >> 3) &+ w[i - 7] &+ (rot(b, 17) ^ rot(b, 19) ^ b >> 10))
            }
            var v = h
            for i in 0..<64 {
                let e = v[4], a = v[0]
                let t = v[7] &+ (rot(e, 6) ^ rot(e, 11) ^ rot(e, 25)) &+ (e & v[5] ^ ~e & v[6]) &+ k[i] &+ w[i]
                let u = (rot(a, 2) ^ rot(a, 13) ^ rot(a, 22)) &+ (a & v[1] ^ a & v[2] ^ v[1] & v[2])
                v = [t &+ u, v[0], v[1], v[2], v[3] &+ t, v[4], v[5], v[6]]
            }
            for i in 0..<8 { h[i] = h[i] &+ v[i] }
        }
        return h.flatMap { x in (0..<4).reversed().map { UInt8(truncatingIfNeeded: x >> ($0 * 8)) } }
    }
    #endif
}
