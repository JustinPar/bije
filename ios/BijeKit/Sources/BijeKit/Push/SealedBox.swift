import CryptoKit
import Foundation

/// libsodium's `crypto_box_seal_open`: the notifications sent through the push relay (#13, spec
/// `2026-12-27-push-relay-design.md`) are sealed by the server for the device's X25519 key of the account. The box is
/// `ephemeral public key (32) ‖ Poly1305 tag (16) ‖ XSalsa20 ciphertext`; the nonce is
/// `BLAKE2b-192(ephemeral key ‖ recipient's public key)`; the box key is `HSalsa20(X25519(secret, ephemeral), 0)`.
///
/// X25519 comes from CryptoKit; HSalsa20, XSalsa20, Poly1305 and BLAKE2b (which CryptoKit does not have) are written
/// here, a few hundred lines checked against the shared vectors of `contract/cases/push_seal.json` (boxes of the
/// server and of libsodium itself), rather than a binary libsodium in the app and its notification extension.
public enum SealedBox {
    static let publicKeyBytes = 32
    static let tagBytes = 16
    /// Ephemeral key and tag: the smallest box (an empty message).
    public static let overhead = publicKeyBytes + tagBytes

    /// The clear text, or nil when the box is not for this key, was changed, or is too short.
    public static func open(_ sealed: Data, secretKey: Data) -> Data? {
        guard sealed.count >= overhead, secretKey.count == 32,
              let privateKey = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: secretKey) else { return nil }
        let bytes = [UInt8](sealed)
        let ephemeral = Array(bytes[0..<publicKeyBytes])
        let tag = Array(bytes[publicKeyBytes..<overhead])
        let ciphertext = Array(bytes[overhead...])
        let recipient = [UInt8](privateKey.publicKey.rawRepresentation)
        guard let ephemeralKey = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: Data(ephemeral)),
              let secret = try? privateKey.sharedSecretFromKeyAgreement(with: ephemeralKey) else { return nil }
        let shared = secret.withUnsafeBytes { [UInt8]($0) }
        // A low-order ephemeral key gives an all-zero secret, which anyone knows: refused, like libsodium does.
        guard shared.count == 32, !isAllZero(shared) else { return nil }
        let boxKey = Salsa20.hsalsa20(key: shared, input: [UInt8](repeating: 0, count: 16))
        let nonce = Blake2b.hash(ephemeral + recipient, outputLength: 24)
        let stream = Salsa20.xsalsa20Stream(key: boxKey, nonce: nonce, count: 32 + ciphertext.count)
        let macKey = Array(stream[0..<32])
        guard constantTimeEqual(Poly1305.mac(ciphertext, key: macKey), tag) else { return nil }
        var clear = [UInt8](repeating: 0, count: ciphertext.count)
        for index in 0..<ciphertext.count {
            clear[index] = ciphertext[index] ^ stream[32 + index]
        }
        return Data(clear)
    }

    /// Constant time, like the tag's comparison.
    static func isAllZero(_ bytes: [UInt8]) -> Bool {
        var accumulated: UInt8 = 0
        for byte in bytes { accumulated |= byte }
        return accumulated == 0
    }

    static func constantTimeEqual(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard a.count == b.count else { return false }
        var difference: UInt8 = 0
        for index in 0..<a.count { difference |= a[index] ^ b[index] }
        return difference == 0
    }
}

// MARK: - Salsa20

enum Salsa20 {
    private static let sigma: [UInt32] = [0x6170_7865, 0x3320_646e, 0x7962_2d32, 0x6b20_6574]

    @inline(__always)
    private static func rotl(_ value: UInt32, _ shift: UInt32) -> UInt32 {
        (value << shift) | (value >> (32 - shift))
    }

