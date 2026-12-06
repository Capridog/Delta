// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import CryptoKit
let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: root) }
var canonical = (0..<65540).map { UInt8(truncatingIfNeeded: $0) }
canonical.replaceSubrange(0..<4, with: [0x80,0x37,0x12,0x40])
var swapped = canonical
var little = canonical
for i in stride(from: 0, to: canonical.count, by: 4) {
    swapped.swapAt(i, i+1); swapped.swapAt(i+2, i+3)
    little.swapAt(i, i+3); little.swapAt(i+1, i+2)
}
let expected = Data(SHA256.hash(data: Data(canonical)))
for (i, bytes) in [canonical, swapped, little].enumerated() {
    let url = root.appendingPathComponent("rom-\(i)")
    try Data(bytes).write(to: url)
    let actual = try N64Compatibility.romDigest(at: url)
    precondition(actual == expected)
}
let bad = root.appendingPathComponent("bad")
try Data(repeating: 0, count: 4096).write(to: bad)
do { _ = try N64Compatibility.romDigest(at: bad); fatalError("invalid magic accepted") }
catch N64Compatibility.Failure.invalidROM {}
let state = Data(SHA256.hash(data: Data("initial-state fixture".utf8)))
let settings = Data("fixed settings".utf8)
let a = try N64Compatibility.identity(rom: expected, build: "build-A", deterministicSettings: settings, initialState: state)
let b = try N64Compatibility.identity(rom: expected, build: "build-B", deterministicSettings: settings, initialState: state)
let c = try N64Compatibility.identity(rom: expected, build: "build-A", deterministicSettings: Data("other".utf8), initialState: state)
let d = try N64Compatibility.identity(rom: expected, build: "build-A", deterministicSettings: settings, initialState: expected)
precondition(a.count == 32 && a != b && a != c && a != d)
print("Compatibility checks passed: canonical ROM byte orders, invalid ROM rejection, build/settings/initial-state binding")
