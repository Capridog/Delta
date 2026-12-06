// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import N64DeltaCore

// This adapter belongs to the eventual exclusive N64 emulation scheduler.
// It MUST NOT be used while DeltaCore's normal game loop is also advancing the
// core. No app menu or lifecycle activates it in this compile-only milestone.
struct N64NativeFrameAdapter {
    let bridge: N64EmulatorBridge

    func execute(_ inputs: [N64FrameInput]) -> Bool {
        guard let snapshot = N64BridgeSnapshot.encode(inputs) else { return false }
        return bridge.runNetplayFrame(snapshot: Data(snapshot))
    }
}
