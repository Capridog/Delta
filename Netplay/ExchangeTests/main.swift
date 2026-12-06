// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import CryptoKit
let secret = N64RoomHandshake.makeRoomSecret()
let digest = Data(SHA256.hash(data: Data("test ROM and emulator settings".utf8)))
func host() -> N64HandshakeExchange.Host {
    .init(session: 77, playerCount: 4, slot: 2, digest: digest, secret: secret)!
}
var h = host()
precondition(h.hello.count == N64HandshakeExchange.helloSize)
var g = N64HandshakeExchange.Guest(hello: h.hello, expectedDigest: digest, secret: secret)!
precondition(g.response.count == N64HandshakeExchange.responseSize)
precondition(g.session == 77 && g.assignedSlot == 2)
let finish = h.accept(g.response)!
precondition(finish.count == N64HandshakeExchange.finishSize)
precondition(g.verifyFinish(finish))
precondition(!g.verifyFinish(finish))
precondition(h.accept(g.response) == nil)
var replay = host()
precondition(replay.accept(g.response) == nil)
let mismatch = Data(repeating: 0, count: 32)
precondition(N64HandshakeExchange.Guest(hello: host().hello, expectedDigest: mismatch, secret: secret) == nil)
var wrong = host()
let wrongGuest = N64HandshakeExchange.Guest(hello: wrong.hello, expectedDigest: digest, secret: N64RoomHandshake.makeRoomSecret())!
precondition(wrong.accept(wrongGuest.response) == nil)
var corrupted = host()
let validGuest = N64HandshakeExchange.Guest(hello: corrupted.hello, expectedDigest: digest, secret: secret)!
var bad = validGuest.response
bad[bad.count - 1] ^= 1
precondition(corrupted.accept(bad) == nil)
precondition(corrupted.accept(validGuest.response) == nil)
var h2 = host()
var g2 = N64HandshakeExchange.Guest(hello: h2.hello, expectedDigest: digest, secret: secret)!
var badFinish = h2.accept(g2.response)!
badFinish[badFinish.count - 1] ^= 1
precondition(!g2.verifyFinish(badFinish))
for size in 0..<N64HandshakeExchange.helloSize {
    precondition(N64HandshakeExchange.Guest(hello: Data(host().hello.prefix(size)), expectedDigest: digest, secret: secret) == nil)
}
print("Handshake exchange checks passed: mutual authentication, mismatch, replay and malformed message rejection")
