// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import CryptoKit

// Fixed-size handshake messages; caller must frame the stream, impose deadlines,
// reserve the slot exclusively, and close the connection on any failure.
// No controller packets may be accepted before mutual authentication.
enum N64HandshakeExchange {
    static let helloSize = 79
    static let responseSize = 69
    static let finishSize = 37
    private static func header(_ type: UInt8) -> [UInt8] { [0x44, 0x4E, 0x48, 1, type] }

    struct Host {
        private let session: UInt64
        private let playerCount: UInt8
        private let slot: UInt8
        private let digest: Data
        private let secret: SymmetricKey
        private let nonce: Data
        private var used = false
        private(set) var trafficKeys: N64RoomHandshake.TrafficKeys?

        init?(session: UInt64, playerCount: UInt8, slot: UInt8, digest: Data, secret: SymmetricKey) {
            guard session != 0, (2...4).contains(playerCount), slot > 0, slot < playerCount,
                  digest.count == 32, secret.bitCount == 256 else { return nil }
            self.session = session
            self.playerCount = playerCount
            self.slot = slot
            self.digest = digest
            self.secret = secret
            self.nonce = N64RoomHandshake.makeNonce()
        }

        var hello: Data {
            var bytes = N64HandshakeExchange.header(1)
            for shift in stride(from: 56, through: 0, by: -8) {
                bytes.append(UInt8(truncatingIfNeeded: session >> shift))
            }
            bytes += [playerCount, slot]
            bytes += digest
            bytes += nonce
            return Data(bytes)
        }

        // A challenge is single-use, including when verification fails.
        mutating func accept(_ response: Data) -> Data? {
            guard !used else { return nil }
            used = true
            let bytes = Array(response)
            guard bytes.count == responseSize, Array(bytes.prefix(5)) == header(2) else { return nil }
            let context = N64RoomHandshake.Context(session: session, playerCount: playerCount,
                guestSlot: slot, compatibilityDigest: digest, hostNonce: nonce,
                guestNonce: Data(bytes[5..<37]))
            guard N64RoomHandshake.verify(Data(bytes[37..<69]), from: .guest,
                context: context, secret: secret),
                let proof = N64RoomHandshake.proof(for: .host, context: context, secret: secret),
                let keys = N64RoomHandshake.trafficKeys(context: context, secret: secret)
            else { return nil }
            trafficKeys = keys
            return Data(header(3)) + proof
        }
    }

    struct Guest {
        private let context: N64RoomHandshake.Context
        private let secret: SymmetricKey
        let response: Data
        private var used = false
        private(set) var trafficKeys: N64RoomHandshake.TrafficKeys?
        var assignedSlot: UInt8 { context.guestSlot }
        var playerCount: UInt8 { context.playerCount }
        var session: UInt64 { context.session }

        init?(hello: Data, expectedDigest: Data, secret: SymmetricKey) {
            let bytes = Array(hello)
            guard bytes.count == helloSize, Array(bytes.prefix(5)) == header(1),
                  expectedDigest.count == 32, Data(bytes[15..<47]) == expectedDigest
            else { return nil }
            let session = bytes[5..<13].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            let nonce = N64RoomHandshake.makeNonce()
            let context = N64RoomHandshake.Context(session: session, playerCount: bytes[13],
                guestSlot: bytes[14], compatibilityDigest: expectedDigest,
                hostNonce: Data(bytes[47..<79]), guestNonce: nonce)
            guard let proof = N64RoomHandshake.proof(for: .guest, context: context, secret: secret)
            else { return nil }
            self.context = context
            self.secret = secret
            self.response = Data(header(2)) + nonce + proof
        }

        mutating func verifyFinish(_ finish: Data) -> Bool {
            guard !used else { return false }
            used = true
            let bytes = Array(finish)
            guard bytes.count == finishSize, Array(bytes.prefix(5)) == header(3) else { return false }
            guard N64RoomHandshake.verify(Data(bytes[5..<37]), from: .host, context: context, secret: secret),
                  let keys = N64RoomHandshake.trafficKeys(context: context, secret: secret) else { return false }
            trafficKeys = keys
            return true
        }
    }
}
