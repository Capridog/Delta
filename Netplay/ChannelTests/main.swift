// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Network
import CryptoKit
import Dispatch

let queue = DispatchQueue(label: "netplay.handshake.loopback")
let secret = N64RoomHandshake.makeRoomSecret()
let digest = Data(SHA256.hash(data: Data("fixture".utf8)))
let done = DispatchSemaphore(value: 0)
let parameters = N64TCPTransport.parameters()
parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
let listener = try NWListener(using: parameters)
listener.newConnectionHandler = { connection in
    N64HandshakeChannel.host(connection: connection, session: 55, playerCount: 2, slot: 1,
        digest: digest, secret: secret) { result in
        guard case .success(let peer) = result else { fatalError("Host exchange failed: \(result)") }
        precondition(peer.session == 55 && peer.guestSlot == 1)
        // Keep the connection alive until the guest receives the final proof.
        queue.asyncAfter(deadline: .now() + 1) { connection.cancel() }
        done.signal()
    }
}
listener.stateUpdateHandler = { state in
    if case .ready = state {
        let client = NWConnection(host: "127.0.0.1", port: listener.port!, using: N64TCPTransport.parameters())
        N64HandshakeChannel.guest(connection: client, digest: digest, secret: secret) { result in
            guard case .success(let peer) = result else { fatalError("Guest exchange failed: \(result)") }
            precondition(peer.session == 55 && peer.guestSlot == 1)
            client.cancel()
            done.signal()
        }
    } else if case .failed(let error) = state { fatalError("Listener failed: \(error)") }
}
listener.start(queue: queue)
precondition(done.wait(timeout: .now() + 15) == .success)
precondition(done.wait(timeout: .now() + 15) == .success)
listener.cancel()
print("Mutual room authentication succeeded across real TCP sockets")
