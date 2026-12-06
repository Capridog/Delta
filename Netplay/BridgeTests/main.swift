// SPDX-License-Identifier: AGPL-3.0-only
let a = N64FrameInput(frame: 5, player: 0, buttons: 0x2080, stickX: -64, stickY: 64)
let b = N64FrameInput(frame: 5, player: 1, buttons: 0x0401, stickX: 0, stickY: -80)
precondition(N64BridgeSnapshot.encode([a,b]) == [0x20,0x80,0xC0,0x40,0x04,0x01,0,0xB0])
precondition(N64BridgeSnapshot.encode([b,a]) == nil)
precondition(N64BridgeSnapshot.encode([a]) == nil)
precondition(N64BridgeSnapshot.encode([a,.init(frame: 6, player: 1, buttons: 0, stickX: 0, stickY: 0)]) == nil)
precondition(N64BridgeSnapshot.encode([a,.init(frame: 5, player: 1, buttons: 0x8000, stickX: 0, stickY: 0)]) == nil)
print("N64 bridge snapshot tests passed")
