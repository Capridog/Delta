// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import CryptoKit

func check(_ condition: @autoclosure () -> Bool, line: UInt = #line) {
    guard condition() else {
        FileHandle.standardError.write(Data("Protected record check failed at line \(line)\n".utf8))
        exit(1)
    }
}

let secret = N64RoomHandshake.makeRoomSecret()
let digest = Data(SHA256.hash(data: Data("game fixture".utf8)))
var host = N64HandshakeExchange.Host(session: 5, playerCount: 2, slot: 1, digest: digest, secret: secret)!
var guest = N64HandshakeExchange.Guest(hello: host.hello, expectedDigest: digest, secret: secret)!
check(host.trafficKeys == nil && guest.trafficKeys == nil)
let finish = host.accept(guest.response)!
check(guest.verifyFinish(finish))
let hk = host.trafficKeys!
let gk = guest.trafficKeys!
let sender = N64ProtectedRecords(key: hk.hostToGuest, sending: true)
let receiver = N64ProtectedRecords(key: gk.hostToGuest, sending: false)
let reverseSender = N64ProtectedRecords(key: gk.guestToHost, sending: true)
let reverseReceiver = N64ProtectedRecords(key: hk.guestToHost, sending: false)
let data = Data(repeating: 42, count: 114)
guard let first = sender.seal(data, kind: 2), let second = sender.seal(data, kind: 2) else {
    FileHandle.standardError.write(Data("Failed to encrypt first two records\n".utf8))
    exit(1)
}
check(first != second)
check(first.count == 130 && first.prefix(114) != data)
check(receiver.open(first, kind: 2, length: 114) == data)
check(receiver.open(second, kind: 2, length: 114) == data)
let input = Data(repeating: 11, count: 27)
let reversed = reverseSender.seal(input, kind: 1)!
check(reverseReceiver.open(reversed, kind: 1, length: 27) == input)
check(receiver.open(first, kind: 2, length: 114) == nil)
check(receiver.open(sender.seal(data, kind: 2)!, kind: 2, length: 114) == nil)

let wrongDirection = N64ProtectedRecords(key: gk.guestToHost, sending: false)
check(wrongDirection.open(first, kind: 2, length: 114) == nil)
let wrongKind = N64ProtectedRecords(key: gk.hostToGuest, sending: false)
check(wrongKind.open(first, kind: 1, length: 114) == nil)
let tamperReceiver = N64ProtectedRecords(key: gk.hostToGuest, sending: false)
var tampered = first
tampered[tampered.startIndex] ^= 1
check(tamperReceiver.open(tampered, kind: 2, length: 114) == nil)
check(tamperReceiver.open(first, kind: 2, length: 114) == nil)
let outOfOrder = N64ProtectedRecords(key: gk.hostToGuest, sending: false)
check(outOfOrder.open(second, kind: 2, length: 114) == nil)
var anotherHost = N64HandshakeExchange.Host(session: 5, playerCount: 2, slot: 1, digest: digest, secret: secret)!
var anotherGuest = N64HandshakeExchange.Guest(hello: anotherHost.hello, expectedDigest: digest, secret: secret)!
let anotherFinish = anotherHost.accept(anotherGuest.response)!
check(anotherGuest.verifyFinish(anotherFinish))
let otherReceiver = N64ProtectedRecords(key: anotherGuest.trafficKeys!.hostToGuest, sending: false)
check(otherReceiver.open(first, kind: 2, length: 114) == nil)
print("Protected record tests passed: directional keys, encryption, tamper rejection, replay and reconnect isolation")
