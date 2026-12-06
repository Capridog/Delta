// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import CryptoKit

// One instance per authenticated direction, owned by a serialized connection
// queue. Never restart counters or reuse keys on a different connection.
final class N64ProtectedRecords {
    static let overhead = 16
    static let maxPayload = 128
    private let key: SymmetricKey
    private var sequence: UInt64 = 0
    private var failed = false
    private let sending: Bool

    init(key: SymmetricKey, sending: Bool) {
        self.key = key
        self.sending = sending
    }

    private func nonceBytes() -> Data {
        var bytes: [UInt8] = [0, 0, 0, 0]
        for shift in stride(from: 56, through: 0, by: -8) {
            bytes.append(UInt8(truncatingIfNeeded: sequence >> shift))
        }
        return Data(bytes)
    }

    private func metadata(kind: UInt8, length: Int) -> Data {
        Data([0x44, 0x4E, 0x52, 1, kind, UInt8(length)]) + nonceBytes()
    }

    func seal(_ plaintext: Data, kind: UInt8) -> Data? {
        guard sending, !failed, sequence < UInt64.max,
              (1...Self.maxPayload).contains(plaintext.count) else { failed = true; return nil }
        do {
            let nonce = try ChaChaPoly.Nonce(data: nonceBytes())
            let box = try ChaChaPoly.seal(plaintext, using: key, nonce: nonce,
                authenticating: metadata(kind: kind, length: plaintext.count))
            sequence += 1
            // Materialize a zero-based buffer rather than retaining a CryptoKit Data slice.
            return Data(Array(box.combined.dropFirst(12)))
        } catch { failed = true; return nil }
    }

    func open(_ record: Data, kind: UInt8, length: Int) -> Data? {
        guard !sending, !failed, sequence < UInt64.max,
              (1...Self.maxPayload).contains(length),
              record.count == length + Self.overhead else { failed = true; return nil }
        do {
            // CryptoKit combined format: 12-byte nonce, ciphertext, 16-byte tag.
            var combined = nonceBytes()
            combined.append(contentsOf: record)
            let box = try ChaChaPoly.SealedBox(combined: combined)
            let result = try ChaChaPoly.open(box, using: key,
                authenticating: metadata(kind: kind, length: length))
            sequence += 1
            return result
        } catch { failed = true; return nil }
    }
}
