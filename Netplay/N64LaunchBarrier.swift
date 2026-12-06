// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import CryptoKit

// Private room invites are high-entropy shared secrets, never Bonjour metadata.
// Share using a private channel. This is not a six-digit PIN.
enum N64RoomInvite {
    static func encode(_ secret: SymmetricKey) -> String? {
        guard secret.bitCount == 256 else { return nil }
        return secret.withUnsafeBytes { Data($0).base64EncodedString() }
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decode(_ invite: String) -> SymmetricKey? {
        let token = invite.trimmingCharacters(in: .whitespacesAndNewlines)
        guard token.utf8.count == 43,
              token.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) ||
                                      (48...57).contains($0) || $0 == 45 || $0 == 95 }),
              let bytes = Data(base64Encoded: token.replacingOccurrences(of: "-", with: "+")
                  .replacingOccurrences(of: "_", with: "/") + "="),
              bytes.count == 32 else { return nil }
        let key = SymmetricKey(data: bytes)
        guard encode(key) == token else { return nil }
        return key
    }
}

// One-shot encrypted launch barrier after both peers are locally prepared.
// Caller owns lobby readiness; call only once per authenticated connection.
// The same transport (including record counters) must enter gameplay afterward.
enum N64LaunchBarrier {
    enum Failure: Error { case invalidMessage }

    private static let kind: UInt8 = 3
    // Allow the other player time to confirm and prepare their emulator.
    private static let readinessTimeout: TimeInterval = 60
    private static let proposal: [UInt8] = [0x44,0x4E,0x53,1,1]
    private static let acknowledgement: [UInt8] = [0x44,0x4E,0x53,1,2]
    private static let commit: [UInt8] = [0x44,0x4E,0x53,1,3]

    static func host(transport: N64SecureTransport, completion: @escaping @Sendable (Error?) -> Void) {
        transport.send(proposal, kind: kind) { error in
            if let error { transport.close(); completion(error); return }
            transport.receive(kind: kind, length: acknowledgement.count, timeout: readinessTimeout) { result in
                switch result {
                case .failure(let error): transport.close(); completion(error)
                case .success(let bytes):
                    guard bytes == acknowledgement else {
                        transport.close(); completion(Failure.invalidMessage); return
                    }
                    transport.send(commit, kind: kind) { error in
                        if error != nil { transport.close() }
                        completion(error)
                    }
                }
            }
        }
    }

    static func guest(transport: N64SecureTransport, completion: @escaping @Sendable (Error?) -> Void) {
        transport.receive(kind: kind, length: proposal.count, timeout: readinessTimeout) { result in
            switch result {
            case .failure(let error): transport.close(); completion(error)
            case .success(let bytes):
                guard bytes == proposal else {
                    transport.close(); completion(Failure.invalidMessage); return
                }
                transport.send(acknowledgement, kind: kind) { error in
                    if let error { transport.close(); completion(error); return }
                    transport.receive(kind: kind, length: commit.count) { result in
                        switch result {
                        case .failure(let error): transport.close(); completion(error)
                        case .success(let bytes):
                            guard bytes == commit else {
                                transport.close(); completion(Failure.invalidMessage); return
                            }
                            completion(nil)
                        }
                    }
                }
            }
        }
    }
}
