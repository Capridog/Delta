// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import CryptoKit

// Strict compatibility identity for the first LAN release. ROMs remain local.
// Include deterministic settings and initial-state digest supplied by the caller;
// never assume identical ROMs imply identical save memory or emulator state.
enum N64Compatibility {
    enum Failure: Error { case invalidROM, invalidIdentity }
    static let maxROMSize = 64 * 1024 * 1024

    static func romDigest(at url: URL) throws -> Data {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let size = (attributes[.size] as? NSNumber)?.intValue,
              size >= 4096, size <= maxROMSize, size % 4 == 0 else { throw Failure.invalidROM }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let magic = Array(try file.read(upToCount: 4) ?? Data())
        guard [[0x80,0x37,0x12,0x40],[0x37,0x80,0x40,0x12],[0x40,0x12,0x37,0x80]].contains(magic)
        else { throw Failure.invalidROM }
        try file.seek(toOffset: 0)
        var hash = SHA256()
        var total = 0
        while total < size {
            let length = min(65536, size - total)
            // Local regular files can return a partial read; assemble exactly one block.
            var block = Data()
            while block.count < length {
                guard let part = try file.read(upToCount: length - block.count), !part.isEmpty
                else { throw Failure.invalidROM }
                block.append(part)
            }
            if magic[0] != 0x80 {
                var bytes = Array(block)
                for i in stride(from: 0, to: bytes.count, by: 4) {
                    if magic[0] == 0x37 {
                        bytes.swapAt(i, i + 1); bytes.swapAt(i + 2, i + 3)
                    } else {
                        bytes.swapAt(i, i + 3); bytes.swapAt(i + 1, i + 2)
                    }
                }
                block = Data(bytes)
            }
            hash.update(data: block)
            total += length
        }
        guard (try file.read(upToCount: 1) ?? Data()).isEmpty else { throw Failure.invalidROM }
        return Data(hash.finalize())
    }

    static func identity(rom: Data, build: String, deterministicSettings: Data,
                         initialState: Data) throws -> Data {
        let buildBytes = Data(build.utf8)
        guard rom.count == 32, initialState.count == 32,
              !buildBytes.isEmpty, buildBytes.count <= 1024,
              !deterministicSettings.isEmpty, deterministicSettings.count <= 4096
        else { throw Failure.invalidIdentity }
        var hash = SHA256()
        hash.update(data: Data("DeltaNetplay/N64/compatibility/v1".utf8))
        for part in [rom, buildBytes, deterministicSettings, initialState] {
            var length = UInt32(part.count).bigEndian
            withUnsafeBytes(of: &length) { hash.update(data: Data($0)) }
            hash.update(data: part)
        }
        return Data(hash.finalize())
    }
}
