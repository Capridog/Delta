// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import N64DeltaCore
import DeltaCore

// This adapter belongs to the eventual exclusive N64 emulation scheduler.
// It MUST NOT be used while DeltaCore's normal game loop is also advancing the
// core. No app menu or lifecycle activates it in this compile-only milestone.
struct N64NativeFrameAdapter: @unchecked Sendable {
    let bridge: N64EmulatorBridge

    // Install before core startup, never into an already running game.
    // Lifecycle/UI activation remains disabled pending native testing.
    static func configure(core: EmulatorCore, mailbox: N64FrameMailbox, scratchDirectory: URL) -> Bool {
        guard core.state == .stopped, let bridge = core.deltaCore.emulatorBridge as? N64EmulatorBridge,
              scratchDirectory.isFileURL else { return false }
        let cartridgeURL = scratchDirectory.appendingPathComponent("cartridge.sav")
        guard !FileManager.default.fileExists(atPath: cartridgeURL.path),
              bridge.setNetplayScratchDirectory(scratchDirectory) else { return false }
        let configured = core.setExperimentalNetplayFrameStep({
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
        }, isolatedCartridgeURL: cartridgeURL)
        if !configured { _ = bridge.setNetplayScratchDirectory(nil) }
        return configured
    }

    static func clearPreparation(core: EmulatorCore) {
        guard core.state == .stopped, let bridge = core.deltaCore.emulatorBridge as? N64EmulatorBridge else { return }
        _ = core.setExperimentalNetplayFrameStep(nil)
        _ = bridge.setNetplayScratchDirectory(nil)
    }

    func sampleLocalControls() -> N64TwoPlayerSession.Controls {
        let bytes = Array(bridge.netplayLocalControls())
        // The patched native bridge always returns four bytes.
        guard bytes.count == 4 else { return .init(buttons: 0xFFFF, x: 0, y: 0) }
        return .init(buttons: (UInt16(bytes[0]) << 8) | UInt16(bytes[1]),
                     x: Int8(bitPattern: bytes[2]), y: Int8(bitPattern: bytes[3]))
    }

    func execute(_ inputs: [N64FrameInput]) -> Bool {
        guard let snapshot = N64BridgeSnapshot.encode(inputs) else { return false }
        return bridge.runNetplayFrame(snapshot: Data(snapshot))
    }
}
