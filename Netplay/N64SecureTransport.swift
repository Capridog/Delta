// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Network

// Construct once per successful handshake. Owns all record counters and socket
// operations. The connection must not be used by other transports after handoff.
final class N64SecureTransport: @unchecked Sendable {
    enum Side { case host, guest }
    enum Failure: Error { case closed, busy, invalidRecord, timeout, disconnected }
    private let queue = DispatchQueue(label: "DeltaNetplay.protected-transport")
    private let connection: NWConnection
    private let outbound: N64ProtectedRecords
    private let inbound: N64ProtectedRecords
    private var closed = false
    private var write: (@Sendable (Error?) -> Void)?
    private var read: (@Sendable (Result<[UInt8], Error>) -> Void)?
    private var writeID: UInt64 = 0
    private var readID: UInt64 = 0

    init(connection: NWConnection, peer: N64HandshakeChannel.Peer, side: Side) {
        self.connection = connection
        let keys = peer.trafficKeys
        outbound = N64ProtectedRecords(key: side == .host ? keys.hostToGuest : keys.guestToHost, sending: true)
        inbound = N64ProtectedRecords(key: side == .host ? keys.guestToHost : keys.hostToGuest, sending: false)
    }

    func send(_ bytes: [UInt8], kind: UInt8, completion: @escaping @Sendable (Error?) -> Void) {
        queue.async { [self] in
            guard !closed else { completion(Failure.closed); return }
            guard write == nil else { completion(Failure.busy); return }
            guard let record = outbound.seal(Data(bytes), kind: kind) else {
                fail(Failure.invalidRecord)
                completion(Failure.invalidRecord)
                return
            }
            writeID += 1
            let id = writeID
            write = completion
            connection.send(content: record, completion: .contentProcessed { [self] error in
                queue.async { [self] in
                    guard !closed, writeID == id, let callback = write else { return }
                    if let error { fail(error); return }
                    write = nil
                    callback(nil)
                }
            })
            queue.asyncAfter(deadline: .now() + 5) { [weak self] in
                guard let self, self.writeID == id, self.write != nil else { return }
                self.fail(Failure.timeout)
            }
        }
    }

    func receive(kind: UInt8, length: Int, timeout: TimeInterval = 5, completion: @escaping @Sendable (Result<[UInt8], Error>) -> Void) {
        queue.async { [self] in
            guard !closed else { completion(.failure(Failure.closed)); return }
            guard read == nil else { completion(.failure(Failure.busy)); return }
            guard (1...N64ProtectedRecords.maxPayload).contains(length),
                  timeout.isFinite, (1...60).contains(timeout) else {
                fail(Failure.invalidRecord)
                completion(.failure(Failure.invalidRecord))
                return
            }
            readID += 1
            let id = readID
            read = completion
            let size = length + N64ProtectedRecords.overhead
            connection.receive(minimumIncompleteLength: size, maximumLength: size) { [self] data, _, _, error in
                queue.async { [self] in
                    guard !closed, readID == id, let callback = read else { return }
                    if let error { fail(error); return }
                    guard let data, data.count == size else { fail(Failure.disconnected); return }
                    guard let plaintext = inbound.open(data, kind: kind, length: length) else {
                        fail(Failure.invalidRecord); return
                    }
                    read = nil
                    callback(.success(Array(plaintext)))
                }
            }
            queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self, self.readID == id, self.read != nil else { return }
                self.fail(Failure.timeout)
            }
        }
    }

    func close() { queue.async { [self] in fail(Failure.closed) } }

    // Called exclusively on queue. Complete pending callbacks exactly once.
    private func fail(_ error: Error) {
        guard !closed else { return }
        closed = true
        let onWrite = write
        let onRead = read
        write = nil
        read = nil
        connection.cancel()
        onWrite?(error)
        onRead?(.failure(error))
    }
}