    static func le32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8) | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    private static func appendLE32(_ value: UInt32, to bytes: inout [UInt8]) {
        bytes.append(UInt8(truncatingIfNeeded: value))
        bytes.append(UInt8(truncatingIfNeeded: value >> 8))
        bytes.append(UInt8(truncatingIfNeeded: value >> 16))
        bytes.append(UInt8(truncatingIfNeeded: value >> 24))
    }

    /// The 16 words before the rounds: the constants, the 32-byte key, and 16 bytes of input (a nonce and a block
    /// counter for Salsa20, the nonce's first half for HSalsa20).
    private static func initialState(key: [UInt8], input: [UInt8]) -> [UInt32] {
        var state = [UInt32](repeating: 0, count: 16)
        state[0] = sigma[0]
        state[5] = sigma[1]
        state[10] = sigma[2]
        state[15] = sigma[3]
        for index in 0..<4 {
            state[1 + index] = le32(key, 4 * index)
            state[11 + index] = le32(key, 16 + 4 * index)
            state[6 + index] = le32(input, 4 * index)
        }
        return state
    }

    /// 20 rounds: 10 double rounds (a column round, then a row round).
    private static func rounds(_ x: inout [UInt32]) {
        for _ in 0..<10 {
            x[4] ^= rotl(x[0] &+ x[12], 7)
            x[8] ^= rotl(x[4] &+ x[0], 9)
            x[12] ^= rotl(x[8] &+ x[4], 13)
            x[0] ^= rotl(x[12] &+ x[8], 18)
            x[9] ^= rotl(x[5] &+ x[1], 7)
            x[13] ^= rotl(x[9] &+ x[5], 9)
            x[1] ^= rotl(x[13] &+ x[9], 13)
            x[5] ^= rotl(x[1] &+ x[13], 18)
            x[14] ^= rotl(x[10] &+ x[6], 7)
            x[2] ^= rotl(x[14] &+ x[10], 9)
            x[6] ^= rotl(x[2] &+ x[14], 13)
            x[10] ^= rotl(x[6] &+ x[2], 18)
            x[3] ^= rotl(x[15] &+ x[11], 7)
            x[7] ^= rotl(x[3] &+ x[15], 9)
            x[11] ^= rotl(x[7] &+ x[3], 13)
            x[15] ^= rotl(x[11] &+ x[7], 18)

            x[1] ^= rotl(x[0] &+ x[3], 7)
            x[2] ^= rotl(x[1] &+ x[0], 9)
            x[3] ^= rotl(x[2] &+ x[1], 13)
            x[0] ^= rotl(x[3] &+ x[2], 18)
            x[6] ^= rotl(x[5] &+ x[4], 7)
            x[7] ^= rotl(x[6] &+ x[5], 9)
            x[4] ^= rotl(x[7] &+ x[6], 13)
            x[5] ^= rotl(x[4] &+ x[7], 18)
            x[11] ^= rotl(x[10] &+ x[9], 7)
            x[8] ^= rotl(x[11] &+ x[10], 9)
            x[9] ^= rotl(x[8] &+ x[11], 13)
            x[10] ^= rotl(x[9] &+ x[8], 18)
            x[12] ^= rotl(x[15] &+ x[14], 7)
            x[13] ^= rotl(x[12] &+ x[15], 9)
            x[14] ^= rotl(x[13] &+ x[12], 13)
            x[15] ^= rotl(x[14] &+ x[13], 18)
        }
    }

    /// HSalsa20: the rounds without the final addition, words 0, 5, 10, 15, 6, 7, 8, 9.
    static func hsalsa20(key: [UInt8], input: [UInt8]) -> [UInt8] {
        var x = initialState(key: key, input: input)
        rounds(&x)
        var out: [UInt8] = []
        out.reserveCapacity(32)
        for index in [0, 5, 10, 15, 6, 7, 8, 9] { appendLE32(x[index], to: &out) }
        return out
    }

    /// One 64-byte block of Salsa20 for an 8-byte nonce and a block counter.
    static func block(key: [UInt8], nonce: [UInt8], counter: UInt64) -> [UInt8] {
        var input = nonce
        for shift in stride(from: 0, to: 64, by: 8) {
            input.append(UInt8(truncatingIfNeeded: counter >> UInt64(shift)))
        }
        let state = initialState(key: key, input: input)
        var x = state
        rounds(&x)
        var out: [UInt8] = []
        out.reserveCapacity(64)
        for index in 0..<16 { appendLE32(x[index] &+ state[index], to: &out) }
        return out
    }

    /// The first `count` bytes of XSalsa20's key stream for a 24-byte nonce.
    static func xsalsa20Stream(key: [UInt8], nonce: [UInt8], count: Int) -> [UInt8] {
        let subkey = hsalsa20(key: key, input: Array(nonce[0..<16]))
        let tail = Array(nonce[16..<24])
        var out: [UInt8] = []
        out.reserveCapacity(count + 64)
        var counter: UInt64 = 0
        while out.count < count {
            out += block(key: subkey, nonce: tail, counter: counter)
            counter += 1
        }
        return Array(out[0..<count])
    }
}

// MARK: - Poly1305

