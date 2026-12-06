// SPDX-License-Identifier: AGPL-3.0-only
func check(_ value: @autoclosure () -> Bool, _ message: String) {
    precondition(value(), message)
}
func input(_ frame: UInt64, _ player: UInt8, _ buttons: UInt16 = 0) -> N64FrameInput {
    N64FrameInput(frame: frame, player: player, buttons: buttons, stickX: -64, stickY: 64)
}

check(N64FrameGate(playerCount: 1) == nil, "Reject one-player session")
check(N64FrameGate(playerCount: 5) == nil, "Reject excess players")
check(N64FrameGate(playerCount: 2, window: 0) == nil, "Reject empty buffer")
check(N64FrameGate(playerCount: 2, window: 121) == nil, "Reject excess buffer")
var gate = N64FrameGate(playerCount: 2, window: 4)!
check(gate.submit(input(1, 0)) == .accepted, "Accept out of order")
check(gate.submit(input(1, 1)) == .accepted, "Buffer complete future frame")
check(gate.consumeReadyFrame() == nil, "Never skip missing frame")
check(gate.submit(input(0, 1)) == .accepted, "Accept remote input")
check(gate.submit(input(0, 1)) == .duplicate, "Ignore duplicate")
check(gate.submit(input(0, 1, 1)) == .conflicting, "Reject conflicting input")
check(gate.submit(input(0, 2)) == .invalidPlayer, "Reject invalid slot")
check(gate.submit(input(4, 0)) == .tooFarAhead, "Bound future queue")
check(gate.consumeReadyFrame() == nil, "Never guess missing input")
check(gate.submit(input(0, 0, 42)) == .accepted, "Accept local input")
check(gate.consumeReadyFrame() == [input(0, 0, 42), input(0, 1)], "Stable ordering")
check(gate.consumeReadyFrame() == [input(1, 0), input(1, 1)], "Consume buffered frame")
check(gate.nextFrame == 2, "Advance exactly once per complete frame")
check(gate.submit(input(0, 0)) == .stale, "Reject stale input")
var four = N64FrameGate(playerCount: 4)!
for player in [UInt8(3), 1, 0, 2] {
    check(four.submit(input(0, player)) == .accepted, "Accept each slot")
}
check(four.consumeReadyFrame() == (0..<UInt8(4)).map { input(0, $0) }, "Four-player ordering")
var edge = N64FrameGate(playerCount: 2, startFrame: UInt64.max - 1)!
check(edge.submit(input(UInt64.max, 0)) == .tooFarAhead, "Reject overflow frame")
check(edge.submit(input(UInt64.max - 1, 0)) == .accepted, "Accept last valid frame")
check(edge.submit(input(UInt64.max - 1, 1)) == .accepted, "Accept last valid peer")
check(edge.consumeReadyFrame()?.count == 2, "Consume last valid frame without overflow")
check(edge.consumeReadyFrame() == nil, "Do not advance past maximum")
print("N64 frame gate tests passed")
