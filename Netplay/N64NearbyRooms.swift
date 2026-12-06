// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Network

// Browse results are untrusted until the room handshake succeeds.
final class N64NearbyRooms: @unchecked Sendable {
    struct Room: Identifiable, Sendable {
        let endpoint: NWEndpoint
        let name: String
        var id: NWEndpoint { endpoint }
    }
    enum Event: Sendable {
        case rooms([Room])
        case waiting(String)
        case failed(String)
    }

    private let queue = DispatchQueue(label: "DeltaNetplay.room-browser")
    private var browser: NWBrowser?
    private var generation: UInt64 = 0

    static func rooms(from endpoints: [NWEndpoint]) -> [Room] {
        var seen = Set<NWEndpoint>()
        return endpoints.compactMap { endpoint -> Room? in
            guard N64LANDiscovery.isRoom(endpoint), seen.insert(endpoint).inserted,
                  case .service(let name, _, _, _) = endpoint else { return nil }
            return Room(endpoint: endpoint, name: name)
        }.sorted {
            if $0.name != $1.name { return $0.name < $1.name }
            return String(describing: $0.endpoint) < String(describing: $1.endpoint)
        }
    }

    func start(onEvent: @escaping @Sendable (Event) -> Void) {
        queue.async { [self] in
            stopCurrent()
            let token = generation
            let browser = N64LANDiscovery.makeBrowser()
            self.browser = browser
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                guard let self, self.generation == token else { return }
                onEvent(.rooms(Self.rooms(from: results.map { $0.endpoint })))
            }
            browser.stateUpdateHandler = { [weak self] state in
                guard let self, self.generation == token else { return }
                switch state {
                case .waiting(let error): onEvent(.waiting(error.localizedDescription))
                case .failed(let error):
                    self.stopCurrent()
                    onEvent(.failed(error.localizedDescription))
                default: break
                }
            }
            browser.start(queue: queue)
        }
    }

    func stop() { queue.async { [self] in stopCurrent() } }

    private func stopCurrent() {
        generation &+= 1
        browser?.browseResultsChangedHandler = nil
        browser?.stateUpdateHandler = nil
        browser?.cancel()
        browser = nil
    }
}
