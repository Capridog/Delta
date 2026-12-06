// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

// Presentation-only prototype. A future authenticated session controller owns
// these callbacks. Do not attach this view to the shipping game menu yet.
struct N64LobbyView: View {
    let lobby: N64Lobby
    let localID: UInt64
    let onReady: (Bool) -> Void
    let onStart: () -> Void
    let onLeave: () -> Void

    private var localPlayer: N64Lobby.Player? {
        lobby.players.first { $0.id == localID }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Players") {
                    ForEach(0..<Int(lobby.capacity), id: \.self) { slot in
                        let player = lobby.players.first { Int($0.slot) == slot }
                        HStack {
                            Image(systemName: player == nil ? "person.badge.plus" : "person.fill")
                            VStack(alignment: .leading) {
                                Text(slot == 0 ? "Player 1 (Host)" : "Player \(slot + 1)")
                                if player?.id == localID { Text("You").font(.caption) }
                            }
                            Spacer()
                            Text(player.map { $0.ready ? "Ready" : "Not ready" } ?? "Open")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    if let localPlayer {
                        Button(localPlayer.ready ? "Not Ready" : "Ready") {
                            onReady(!localPlayer.ready)
                        }
                        .disabled(lobby.phase != .waiting)
                    }
                    if localPlayer?.slot == 0 {
                        Button("Start Game", action: onStart)
                            .disabled(!lobby.canStart)
                    }
                    Button("Leave Room", role: .destructive, action: onLeave)
                } footer: {
                    Text("Everyone must be ready before the host can start.")
                }
            }
            .navigationTitle("N64 Multiplayer")
        }
    }
}
