// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Network

// Experimental Bonjour discovery. No automatic trust: discovered endpoints
// must complete a future authenticated room handshake before exchanging input.
enum N64LANDiscovery {
    static let serviceType = "_deltan64._tcp"
    static let domain = "local."

    enum DiscoveryError: Error {
        case invalidRoomName
    }

    static func normalizedRoomName(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 63,
              trimmed.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
        else { return nil }
        return trimmed
    }

    // Caller owns the listener and sets state/new-connection handlers before start.
    static func makeHost(roomName: String) throws -> NWListener {
        guard let name = normalizedRoomName(roomName) else { throw DiscoveryError.invalidRoomName }
        let listener = try NWListener(using: N64TCPTransport.parameters(), on: .any)
        listener.service = NWListener.Service(name: name, type: serviceType, domain: domain)
        return listener
    }

    // Caller owns the browser and observes browseResultsChangedHandler.
    static func makeBrowser() -> NWBrowser {
        NWBrowser(for: .bonjour(type: serviceType, domain: domain),
                  using: N64TCPTransport.parameters())
    }

    static func isRoom(_ endpoint: NWEndpoint) -> Bool {
        guard case let .service(name, type, domain, _) = endpoint else { return false }
        // Network.framework may include the trailing DNS root dot in results.
        return normalizedRoomName(name) != nil &&
            type.trimmingCharacters(in: CharacterSet(charactersIn: ".")) == serviceType &&
            domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased() == "local"
    }

    static func makeConnection(to endpoint: NWEndpoint) -> NWConnection? {
        guard isRoom(endpoint) else { return nil }
        return NWConnection(to: endpoint, using: N64TCPTransport.parameters())
    }
}
