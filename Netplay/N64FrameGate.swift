// SPDX-License-Identifier: AGPL-3.0-only
// Experimental standalone netplay logic. Not yet wired to an emulator.
struct N64FrameInput: Equatable {
    let frame: UInt64
    let player: UInt8
    let buttons: UInt16
    let stickX: Int8
    let stickY: Int8
}

struct N64FrameGate {
    enum Submission: Equatable {
        case accepted, duplicate, conflicting, invalidPlayer, stale, tooFarAhead
    }

    let playerCount: UInt8
    let window: UInt64
    private(set) var nextFrame: UInt64
    private var buffered: [UInt64: [UInt8: N64FrameInput]] = [:]

    init?(playerCount: UInt8, startFrame: UInt64 = 0, window: UInt64 = 120) {
        guard (2...4).contains(playerCount), (1...120).contains(window),
              startFrame < UInt64.max else { return nil }
        self.playerCount = playerCount
        self.nextFrame = startFrame
        self.window = window
    }

    mutating func submit(_ input: N64FrameInput) -> Submission {
        guard input.player < playerCount else { return .invalidPlayer }
        guard input.frame >= nextFrame else { return .stale }
        guard input.frame < UInt64.max, input.frame - nextFrame < window else { return .tooFarAhead }
        if let previous = buffered[input.frame]?[input.player] {
            return previous == input ? .duplicate : .conflicting
        }
        buffered[input.frame, default: [:]][input.player] = input
        return .accepted
    }

    // Only consume a complete frame, in ascending player order.
    // Missing input must stall the emulation scheduler; it is never guessed.
    mutating func consumeReadyFrame() -> [N64FrameInput]? {
        guard let inputs = buffered[nextFrame], inputs.count == Int(playerCount) else { return nil }
        let ordered = (0..<playerCount).compactMap { inputs[$0] }
        guard ordered.count == Int(playerCount) else { return nil }
        buffered.removeValue(forKey: nextFrame)
        nextFrame += 1
        return ordered
    }
}
