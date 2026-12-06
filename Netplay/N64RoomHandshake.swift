// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import CryptoKit

// Standalone authentication primitive. Not yet connected to a listener.
// A room secret must be shared out of band; a short numeric PIN is not sufficient.
// Authentication does not encrypt later controller traffic.
enum N64RoomHandshake {
    enum Role: UInt8 { case host = 0, guest = 1 }
    static let version: UInt8 = 1
    static let byteCount = 32

    struct Context {
        let session: UInt64
        let playerCount: UInt8
        let guestSlot: UInt8
        // SHA-256 of the canonical ROM bytes, pinned core/build and agreed settings.
        let compatibilityDigest: Data
        let hostNonce: Data
        let guestNonce: Data

        fileprivate func transcript(role: Role) -> Data? {
            guard session != 0, (2...4).contains(playerCount),
                  guestSlot > 0, guestSlot < playerCount,
                  compatibilityDigest.count == byteCount,
                  hostNonce.count == byteCount, guestNonce.count == byteCount,
                  hostNonce != guestNonce else { return nil }
            var result = Data("DeltaNetplay/N64/room".utf8)
            result.append(contentsOf: [version, role.rawValue, playerCount, guestSlot])
            for shift in stride(from: 56, through: 0, by: -8) {
                result.append(UInt8(truncatingIfNeeded: session >> shift))
            }
            result.append(compatibilityDigest)
            result.append(hostNonce)
            result.append(guestNonce)
            return result
        }
    }

    struct TrafficKeys: Sendable {
        let hostToGuest: SymmetricKey
        let guestToHost: SymmetricKey
    }

    static func trafficKeys(context: Context, secret: SymmetricKey) -> TrafficKeys? {
        guard secret.bitCount == 256, let transcript = context.transcript(role: .host) else { return nil }
        let salt = context.hostNonce + context.guestNonce
        func derive(_ label: String) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: secret, salt: salt,
                info: Data(("DeltaNetplay/traffic/v1/" + label).utf8) + transcript,
                outputByteCount: 32)
        }
        return TrafficKeys(hostToGuest: derive("host-to-guest"), guestToHost: derive("guest-to-host"))
    }

    static func makeRoomSecret() -> SymmetricKey {
        SymmetricKey(size: .bits256)
    }

    static func makeNonce() -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<byteCount).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }

    static func proof(for role: Role, context: Context, secret: SymmetricKey) -> Data? {
        guard secret.bitCount == 256, let transcript = context.transcript(role: role) else { return nil }
        return Data(HMAC<SHA256>.authenticationCode(for: transcript, using: secret))
    }

    static func verify(_ proof: Data, from role: Role, context: Context, secret: SymmetricKey) -> Bool {
        guard secret.bitCount == 256, proof.count == byteCount,
              let transcript = context.transcript(role: role) else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(proof, authenticating: transcript, using: secret)
    }
}
