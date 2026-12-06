// SPDX-License-Identifier: AGPL-3.0-only
// Explicit wire-to-bridge conversion; slots must be dense and share one frame.
enum N64BridgeSnapshot {
    static func encode(_ inputs: [N64FrameInput]) -> [UInt8]? {
        guard (2...4).contains(inputs.count), let frame = inputs.first?.frame else { return nil }
        var bytes: [UInt8] = []
        for (slot, input) in inputs.enumerated() {
            guard input.frame == frame, Int(input.player) == slot,
                  input.buttons & 0xC000 == 0 else { return nil }
            bytes.append(UInt8(truncatingIfNeeded: input.buttons >> 8))
            bytes.append(UInt8(truncatingIfNeeded: input.buttons))
            bytes.append(UInt8(bitPattern: input.stickX))
            bytes.append(UInt8(bitPattern: input.stickY))
        }
        return bytes
    }
}
