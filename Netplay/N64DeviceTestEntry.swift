// SPDX-License-Identifier: AGPL-3.0-only
import UIKit
import SwiftUI
import CryptoKit
import DeltaCore
import N64DeltaCore

// Dedicated device-test controller: uses the stock DeltaCore game view and
// controller skin without the regular app's save-state/achievement lifecycle.
// The library entry is gated until native compilation and device testing.
@MainActor
final class N64DeviceTestController: DeltaCore.GameViewController, GameViewControllerDelegate {
    private var lifecycle: N64NativeSessionLifecycle?
    private var connection: N64RoomConnection.Connected?
    private var side: N64TwoPlayerSession.Side?
    private var started = false
    private var closing = false

    required init() {
        super.init()
        delegate = self
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        delegate = self
    }

    func prepare(game: Game, connection: N64RoomConnection.Connected, side: N64TwoPlayerSession.Side) {
        self.game = game
        self.connection = connection
        self.side = side
        modalPresentationStyle = .fullScreen
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        automaticallyPausesWhileInactive = true
        controllerView.playerIndex = 0
        NotificationCenter.default.addObserver(self, selector: #selector(endOnBackground),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    @objc private func endOnBackground() {
        closeSession()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started, !closing else { return }
        started = true
        guard let core = emulatorCore, let connection, let side else {
            closeSession(); return
        }
        self.connection = nil
        let lifecycle = N64NativeSessionLifecycle(core: core) { [weak self] error in
            self?.sessionEnded(error)
        }
        self.lifecycle = lifecycle
        lifecycle.start(connection: connection, side: side)
    }

    // Prevent stock view-controller startup/resume from advancing local input.
    func gameViewControllerShouldResumeEmulation(_ gameViewController: DeltaCore.GameViewController) -> Bool { false }

    func gameViewController(_ gameViewController: DeltaCore.GameViewController, handleMenuInputFrom gameController: GameController) {
        closeSession()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || view.window == nil { closeSession() }
    }

    private func closeSession() {
        guard !closing else { return }
        closing = true
        connection?.transport.close()
        connection = nil
        lifecycle?.stop()
        lifecycle = nil
        dismiss(animated: true)
    }

    private func sessionEnded(_ error: Error?) {
        guard !closing else { return }
        closing = true
        lifecycle = nil
        if let error {
            let alert = UIAlertController(title: "Multiplayer ended", message: error.localizedDescription, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Return to Library", style: .default) { [weak self] _ in
                self?.dismiss(animated: true)
            })
            present(alert, animated: true)
        } else {
            dismiss(animated: true)
        }
    }
}

@MainActor
enum N64DeviceTestEntry {
    // This constant is false in ordinary CI. Enabling requires an explicit
    // device-test build configuration, not a change to the installed stock app.
    static var enabled: Bool {
        #if DELTA_NETPLAY_DEVICE_TEST
        return true
        #else
        return false
        #endif
    }

    static func presentRoom(for game: Game, from presenter: UIViewController) {
        guard enabled, game.type == .n64 else { return }
        guard UIApplication.shared.connectedScenes.filter({ $0 is UIWindowScene }).count == 1 else {
            let alert = UIAlertController(title: "Close other Delta windows",
                message: "Experimental multiplayer requires one active window.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            presenter.present(alert, animated: true)
            return
        }
        let romURL = game.fileURL
        guard let build = Bundle.main.object(forInfoDictionaryKey: "DeltaNetplayBuildRevision") as? String,
              build.count == 40, build.allSatisfy({ $0.isHexDigit }) else { return }
        Task { @MainActor in
            do {
                let digest = try await Task.detached(priority: .userInitiated) {
                    let rom = try N64Compatibility.romDigest(at: romURL)
                    // This is the clean-boot policy identifier, not a measured
                    // emulator state hash. Real determinism remains to be tested.
                    let policy = Data("two-player;cached-interpreter;fresh-config;neutral-first-VI;blank-cartridge;v1".utf8)
                    let initial = Data(SHA256.hash(data: Data("clean-boot-policy-v1".utf8)))
                    return try N64Compatibility.identity(rom: rom,
                        build: "56aefef59d947edbf2eb34b0a0288d751b006f30/" + build,
                        deterministicSettings: policy, initialState: initial)
                }.value
                guard presenter.viewIfLoaded?.window != nil, presenter.presentedViewController == nil else { return }
                let flow = N64RoomFlowView(compatibilityDigest: digest) { [weak presenter] connected, side in
                    guard let presenter else { connected.transport.close(); return }
                    presenter.dismiss(animated: true) {
                        let controller = N64DeviceTestController()
                        controller.prepare(game: game, connection: connected, side: side)
                        presenter.present(controller, animated: true)
                    }
                }
                let host = UIHostingController(rootView: flow)
                host.modalPresentationStyle = .pageSheet
                presenter.present(host, animated: true)
            } catch {
                let alert = UIAlertController(title: "Cannot prepare multiplayer", message: error.localizedDescription, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default))
                presenter.present(alert, animated: true)
            }
        }
    }
}
