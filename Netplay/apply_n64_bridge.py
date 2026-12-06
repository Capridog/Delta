#!/usr/bin/env python3
"""Apply experimental synchronized input hook to the exact pinned N64 bridge."""
import pathlib
import subprocess

root = pathlib.Path("Cores/N64DeltaCore")
expected = "56aefef59d947edbf2eb34b0a0288d751b006f30"
actual = subprocess.check_output(["git", "-C", str(root), "rev-parse", "HEAD"], text=True).strip()
if actual != expected:
    raise SystemExit(f"Unexpected N64 bridge revision: {actual}")
path = root / "N64DeltaCore/Bridge/N64EmulatorBridge.m"
text = path.read_text()
def replace_once(old, new):
    global text
    if text.count(old) != 1:
        raise SystemExit(f"Bridge anchor not unique: {old[:100]}")
    text = text.replace(old, new, 1)

# Factor stock polling into a shared local-input reader. Serialize input writers
# and readers; the local sampler must ignore the current remote frame snapshot.
replace_once("static void MupenGetKeys(int Control, BUTTONS *Keys)\\n{", """static void DeltaNetplayReadLocalKeys(int Control, BUTTONS *Keys)
{
    @synchronized (N64EmulatorBridge.sharedBridge)
    {""")
replace_once("static void MupenInitiateControllers (CONTROL_INFO ControlInfo)", """static void MupenGetKeys(int Control, BUTTONS *Keys)
{
    DeltaNetplayReadLocalKeys(Control, Keys);
}

static void MupenInitiateControllers (CONTROL_INFO ControlInfo)""")
replace_once("        Keys->Y_AXIS = 0.0;\\n    }\\n}", """        Keys->Y_AXIS = 0.0;
    }
    }
}""")
replace_once("    inputs[playerIndex][input] = value;", """    @synchronized (self)
    {
        inputs[playerIndex][input] = value;
    }""")
replace_once("    inputs[playerIndex][input] = 0;", """    @synchronized (self)
    {
        inputs[playerIndex][input] = 0;
    }""")

# Separate immutable snapshot, only active during the explicit netplay frame call.
replace_once("@implementation N64EmulatorBridge", """// Netplay snapshots are synchronized independently from normal controller input.
static NSData *DeltaNetplayFrameSnapshot = nil;

@implementation N64EmulatorBridge""")

replace_once("static void MupenGetKeys(int Control, BUTTONS *Keys)\n{", """static void MupenGetKeys(int Control, BUTTONS *Keys)
{
    @synchronized (N64EmulatorBridge.sharedBridge)
    {
        if (DeltaNetplayFrameSnapshot != nil)
        {
            // Snapshot layout: four bytes per slot, big-endian button mask,
            // signed X/Y. Unoccupied slots are neutral.
            Keys->Value = 0;
            if (Control >= 0 && Control < 4 &&
                (NSUInteger)(Control + 1) * 4 <= DeltaNetplayFrameSnapshot.length)
            {
                const uint8_t *bytes = (const uint8_t *)DeltaNetplayFrameSnapshot.bytes + Control * 4;
                uint16_t mask = ((uint16_t)bytes[0] << 8) | bytes[1];
                Keys->R_DPAD = (mask >> 0) & 1;
                Keys->L_DPAD = (mask >> 1) & 1;
                Keys->D_DPAD = (mask >> 2) & 1;
                Keys->U_DPAD = (mask >> 3) & 1;
                Keys->START_BUTTON = (mask >> 4) & 1;
                Keys->Z_TRIG = (mask >> 5) & 1;
                Keys->B_BUTTON = (mask >> 6) & 1;
                Keys->A_BUTTON = (mask >> 7) & 1;
                Keys->R_CBUTTON = (mask >> 8) & 1;
                Keys->L_CBUTTON = (mask >> 9) & 1;
                Keys->D_CBUTTON = (mask >> 10) & 1;
                Keys->U_CBUTTON = (mask >> 11) & 1;
                Keys->R_TRIG = (mask >> 12) & 1;
                Keys->L_TRIG = (mask >> 13) & 1;
                Keys->X_AXIS = (int8_t)bytes[2];
                Keys->Y_AXIS = (int8_t)bytes[3];
            }
            return;
        }
    }""")

