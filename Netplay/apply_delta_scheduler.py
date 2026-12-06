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

    @discardableResult
    public func setExperimentalNetplayFrameStep(_ step: (() -> Bool)?) -> Bool
    {
        self.emulationLock.lock()
        defer { self.emulationLock.unlock() }
        guard self._state == .stopped else { return false }
        self.netplayFrameStep = step
        return true
    }""")

replace_once("        self.deltaCore.emulatorBridge.stop()", """        self.deltaCore.emulatorBridge.stop()
        self.netplayFrameStep = nil""")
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
path.write_text(source)
print("Applied opt-in scheduler frame hook; default local path preserved")
