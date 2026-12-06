// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import N64DeltaCore
import DeltaCore

// This adapter belongs to the eventual exclusive N64 emulation scheduler.
// It MUST NOT be used while DeltaCore's normal game loop is also advancing the
// core. No app menu or lifecycle activates it in this compile-only milestone.
struct N64NativeFrameAdapter {
    let bridge: N64EmulatorBridge

    // Install before core startup, never into an already running game.
    // Lifecycle/UI activation remains disabled pending native testing.
    static func configure(core: EmulatorCore, mailbox: N64FrameMailbox) -> Bool {
        guard let bridge = core.deltaCore.emulatorBridge as? N64EmulatorBridge else { return false }
        return core.setExperimentalNetplayFrameStep {
            switch mailbox.poll() {
            case .waiting, .stopped:
                return false
            case .frame(_, let snapshot):
                guard bridge.runNetplayFrame(snapshot: snapshot) else {
                    mailbox.stop()
                    return false
                }
                return true
            }
        }
    }

    func execute(_ inputs: [N64FrameInput]) -> Bool {
        guard let snapshot = N64BridgeSnapshot.encode(inputs) else { return false }
        return bridge.runNetplayFrame(snapshot: Data(snapshot))
    }
}