replace_once("#pragma mark - Inputs -", """// Read the real local controller (not the synchronized snapshot).
- (NSData *)deltaNetplayLocalControls
{
    BUTTONS keys = {0};
    DeltaNetplayReadLocalKeys(0, &keys);
    uint16_t mask =
        (keys.R_DPAD ? 1u << 0 : 0) | (keys.L_DPAD ? 1u << 1 : 0) |
        (keys.D_DPAD ? 1u << 2 : 0) | (keys.U_DPAD ? 1u << 3 : 0) |
        (keys.START_BUTTON ? 1u << 4 : 0) | (keys.Z_TRIG ? 1u << 5 : 0) |
        (keys.B_BUTTON ? 1u << 6 : 0) | (keys.A_BUTTON ? 1u << 7 : 0) |
        (keys.R_CBUTTON ? 1u << 8 : 0) | (keys.L_CBUTTON ? 1u << 9 : 0) |
        (keys.D_CBUTTON ? 1u << 10 : 0) | (keys.U_CBUTTON ? 1u << 11 : 0) |
        (keys.R_TRIG ? 1u << 12 : 0) | (keys.L_TRIG ? 1u << 13 : 0);
    uint8_t bytes[] = { (uint8_t)(mask >> 8), (uint8_t)mask,
                        (uint8_t)keys.X_AXIS, (uint8_t)keys.Y_AXIS };
    return [NSData dataWithBytes:bytes length:sizeof(bytes)];
}

// Only the exclusive emulation scheduler may call this method, while the
// existing frame barrier is parked. Not exposed to the shipping app yet.
- (BOOL)deltaNetplayRunFrameWithSnapshot:(NSData *)snapshot
{
    if (snapshot.length < 8 || snapshot.length > 16 || snapshot.length % 4 != 0 || !self.isRunning)
    {
        return NO;
    }
    @synchronized (self)
    {
        if (DeltaNetplayFrameSnapshot != nil) return NO;
        DeltaNetplayFrameSnapshot = [snapshot copy];
    }
    @try
    {
        [self runFrameAndProcessVideo:YES];
    }
    @finally
    {
        @synchronized (self)
        {
            DeltaNetplayFrameSnapshot = nil;
        }
    }
    return YES;
}

#pragma mark - Inputs -""")
# Redirect native save backing files, including controller accessories, to a
# private session directory. Only set this before starting the stopped core.
replace_once("static NSData *DeltaNetplayFrameSnapshot = nil;", """static NSData *DeltaNetplayFrameSnapshot = nil;
static NSURL *DeltaNetplayScratchDirectory = nil;""")
replace_once("#pragma mark - Game Saves -", """- (BOOL)deltaNetplaySetScratchDirectory:(nullable NSURL *)directory
{
    if (self.isRunning) return NO;
    if (directory == nil)
    {
        DeltaNetplayScratchDirectory = nil;
        return YES;
    }
    if (!directory.isFileURL) return NO;
    BOOL isDirectory = NO;
    if (![[NSFileManager defaultManager] fileExistsAtPath:directory.path isDirectory:&isDirectory] || !isDirectory) return NO;
    DeltaNetplayScratchDirectory = [directory copy];
    return YES;
}

#pragma mark - Game Saves -""")
replace_once("    NSURL *gameSaveDirectoryURL = [N64EmulatorBridge.coreDirectoryURL URLByAppendingPathComponent:@\"Saves\" isDirectory:YES];", """    NSURL *gameSaveDirectoryURL = DeltaNetplayScratchDirectory ?: [N64EmulatorBridge.coreDirectoryURL URLByAppendingPathComponent:@"Saves" isDirectory:YES];""")
replace_once("    self.running = NO;\\n}\\n\\n- (void)pause", """    self.running = NO;
    DeltaNetplayScratchDirectory = nil;
}

- (void)pause""")
# Avoid an out-of-bounds read if a corrupt or truncated cartridge save exists.
replace_once("    if (saveData == nil)", "    if (saveData == nil || saveData.length != storage->size)")
# During multiplayer startup/teardown, the core may run to a VI before
# the first agreed snapshot. Never expose unsynchronized local inputs then.
replace_once("""            return;
        }
    }
    DeltaNetplayReadLocalKeys(Control, Keys);""", """            return;
        }
        if (DeltaNetplayScratchDirectory != nil)
        {
            Keys->Value = 0;
            return;
        }
    }
    DeltaNetplayReadLocalKeys(Control, Keys);""")

# First live protocol is explicitly two players. Keep the stock four-controller
# setup unchanged when not in an experimental session.
replace_once("    ControlInfo.Controls[2].Present = 1;", "    ControlInfo.Controls[2].Present = DeltaNetplayScratchDirectory == nil;")
replace_once("    ControlInfo.Controls[3].Present = 1;", "    ControlInfo.Controls[3].Present = DeltaNetplayScratchDirectory == nil;")

# Use a clean per-session config directory rather than the user's persistent
# emulator settings. Force the same cached interpreter on both peers.
replace_once("    NSURL *configDirectoryURL = [N64EmulatorBridge.coreDirectoryURL URLByAppendingPathComponent:@\"Config\" isDirectory:YES];", """    NSURL *configRoot = DeltaNetplayScratchDirectory ?: N64EmulatorBridge.coreDirectoryURL;
    NSURL *configDirectoryURL = [configRoot URLByAppendingPathComponent:@"Config" isDirectory:YES];""")
replace_once('    ConfigSetDefaultInt(config, "R4300Emulator", 1, NULL);', """    ConfigSetDefaultInt(config, "R4300Emulator", 1, NULL);
    if (DeltaNetplayScratchDirectory != nil)
    {
        int interpreter = 1;
        ConfigSetParameter(config, "R4300Emulator", M64TYPE_INT, &interpreter);
    }""")
path.write_text(text)

header = path.with_suffix(".h")
header_text = header.read_text()
anchor = "@property (nonatomic, readonly) CGSize preferredVideoResolution;"
if header_text.count(anchor) != 1:
    raise SystemExit("Unexpected N64 bridge header")
header_text = header_text.replace(anchor, anchor + """
// Experimental: only call while holding exclusive ownership of the core's
// frame scheduler. The ordinary DeltaCore frame loop must not run concurrently.
- (BOOL)deltaNetplayRunFrameWithSnapshot:(NSData *)snapshot NS_SWIFT_NAME(runNetplayFrame(snapshot:));
- (NSData *)deltaNetplayLocalControls NS_SWIFT_NAME(netplayLocalControls());
- (BOOL)deltaNetplaySetScratchDirectory:(nullable NSURL *)directory NS_SWIFT_NAME(setNetplayScratchDirectory(_:));
""", 1)
header.write_text(header_text)
print("Applied experimental N64 frame snapshot hook and typed bridge declaration")