/// Poly1305 in 26-bit limbs (poly1305-donna, 32-bit flavour): every product fits in 64 bits.
enum Poly1305 {
    static func mac(_ message: [UInt8], key: [UInt8]) -> [UInt8] {
        let mask26: UInt64 = 0x3ff_ffff
        let r0 = UInt64(Salsa20.le32(key, 0)) & 0x3ff_ffff
        let r1 = (UInt64(Salsa20.le32(key, 3)) >> 2) & 0x3ff_ff03
        let r2 = (UInt64(Salsa20.le32(key, 6)) >> 4) & 0x3ff_c0ff
        let r3 = (UInt64(Salsa20.le32(key, 9)) >> 6) & 0x3f0_3fff
        let r4 = (UInt64(Salsa20.le32(key, 12)) >> 8) & 0x00f_ffff
        let s1 = r1 * 5, s2 = r2 * 5, s3 = r3 * 5, s4 = r4 * 5
        var h0: UInt64 = 0, h1: UInt64 = 0, h2: UInt64 = 0, h3: UInt64 = 0, h4: UInt64 = 0

        var offset = 0
        while offset < message.count {
            let end = min(offset + 16, message.count)
            var block = Array(message[offset..<end])
            let hibit: UInt64
            if block.count == 16 {
                hibit = 1 << 24
            } else {
                block.append(1)
                while block.count < 16 { block.append(0) }
                hibit = 0
            }
            offset = end

            h0 += UInt64(Salsa20.le32(block, 0)) & mask26
            h1 += (UInt64(Salsa20.le32(block, 3)) >> 2) & mask26
            h2 += (UInt64(Salsa20.le32(block, 6)) >> 4) & mask26
            h3 += (UInt64(Salsa20.le32(block, 9)) >> 6) & mask26
            h4 += (UInt64(Salsa20.le32(block, 12)) >> 8) | hibit

            let d0 = h0 * r0 + h1 * s4 + h2 * s3 + h3 * s2 + h4 * s1
            var d1 = h0 * r1 + h1 * r0 + h2 * s4 + h3 * s3 + h4 * s2
            var d2 = h0 * r2 + h1 * r1 + h2 * r0 + h3 * s4 + h4 * s3
            var d3 = h0 * r3 + h1 * r2 + h2 * r1 + h3 * r0 + h4 * s4
            var d4 = h0 * r4 + h1 * r3 + h2 * r2 + h3 * r1 + h4 * r0

            var carry = d0 >> 26
            h0 = d0 & mask26
            d1 += carry
            carry = d1 >> 26
            h1 = d1 & mask26
            d2 += carry
            carry = d2 >> 26
            h2 = d2 & mask26
            d3 += carry
            carry = d3 >> 26
            h3 = d3 & mask26
            d4 += carry
            carry = d4 >> 26
            h4 = d4 & mask26
            h0 += carry * 5
            carry = h0 >> 26
            h0 &= mask26
            h1 += carry
        }

        // The full carry.
        var carry = h1 >> 26
        h1 &= mask26
        h2 += carry
        carry = h2 >> 26
        h2 &= mask26
        h3 += carry
        carry = h3 >> 26
        h3 &= mask26
        h4 += carry
        carry = h4 >> 26
        h4 &= mask26
        h0 += carry * 5
        carry = h0 >> 26
        h0 &= mask26
        h1 += carry

        // h - p, kept when h >= p.
        var g0 = h0 + 5
        carry = g0 >> 26
        g0 &= mask26
        var g1 = h1 + carry
        carry = g1 >> 26
        g1 &= mask26
        var g2 = h2 + carry
        carry = g2 >> 26
        g2 &= mask26
        var g3 = h3 + carry
        carry = g3 >> 26
        g3 &= mask26
        var g4 = (h4 &+ carry) &- (1 << 26)
        // All ones when g4 did not go below zero (h >= p), else zero.
        let keep = (g4 >> 63) &- 1
        g0 &= keep
        g1 &= keep
        g2 &= keep
        g3 &= keep
        g4 &= keep
        let drop = ~keep
        h0 = (h0 & drop) | g0
        h1 = (h1 & drop) | g1
        h2 = (h2 & drop) | g2
        h3 = (h3 & drop) | g3
        h4 = (h4 & drop) | g4

        // h % 2^128, in four 32-bit words.
        let mask32: UInt64 = 0xffff_ffff
        let w0 = (h0 | (h1 << 26)) & mask32
        let w1 = ((h1 >> 6) | (h2 << 20)) & mask32
        let w2 = ((h2 >> 12) | (h3 << 14)) & mask32
        let w3 = ((h3 >> 18) | (h4 << 8)) & mask32

        // + the pad (the key's second half), mod 2^128.
        var f = w0 + UInt64(Salsa20.le32(key, 16))
        let o0 = f & mask32
        f = w1 + UInt64(Salsa20.le32(key, 20)) + (f >> 32)
        let o1 = f & mask32
        f = w2 + UInt64(Salsa20.le32(key, 24)) + (f >> 32)
        let o2 = f & mask32
        f = w3 + UInt64(Salsa20.le32(key, 28)) + (f >> 32)
        let o3 = f & mask32

        var out: [UInt8] = []
        out.reserveCapacity(16)
        for word in [o0, o1, o2, o3] {
            for shift in stride(from: 0, to: 32, by: 8) {
                out.append(UInt8(truncatingIfNeeded: word >> UInt64(shift)))
            }
        }
        return out
    }
}

