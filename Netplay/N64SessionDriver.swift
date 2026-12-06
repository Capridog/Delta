// SPDX-License-Identifier: AGPL-3.0-only
// Host-side scheduler adapter. The real emulator bridge must implement atomic
// input application and one-frame execution. All calls must be serialized on
// the emulator owner queue; never block that queue waiting for a network read.
struct N64SessionDriver {
    enum State: Equatable { case running, stopped }
    enum ReceiveResult: Equatable {
        case rejected, stopped, submitted(N64FrameGate.Submission)
    }
    enum Tick: Equatable { case waiting, advanced(UInt64), stopped, bridgeFailure }

    let session: UInt64
    private(set) var state: State = .running
    private var gate: N64FrameGate
    private let slotsByID: [UInt64: UInt8]
    var nextFrame: UInt64 { gate.nextFrame }

    init?(session: UInt64, lobby: N64Lobby, startFrame: UInt64 = 0) {
        guard session != 0, lobby.phase == .started,
              let gate = N64FrameGate(playerCount: UInt8(lobby.players.count), startFrame: startFrame)
        else { return nil }
        self.session = session
        self.gate = gate
        self.slotsByID = Dictionary(uniqueKeysWithValues: lobby.players.map { ($0.id, $0.slot) })
    }

    // peerID must be supplied by the authenticated connection, not by the packet.
    mutating func receive(_ bytes: [UInt8], from peerID: UInt64) -> ReceiveResult {
        guard state == .running else { return .stopped }
        guard let slot = slotsByID[peerID],
              let input = N64InputPacket.decode(bytes, expectedSession: session, expectedPlayer: slot)
        else { return .rejected }
        let result = gate.submit(input)
        if result == .conflicting { state = .stopped }
        return .submitted(result)
    }

    mutating func tick(execute: ([N64FrameInput]) -> Bool) -> Tick {
        guard state == .running else { return .stopped }
        guard let frame = gate.consumeReadyFrame() else { return .waiting }
        guard execute(frame) else {
            state = .stopped
            return .bridgeFailure
        }
        return .advanced(frame[0].frame)
    }

    mutating func disconnect(peerID: UInt64) {
        if slotsByID[peerID] != nil { state = .stopped }
    }

    mutating func stop() { state = .stopped }
}
