// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Network
import CryptoKit

// Single-use LAN room connection owner. Successful completion transfers the
// encrypted transport to the caller; cancellation before handoff closes it.
final class N64RoomConnection: @unchecked Sendable {
    struct Connected: Sendable {
        let peer: N64HandshakeChannel.Peer
        let transport: N64SecureTransport
    }
    enum Failure: Error { case cancelled, invalidRoom, incompatibleRoom, timeout }
    typealias Completion = @Sendable (Result<Connected, Error>) -> Void
    private let queue = DispatchQueue(label: "DeltaNetplay.room-connection")
    private var listener: NWListener?
    private var connection: NWConnection?
    private var completion: Completion?
    private var started = false
    private var finished = false

    func host(roomName: String, digest: Data, secret: SymmetricKey,
              completion: @escaping Completion) {
        do {
            let listener = try N64LANDiscovery.makeHost(roomName: roomName)
            host(listener: listener, digest: digest, secret: secret, onListening: { _ in }, completion: completion)
        } catch { completion(.failure(error)) }
    }

    // Listener injection is for loopback testing. No UI or emulator is started.
    func host(listener: NWListener, digest: Data, secret: SymmetricKey,
              onListening: @escaping @Sendable (NWEndpoint.Port) -> Void,
              completion: @escaping Completion) {
        queue.async { [self] in
            guard begin(completion) else { listener.cancel(); return }
            self.listener = listener
            let session = UInt64.random(in: 1...UInt64.max)
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    if let port = listener.port { onListening(port) }
                case .failed(let error): self.finish(.failure(error))
                case .cancelled:
                    if self.connection == nil { self.finish(.failure(Failure.cancelled)) }
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                guard let self, !self.finished, self.connection == nil else { connection.cancel(); return }
                self.connection = connection
                // Stop advertising after one candidate joins. Authentication failure
                // closes this room; the host can explicitly create a new one.
                self.stopListener()
                N64HandshakeChannel.host(connection: connection, session: session, playerCount: 2,
                    slot: 1, digest: digest, secret: secret) { [weak self] result in
                    guard let self else { connection.cancel(); return }
                    self.queue.async { self.completeHandshake(result, connection: connection, side: .host) }
                }
            }
            listener.start(queue: queue)
        }
    }

    func join(endpoint: NWEndpoint, digest: Data, secret: SymmetricKey,
              completion: @escaping Completion) {
        guard let connection = N64LANDiscovery.makeConnection(to: endpoint) else {
            completion(.failure(Failure.invalidRoom)); return
        }
        join(connection: connection, digest: digest, secret: secret, completion: completion)
    }

    func join(connection: NWConnection, digest: Data, secret: SymmetricKey,
              completion: @escaping Completion) {
        queue.async { [self] in
            guard begin(completion) else { connection.cancel(); return }
            self.connection = connection
            N64HandshakeChannel.guest(connection: connection, digest: digest, secret: secret) { [weak self] result in
                guard let self else { connection.cancel(); return }
                self.queue.async { self.completeHandshake(result, connection: connection, side: .guest) }
            }
        }
    }

    func cancel() { queue.async { [self] in finish(.failure(Failure.cancelled)) } }

    private func begin(_ callback: @escaping Completion) -> Bool {
        guard !started, !finished else { callback(.failure(Failure.cancelled)); return false }
        started = true
        completion = callback
        queue.asyncAfter(deadline: .now() + 120) { [weak self] in
            self?.finish(.failure(Failure.timeout))
        }
        return true
    }

    private func completeHandshake(_ result: Result<N64HandshakeChannel.Peer, Error>,
                                   connection: NWConnection, side: N64SecureTransport.Side) {
        guard !finished else { connection.cancel(); return }
        switch result {
        case .failure(let error): finish(.failure(error))
        case .success(let peer):
            guard peer.playerCount == 2, peer.guestSlot == 1 else {
                finish(.failure(Failure.incompatibleRoom)); return
            }
            let transport = N64SecureTransport(connection: connection, peer: peer, side: side)
            finish(.success(.init(peer: peer, transport: transport)))
        }
    }

    private func stopListener() {
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
    }

    private func finish(_ result: Result<Connected, Error>) {
        guard !finished else { return }
        finished = true
        stopListener()
        if case .failure = result { connection?.cancel() }
        connection = nil
        let callback = completion
        completion = nil
        callback?(result)
    }
}
