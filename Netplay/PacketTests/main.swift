// SPDX-License-Identifier: AGPL-3.0-only
let session: UInt64 = 0x0102030405060708
let sample = N64FrameInput(frame: 0x1122334455667788, player: 2,
    buttons: 0xABCD, stickX: -128, stickY: 127)
let wire = N64InputPacket.encode(session: session, input: sample)!
precondition(wire == [0x44, 0x4e, 0x36, 0x34, 1, 1, 1, 2, 3, 4, 5, 6, 7, 8,
    0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88, 2, 0xAB, 0xCD, 0x80, 0x7F])
precondition(N64InputPacket.decode(wire, expectedSession: session, expectedPlayer: 2) == sample)
precondition(N64InputPacket.decode(wire, expectedSession: session + 1, expectedPlayer: 2) == nil)
precondition(N64InputPacket.decode(wire, expectedSession: session, expectedPlayer: 1) == nil)
precondition(N64InputPacket.encode(session: 0, input: sample) == nil)
for length in 0..<wire.count {
    precondition(N64InputPacket.decode(Array(wire.prefix(length)), expectedSession: session, expectedPlayer: 2) == nil)
}
precondition(N64InputPacket.decode(wire + [0], expectedSession: session, expectedPlayer: 2) == nil)
for index in 0..<6 {
    var bad = wire
    bad[index] ^= 0xFF
    precondition(N64InputPacket.decode(bad, expectedSession: session, expectedPlayer: 2) == nil)
}
var badFrame = wire
for i in 14..<22 { badFrame[i] = 255 }
precondition(N64InputPacket.decode(badFrame, expectedSession: session, expectedPlayer: 2) == nil)
var receiver = N64FrameGate(playerCount: 4)!
for frame in UInt64(0)..<100 {
    for player in [UInt8(3), 0, 2, 1] {
        let local = N64FrameInput(frame: frame, player: player,
            buttons: UInt16(frame), stickX: Int8(frame), stickY: -Int8(frame))
        let packet = N64InputPacket.encode(session: session, input: local)!
        let remote = N64InputPacket.decode(packet, expectedSession: session, expectedPlayer: player)!
        precondition(receiver.submit(remote) == .accepted)
    }
    precondition(receiver.consumeReadyFrame()?.map { $0.player } == [0,1,2,3])
}
print("N64 packet codec and 400-input frame gate integration checks passed")
