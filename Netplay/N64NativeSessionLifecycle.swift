// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import DeltaCore
import N64DeltaCore

// Experimental native lifecycle. Deliberately not reachable from the stock
// game menu until deterministic startup and save-state restrictions are tested.
@MainActor
final class N64NativeSessionLifecycle {
    enum Failure: Error { case busy, unsupportedCore, preparation, startup, interrupted }
    private static var activeOwner: UUID?
    private let owner = UUID()
    private let core: EmulatorCore
    private let onEnded: (Error?) -> Void
    private var session: N64TwoPlayerSession?
    private var scratch: URL?
    private var observation: NSKeyValueObservation?
    private var transport: N64SecureTransport?
    private var configured = false
    private var ended = false

    init(core: EmulatorCore, onEnded: @escaping (Error?) -> Void) {
        self.core = core
        self.onEnded = onEnded
    }

    // Requires an authenticated, compatibility-checked connection and a new
    // stopped emulator instance. Caller must retain this object until onEnded.
    func start(connection: N64RoomConnection.Connected, side: N64TwoPlayerSession.Side) {
        guard !ended, transport == nil else { connection.transport.close(); return }
        transport = connection.transport
        guard Self.activeOwner == nil else { finish(Failure.busy); return }
        guard core.state == .stopped,
              let bridge = core.deltaCore.emulatorBridge as? N64EmulatorBridge else {
            finish(Failure.unsupportedCore); return
        }
        Self.activeOwner = owner
        let adapter = N64NativeFrameAdapter(bridge: bridge)
        guard let session = N64TwoPlayerSession(side: side, peer: connection.peer,
            transport: connection.transport, sample: { adapter.sampleLocalControls() },
            onEnd: { [weak self] error in
                Task { @MainActor [weak self] in self?.finish(error) }
            }) else { finish(Failure.preparation); return }
        self.session = session
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DeltaNetplay-" + owner.uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            scratch = directory
        } catch { finish(error); return }
        guard N64NativeFrameAdapter.configure(core: core, mailbox: session.mailbox,
                                              scratchDirectory: directory) else {
            finish(Failure.preparation); return
        }
        configured = true
        // Scheduler may start, but cannot execute an input frame before the
        // encrypted launch agreement completes and supplies the first snapshot.
        guard core.start(), core.state == .running else { finish(Failure.startup); return }
        observation = core.observe(\.state, options: [.new]) { [weak self] _, change in
            guard let state = change.newValue, state != .running else { return }
            Task { @MainActor [weak self] in self?.finish(Failure.interrupted) }
        }
        let completion: @Sendable (Error?) -> Void = { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self, !self.ended else { return }
                if let error { self.finish(error); return }
                guard self.core.state == .running else { self.finish(Failure.interrupted); return }
                self.session?.start()
            }
        }
        switch side {
        case .host: N64LaunchBarrier.host(transport: connection.transport, completion: completion)
        case .guest: N64LaunchBarrier.guest(transport: connection.transport, completion: completion)
        }
    }

    func stop() { finish(nil) }

    private func finish(_ error: Error?) {
        guard !ended else { return }
        ended = true
        observation?.invalidate()
        observation = nil
        session?.mailbox.stop()
        session?.stop()
        transport?.close()
        // Never stop or clear a core that belongs to another session.
        if configured {
            if core.state != .stopped { _ = core.stop() }
            N64NativeFrameAdapter.clearPreparation(core: core)
        }
        if let scratch, core.state == .stopped { try? FileManager.default.removeItem(at: scratch) }
        if Self.activeOwner == owner { Self.activeOwner = nil }
        session = nil
        transport = nil
        scratch = nil
        onEnded(error)
    }
}
