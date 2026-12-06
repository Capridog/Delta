// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Network
let alpha = NWEndpoint.service(name: "Alpha", type: "_deltan64._tcp", domain: "local.", interface: nil)
let beta = NWEndpoint.service(name: "Beta", type: "_deltan64._tcp", domain: "local.", interface: nil)
let bad = NWEndpoint.service(name: "Unrelated", type: "_http._tcp", domain: "local.", interface: nil)
let remote = NWEndpoint.service(name: "Remote", type: "_deltan64._tcp", domain: "example.org.", interface: nil)
let direct = NWEndpoint.hostPort(host: "127.0.0.1", port: 12345)
let rooms = N64NearbyRooms.rooms(from: [beta, alpha, bad, beta, remote, direct])
precondition(rooms.map { $0.name } == ["Alpha", "Beta"])
precondition(rooms.map { $0.id } == [alpha, beta])
precondition(N64NearbyRooms.rooms(from: []).isEmpty)
print("Nearby room filtering, ordering and deduplication passed (no physical multicast test)")
