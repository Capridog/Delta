// SPDX-License-Identifier: AGPL-3.0-only
var lobby = N64Lobby(hostID: 10, capacity: 4)!
precondition(N64SessionDriver(session: 7, lobby: lobby) == nil)
precondition(lobby.admitAuthenticatedPeer(id: 20, slot: 1))
precondition(lobby.setReady(id: 10, value: true))
precondition(lobby.setReady(id: 20, value: true))
precondition(lobby.start(requestedBy: 10))
precondition(N64SessionDriver(session: 0, lobby: lobby) == nil)
func packet(_ frame: UInt64, _ slot: UInt8, _ buttons: UInt16 = 0, session: UInt64 = 7) -> [UInt8] {
    N64InputPacket.encode(session: session, input: N64FrameInput(frame: frame, player: slot, buttons: buttons, stickX: 0, stickY: 0))!
}
var driver = N64SessionDriver(session: 7, lobby: lobby)!
var executions = 0
precondition(driver.receive(packet(0, 1), from: 10) == .rejected)
precondition(driver.receive(packet(0, 1), from: 99) == .rejected)
precondition(driver.receive(packet(0, 1, session: 8), from: 20) == .rejected)
precondition(driver.receive(packet(1, 0), from: 10) == .submitted(.accepted))
precondition(driver.receive(packet(1, 1), from: 20) == .submitted(.accepted))
precondition(driver.receive(packet(0, 0, 5), from: 10) == .submitted(.accepted))
precondition(driver.tick { _ in executions += 1; return true } == .waiting)
precondition(executions == 0)
precondition(driver.receive(packet(0, 1, 9), from: 20) == .submitted(.accepted))
precondition(driver.tick { inputs in
    executions += 1
    precondition(inputs.map { $0.buttons } == [5, 9])
    return true
} == .advanced(0))
precondition(driver.tick { inputs in executions += 1; return inputs.allSatisfy { $0.frame == 1 } } == .advanced(1))
precondition(driver.nextFrame == 2 && executions == 2)
precondition(driver.tick { _ in fatalError("unexpected step") } == .waiting)
precondition(driver.receive(packet(2, 1), from: 20) == .submitted(.accepted))
precondition(driver.receive(packet(2, 1, 1), from: 20) == .submitted(.conflicting))
precondition(driver.state == .stopped)
precondition(driver.tick { _ in fatalError("stopped") } == .stopped)
var disconnected = N64SessionDriver(session: 7, lobby: lobby)!
disconnected.disconnect(peerID: 99)
precondition(disconnected.state == .running)
disconnected.disconnect(peerID: 20)
precondition(disconnected.state == .stopped)
var failed = N64SessionDriver(session: 7, lobby: lobby)!
precondition(failed.receive(packet(0, 0), from: 10) == .submitted(.accepted))
precondition(failed.receive(packet(0, 1), from: 20) == .submitted(.accepted))
precondition(failed.tick { _ in false } == .bridgeFailure)
precondition(failed.state == .stopped)
print("Session driver checks passed: peer ownership, frame gating, exact execution, disconnect and bridge failure")
