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
// Vary all input fields on every frame. Independent counters detect
// accidental resampling, dropped frames and controller-slot swaps.
final class InputSequence: @unchecked Sendable {
    private let lock = NSLock()
    private var next: UInt64 = 0
    private var sampledAt: [UInt64: UInt64] = [:]
    private let slot: UInt8
    init(slot: UInt8) { self.slot = slot }

    static func controls(frame: UInt64, slot: UInt8) -> N64TwoPlayerSession.Controls {
        let offset = UInt64(slot) * 17
        return .init(buttons: UInt16((frame * 37 + offset * 29) & 0x3FFF),
                     x: Int8(Int((frame * 7 + offset) % 161) - 80),
                     y: Int8(Int((frame * 11 + offset * 3) % 161) - 80))
    }

    func sample() -> N64TwoPlayerSession.Controls {
        lock.lock()
        defer { lock.unlock() }
        let controls = Self.controls(frame: next, slot: slot)
        sampledAt[next] = DispatchTime.now().uptimeNanoseconds
        next += 1
        return controls
    }

    func consumedLatencyMilliseconds(frame: UInt64) -> Double {
        let now = DispatchTime.now().uptimeNanoseconds
        lock.lock()
        defer { lock.unlock() }
        guard let sampled = sampledAt.removeValue(forKey: frame), now >= sampled else {
            fatalError("Missing or invalid sample timestamp")
        }
        return Double(now - sampled) / 1_000_000
    }

    static func expected(frame: UInt64) -> Data {
        var bytes: [UInt8] = []
        for slot: UInt8 in [0, 1] {
            let c = controls(frame: frame, slot: slot)
            bytes += [UInt8(c.buttons >> 8), UInt8(c.buttons & 0xFF),
                      UInt8(bitPattern: c.x), UInt8(bitPattern: c.y)]
        }
        return Data(bytes)
    }
}

final class SessionErrors: @unchecked Sendable {
    private let lock = NSLock()
    private var consumerStalls = 0

    func record(_ error: Error) {
        lock.lock()
        defer { lock.unlock() }
        if case .consumerStalled? = error as? N64TwoPlayerSession.Failure {
            consumerStalls += 1
        }
    }

    var sawConsumerStall: Bool {
        lock.lock()
        defer { lock.unlock() }
        return consumerStalls > 0
    }
}

func printLatency(_ label: String, _ samples: [Double]) {
    precondition(!samples.isEmpty)
    let sorted = samples.sorted()
    func percentile(_ p: Double) -> Double {
        sorted[max(0, Int(ceil(p * Double(sorted.count))) - 1)]
    }
    print(String(format: "%@ sample-to-consumer latency (ms, n=%d): p50=%.3f p95=%.3f p99=%.3f max=%.3f",
                 label, sorted.count, percentile(0.50), percentile(0.95),
                 percentile(0.99), sorted.last!))
}

func runSession(stallConsumers: Bool) throws {
    let errors = SessionErrors()
    let hostInputs = InputSequence(slot: 0)
    let guestInputs = InputSequence(slot: 1)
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
    let hostRoom = N64RoomConnection()
    let guestRoom = N64RoomConnection()
    hostRoom.host(listener: listener, digest: digest, secret: secret, onListening: { port in
        let connection = NWConnection(host: "127.0.0.1", port: port, using: N64TCPTransport.parameters())
        guestRoom.join(connection: connection, digest: digest, secret: importedSecret) { result in
            guard case .success(let connected) = result else { fatalError("guest room: \(result)") }
            let session = N64TwoPlayerSession(side: .guest, peer: connected.peer, transport: connected.transport,
                sample: { guestInputs.sample() },
                onEnd: { errors.record($0); print("guest ended: \($0)") })!
            // A human may take longer than the five-second gameplay deadline.
            queue.asyncAfter(deadline: .now() + (stallConsumers ? 0 : 6)) {
                N64LaunchBarrier.guest(transport: connected.transport) { error in
                    precondition(error == nil)
                    guests.add(session)
                    ready.signal()
                }
            }
        }
    }, completion: { result in
        guard case .success(let connected) = result else { fatalError("host room: \(result)") }
        let session = N64TwoPlayerSession(side: .host, peer: connected.peer, transport: connected.transport,
            sample: { hostInputs.sample() },
            onEnd: { errors.record($0); print("host ended: \($0)") })!
        N64LaunchBarrier.host(transport: connected.transport) { error in
            precondition(error == nil)
            hosts.add(session)
            ready.signal()
        }
    })
    precondition(ready.wait(timeout: .now() + 15) == .success)
    precondition(ready.wait(timeout: .now() + 15) == .success)
    let host = hosts.all()[0]
    let guest = guests.all()[0]
    let startedAt = DispatchTime.now().uptimeNanoseconds
    host.start()
    guest.start()
    let targetFrames: UInt64 = stallConsumers ? 10 : 600
    var hostCount: UInt64 = 0
    var guestCount: UInt64 = 0
    var hostLatency: [Double] = []
    var guestLatency: [Double] = []
    let deadline = Date().addingTimeInterval(30)
    while hostCount < targetFrames || guestCount < targetFrames {
        precondition(Date() < deadline, "session stalled")
        if hostCount < targetFrames {
            switch host.mailbox.poll() {
            case .waiting: break
            case .frame(let number, let data):
                precondition(number == hostCount && data == InputSequence.expected(frame: number), "host frame mismatch")
                hostLatency.append(hostInputs.consumedLatencyMilliseconds(frame: number))
                hostCount += 1
            case .stopped: fatalError("host mailbox stopped")
            }
        }
        if guestCount < targetFrames {
            switch guest.mailbox.poll() {
            case .waiting: break
            case .frame(let number, let data):
                precondition(number == guestCount && data == InputSequence.expected(frame: number), "guest frame mismatch")
                guestLatency.append(guestInputs.consumedLatencyMilliseconds(frame: number))
                guestCount += 1
            case .stopped: fatalError("guest mailbox stopped")
            }
        }
        // Simulate a consumer slower than the producer and varying frame intervals.
        Thread.sleep(forTimeInterval: hostCount % 7 == 0 ? 0.012 : 0.002)
    }
    let elapsed = Double(DispatchTime.now().uptimeNanoseconds - startedAt) / 1_000_000_000
    if !stallConsumers {
        precondition(hostLatency.count == Int(targetFrames) && guestLatency.count == Int(targetFrames))
        printLatency("Host", hostLatency)
        printLatency("Guest", guestLatency)
        print(String(format: "Loopback throughput: %.2f matched frames/s (%.3f s); synthetic consumers, not emulator FPS",
                     Double(targetFrames) / elapsed, elapsed))
        // Only one participant leaves. The other must detect the disconnect.
        host.stop()
    }
    // In the second scenario neither consumer polls again and neither peer
    // explicitly disconnects. The full-mailbox watchdog must close the session.
    let shutdown = Date().addingTimeInterval(8)
    while !host.mailbox.isStopped || !guest.mailbox.isStopped ||
          (stallConsumers && !errors.sawConsumerStall) {
        precondition(Date() < shutdown, "shutdown stalled or watchdog did not fire")
        Thread.sleep(forTimeInterval: 0.005)
    }
    listener.cancel()
    if stallConsumers {
        print("Full-mailbox watchdog passed: stalled consumers closed both peers")
    } else {
        print("Continuous encrypted session passed: 600 changing matching frames on both mailboxes, backpressure, unilateral disconnect")
    }
}

try runSession(stallConsumers: false)
try runSession(stallConsumers: true)