// MARK: - BLAKE2b

/// Unkeyed BLAKE2b (RFC 7693), for the sealed box's nonce.
enum Blake2b {
    private static let iv: [UInt64] = [
        0x6a09_e667_f3bc_c908, 0xbb67_ae85_84ca_a73b, 0x3c6e_f372_fe94_f82b, 0xa54f_f53a_5f1d_36f1,
        0x510e_527f_ade6_82d1, 0x9b05_688c_2b3e_6c1f, 0x1f83_d9ab_fb41_bd6b, 0x5be0_cd19_137e_2179,
    ]

    private static let sigma: [[Int]] = [
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
        [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3],
        [11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4],
        [7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8],
        [9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13],
        [2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9],
        [12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11],
        [13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10],
        [6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5],
        [10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0],
    ]

    @inline(__always)
    private static func rotr(_ value: UInt64, _ shift: UInt64) -> UInt64 {
        (value >> shift) | (value << (64 - shift))
    }

    private static func le64(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        var value: UInt64 = 0
        for index in 0..<8 { value |= UInt64(bytes[offset + index]) << UInt64(8 * index) }
        return value
    }

    static func hash(_ data: [UInt8], outputLength: Int) -> [UInt8] {
        var h = iv
        h[0] ^= 0x0101_0000 ^ UInt64(outputLength)
        var counter: UInt64 = 0

        func compress(_ block: [UInt8], last: Bool) {
            var m = [UInt64](repeating: 0, count: 16)
            for index in 0..<16 { m[index] = le64(block, 8 * index) }
            var v = h + iv
            v[12] ^= counter
            // The counter's high word stays 0: a notification is far below 2^64 bytes.
            if last { v[14] = ~v[14] }

            func mix(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ x: UInt64, _ y: UInt64) {
                v[a] = v[a] &+ v[b] &+ x
                v[d] = rotr(v[d] ^ v[a], 32)
                v[c] = v[c] &+ v[d]
                v[b] = rotr(v[b] ^ v[c], 24)
                v[a] = v[a] &+ v[b] &+ y
                v[d] = rotr(v[d] ^ v[a], 16)
                v[c] = v[c] &+ v[d]
                v[b] = rotr(v[b] ^ v[c], 63)
            }

            for round in 0..<12 {
                let s = sigma[round % 10]
                mix(0, 4, 8, 12, m[s[0]], m[s[1]])
                mix(1, 5, 9, 13, m[s[2]], m[s[3]])
                mix(2, 6, 10, 14, m[s[4]], m[s[5]])
                mix(3, 7, 11, 15, m[s[6]], m[s[7]])
                mix(0, 5, 10, 15, m[s[8]], m[s[9]])
                mix(1, 6, 11, 12, m[s[10]], m[s[11]])
                mix(2, 7, 8, 13, m[s[12]], m[s[13]])
                mix(3, 4, 9, 14, m[s[14]], m[s[15]])
            }
            for index in 0..<8 { h[index] ^= v[index] ^ v[index + 8] }
        }

        // Every full block but the last; the last one (partial, or empty for an empty input) padded with zeros.
        var offset = 0
        while data.count - offset > 128 {
            counter &+= 128
            compress(Array(data[offset..<(offset + 128)]), last: false)
            offset += 128
        }
        var rest = Array(data[offset...])
        counter &+= UInt64(rest.count)
        while rest.count < 128 { rest.append(0) }
        compress(rest, last: true)

        var out: [UInt8] = []
        out.reserveCapacity(64)
        for word in h {
            for shift in stride(from: 0, to: 64, by: 8) {
                out.append(UInt8(truncatingIfNeeded: word >> UInt64(shift)))
            }
        }
        return Array(out[0..<outputLength])
    }
}
