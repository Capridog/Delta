// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Network
import CryptoKit

// One-shot exchange on a new, unstarted connection. Owns its serial queue.
// The successful caller receives the still-open connection and must install
// its own lifecycle handler and use the derived directional keys for protected records.
final class N64HandshakeChannel: @unchecked Sendable {
    struct Peer: Sendable {
        let session: UInt64
        let guestSlot: UInt8
        let playerCount: UInt8
        let trafficKeys: N64RoomHandshake.TrafficKeys
    }
    enum Failure: Error { case authentication, disconnected, timeout }
    typealias Completion = @Sendable (Result<Peer, Error>) -> Void
    private enum Role {
        case host(N64HandshakeExchange.Host, UInt64, UInt8, UInt8)
        case guest(Data, SymmetricKey)
    }

    private let connection: NWConnection
    private let queue = DispatchQueue(label: "DeltaNetplay.handshake")
    private let role: Role
    private var completion: Completion?
    private var exchangeStarted = false

    private init(connection: NWConnection, role: Role, completion: @escaping Completion) {
        self.connection = connection
        self.role = role
        self.completion = completion
    }

    static func host(connection: NWConnection, session: UInt64, playerCount: UInt8,
                     slot: UInt8, digest: Data, secret: SymmetricKey,
                     completion: @escaping Completion) {
        guard let host = N64HandshakeExchange.Host(session: session, playerCount: playerCount,
            slot: slot, digest: digest, secret: secret) else {
            connection.cancel()
            completion(.failure(Failure.authentication))
            return
        }
        N64HandshakeChannel(connection: connection, role: .host(host, session, slot, playerCount),
            completion: completion).start()
    }

    static func guest(connection: NWConnection, digest: Data, secret: SymmetricKey,
                      completion: @escaping Completion) {
        N64HandshakeChannel(connection: connection, role: .guest(digest, secret),
            completion: completion).start()
    }

    private func start() {
        connection.stateUpdateHandler = { [self] state in
            switch state {
            case .ready:
                guard !exchangeStarted, completion != nil else { return }
                exchangeStarted = true
                beginExchange()
            case .failed(let error): finish(.failure(error))
            case .cancelled: finish(.failure(Failure.disconnected))
            default: break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 10) { [weak self] in
            self?.finish(.failure(Failure.timeout))
        }
    }

    private func finish(_ result: Result<Peer, Error>) {
        guard let callback = completion else { return }
        completion = nil
        connection.stateUpdateHandler = nil
        if case .failure = result { connection.cancel() }
        callback(result)
    }

    private func send(_ data: Data, then: @escaping @Sendable () -> Void) {
        guard completion != nil else { return }
        connection.send(content: data, completion: .contentProcessed { [self] error in
            guard completion != nil else { return }
            if let error { finish(.failure(error)) } else { then() }
        })
    }

    private func receive(_ length: Int, then: @escaping @Sendable (Data) -> Void) {
        guard completion != nil else { return }
        connection.receive(minimumIncompleteLength: length, maximumLength: length) { [self] data, _, _, error in
            guard completion != nil else { return }
            if let error { finish(.failure(error)) }
            else if let data, data.count == length { then(data) }
            else { finish(.failure(Failure.disconnected)) }
        }
    }

    private func beginExchange() {
        switch role {
        case .host(let host, let session, let slot, let count):
            send(host.hello) { [self] in
                receive(N64HandshakeExchange.responseSize) { [self] response in
                    guard case .host(var current, _, _, _) = role, let proof = current.accept(response),
                          let keys = current.trafficKeys
                    else { finish(.failure(Failure.authentication)); return }
                    send(proof) { [self] in finish(.success(.init(session: session, guestSlot: slot, playerCount: count, trafficKeys: keys))) }
                }
            }
        case .guest:
            receive(N64HandshakeExchange.helloSize) { [self] hello in
                guard case .guest(let digest, let secret) = role,
                      let guest = N64HandshakeExchange.Guest(hello: hello, expectedDigest: digest, secret: secret)
                else { finish(.failure(Failure.authentication)); return }
                // Guest state is immutable here and copied only for its final verification.
                let pending = GuestVerification(guest)
                send(guest.response) { [self] in
                    receive(N64HandshakeExchange.finishSize) { [self] proof in
                        var current = pending.guest
                        guard current.verifyFinish(proof), let keys = current.trafficKeys else { finish(.failure(Failure.authentication)); return }
                        finish(.success(.init(session: current.session, guestSlot: current.assignedSlot, playerCount: current.playerCount, trafficKeys: keys)))
                    }
                }
            }
        }
    }

    // Immutable handshake state captured by callbacks on the single owner queue.
    private final class GuestVerification: @unchecked Sendable {
        let guest: N64HandshakeExchange.Guest
        init(_ guest: N64HandshakeExchange.Guest) { self.guest = guest }
    }
}
