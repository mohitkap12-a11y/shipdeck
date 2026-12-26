import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// GitHub takes a secret only when it is locked with the repository's own key, the way libsodium's sealed boxes do it.
/// CryptoKit has the key exchange but neither XSalsa20 nor BLAKE2b, so these two are here.
enum SealedBox {
    // MARK: BLAKE2b, without a key

    private static let start: [UInt64] = [0x6a09e667f3bcc908, 0xbb67ae8584caa73b, 0x3c6ef372fe94f82b, 0xa54ff53a5f1d36f1, 0x510e527fade682d1, 0x9b05688c2b3e6c1f, 0x1f83d9abfb41bd6b, 0x5be0cd19137e2179]
    private static let order: [[Int]] = [
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15], [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3], [11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4],
        [7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8], [9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13], [2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9],
        [12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11], [13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10], [6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5],
        [10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0],
    ]

    static func blake2b(_ input: [UInt8], length: Int) -> [UInt8] {
        var h = start
        h[0] ^= 0x01010000 ^ UInt64(length)
        let blocks = max(1, (input.count + 127) / 128)
        for b in 0..<blocks {
            var m = [UInt64](repeating: 0, count: 16)
            for i in b * 128..<min(b * 128 + 128, input.count) { m[(i % 128) / 8] |= UInt64(input[i]) << UInt64(8 * (i % 8)) }
            var v = h + start
            v[12] ^= UInt64(min((b + 1) * 128, input.count))
            if b == blocks - 1 { v[14] = ~v[14] }
            func mix(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ x: UInt64, _ y: UInt64) {
                func right(_ n: UInt64, _ by: UInt64) -> UInt64 { (n >> by) | (n << (64 - by)) }
                v[a] = v[a] &+ v[b] &+ x; v[d] = right(v[d] ^ v[a], 32)
                v[c] = v[c] &+ v[d]; v[b] = right(v[b] ^ v[c], 24)
                v[a] = v[a] &+ v[b] &+ y; v[d] = right(v[d] ^ v[a], 16)
                v[c] = v[c] &+ v[d]; v[b] = right(v[b] ^ v[c], 63)
            }
            for r in 0..<12 {
                let s = order[r % 10]
                mix(0, 4, 8, 12, m[s[0]], m[s[1]]); mix(1, 5, 9, 13, m[s[2]], m[s[3]]); mix(2, 6, 10, 14, m[s[4]], m[s[5]]); mix(3, 7, 11, 15, m[s[6]], m[s[7]])
                mix(0, 5, 10, 15, m[s[8]], m[s[9]]); mix(1, 6, 11, 12, m[s[10]], m[s[11]]); mix(2, 7, 8, 13, m[s[12]], m[s[13]]); mix(3, 4, 9, 14, m[s[14]], m[s[15]])
            }
            for i in 0..<8 { h[i] ^= v[i] ^ v[i + 8] }
        }
        return (0..<length).map { UInt8(truncatingIfNeeded: h[$0 / 8] >> UInt64(8 * ($0 % 8))) }
    }

    // MARK: XSalsa20

    private static func word(_ b: [UInt8], _ i: Int) -> UInt32 { UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24 }
    private static func bytes(_ w: [UInt32]) -> [UInt8] { w.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8), UInt8(truncatingIfNeeded: $0 >> 16), UInt8(truncatingIfNeeded: $0 >> 24)] } }

    private static func rounds(_ x: inout [UInt32]) {
        func turn(_ a: Int, _ b: Int, _ c: Int, _ by: UInt32) { let s = x[b] &+ x[c]; x[a] ^= (s << by) | (s >> (32 - by)) }
        for _ in 0..<10 {
            turn(4, 0, 12, 7); turn(8, 4, 0, 9); turn(12, 8, 4, 13); turn(0, 12, 8, 18); turn(9, 5, 1, 7); turn(13, 9, 5, 9); turn(1, 13, 9, 13); turn(5, 1, 13, 18)
            turn(14, 10, 6, 7); turn(2, 14, 10, 9); turn(6, 2, 14, 13); turn(10, 6, 2, 18); turn(3, 15, 11, 7); turn(7, 3, 15, 9); turn(11, 7, 3, 13); turn(15, 11, 7, 18)
            turn(1, 0, 3, 7); turn(2, 1, 0, 9); turn(3, 2, 1, 13); turn(0, 3, 2, 18); turn(6, 5, 4, 7); turn(7, 6, 5, 9); turn(4, 7, 6, 13); turn(5, 4, 7, 18)
            turn(11, 10, 9, 7); turn(8, 11, 10, 9); turn(9, 8, 11, 13); turn(10, 9, 8, 18); turn(12, 15, 14, 7); turn(13, 12, 15, 9); turn(14, 13, 12, 13); turn(15, 14, 13, 18)
        }
    }

    private static func state(_ key: [UInt8], _ middle: [UInt8]) -> [UInt32] {
        let c: [UInt32] = [0x61707865, 0x3320646e, 0x79622d32, 0x6b206574]
        return [c[0], word(key, 0), word(key, 4), word(key, 8), word(key, 12), c[1], word(middle, 0), word(middle, 4), word(middle, 8), word(middle, 12), c[2], word(key, 16), word(key, 20), word(key, 24), word(key, 28), c[3]]
    }

    static func hsalsa(_ key: [UInt8], _ nonce: [UInt8]) -> [UInt8] {
        var x = state(key, Array(nonce[0..<16]))
        rounds(&x)
        return bytes([x[0], x[5], x[10], x[15], x[6], x[7], x[8], x[9]])
    }

    static func stream(_ key: [UInt8], _ nonce: [UInt8], count: Int) -> [UInt8] {
        let sub = hsalsa(key, nonce)
        var out: [UInt8] = [], block: UInt64 = 0
        while out.count < count {
            let first = state(sub, Array(nonce[16..<24]) + (0..<8).map { UInt8(truncatingIfNeeded: block >> UInt64(8 * $0)) })
            var x = first
            rounds(&x)
            out += bytes(zip(x, first).map { $0 &+ $1 })
            block += 1
        }
        return Array(out.prefix(count))
    }

    // MARK: Poly1305

    static func tag(_ message: [UInt8], key: [UInt8]) -> [UInt8] {
        let t = (0..<4).map { UInt64(word(key, $0 * 4)) }
        let r: [UInt64] = [t[0] & 0x3ffffff, (t[0] >> 26 | t[1] << 6) & 0x3ffff03, (t[1] >> 20 | t[2] << 12) & 0x3ffc0ff, (t[2] >> 14 | t[3] << 18) & 0x3f03fff, (t[3] >> 8) & 0x00fffff]
        var h = [UInt64](repeating: 0, count: 5)
        for at in stride(from: 0, to: message.count, by: 16) {
            var part = Array(message[at..<min(at + 16, message.count)]) + [1]
            part += [UInt8](repeating: 0, count: 17 - part.count)
            let w = (0..<4).map { UInt64(word(part, $0 * 4)) }
            h[0] += w[0] & 0x3ffffff
            h[1] += (w[0] >> 26 | w[1] << 6) & 0x3ffffff
            h[2] += (w[1] >> 20 | w[2] << 12) & 0x3ffffff
            h[3] += (w[2] >> 14 | w[3] << 18) & 0x3ffffff
            h[4] += w[3] >> 8 | UInt64(part[16]) << 24
            var d = [UInt64](repeating: 0, count: 5)
            for i in 0..<5 { for j in 0..<5 { d[(i + j) % 5] += h[i] * r[j] * (i + j > 4 ? 5 : 1) } }
            var carry: UInt64 = 0
            for i in 0..<5 { d[i] += carry; carry = d[i] >> 26; h[i] = d[i] & 0x3ffffff }
            h[0] += carry * 5
            h[1] += h[0] >> 26
            h[0] &= 0x3ffffff
        }
        var carry: UInt64 = 0
        for i in 0..<5 { h[i] += carry; carry = h[i] >> 26; h[i] &= 0x3ffffff }
        h[0] += carry * 5
        h[1] += h[0] >> 26
        h[0] &= 0x3ffffff
        // Take 2^130 - 5 off when it fits.
        var g = h
        g[0] += 5
        for i in 0..<4 { g[i + 1] += g[i] >> 26; g[i] &= 0x3ffffff }
        if g[4] >> 26 > 0 { g[4] &= 0x3ffffff; h = g }
        let whole: [UInt64] = [(h[0] | h[1] << 26) & 0xffffffff, (h[1] >> 6 | h[2] << 20) & 0xffffffff, (h[2] >> 12 | h[3] << 14) & 0xffffffff, (h[3] >> 18 | h[4] << 8) & 0xffffffff]
        var out: [UInt32] = [], sum: UInt64 = 0
        for i in 0..<4 { sum = whole[i] + UInt64(word(key, 16 + i * 4)) + (sum >> 32); out.append(UInt32(truncatingIfNeeded: sum)) }
        return bytes(out)
    }

    /// libsodium's `crypto_secretbox`: the tag, then the locked message.
    static func box(_ message: [UInt8], key: [UInt8], nonce: [UInt8]) -> [UInt8] {
        let pad = stream(key, nonce, count: 32 + message.count)
        let locked = zip(message, pad[32...]).map { $0 ^ $1 }
        return tag(locked, key: Array(pad[0..<32])) + locked
    }

    #if canImport(CryptoKit)
    /// Only whoever has the private key of `publicKey` can read the result. Not even the sender can.
    static func seal(_ message: Data, for publicKey: Data) throws -> Data {
        let mine = Curve25519.KeyAgreement.PrivateKey(), theirs = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: publicKey)
        let shared = try mine.sharedSecretFromKeyAgreement(with: theirs).withUnsafeBytes { [UInt8]($0) }
        let sender = [UInt8](mine.publicKey.rawRepresentation)
        let nonce = blake2b(sender + [UInt8](publicKey), length: 24)
        return Data(sender + box([UInt8](message), key: hsalsa(shared, [UInt8](repeating: 0, count: 16)), nonce: nonce))
    }
    #endif
}

#if canImport(CryptoKit)
extension GitHubClient {
    /// Saves a secret for the workflows of a repository. It leaves this Mac locked, and nobody can read it back.
    public func setSecret(_ name: String, _ value: String, in repo: Repo) async throws {
        struct Key: Decodable, Sendable { var keyId: String; var key: String }
        let key: Key = try await get("\(repo.path)/actions/secrets/public-key").value
        guard let raw = Data(base64Encoded: key.key) else { throw GitHubError.unreadable }
        let locked = try SealedBox.seal(Data(value.utf8), for: raw).base64EncodedString()
        try await send("PUT", "\(repo.path)/actions/secrets/\(name)", body: .object(["encrypted_value": .string(locked), "key_id": .string(key.keyId)]))
    }
}
#endif
