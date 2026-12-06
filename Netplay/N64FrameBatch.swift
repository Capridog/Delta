// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Network

// Host broadcasts a complete, ordered input frame to each guest. Fixed length
// is negotiated at start; no untrusted length field is used for allocation.
// The authenticated handshake precedes this protocol; traffic integrity and
// encryption are still required before enabling real multiplayer.
enum N64FrameBatch {
    private static let header: [UInt8] = [0x44, 0x4E, 0x36, 0x34, 1, 2]

    static func size(playerCount: UInt8) -> Int? {
        guard (2...4).contains(playerCount) else { return nil }
        return header.count + Int(playerCount) * N64InputPacket.size
    }

    static func encode(session: UInt64, inputs: [N64FrameInput]) -> [UInt8]? {
        guard N64BridgeSnapshot.encode(inputs) != nil else { return nil }
        var bytes = header
        for input in inputs {
            guard let packet = N64InputPacket.encode(session: session, input: input) else { return nil }
            bytes += packet
        }
        return bytes
    }

    static func decode(_ bytes: [UInt8], session: UInt64, frame: UInt64,
                       playerCount: UInt8) -> [N64FrameInput]? {
        guard let length = size(playerCount: playerCount), bytes.count == length,
              Array(bytes.prefix(header.count)) == header else { return nil }
        var inputs: [N64FrameInput] = []
        for slot in 0..<playerCount {
            let offset = header.count + Int(slot) * N64InputPacket.size
            guard let input = N64InputPacket.decode(
                Array(bytes[offset..<(offset + N64InputPacket.size)]),
                expectedSession: session, expectedPlayer: slot), input.frame == frame else { return nil }
            inputs.append(input)
        }
        return N64BridgeSnapshot.encode(inputs) == nil ? nil : inputs
    }

    static func receive(on connection: NWConnection, playerCount: UInt8,
                        completion: @escaping @Sendable (Result<[UInt8], Error>) -> Void) {
        guard let length = size(playerCount: playerCount) else {
            completion(.failure(N64TCPTransport.TransportError.invalidPacket))
            return
        }
        connection.receive(minimumIncompleteLength: length, maximumLength: length) { data, _, _, error in
            if let error { completion(.failure(error)) }
            else if let data, data.count == length { completion(.success(Array(data))) }
            else { completion(.failure(N64TCPTransport.TransportError.disconnected)) }
        }
    }
}

// Guest only advances on the next complete host frame and verifies its own
// contribution was not altered. Run on a single owner queue.
struct N64GuestFrameDriver {
    let session: UInt64
    let playerCount: UInt8
    let slot: UInt8
    private(set) var nextFrame: UInt64 = 0
    private(set) var stopped = false
    private var pending: N64FrameInput?

    init?(session: UInt64, playerCount: UInt8, slot: UInt8) {
        guard session != 0, (2...4).contains(playerCount), slot > 0, slot < playerCount else { return nil }
        self.session = session
        self.playerCount = playerCount
        self.slot = slot
    }

    mutating func submit(buttons: UInt16, stickX: Int8, stickY: Int8) -> [UInt8]? {
        guard !stopped, pending == nil, nextFrame < UInt64.max, buttons & 0xC000 == 0 else { return nil }
        let input = N64FrameInput(frame: nextFrame, player: slot, buttons: buttons, stickX: stickX, stickY: stickY)
        guard let bytes = N64InputPacket.encode(session: session, input: input) else { return nil }
        pending = input
        return bytes
    }

    mutating func accept(_ bytes: [UInt8], execute: ([N64FrameInput]) -> Bool) -> Bool {
        guard !stopped, let pending,
              let inputs = N64FrameBatch.decode(bytes, session: session, frame: nextFrame, playerCount: playerCount),
              inputs[Int(slot)] == pending, execute(inputs) else {
            stop()
            return false
        }
        self.pending = nil
        nextFrame += 1
        return true
    }

    mutating func stop() { stopped = true; pending = nil }
}
