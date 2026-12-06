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

replace_once("#pragma mark - Inputs -", """// Only the exclusive emulation scheduler may call this method, while the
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
""", 1)
header.write_text(header_text)
print("Applied experimental N64 frame snapshot hook and typed bridge declaration")
