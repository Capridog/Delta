#!/usr/bin/env python3
"""Guard the stock game UI's save-state and speed controls during experimental netplay."""
from pathlib import Path
path = Path("Delta/Emulation/GameViewController.swift")
source = path.read_text()
def replace_exact(old, new, count=1):
    global source
    if source.count(old) != count:
        raise SystemExit(f"Unexpected game controller anchor count: {old[:90]}")
    source = source.replace(old, new)
replace_exact("!emulatorCore.isWirelessMultiplayerActive && !self.isEventActive",
              "!emulatorCore.isWirelessMultiplayerActive && !emulatorCore.isExperimentalNetplayActive && !self.isEventActive", 3)
replace_exact("""    func performFastForwardAction(activate: Bool)
    {
        guard let emulatorCore = self.emulatorCore, !emulatorCore.isWirelessMultiplayerActive else { return }""",
              """    func performFastForwardAction(activate: Bool)
    {
        guard let emulatorCore = self.emulatorCore, !emulatorCore.isWirelessMultiplayerActive,
              !emulatorCore.isExperimentalNetplayActive else { return }""")
replace_exact("""            if let game = self.game
            {
                let fileURL = FileManager.default.uniqueTemporaryURL()
                self.pausedSaveState""",
              """            if let game = self.game, self.emulatorCore?.isExperimentalNetplayActive != true
            {
                let fileURL = FileManager.default.uniqueTemporaryURL()
                self.pausedSaveState""")
replace_exact("""    private func update(_ saveState: SaveState, with replacementSaveState: SaveStateProtocol? = nil)
    {""", """    private func update(_ saveState: SaveState, with replacementSaveState: SaveStateProtocol? = nil)
    {
        guard self.emulatorCore?.isExperimentalNetplayActive != true else { return }""")
replace_exact("""    private func load(_ saveState: SaveStateProtocol)
    {""", """    private func load(_ saveState: SaveStateProtocol)
    {
        guard self.emulatorCore?.isExperimentalNetplayActive != true else { return }""")
path.write_text(source)
print("Applied app-level lockstep save-state and speed restrictions")

# Expose the N64 library action only in explicitly enabled device-test builds.
path = Path("Delta/Game Selection/GameCollectionViewController.swift")
source = path.read_text()
replace_exact("""            var actions = openActions + [favoriteAction, renameAction, changeArtworkAction, shareAction, settingsMenu, savesMenu, deleteAction]""",
"""            var actions = openActions + [favoriteAction, renameAction, changeArtworkAction, shareAction, settingsMenu, savesMenu, deleteAction]
            if N64DeviceTestEntry.enabled, game.type == .n64, self.activeEmulatorCore == nil
            {
                let multiplayer = UIAction(title: "N64 Multiplayer (Experimental)", image: UIImage(systemName: "person.2")) { [weak self] _ in
                    guard let self, self.activeEmulatorCore == nil else { return }
                    do
                    {
                        try self.validateLaunchingGame(game, ignoringErrors: [])
                        N64DeviceTestEntry.presentRoom(for: game, from: self)
                    }
                    catch
                    {
                        let alert = UIAlertController(title: "Cannot start multiplayer", message: error.localizedDescription, preferredStyle: .alert)
                        alert.addAction(UIAlertAction(title: "OK", style: .default))
                        self.present(alert, animated: true)
                    }
                }
                actions.insert(multiplayer, at: 0)
            }""")
path.write_text(source)
print("Applied gated library multiplayer entry")
