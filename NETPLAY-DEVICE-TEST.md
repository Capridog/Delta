# Delta Netplay — N64 device-test checklist

## Scope
Experimental two-player N64 LAN only. No ROMs are bundled. Internet play,
four-player sessions, DS wireless and Download Play are not implemented.
An unsigned IPA is a build artifact, not an installable iOS application.

## Build gate
- Use the N64 experimental device-test IPA workflow on netplay/n64-lan.
- Require a successful native compilation, successful prototype checks for the
  same source revision, valid IPA archive and published SHA-256.
- Both devices must use the same build revision and independently supplied ROM.
- Signing must use the tester's authorized Apple distribution route. Do not
  publish passwords, private signing keys or provisioning credentials in Git.
- TestFlight requires a signed archive and App Store Connect setup; external
  testing is subject to Apple's beta review. The unsigned build alone is
  insufficient.

## First device run
1. Install the separate test app; verify stock Delta remains installed.
2. Import a legally obtained Mario Kart 64 ROM on each phone. Do not import
   irreplaceable saves into the experimental app.
3. Use the same Wi-Fi network, allow local-network access, and long-press
   the N64 game in the library. Select N64 Multiplayer (Experimental).
4. Host creates a room and shares the private invitation with the guest.
   Guest selects the advertised room and enters the invitation.
5. Both players continue to the game. Confirm controller slot 1 and slot 2
   work independently and choose a two-player race.
6. Record whether both screens show identical character selection, race
   countdown, lap progression and finish order. This is a visual smoke test,
   not proof of emulator determinism.
7. Repeat for ten minutes and then with Mario Party 2 and Super Smash Bros.

## Negative tests
- Wrong ROM revision or private invitation: reject connection before play.
- Local-network permission denied: no crash; provide a recoverable error.
- Cancel while hosting or joining: no lingering advertisement or connection.
- Disconnect Wi-Fi during race: both sessions terminate; no fallback to local
  unsynchronized frames.
- Background either phone, return to library, or invoke the menu: session ends.
- Verify ordinary single-player behavior and save files after the experiment.
- Confirm multiplayer never changes a pre-existing cartridge save, save state,
  accessory backing file or normal sync record. Compare disposable fixture
  files before and after; do not use real progress as the test fixture.

## Known limitations
The automated loopback tests exercise encrypted input exchange rather than
actual emulation. The clean-boot fingerprint describes a policy, not a measured
native state. Timing, deterministic startup, pause/stop behavior, save isolation,
Bonjour discovery and input latency must still be validated on physical iPhones.
A failed or cancelled CI run must not be treated as a release.
