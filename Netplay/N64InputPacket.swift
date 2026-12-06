// SPDX-License-Identifier: AGPL-3.0-only
// Standalone wire format prototype; transport authentication is not supplied by this codec.
enum N64InputPacket {
    static let size = 27
    private static let header: [UInt8] = [0x44, 0x4e, 0x36, 0x34, 1, 1] // DN64, version 1, input

    static func encode(session: UInt64, input: N64FrameInput) -> [UInt8]? {
        guard session != 0, input.player < 4, input.frame < UInt64.max else { return nil }
        var bytes = header
        append(session, to: &bytes)
        append(input.frame, to: &bytes)
        bytes.append(input.player)
        bytes.append(UInt8(truncatingIfNeeded: input.buttons >> 8))
        bytes.append(UInt8(truncatingIfNeeded: input.buttons))
        bytes.append(UInt8(bitPattern: input.stickX))
        bytes.append(UInt8(bitPattern: input.stickY))
        return bytes
    }

    // expectedPlayer must come from an authenticated connection's slot assignment.
    // The session identifier prevents accidental cross-session mixing, not impersonation.
    static func decode(_ bytes: [UInt8], expectedSession: UInt64, expectedPlayer: UInt8) -> N64FrameInput? {
        guard bytes.count == size, Array(bytes.prefix(header.count)) == header,
              expectedSession != 0, expectedPlayer < 4,
              read64(bytes, at: 6) == expectedSession,
              bytes[22] == expectedPlayer else { return nil }
        let frame = read64(bytes, at: 14)
        guard frame < UInt64.max else { return nil }
        return N64FrameInput(frame: frame, player: bytes[22],
            buttons: (UInt16(bytes[23]) << 8) | UInt16(bytes[24]),
            stickX: Int8(bitPattern: bytes[25]), stickY: Int8(bitPattern: bytes[26]))
    }

    private static func append(_ number: UInt64, to bytes: inout [UInt8]) {
        for shift in stride(from: 56, through: 0, by: -8) {
            bytes.append(UInt8(truncatingIfNeeded: number >> shift))
        }
    }

    private static func read64(_ bytes: [UInt8], at offset: Int) -> UInt64 {
        bytes[offset..<(offset + 8)].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }
}
