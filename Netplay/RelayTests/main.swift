// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Network
import CryptoKit
import Dispatch

let session: UInt64 = 55
let local = N64FrameInput(frame: 0, player: 0, buttons: 0x80, stickX: -45, stickY: 64)
let remote = N64FrameInput(frame: 0, player: 1, buttons: 0x40, stickX: 30, stickY: -50)
let expected = [local, remote]
let batch = N64FrameBatch.encode(session: session, inputs: expected)!
precondition(N64FrameBatch.decode(batch, session: session, frame: 0, playerCount: 2) == expected)
precondition(N64FrameBatch.decode(batch, session: session, frame: 1, playerCount: 2) == nil)
precondition(N64FrameBatch.decode(batch, session: 56, frame: 0, playerCount: 2) == nil)
precondition(N64FrameBatch.decode(batch, session: session, frame: 0, playerCount: 3) == nil)
precondition(N64FrameBatch.encode(session: session, inputs: [remote, local]) == nil)
for count in 0..<batch.count {
    precondition(N64FrameBatch.decode(Array(batch.prefix(count)), session: session, frame: 0, playerCount: 2) == nil)
}
var reject = N64GuestFrameDriver(session: session, playerCount: 2, slot: 1)!
precondition(reject.submit(buttons: 1, stickX: 0, stickY: 0) != nil)
precondition(!reject.accept(batch) { _ in fatalError("Altered guest input must never execute") })
precondition(reject.stopped)

let queue = DispatchQueue(label: "netplay.session.loopback")
let secret = N64RoomHandshake.makeRoomSecret()
let digest = Data(SHA256.hash(data: Data("fixture".utf8)))
let done = DispatchSemaphore(value: 0)
let params = N64TCPTransport.parameters()
params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
let listener = try NWListener(using: params)

listener.newConnectionHandler = { connection in
    N64HandshakeChannel.host(connection: connection, session: session, playerCount: 2, slot: 1,
        digest: digest, secret: secret) { result in
        guard case .success(let peer) = result else { fatalError("Host authentication failed: \(result)") }
        precondition(peer.guestSlot == 1)
        let transport = N64SecureTransport(connection: connection, peer: peer, side: .host)
        transport.receive(kind: 1, length: N64InputPacket.size) { received in
            guard case .success(let bytes) = received else { fatalError("Input receive failed: \(received)") }
            var lobby = N64Lobby(hostID: 10, capacity: 2)!
            precondition(lobby.admitAuthenticatedPeer(id: 20, slot: peer.guestSlot))
            precondition(lobby.setReady(id: 10, value: true))
            precondition(lobby.setReady(id: 20, value: true))
            precondition(lobby.start(requestedBy: 10))
            var driver = N64SessionDriver(session: peer.session, lobby: lobby)!
            precondition(driver.receive(N64InputPacket.encode(session: session, input: local)!, from: 10) == .submitted(.accepted))
            precondition(driver.tick { _ in fatalError("Missing remote input") } == .waiting)
            precondition(driver.receive(bytes, from: 20) == .submitted(.accepted))
            var outbound: [UInt8]?
            precondition(driver.tick { inputs in
                precondition(inputs == expected)
                precondition(N64BridgeSnapshot.encode(inputs) == [0,128,211,64,0,64,30,206])
                outbound = N64FrameBatch.encode(session: session, inputs: inputs)
                return outbound != nil
            } == .advanced(0))
            transport.send(outbound!, kind: 2) { error in
                precondition(error == nil)
                queue.asyncAfter(deadline: .now() + 1) { transport.close() }
                done.signal()
            }
        }
    }
}

listener.stateUpdateHandler = { state in
    if case .ready = state {
        let client = NWConnection(host: "127.0.0.1", port: listener.port!, using: N64TCPTransport.parameters())
        N64HandshakeChannel.guest(connection: client, digest: digest, secret: secret) { result in
            guard case .success(let peer) = result else { fatalError("Guest authentication failed: \(result)") }
            var driver = N64GuestFrameDriver(session: peer.session, playerCount: 2, slot: peer.guestSlot)!
            let packet = driver.submit(buttons: remote.buttons, stickX: remote.stickX, stickY: remote.stickY)!
            let box = GuestBox(driver)
            let transport = N64SecureTransport(connection: client, peer: peer, side: .guest)
            transport.send(packet, kind: 1) { error in
                precondition(error == nil)
                transport.receive(kind: 2, length: N64FrameBatch.size(playerCount: 2)!) { received in
                    guard case .success(let bytes) = received else { fatalError("Batch receive failed: \(received)") }
                    precondition(box.driver.accept(bytes) { inputs in
                        precondition(inputs == expected)
                        return N64BridgeSnapshot.encode(inputs) == [0,128,211,64,0,64,30,206]
                    })
                    precondition(box.driver.nextFrame == 1)
                    transport.close()
                    done.signal()
                }
            }
        }
    } else if case .failed(let error) = state { fatalError("Listener failed: \(error)") }
}
// Only accessed on the guest connection's serial callback queue.
final class GuestBox: @unchecked Sendable {
    var driver: N64GuestFrameDriver
    init(_ driver: N64GuestFrameDriver) { self.driver = driver }
}
listener.start(queue: queue)
precondition(done.wait(timeout: .now() + 15) == .success)
precondition(done.wait(timeout: .now() + 15) == .success)
listener.cancel()
print("Encrypted two-peer frame relay passed: same ordered native input snapshot at host and guest (simulated execution)")
