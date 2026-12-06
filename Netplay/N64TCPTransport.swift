// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Network

// One fixed-size packet per receive. The caller must serialize reads and
// writes and supply an already authenticated session/slot before gameplay.
// This prototype is deliberately not exposed through the Delta interface.
enum N64TCPTransport {
    enum TransportError: Error {
        case invalidPacket
        case disconnected
    }

    static func parameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        return NWParameters(tls: nil, tcp: tcp)
    }

    static func send(_ packet: [UInt8], on connection: NWConnection,
                     completion: @escaping @Sendable (Error?) -> Void) {
        guard packet.count == N64InputPacket.size else {
            completion(TransportError.invalidPacket)
            return
        }
        connection.send(content: Data(packet), completion: .contentProcessed { error in
            completion(error)
        })
    }

    static func receive(on connection: NWConnection,
                        completion: @escaping @Sendable (Result<[UInt8], Error>) -> Void) {
        connection.receive(minimumIncompleteLength: N64InputPacket.size,
                           maximumLength: N64InputPacket.size) { data, _, _, error in
            if let error {
                completion(.failure(error))
            } else if let data, data.count == N64InputPacket.size {
                completion(.success(Array(data)))
            } else {
                completion(.failure(TransportError.disconnected))
            }
        }
    }
}
