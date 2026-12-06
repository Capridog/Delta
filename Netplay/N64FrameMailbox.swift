// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

// Network producers enqueue complete frames, the emulation scheduler consumes
// them. No socket operation, callback or wait occurs while the lock is held.
final class N64FrameMailbox: @unchecked Sendable {
    enum Offer: Equatable { case accepted, invalid, full, stopped }
    enum Poll: Equatable { case waiting, frame(UInt64, Data), stopped }
    private let lock = NSLock()
    private let capacity: Int
    private let playerCount: Int
    private var queue: [(UInt64, Data)] = []
    private var nextOffer: UInt64 = 0
    private var stopped = false

    init?(playerCount: Int, capacity: Int = 8) {
        guard (2...4).contains(playerCount), (1...32).contains(capacity) else { return nil }
        self.playerCount = playerCount
        self.capacity = capacity
    }

    func offer(_ inputs: [N64FrameInput]) -> Offer {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { return .stopped }
        guard inputs.count == playerCount, nextOffer < UInt64.max,
              inputs.first?.frame == nextOffer,
              let snapshot = N64BridgeSnapshot.encode(inputs) else { return .invalid }
        guard queue.count < capacity else { return .full }
        queue.append((nextOffer, Data(snapshot)))
        nextOffer += 1
        return .accepted
    }

    // One producer owns each mailbox. This status is advisory; offer still validates.
    var canOffer: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !stopped && queue.count < capacity
    }

    var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    func poll() -> Poll {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { return .stopped }
        guard !queue.isEmpty else { return .waiting }
        let (number, data) = queue.removeFirst()
        return .frame(number, data)
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        stopped = true
        queue.removeAll()
    }
}
