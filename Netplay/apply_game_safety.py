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
