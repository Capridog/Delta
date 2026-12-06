// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import CryptoKit

let secret = N64RoomHandshake.makeRoomSecret()
let digest = Data(SHA256.hash(data: Data("ROM+core+settings:test fixture".utf8)))
let hostNonce = N64RoomHandshake.makeNonce()
let guestNonce = N64RoomHandshake.makeNonce()
func context(session: UInt64 = 42, players: UInt8 = 4, slot: UInt8 = 1,
             compatibility: Data = digest, host: Data = hostNonce, guest: Data = guestNonce) -> N64RoomHandshake.Context {
    .init(session: session, playerCount: players, guestSlot: slot,
          compatibilityDigest: compatibility, hostNonce: host, guestNonce: guest)
}
let valid = context()
let guestProof = N64RoomHandshake.proof(for: .guest, context: valid, secret: secret)!
let hostProof = N64RoomHandshake.proof(for: .host, context: valid, secret: secret)!
precondition(guestProof.count == 32 && hostProof.count == 32)
precondition(guestProof != hostProof)
precondition(N64RoomHandshake.verify(guestProof, from: .guest, context: valid, secret: secret))
precondition(N64RoomHandshake.verify(hostProof, from: .host, context: valid, secret: secret))
precondition(!N64RoomHandshake.verify(hostProof, from: .guest, context: valid, secret: secret))
let changedDigest = Data(SHA256.hash(data: Data("different ROM".utf8)))
for changed in [context(session: 43), context(players: 3), context(slot: 2),
                context(compatibility: changedDigest), context(host: N64RoomHandshake.makeNonce()),
                context(guest: N64RoomHandshake.makeNonce())] {
    precondition(!N64RoomHandshake.verify(guestProof, from: .guest, context: changed, secret: secret))
}
for invalid in [context(session: 0), context(players: 1), context(players: 5),
                context(slot: 0), context(slot: 4), context(compatibility: Data()),
                context(host: Data()), context(host: guestNonce)] {
    precondition(N64RoomHandshake.proof(for: .guest, context: invalid, secret: secret) == nil)
    precondition(!N64RoomHandshake.verify(guestProof, from: .guest, context: invalid, secret: secret))
}
precondition(!N64RoomHandshake.verify(guestProof, from: .guest, context: valid, secret: N64RoomHandshake.makeRoomSecret()))
precondition(N64RoomHandshake.proof(for: .guest, context: valid, secret: SymmetricKey(size: .bits128)) == nil)
var tampered = guestProof
tampered[0] ^= 1
precondition(!N64RoomHandshake.verify(tampered, from: .guest, context: valid, secret: secret))
precondition(!N64RoomHandshake.verify(Data(guestProof.dropLast()), from: .guest, context: valid, secret: secret))
print("Room handshake checks passed: mutual proofs, role separation, compatibility binding, replay challenge and tamper rejection")
