// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Network
import Dispatch

let queue = DispatchQueue(label: "netplay.loopback.test")
let finished = DispatchSemaphore(value: 0)
let session: UInt64 = 42
let original = N64FrameInput(frame: 0, player: 1, buttons: 0xABCD, stickX: -45, stickY: 64)
let second = N64FrameInput(frame: 1, player: 1, buttons: 0x1234, stickX: 0, stickY: -64)
let packet = N64InputPacket.encode(session: session, input: original)!
let packet2 = N64InputPacket.encode(session: session, input: second)!
let parameters = N64TCPTransport.parameters()
parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
let listener = try NWListener(using: parameters)

listener.newConnectionHandler = { connection in
    connection.start(queue: queue)
    N64TCPTransport.receive(on: connection) { result in
        guard case .success(let bytes) = result else { fatalError("First packet receive failed: \(result)") }
        precondition(N64InputPacket.decode(bytes, expectedSession: session, expectedPlayer: 1) == original)
        N64TCPTransport.receive(on: connection) { result in
            guard case .success(let bytes) = result else { fatalError("Second packet receive failed: \(result)") }
            precondition(N64InputPacket.decode(bytes, expectedSession: session, expectedPlayer: 1) == second)
            N64TCPTransport.send(bytes, on: connection) { error in
                precondition(error == nil)
            }
        }
    }
}

listener.stateUpdateHandler = { state in
    switch state {
    case .ready:
        guard let port = listener.port else { fatalError("No port") }
        let client = NWConnection(host: "127.0.0.1", port: port, using: N64TCPTransport.parameters())
        client.stateUpdateHandler = { state in
            switch state {
            case .ready:
                // Deliberately split one packet and coalesce its remainder with the next.
                client.send(content: Data(packet.prefix(5)), completion: .contentProcessed { error in
                    precondition(error == nil)
                    client.send(content: Data(Array(packet.dropFirst(5)) + packet2),
                                completion: .contentProcessed { error in precondition(error == nil) })
                })
                N64TCPTransport.receive(on: client) { result in
                    guard case .success(let bytes) = result else { fatalError("Echo failed: \(result)") }
                    precondition(bytes == packet2)
                    client.cancel()
                    finished.signal()
                }
            case .failed(let error): fatalError("Client failed: \(error)")
            default: break
            }
        }
        client.start(queue: queue)
    case .failed(let error): fatalError("Listener failed: \(error)")
    default: break
    }
}
listener.start(queue: queue)
precondition(finished.wait(timeout: .now() + 15) == .success, "Loopback timed out")
listener.cancel()
print("TCP loopback passed: fragmented and coalesced packets, bidirectional transfer")
