// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import CryptoKit

let secret = N64RoomHandshake.makeRoomSecret()
let digest = Data(SHA256.hash(data: Data("game fixture".utf8)))
var host = N64HandshakeExchange.Host(session: 5, playerCount: 2, slot: 1, digest: digest, secret: secret)!
var guest = N64HandshakeExchange.Guest(hello: host.hello, expectedDigest: digest, secret: secret)!
precondition(host.trafficKeys == nil && guest.trafficKeys == nil)
let finish = host.accept(guest.response)!
precondition(guest.verifyFinish(finish))
let hk = host.trafficKeys!
let gk = guest.trafficKeys!
let sender = N64ProtectedRecords(key: hk.hostToGuest, sending: true)
let receiver = N64ProtectedRecords(key: gk.hostToGuest, sending: false)
let reverseSender = N64ProtectedRecords(key: gk.guestToHost, sending: true)
let reverseReceiver = N64ProtectedRecords(key: hk.guestToHost, sending: false)
let data = Data(repeating: 42, count: 114)
let first = sender.seal(data, kind: 2)!
let second = sender.seal(data, kind: 2)!
precondition(first != second)
precondition(first.count == 130 && first.prefix(114) != data)
precondition(receiver.open(first, kind: 2, length: 114) == data)
precondition(receiver.open(second, kind: 2, length: 114) == data)
let input = Data(repeating: 11, count: 27)
let reversed = reverseSender.seal(input, kind: 1)!
precondition(reverseReceiver.open(reversed, kind: 1, length: 27) == input)
precondition(receiver.open(first, kind: 2, length: 114) == nil)
precondition(receiver.open(sender.seal(data, kind: 2)!, kind: 2, length: 114) == nil)

let wrongDirection = N64ProtectedRecords(key: gk.guestToHost, sending: false)
precondition(wrongDirection.open(first, kind: 2, length: 114) == nil)
let wrongKind = N64ProtectedRecords(key: gk.hostToGuest, sending: false)
precondition(wrongKind.open(first, kind: 1, length: 114) == nil)
let tamperReceiver = N64ProtectedRecords(key: gk.hostToGuest, sending: false)
var tampered = first
tampered[0] ^= 1
precondition(tamperReceiver.open(tampered, kind: 2, length: 114) == nil)
precondition(tamperReceiver.open(first, kind: 2, length: 114) == nil)
let outOfOrder = N64ProtectedRecords(key: gk.hostToGuest, sending: false)
precondition(outOfOrder.open(second, kind: 2, length: 114) == nil)
var anotherHost = N64HandshakeExchange.Host(session: 5, playerCount: 2, slot: 1, digest: digest, secret: secret)!
var anotherGuest = N64HandshakeExchange.Guest(hello: anotherHost.hello, expectedDigest: digest, secret: secret)!
let anotherFinish = anotherHost.accept(anotherGuest.response)!
precondition(anotherGuest.verifyFinish(anotherFinish))
let otherReceiver = N64ProtectedRecords(key: anotherGuest.trafficKeys!.hostToGuest, sending: false)
precondition(otherReceiver.open(first, kind: 2, length: 114) == nil)
print("Protected record tests passed: directional keys, encryption, tamper rejection, replay and reconnect isolation")
