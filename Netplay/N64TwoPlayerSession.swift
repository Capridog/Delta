// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

// First live-session prototype: two players, one in-flight frame, encrypted
// transport. Both peers must already have authenticated and agreed to start.
// No timer or socket callback executes the emulator itself.
final class N64TwoPlayerSession: @unchecked Sendable {
    struct Controls: Sendable {
        let buttons: UInt16
        let x: Int8
        let y: Int8
    }
    enum Side: Sendable { case host, guest }
    enum Failure: Error { case invalidInput, protocolViolation, mailboxStopped, consumerStalled, closed }
    let mailbox: N64FrameMailbox
    private let queue = DispatchQueue(label: "DeltaNetplay.two-player-session")
    private let transport: N64SecureTransport
    private let side: Side
    private let session: UInt64
    private let sample: @Sendable () -> Controls
    private let onEnd: @Sendable (Error) -> Void
    private var host: N64SessionDriver?
    private var guest: N64GuestFrameDriver?
    private var timer: DispatchSourceTimer?
    private var busy = false
    private var ended = false
    private var blockedSince: UInt64?
    private let consumerTimeoutNanoseconds: UInt64 = 5_000_000_000

    init?(side: Side, peer: N64HandshakeChannel.Peer, transport: N64SecureTransport,
          sample: @escaping @Sendable () -> Controls, onEnd: @escaping @Sendable (Error) -> Void) {
        guard peer.session != 0, peer.guestSlot == 1, peer.playerCount == 2,
              let mailbox = N64FrameMailbox(playerCount: 2, capacity: 1) else { return nil }
        self.side = side
        self.session = peer.session
        self.transport = transport
        self.mailbox = mailbox
        self.sample = sample
        self.onEnd = onEnd
        switch side {
        case .host:
            var lobby = N64Lobby(hostID: 1, capacity: 2)!
            guard lobby.admitAuthenticatedPeer(id: 2, slot: 1),
                  lobby.setReady(id: 1, value: true), lobby.setReady(id: 2, value: true),
                  lobby.start(requestedBy: 1) else { return nil }
            self.host = N64SessionDriver(session: session, lobby: lobby)
        case .guest:
            self.guest = N64GuestFrameDriver(session: session, playerCount: 2, slot: 1)
        }
    }

    func start() {
        queue.async { [self] in
            guard !ended, timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(2), leeway: .milliseconds(1))
            timer.setEventHandler { [weak self] in self?.pump() }
            self.timer = timer
            timer.resume()
        }
    }

    func stop() { queue.async { [self] in end(Failure.closed) } }

    private func end(_ error: Error) {
        guard !ended else { return }
        ended = true
        timer?.cancel()
        timer = nil
        mailbox.stop()
        transport.close()
        onEnd(error)
    }

    private func pump() {
        guard !ended else { return }
        guard !mailbox.isStopped else { end(Failure.mailboxStopped); return }
        guard !busy else { return }
        // A full mailbox is normal backpressure, but an emulator that stops
        // consuming frames must not leave its peer connected indefinitely.
        let now = DispatchTime.now().uptimeNanoseconds
        guard mailbox.canOffer else {
            if let since = blockedSince {
                if now >= since && now - since >= consumerTimeoutNanoseconds {
                    end(Failure.consumerStalled)
                }
            } else {
                blockedSince = now
            }
            return
        }
        blockedSince = nil
        busy = true
        let controls = sample()
        guard controls.buttons & 0xC000 == 0 else { end(Failure.invalidInput); return }
        switch side {
        case .host:
            guard var driver = host else { end(Failure.protocolViolation); return }
            let input = N64FrameInput(frame: driver.nextFrame, player: 0, buttons: controls.buttons, stickX: controls.x, stickY: controls.y)
            guard let packet = N64InputPacket.encode(session: session, input: input),
                  driver.receive(packet, from: 1) == .submitted(.accepted) else { end(Failure.invalidInput); return }
            host = driver
            transport.receive(kind: 1, length: N64InputPacket.size) { [self] result in
                queue.async { [self] in acceptGuest(result) }
            }
        case .guest:
            guard let packet = guest?.submit(buttons: controls.buttons, stickX: controls.x, stickY: controls.y) else {
                end(Failure.invalidInput); return
            }
            transport.send(packet, kind: 1) { [self] error in
                queue.async { [self] in
                    guard !ended else { return }
                    if let error { end(error); return }
                    transport.receive(kind: 2, length: N64FrameBatch.size(playerCount: 2)!) { [self] result in
                        queue.async { [self] in acceptHost(result) }
                    }
                }
            }
        }
    }

    private func acceptGuest(_ result: Result<[UInt8], Error>) {
        guard !ended else { return }
        switch result {
        case .failure(let error): end(error)
        case .success(let bytes):
            guard var driver = host,
                  let input = N64InputPacket.decode(bytes, expectedSession: session, expectedPlayer: 1),
                  input.frame == driver.nextFrame,
                  driver.receive(bytes, from: 2) == .submitted(.accepted) else {
                end(Failure.protocolViolation); return
            }
            var batch: [UInt8]?
            var ready: [N64FrameInput] = []
            let tick = driver.tick { inputs in
                batch = N64FrameBatch.encode(session: session, inputs: inputs)
                ready = inputs
                return batch != nil
            }
            guard case .advanced = tick, let batch else { end(Failure.protocolViolation); return }
            host = driver
            let frame = ready
            transport.send(batch, kind: 2) { [self] error in
                queue.async { [self] in
                    guard !ended else { return }
                    if let error { end(error); return }
                    guard mailbox.offer(frame) == .accepted else { end(Failure.mailboxStopped); return }
                    busy = false
                }
            }
        }
    }

    private func acceptHost(_ result: Result<[UInt8], Error>) {
        guard !ended else { return }
        switch result {
        case .failure(let error): end(error)
        case .success(let bytes):
            guard var driver = guest else { end(Failure.protocolViolation); return }
            let accepted = driver.accept(bytes) { [mailbox] inputs in
                mailbox.offer(inputs) == .accepted
            }
            guest = driver
            guard accepted else { end(Failure.protocolViolation); return }
            busy = false
        }
    }
}
