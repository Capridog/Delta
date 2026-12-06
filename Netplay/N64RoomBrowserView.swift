// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import Network
import CryptoKit

@MainActor
final class N64RoomBrowserModel: ObservableObject {
    @Published private(set) var rooms: [N64NearbyRooms.Room] = []
    @Published private(set) var status = "Searching nearby rooms…"
    private let browser = N64NearbyRooms()
    private var generation = UUID()

    func start() {
        let token = UUID()
        generation = token
        rooms = []
        status = "Searching nearby rooms…"
        browser.start { [weak self] event in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                switch event {
                case .rooms(let rooms):
                    self.rooms = rooms
                    self.status = rooms.isEmpty ? "No nearby rooms found." : ""
                case .waiting(let message):
                    self.rooms = []
                    self.status = "Waiting for local network: " + message
                case .failed(let message):
                    self.rooms = []
                    self.status = "Discovery failed: " + message
                }
            }
        }
    }

    func stop() {
        generation = UUID()
        browser.stop()
        rooms = []
    }
}

// Presentation and browsing only. The owning game coordinator must prepare
// compatible game state, retain the connection and handle errors.
struct N64RoomBrowserView: View {
    @StateObject private var model = N64RoomBrowserModel()
    @State private var roomName = "N64 Room"
    @State private var invite = ""
    let onHost: (String, SymmetricKey) -> Void
    let onJoin: (NWEndpoint, SymmetricKey) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section("Host Game") {
                    TextField("Room name", text: $roomName)
                    Button("Create Private Room") {
                        guard let name = N64LANDiscovery.normalizedRoomName(roomName) else { return }
                        onHost(name, N64RoomHandshake.makeRoomSecret())
                    }
                    .disabled(N64LANDiscovery.normalizedRoomName(roomName) == nil)
                }
                Section("Join Game") {
                    SecureField("Private room invitation", text: $invite)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !model.status.isEmpty {
                        Text(model.status).foregroundStyle(.secondary)
                    }
                    ForEach(model.rooms) { room in
                        Button {
                            guard let secret = N64RoomInvite.decode(invite) else { return }
                            onJoin(room.endpoint, secret)
                        } label: {
                            Label(room.name, systemImage: "gamecontroller")
                        }
                        .disabled(N64RoomInvite.decode(invite) == nil)
                    }
                    Button("Refresh Nearby Rooms") { model.start() }
                }
            }
            .navigationTitle("N64 Multiplayer")
            .onAppear { model.start() }
            .onDisappear { model.stop(); invite = "" }
        }
    }
}
