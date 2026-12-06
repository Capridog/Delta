// SPDX-License-Identifier: AGPL-3.0-only
// Standalone host-authoritative lobby state. Only authenticated peers may be admitted by the caller.
struct N64Lobby {
    struct Player: Equatable, Identifiable {
        let id: UInt64
        let slot: UInt8
        private(set) var ready: Bool = false
        fileprivate mutating func setReady(_ value: Bool) { ready = value }
    }

    enum Phase: Equatable { case waiting, started, closed }
    let capacity: UInt8
    private(set) var phase: Phase = .waiting
    private(set) var players: [Player]

    init?(hostID: UInt64, capacity: UInt8) {
        guard hostID != 0, (2...4).contains(capacity) else { return nil }
        self.capacity = capacity
        self.players = [Player(id: hostID, slot: 0)]
    }

    var canStart: Bool {
        phase == .waiting && players.count >= 2 && players.allSatisfy { $0.ready }
    }

    @discardableResult
    mutating func admitAuthenticatedPeer(id: UInt64, slot: UInt8) -> Bool {
        guard phase == .waiting, id != 0, slot > 0, slot < capacity,
              !players.contains(where: { $0.id == id || $0.slot == slot }) else { return false }
        players.append(Player(id: id, slot: slot))
        players.sort { $0.slot < $1.slot }
        clearReadiness()
        return true
    }

    @discardableResult
    mutating func setReady(id: UInt64, value: Bool) -> Bool {
        guard phase == .waiting, let index = players.firstIndex(where: { $0.id == id }) else { return false }
        players[index].setReady(value)
        return true
    }

    @discardableResult
    mutating func start(requestedBy id: UInt64) -> Bool {
        // Dense player slots are necessary for N64FrameGate.
        guard id == players.first?.id, canStart,
              players.enumerated().allSatisfy({ $0.offset == Int($0.element.slot) }) else { return false }
        phase = .started
        return true
    }

    @discardableResult
    mutating func disconnect(id: UInt64) -> Bool {
        guard phase != .closed, let index = players.firstIndex(where: { $0.id == id }) else { return false }
        if index == 0 || phase == .started {
            phase = .closed
            players.removeAll()
        } else {
            players.remove(at: index)
            clearReadiness()
        }
        return true
    }

    private mutating func clearReadiness() {
        for index in players.indices { players[index].setReady(false) }
    }
}
