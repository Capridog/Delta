#!/usr/bin/env python3
"""Compile-only opt-in frame scheduler hook for the exact pinned DeltaCore."""
import pathlib
import subprocess

root = pathlib.Path("Cores/DeltaCore")
expected = "869042a5699b19df3cf9f3369a950737ff818149"
actual = subprocess.check_output(["git", "-C", str(root), "rev-parse", "HEAD"], text=True).strip()
if actual != expected:
    raise SystemExit(f"Unexpected DeltaCore revision: {actual}")
path = root / "DeltaCore/Emulator Core/EmulatorCore.swift"
source = path.read_text()

def replace_once(old, new):
    global source
    if source.count(old) != 1:
        raise SystemExit(f"Scheduler anchor not unique: {old[:100]}")
    source = source.replace(old, new, 1)

replace_once("    private let emulationLock = NSLock()", """    private let emulationLock = NSLock()

    // Installed only while stopped; the emulation queue owns frame execution.
    // Returning false means no frame was executed. Never fall back to local input.
    private var netplayFrameStep: (() -> Bool)?
    private var netplayCartridgeURL: URL?

    public var isExperimentalNetplayActive: Bool { self.netplayFrameStep != nil }

    @discardableResult
    public func setExperimentalNetplayFrameStep(_ step: (() -> Bool)?, isolatedCartridgeURL: URL? = nil) -> Bool
    {
        self.emulationLock.lock()
        defer { self.emulationLock.unlock() }
        guard self._state == .stopped else { return false }
        guard (step == nil) == (isolatedCartridgeURL == nil) else { return false }
        if let url = isolatedCartridgeURL {
            guard url.isFileURL, url != self.gameSaveURL else { return false }
        }
        if step != nil { self.rate = 1.0 }
        self.netplayCartridgeURL = isolatedCartridgeURL
        self.netplayFrameStep = step
        return true
    }""")

replace_once("        self.deltaCore.emulatorBridge.stop()", """        self.deltaCore.emulatorBridge.stop()
        self.netplayFrameStep = nil
        self.netplayCartridgeURL = nil""")
# Never load or write the normal cartridge save during lockstep. The native
# accessory backing directory is isolated independently by the N64 bridge.
replace_once("        self.deltaCore.emulatorBridge.loadGameSave(from: self.gameSaveURL)", """        self.deltaCore.emulatorBridge.loadGameSave(from: self.netplayCartridgeURL ?? self.gameSaveURL)""")
replace_once("""        self.deltaCore.emulatorBridge.saveGameSave(to: self.gameSaveURL)
        self.saveHandler?(self)""", """        // Experimental rooms are disposable. Do not write local saves or
        // notify the normal sync handler while a session is configured.
        guard self.netplayFrameStep == nil else { return }
        self.deltaCore.emulatorBridge.saveGameSave(to: self.gameSaveURL)
        self.saveHandler?(self)""")

replace_once("        let emulationQueue = DispatchQueue(label: \"com.rileytestut.DeltaCore.emulationQueue\", qos: .userInitiated)", """        let netplayStep = self.netplayFrameStep
        let emulationQueue = DispatchQueue(label: "com.rileytestut.DeltaCore.emulationQueue", qos: .userInitiated)""")
replace_once("                if counter >= screenRefreshRate", """                let didAdvance: Bool
                if counter >= screenRefreshRate""")
replace_once("                    self.runFrame(renderGraphics: true)", """                    didAdvance = self.runFrame(renderGraphics: true, netplayStep: netplayStep)""")
replace_once("                    self.runFrame(renderGraphics: false)\n                }", """                    didAdvance = self.runFrame(renderGraphics: false, netplayStep: netplayStep)
                }""")
replace_once("                if framesToSkip > 0", """                // Lockstep sessions do not run catch-up frames without a fresh snapshot.
                if netplayStep != nil
                {
                    if !didAdvance || framesToSkip > 0
                    {
                        emulationTime = currentTime + frameDuration
                    }
                }
                else if framesToSkip > 0""")
replace_once("                            self.runFrame(renderGraphics: false)", """                            _ = self.runFrame(renderGraphics: false, netplayStep: nil)""")
replace_once("""    func runFrame(renderGraphics: Bool)
    {
        self.deltaCore.emulatorBridge.runFrame(processVideo: renderGraphics)""", """    func runFrame(renderGraphics: Bool, netplayStep: (() -> Bool)?) -> Bool
    {
        if let netplayStep = netplayStep
        {
            guard netplayStep() else { return false }
        }
        else
        {
            self.deltaCore.emulatorBridge.runFrame(processVideo: renderGraphics)
        }""")
replace_once("        self.updateHandler?(self)\n    }", """        self.updateHandler?(self)
        return true
    }""")
# Lockstep sessions cannot load arbitrary states or activate cheats.
replace_once("        case doesNotExist", "        case doesNotExist\n        case netplayUnavailable")
replace_once("    func load(_ saveState: SaveStateProtocol) throws\n    {", """    func load(_ saveState: SaveStateProtocol) throws
    {
        guard !self.isExperimentalNetplayActive else { throw SaveStateError.netplayUnavailable }""")
replace_once("    func activate(_ cheat: CheatProtocol) throws\n    {", """    func activate(_ cheat: CheatProtocol) throws
    {
        guard !self.isExperimentalNetplayActive else { throw CheatError.invalid }""")
replace_once("    func deactivate(_ cheat: CheatProtocol)\n    {", """    func deactivate(_ cheat: CheatProtocol)
    {
        guard !self.isExperimentalNetplayActive else { return }""")
replace_once("                let frameDuration = self.deltaCore.emulatorBridge.frameDuration / self.rate", """                let frameDuration = self.deltaCore.emulatorBridge.frameDuration / (netplayStep == nil ? self.rate : 1.0)""")
# Register the transition observer before changing state or dispatching the
# loop. In lockstep there may be no rendered frame during startup.
old = "        self.runGameLoop()\n        self.waitForFrameUpdate()"
if source.count(old) != 2:
    raise SystemExit("Unexpected start/resume transition anchors")
source = source.replace(old, "        self.runGameLoopAndWait()")
replace_once("""        self._state = .stopped
        defer { self.state = self._state }
        
        if isRunning
        {
            self.waitForFrameUpdate()
        }""", """        defer { self.state = self._state }
        if isRunning
        {
            self.waitForFrameTransition { self._state = .stopped }
        }
        else
        {
            self._state = .stopped
        }""")
replace_once("""        self._state = .paused
        defer { self.state = self._state }
        
        self.waitForFrameUpdate()""", """        defer { self.state = self._state }
        self.waitForFrameTransition { self._state = .paused }""")
replace_once("""    private func waitForFrameUpdate()
    {""", """    private func runGameLoopAndWait()
    {
        self.waitForFrameTransition { self.runGameLoop() }
    }

    private func waitForFrameTransition(_ transition: () -> Void)
    {""")
replace_once("""        semaphore.wait()

        NotificationCenter.default.removeObserver(token, name: EmulatorCore.didUpdateFrameNotification, object: self)""", """        transition()
        semaphore.wait()

        NotificationCenter.default.removeObserver(token, name: EmulatorCore.didUpdateFrameNotification, object: self)""")
path.write_text(source)
print("Applied opt-in scheduler frame hook; default local path preserved")
