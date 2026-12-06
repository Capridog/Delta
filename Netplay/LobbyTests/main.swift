// SPDX-License-Identifier: AGPL-3.0-only
precondition(N64Lobby(hostID: 0, capacity: 4) == nil)
precondition(N64Lobby(hostID: 1, capacity: 5) == nil)
var lobby = N64Lobby(hostID: 10, capacity: 4)!
precondition(lobby.setReady(id: 10, value: true))
precondition(!lobby.canStart)
precondition(!lobby.admitAuthenticatedPeer(id: 20, slot: 0))
precondition(lobby.admitAuthenticatedPeer(id: 20, slot: 1))
precondition(!lobby.players[0].ready)
precondition(!lobby.admitAuthenticatedPeer(id: 20, slot: 2))
precondition(!lobby.admitAuthenticatedPeer(id: 30, slot: 1))
precondition(lobby.admitAuthenticatedPeer(id: 30, slot: 2))
precondition(lobby.admitAuthenticatedPeer(id: 40, slot: 3))
precondition(!lobby.admitAuthenticatedPeer(id: 50, slot: 4))
precondition(!lobby.setReady(id: 99, value: true))
for id in [UInt64(10), 20, 30, 40] { precondition(lobby.setReady(id: id, value: true)) }
precondition(lobby.canStart)
precondition(!lobby.start(requestedBy: 20))
precondition(lobby.disconnect(id: 20))
precondition(!lobby.canStart)
for id in [UInt64(10), 30, 40] { precondition(lobby.setReady(id: id, value: true)) }
precondition(!lobby.start(requestedBy: 10)) // Missing slot 1.
precondition(lobby.admitAuthenticatedPeer(id: 50, slot: 1))
for id in [UInt64(10), 30, 40, 50] { precondition(lobby.setReady(id: id, value: true)) }
precondition(lobby.start(requestedBy: 10))
precondition(lobby.phase == .started)
precondition(!lobby.setReady(id: 10, value: false))
precondition(!lobby.admitAuthenticatedPeer(id: 60, slot: 1))
precondition(lobby.disconnect(id: 30))
precondition(lobby.phase == .closed && lobby.players.isEmpty)
var two = N64Lobby(hostID: 1, capacity: 2)!
precondition(two.disconnect(id: 1))
precondition(two.phase == .closed)
print("Lobby checks passed: slot assignment, readiness reset, host-only start, disconnect safety")
