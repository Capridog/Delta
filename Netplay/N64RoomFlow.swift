// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import Network
import CryptoKit

// Main-actor ownership of room connection and private invitation. The caller
// supplies a compatibility digest from a prepared game; no fallback fixture
// or implicit emulator startup is permitted.
@MainActor
final class N64RoomFlow: ObservableObject {
    enum Phase: Equatable { case browsing, hosting, joining, connected, handedOff, failed }
    @Published private(set) var phase: Phase = .browsing
    @Published private(set) var message = ""
    @Published private(set) var invitation: String?
    private let digest: Data
    private var generation = UUID()
    private var room: N64RoomConnection?
    private var connected: N64RoomConnection.Connected?
    private var side: N64TwoPlayerSession.Side?

    init(compatibilityDigest: Data) {
        digest = compatibilityDigest
    }

    func host(name: String, secret: SymmetricKey) {
        guard phase == .browsing else { return }
        guard digest.count == 32, let code = N64RoomInvite.encode(secret),
              N64LANDiscovery.normalizedRoomName(name) != nil else {
            phase = .failed; message = "Invalid game identity or room."; return
        }
        let owner = N64RoomConnection()
        room = owner
        side = .host
        invitation = code
        phase = .hosting
        message = "Share the private invitation with your friend."
        let token = generation
        owner.host(roomName: name, digest: digest, secret: secret) { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else {
                    if case .success(let connection) = result { connection.transport.close() }
                    return
                }
                self.accept(result)
            }
        }
    }

    func join(endpoint: NWEndpoint, secret: SymmetricKey) {
        guard phase == .browsing else { return }
        guard digest.count == 32, secret.bitCount == 256 else {
            phase = .failed; message = "Invalid game identity or invitation."; return
        }
        let owner = N64RoomConnection()
        room = owner
        side = .guest
        phase = .joining
        message = "Authenticating room and comparing game compatibility…"
        let token = generation
        owner.join(endpoint: endpoint, digest: digest, secret: secret) { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else {
                    if case .success(let connection) = result { connection.transport.close() }
                    return
                }
                self.accept(result)
            }
        }
    }

    private func accept(_ result: Result<N64RoomConnection.Connected, Error>) {
        room = nil
        invitation = nil
        switch result {
        case .success(let connection):
            connected = connection
            phase = .connected
            message = "Both players authenticated. Ready for game preparation."
        case .failure:
            phase = .failed
            message = "Unable to connect. Check the invitation, game version, initial state and Wi-Fi connection."
        }
    }

    // Transfers ownership exactly once; the caller must prepare and start both
    // cores via the launch barrier or close the transport on failure.
    func takeConnection() -> (N64RoomConnection.Connected, N64TwoPlayerSession.Side)? {
        guard phase == .connected, let connected, let side else { return nil }
        self.connected = nil
        self.side = nil
        phase = .handedOff
        return (connected, side)
    }

    func cancel() {
        generation = UUID()
        room?.cancel()
        connected?.transport.close()
        room = nil
        connected = nil
        side = nil
        invitation = nil
        message = ""
        phase = .browsing
    }
}

struct N64RoomFlowView: View {
    @StateObject private var flow: N64RoomFlow
    let onPreparedConnection: (N64RoomConnection.Connected, N64TwoPlayerSession.Side) -> Void

    init(compatibilityDigest: Data,
         onPreparedConnection: @escaping (N64RoomConnection.Connected, N64TwoPlayerSession.Side) -> Void) {
        _flow = StateObject(wrappedValue: N64RoomFlow(compatibilityDigest: compatibilityDigest))
        self.onPreparedConnection = onPreparedConnection
    }

    var body: some View {
        Group {
            if flow.phase == .browsing {
                N64RoomBrowserView(onHost: { flow.host(name: $0, secret: $1) },
                                   onJoin: { flow.join(endpoint: $0, secret: $1) })
            } else {
                NavigationStack {
                    List {
                        Section {
                            Text(flow.message)
                            if let invitation = flow.invitation {
                                ShareLink(item: invitation) {
                                    Label("Share Private Invitation", systemImage: "square.and.arrow.up")
                                }
                            }
                            if flow.phase == .hosting || flow.phase == .joining {
                                ProgressView()
                            }
                            if flow.phase == .connected {
                                Button("Continue to Game") {
                                    if let (connection, side) = flow.takeConnection() {
                                        onPreparedConnection(connection, side)
                                    }
                                }
                            }
                            if flow.phase != .handedOff {
                                Button("Leave Room", role: .destructive) { flow.cancel() }
                            }
                        } footer: {
                            Text("Only share the invitation privately with the player you want to join.")
                        }
                    }
                    .navigationTitle("N64 Multiplayer")
                }
            }
        }
        .onDisappear { flow.cancel() }
    }
}
