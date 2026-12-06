// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Network
import CryptoKit

final class SessionBox: @unchecked Sendable {
    private let lock = NSLock()
    private var sessions: [N64TwoPlayerSession] = []
    func add(_ session: N64TwoPlayerSession) {
        lock.lock()
        sessions.append(session)
        lock.unlock()
    }
    func all() -> [N64TwoPlayerSession] {
        lock.lock()
        defer { lock.unlock() }
        return sessions
    }
}
let hosts = SessionBox()
let guests = SessionBox()
let ready = DispatchSemaphore(value: 0)
let queue = DispatchQueue(label: "netplay.continuous-test")
let secret = N64RoomHandshake.makeRoomSecret()
let invite = N64RoomInvite.encode(secret)!
precondition(invite.count == 43)
let importedSecret = N64RoomInvite.decode(invite)!
precondition(N64RoomInvite.encode(importedSecret) == invite)
precondition(N64RoomInvite.decode("123456") == nil)
precondition(N64RoomInvite.decode(invite + "=") == nil)
let digest = Data(SHA256.hash(data: Data("continuous fixture".utf8)))
let parameters = N64TCPTransport.parameters()
parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
let listener = try NWListener(using: parameters)
listener.newConnectionHandler = { connection in
    N64HandshakeChannel.host(connection: connection, session: 15, playerCount: 2, slot: 1, digest: digest, secret: secret) { result in
        guard case .success(let peer) = result else { fatalError("host handshake: \(result)") }
        let transport = N64SecureTransport(connection: connection, peer: peer, side: .host)
        let session = N64TwoPlayerSession(side: .host, peer: peer, transport: transport,
            sample: { .init(buttons: 128, x: -45, y: 64) },
            onEnd: { print("host ended: \($0)") })!
        N64LaunchBarrier.host(transport: transport) { error in
            precondition(error == nil)
            hosts.add(session)
            ready.signal()
        }
    }
}
listener.stateUpdateHandler = { state in
    if case .ready = state {
        let connection = NWConnection(host: "127.0.0.1", port: listener.port!, using: N64TCPTransport.parameters())
        N64HandshakeChannel.guest(connection: connection, digest: digest, secret: importedSecret) { result in
            guard case .success(let peer) = result else { fatalError("guest handshake: \(result)") }
            let transport = N64SecureTransport(connection: connection, peer: peer, side: .guest)
            let session = N64TwoPlayerSession(side: .guest, peer: peer, transport: transport,
                sample: { .init(buttons: 64, x: 30, y: -50) },
                onEnd: { print("guest ended: \($0)") })!
            N64LaunchBarrier.guest(transport: transport) { error in
                precondition(error == nil)
                guests.add(session)
                ready.signal()
            }
        }
    } else if case .failed(let error) = state { fatalError("listener: \(error)") }
}
listener.start(queue: queue)
precondition(ready.wait(timeout: .now() + 15) == .success)
precondition(ready.wait(timeout: .now() + 15) == .success)
let host = hosts.all()[0]
let guest = guests.all()[0]
host.start()
guest.start()
let expected = Data([0,128,211,64,0,64,30,206])
var hostCount: UInt64 = 0
var guestCount: UInt64 = 0
let deadline = Date().addingTimeInterval(15)
while hostCount < 120 || guestCount < 120 {
    precondition(Date() < deadline, "session stalled")
    if hostCount < 120 {
        switch host.mailbox.poll() {
        case .waiting: break
        case .frame(let number, let data):
            precondition(number == hostCount && data == expected)
            hostCount += 1
        case .stopped: fatalError("host mailbox stopped")
        }
    }
    if guestCount < 120 {
        switch guest.mailbox.poll() {
        case .waiting: break
        case .frame(let number, let data):
            precondition(number == guestCount && data == expected)
            guestCount += 1
        case .stopped: fatalError("guest mailbox stopped")
        }
    }
    // Simulate a consumer slower than the producer and varying frame intervals.
    Thread.sleep(forTimeInterval: 0.004)
}
host.stop()
guest.stop()
listener.cancel()
let shutdown = Date().addingTimeInterval(2)
while !host.mailbox.isStopped || !guest.mailbox.isStopped {
    precondition(Date() < shutdown, "shutdown stalled")
    Thread.sleep(forTimeInterval: 0.005)
}
print("Continuous encrypted session passed: 120 matching frames on both mailboxes, backpressure, shutdown")
