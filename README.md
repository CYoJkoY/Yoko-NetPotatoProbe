# NetPotatoProbe

An experimental Brotato online-co-op research Mod. It provides a **private Steam lobby**, one independent game client per player, compatibility checks, a host-authoritative practice wave, host and room-owner handover experiments, and local checkpoint recovery. It does not require a public room browser or a self-hosted cloud game server.

[Download the release](https://github.com/CYoJkoY/Yoko-NetPotatoProbe/releases/latest) · [Build history](https://github.com/CYoJkoY/Yoko-NetPotatoProbe/actions/workflows/release.yml) · [Report a problem](https://github.com/CYoJkoY/Yoko-NetPotatoProbe/issues)

**One download for every player.** Use `NetPotatoProbe-<version>-bundled.zip` for both hosts and guests. It includes the optional Windows compression worker. The `.zip.sha256` file verifies the download. [Steam setup](#1-verify-and-extract-the-release) includes an opt-in switch for the host.

Online co-op remains experimental. The Steam path currently opens a private lobby and a short practice arena. It does not yet provide the complete Brotato character-selection flow, every vanilla shop path, or a real Steam validation of all eight seats. The lobby controls are currently in Chinese; the instructions below identify them by position and purpose.

## Scope and evidence

The implementation is intentionally isolated under `mods-unpacked/Yoko-NetPotatoProbe`. It adds guarded extensions and a separate online UI without changing the normal vanilla solo or local co-op entry points. The current authority model is:

- The room owner manages invitations and removals.
- The combat host advances the shared practice simulation and publishes authoritative snapshots.
- Clients predict their own movement. Remote sprites can briefly move beyond the last sample; neither estimate is used for checkpoints, damage or handover.
- Local checkpoint files are durable recovery material on participating PCs, not a cloud backup or an always-on server.

The table below distinguishes observed results from planned or unverified behavior:

| What has been tested | Environment |
| --- | --- |
| Private lobby creation, eight-seat limit, metadata readback and leaving the room | One Steam client running Brotato 1.2.0.8, Mod Loader 6.3.0 and GodotSteam 3.31 |
| Private LAN compatibility handshake, independent host/guest practice simulation, RTT probe, guest departure and host port reuse | Two Godot development processes on one machine using `127.0.0.1`; not a physical-LAN test |
| Compatibility checks, movement, host handover and checkpoint recovery | Local simulations with up to eight participants |
| Path selection and fallback after UDP disconnect | ENet loopback against simulated Steam with injected delay |
| Disk recovery with a different coordinator, delayed receipts and a failed write | Two and eight simulated players, separate write and restart processes |
| Native combat, individual shops after waves 1 and 2, and entry into wave 3 | Two development processes on one machine, with game saving disabled |
| Isolation of vanilla progress and run data during native tests | Development runtime with Mod Loader extensions enabled |

Non-friend invitation delivery, cross-machine P2P traffic, route comparison, real Steam host migration and recovery on real Steam clients still need testing. Eight seats describe the current lobby limit, not a measured player count. The Mod does not implement independent NAT traversal or claim that a direct path will always be faster than Steam relay transport.

## Private LAN mode (experimental)

The lobby offers a separate LAN transport when its socket can be opened. After creating a room, the owner can copy one private invitation code; a guest pastes it and selects **Join invitation**. The code carries the private IPv4 endpoint and room secret, so anyone who receives it can attempt to join while the room is open. LAN is limited to RFC1918 IPv4 addresses and UDP port `27462`. It is not publicly listed and does not use broadcast discovery. The same compatibility manifest check runs before a guest is admitted. A joining client must use the same game, loader, DLC, enabled content and Mod files. Manual address/key entry remains available as a fallback.

LAN uses a host-relayed ENet star topology. It has no Internet NAT traversal, no seamless LAN host migration, and no encryption of gameplay packets. The room key is challenge-checked but must be shared privately; this handshake is not a substitute for transport encryption. Windows Firewall, Wi-Fi client isolation, VLAN routing and multiple network adapters can prevent connections. The host must remain online for the LAN session. The LAN identity is local to the installation, not an authenticated Steam identity.

### Compare a LAN path during Steam practice (opt-in)

For two players on the **same trusted LAN**, the owner can launch Brotato with `--netpotato-practice-lan=host` and the guest with `--netpotato-practice-lan=192.168.1.10` (replace the address with the owner's private IPv4 address). Join the same private **Steam** room and start practice after both compatibility checks pass. Remove both launch options to disable the experiment. Do not forward UDP ports to the Internet.

Steam still carries room management, confirmations and recovery. Each peer independently compares recent RTT, jitter and probe timeouts. A 12 ms score margin avoids switching on small fluctuations. Only replaceable two-player practice traffic up to 1,100 bytes can use the extra LAN connection. A failed or stale candidate falls back to Steam. LAN privacy limitations still apply. This does not force Steam to use a relay or perform NAT hole punching. Loopback tests do not establish performance on a physical LAN.

## Battle updates (protocol 8)

Replaceable native motion frames use a **v1 binary envelope**: a bounded JSON metadata header followed by variable-length integer enemy deltas and bullet positions. Reliable combat events, damage, drops, wave completion and recovery remain the existing validated JSON messages. Unknown binary versions, truncation, trailing bytes and invalid coordinates are rejected, not reinterpreted as JSON. The Steam and LAN receivers dispatch decoded motion directly without serializing it back to JSON. The optional C# worker treats this envelope as opaque bytes; it does not become a combat authority.

Without the optional worker, native motion is selected per recipient. Far-away bullet positions may be omitted when a recent player pose is available, using a 1,600-pixel radius plus 350 ms of measured bullet travel. New, fast or uncertain bullets are retained; poses older than 250 ms disable culling. Reliable refreshes and authoritative collision/damage remain complete. **Enemies are not culled**: their identity baseline, targeting and lifecycle still require the complete roster. The worker keeps its existing shared-frame path rather than multiplying IPC requests for recipient variants.

Practice movement prediction exposes a bounded 128-sample correction-distance window (mean, p95, hard corrections and pending inputs). It remains visual-only, with the existing 250 ms prediction horizon and 100 ms correction fade. Native combat player movement is **not** replayed from practice rules: native Stats, collision, effects and Mod-specific movement require a different reconciliation contract. Native AI/state cannot yet be reconstructed safely during mid-wave host handoff; checkpoint/reduced-roster recovery is the supported boundary.

Local v0.4.35 measurements: the mixed native codec fixture is 499 bytes versus 692 bytes of JSON (27.9% smaller). The GDScript codec round trip measured roughly 277/303 microseconds median/p95 versus 61/67 for JSON on this machine: compact encoding saves bandwidth, **not a demonstrated CPU speedup**. The prediction trace at 30 FPS and 100 ms snapshot delay reduced mean visual distance from 56.09 to 15.39 pixels. These are scripted local fixtures, not internet latency claims. Commands, limits and the cross-device checklist are in [Testing](docs/testing.md).

The host sends a reliable full practice state about once a second. Native combat sends one every tenth sample and on contact, drop or consumable events. Each intervening packet describes the current roster relative to that full state, **not** the preceding packet. An unchanged enemy costs one birth ID; a moving enemy needs only its ID and coordinates. New or otherwise changed enemies use complete rows. Omitted enemies disappear. Native bullets still use complete samples. In practice, omitted player rows come from the same anchor.

Guests ignore updates with a missing or stale anchor. Losing one motion packet does not break the next one. Recovery writes use full confirmed state, never a delta. An authority change resets practice baselines. This does not add mid-wave migration to native combat.

- Each guest gets its own motion rate. Probe jitter of 35/80 ms or one/two missed probes reduces delivery to every second/third replaceable sample. A timeout or two consecutive failed sends also triggers the slow rate. Clean replies below 20 ms jitter restore one step at a time. Changing routes resets the rate.
- Input, reliable refreshes, events and save coordination do not wait for motion slots. The host simulation keeps its normal cadence. This is application-level pacing, not a measurement of available bandwidth.
- Remote playback adapts to sustained packet spacing, jitter and clock samples. A short gap permits at most 50 ms or 32 pixels of visual lead, fading back to the confirmed position after 200 ms of underrun. Enemy collision bodies do not receive that offset.

**Local measurements, not internet benchmarks.** In a scripted 21-sample native trace with 128 enemies (three quarters moving), pre-compression JSON fell from 75,897 to 43,240 bytes (43.0%). A 100-sample two-player practice trace fell from 38,422 to 36,929 bytes (3.9%) with 81 worker requests, 10 reliable refreshes and 9 small packets. A separate synthetic 75-small/25-large workload made 25 worker requests. These are payload sizes before transport headers and retransmissions, not an RTT improvement. See `verification/sync_timing_tests.gd` and `verification/battle_backend_tests.gd`.

## Optional Windows snapshot compression

Use the ZIP alone for normal play. Version 0.4.35 retains protocol 8 and adds native motion envelope v1; all players need the same ZIP, but only the combat host needs the optional worker. It compresses replaceable practice and native enemy motion packets of at least 320 bytes. Each response combines its size and payload in one socket write. Inputs, recovery writes, shop transactions and reliable combat events stay on the original path. The optional Steam/LAN route comparison takes precedence over compression. Small packets can cost less to send directly than to pass through another process; the worker does not guarantee faster frames.

The ZIP includes `worker/NetPotato.Battle.exe` and its `.sha256` inside `mods-unpacked/Yoko-NetPotatoProbe/`. Windows needs a real file to start the process; mounting a ZIP alone cannot launch it. Use Windows with .NET Framework 4.7.2 or later. Do not double-click the EXE.

- **Isolated Steam setup:** set `$enableWorker = $true` in the [setup block](#1-verify-and-extract-the-release) on the host. It verifies the bundled worker, copies it beside the ZIP and prints the required launch options.
- **Normal Mod Loader installation:** verify the ZIP, then extract the bundled worker and its checksum. Compare `Get-FileHash .\NetPotato.Battle.exe -Algorithm SHA256` with the bundled checksum. Copy the verified EXE to `%APPDATA%\Brotato\Yoko-NetPotatoProbe` and append `--netpotato-managed-battle --netpotato-worker-sha256=<64 hex digits>` using that digest.

Start practice and check `%APPDATA%\Brotato\logs\godot.log` for `managed battle connected`. Remove both worker options to disable compression. Previously downloaded, matching v0.4.35 files still work with their original checksums. When switching to the bundle, use a fresh folder and its new ZIP checksum on every PC.

The host sends snapshots to one local process over a loopback socket. A missing executable, wrong digest, failed handshake, disconnect or late reply falls back to ordinary packets. The game polls for replies with a 50 ms deadline. Leaving closes the socket. The worker also exits after 30 seconds without a request. No worker runs for solo play or local co-op.

**Tradeoff:** a local 128-row test reduced a 3,277-byte packet to 1,112 bytes. The median worker round trip was 94 µs (p95 211 µs), versus about 50 µs on average for Godot's built-in gzip alone (1,009 bytes before framing). These are 100 local samples with immediate polling. Normal play can add a frame of scheduling delay. This option saves bandwidth on compressible packets; it is not a lower-ping mode.

The open-source [BrotatoOnline](https://github.com/xx666zz/BrotatoOnline) is a structural reference for separating LAN and Steam transports and using ENet channels, polling and transfer modes. Its discovery and transport choices are not proof that this Mod has equivalent behavior; only the private LAN path described above is present here.

## Open Online Co-op from the main menu

With NetPotatoProbe enabled in Mod Loader, launch Brotato with your normal launch options. Select **Online Co-op** just below **Start** with the mouse or the menu's usual confirm action. The button opens a private lobby panel and scans the active mods. It does not create a room. Steam networking selects the private Steam path; without Steam, the panel can use private LAN when ENet is available. No function key is reserved.

Use the same game, DLC, mod versions and content on both PCs. Once the scan finishes, skip to [Invite a player](#3-invite-a-player). The isolated test below is an alternative, not a prerequisite.

### Compatibility with custom menus

The button follows the Start control rather than a fixed screen position. The main menu extension also tries Options and Quit if Start is unavailable. It does not copy another button's callbacks, change its focus links or forward menu clicks between PCs. The lobby will not open over an existing modal.

Mods replacing the main menu can call `netp_mount_online_button(menu, anchor)` on `/root/ModLoader/Yoko-NetPotatoProbe` after their title screen becomes the current scene. Pass the menu control and an existing button inside a box or grid container. The call returns the existing or new button, or `null` for an unsupported layout. A replacement title scene must inherit `TitleScreen` or use the path registered in `MenuData.title_screen_scene`. Custom gameplay interactions still need separate multiplayer testing; matching manifests alone do not synchronize them.

### Start a private LAN session

1. Select **LAN · Private LAN**, choose **Create LAN Room**, then copy the private invitation and share it privately.
2. The guest selects LAN and joins from the clipboard. Both sides wait for compatibility and RTT checks. Manual address and key entry are optional.
3. The host chooses **Start Practice**. The host must stay connected. The same private key is required to join; there is no public browser or LAN broadcast discovery.

This path has only been exercised with two local development processes on loopback. Before relying on it across PCs, test firewall rules and the actual LAN topology; do not assume that a successful loopback test proves physical-LAN reachability.

### Read connection quality

The lobby and practice arena show **Host** followed by a three-bar icon and the measured round-trip time in milliseconds. The native development battle also keeps this indicator on its HUD. It follows the combat host during play, which can differ from the room owner. Lobby member rows show your round-trip time to each member, not their latency to the host.

| Round-trip time | Signal |
| --- | --- |
| 0–50 ms | Three green bars |
| 51–100 ms | Two yellow bars |
| 101–200 ms | One red bar |
| Above 200 ms | No lit bars, red cross |
| No valid sample yet | Gray bars, `-- ms` |
| Response timeout or missing host | No lit bars, red cross, `-- ms` |

![Connection signal states: green, yellow, red, crossed and pending](ui/icons/signal_states.png)

The host sees **Local** rather than a fabricated `0 ms`. Changing Steam routes clears the old measurement; changing combat hosts selects the new host's peer probe. Hover over the signal for recent probe counts, timeouts and average RTT variation. RTT includes queueing and game-loop scheduling. A probe timeout is not a measurement of gameplay packet loss.

The icons share a Magpie-generated source glyph for consistent outlines and geometry. To rebuild the five-state atlas, install Pillow in your development environment and run `python verification/build_signal_icons.py`. This is an artwork build step only; players do not need Python or Pillow.

## Isolated Steam test

Use two PCs first. Each needs an online Steam account that owns Brotato, the same game build, matching DLC and enabled content, and the **same release ZIP**. To test non-friend invitations, use accounts that are not Steam friends. You do not need to install a separate Steam library, subscribe to a Workshop item or edit the game directory.

### 1. Verify and extract the release

On each PC, open [Releases](https://github.com/CYoJkoY/Yoko-NetPotatoProbe/releases) and download the same `NetPotatoProbe-<version>-bundled.zip` and matching `.zip.sha256` into a fresh `C:\Tests` folder. Use the named assets, **not** GitHub's source archives.

Run this in PowerShell. It checks the archive before extracting any launch script and prints a single line for Steam:

```powershell
$enableWorker = $false
$version = Read-Host 'Downloaded version without the v prefix (for example, 0.4.35)'
$zip = "C:\Tests\NetPotatoProbe-$version-bundled.zip"
$expected = ((Get-Content -LiteralPath "$zip.sha256" -Raw -ErrorAction Stop) -split '\s+')[0]
$actual = (Get-FileHash -LiteralPath $zip -Algorithm SHA256 -ErrorAction Stop).Hash
if ($actual -ne $expected) { throw 'Checksum mismatch. Download both assets again.' }
$folder = $zip -replace '\.zip$', ''
Expand-Archive -LiteralPath $zip -DestinationPath $folder -ErrorAction Stop
$mod = Join-Path $folder 'mods-unpacked\Yoko-NetPotatoProbe'
$options = "--disable-mods -s `"$mod\verification\steam_tree_smoke.gd`" `"--netpotato-zip=$zip`" --netpotato-sha256=$actual --netpotato-lobby"
if ($enableWorker) {
    $worker = Join-Path $mod 'worker\NetPotato.Battle.exe'
    $digest = (Get-FileHash -LiteralPath $worker -Algorithm SHA256 -ErrorAction Stop).Hash
    if ((Get-Content -LiteralPath "$worker.sha256" -Raw -ErrorAction Stop).Trim() -ne "$digest  NetPotato.Battle.exe") { throw 'Worker checksum mismatch' }
    $target = Join-Path (Split-Path $zip) 'NetPotato.Battle.exe'
    if (-not (Test-Path -LiteralPath $target)) { [IO.File]::Copy($worker, $target, $false) }
    if ((Get-FileHash -LiteralPath $target -Algorithm SHA256 -ErrorAction Stop).Hash -ne $digest) { throw 'Different worker exists. Use a fresh folder.' }
    $options += " --netpotato-managed-battle --netpotato-worker-sha256=$digest"
}
$options
```

Keep both the ZIP and its extracted folder. Steam runs the external startup script, which checks the ZIP again and mounts it for this process only.

### 2. Open the lobby

In **Steam → Library → Brotato → Properties → General → Launch Options**, save your current options, temporarily replace them with the printed line, then start Brotato through Steam. The lobby opens directly. No room is created until you ask for one.

This isolated launch disables other mods. It tests the packaged mod and the game's Steam callbacks, not Workshop discovery or your usual mod list. Closing the panel leaves the room and ends this test. **Restore your previous launch options when finished.**

### 3. Invite a player

Before joining, the action row shows room creation and invitation controls. The owner can share a single invitation code rather than exchanging SteamID64 and a separate room key. The code identifies the private lobby and carries its room key; it does not make the room public.

1. **Owner:** Select **Create**, then select **Copy private invitation code** and send the clipboard contents privately.
2. **Guest:** Paste the code into the invitation field or leave it empty and select **Join from clipboard**. Steam lobby metadata and the room key are checked before joining; LAN codes connect to the encoded private IPv4 endpoint.
3. **Both:** Wait for mutual compatibility verification and a round-trip reading for the other player. Repeat with each guest before starting. Manual SteamID64/key fields and the platform invitation button remain available as fallbacks.

Invitation codes use a versioned `NP1.` representation, expire after 24 hours, and are **encoded, not encrypted**. Treat a code like a bearer credential: anyone who receives it can try to join that room while it remains valid and the room is open. The code is not stored by the Mod, and parsing clears its input field after use. The Mod does not write the plain key to logs, checkpoints or lobby metadata. Avoid sharing screenshots of the code or unredacted logs. Closing the room invalidates its room-bound key; copy a fresh code for each new room.

If a code leaks, use **Invalidate old invitation** while alone in an idle room and send a fresh code. During an active session, leave and create a new private room instead. The mod clears a matching clipboard entry after a successful join request from the clipboard, owner key rotation or panel removal. It leaves unrelated clipboard contents alone and cannot erase clipboard history or copies in chats.

### 4. Play or resume

After everyone passes verification, the owner can use the next two buttons after **Remove**: **Start Practice** for a new wave or **Resume Practice** for an interrupted one. Starting a new wave can replace the previous shared progress for this group.

- Find your character by the green ring. Use your usual movement controls or a stick. Shooting is automatic. A downed player can watch until the timer expires or everyone falls.
- Open room management to invite a returning player or remove a member. This stops your own input without pausing other players. Select the same control again to return to the arena.
- The starting roster is locked. New players cannot fill empty seats mid-wave. To remove someone, enter their SteamID64 and select **Remove**. The mod prevents re-entry to that room on cooperating clients; this is not a platform ban.
- Each room supports one practice session. Create a new room for another attempt.

## When a player disconnects

**The room owner manages invitations and removals. The simulation host runs combat.** These roles can move independently.

If the host leaves the Steam lobby, the owner selects a remaining original player to take over. Clients exchange in-memory snapshots and agree on a starting frame before play resumes. Expect a pause. If the latest frames conflict or a required peer does not reply, the session waits rather than guessing. A temporary P2P outage alone does not trigger a transfer.

To bring the original owner back, have them wait for the current owner's ID and current key, then invite them again. Once verified, they can regain room management without moving the simulation back. Do not remove the original owner to test this path: have them leave voluntarily.

### Resume after everyone exits

1. During play, wait for the group save acknowledgement. A local save only confirms that one PC could read its own file back.
2. After restarting, create a **new** room and invite the same players with the new key. Keep the same game, content and mod versions. Each player needs their previous local data.
3. Once everyone passes verification, the new owner selects **Resume Practice**. Allow up to ten seconds for checkpoint comparison. The group uses the newest matching, unfinished checkpoint available to everyone.

Practice data lives in `user://Yoko-NetPotatoProbe/practice`, separately from vanilla saves. The mod rotates two local slots, normally attempting a save about every three seconds while everyone is present. If a write fails, the group may fall back to an older slot. Missing files, a changed roster or no shared checkpoint can prevent recovery. Steam does not run the wave while everyone is offline or hold a backup of these slots.

## Compatibility and network behavior

Version 0.4.35 retains protocol 8 for independent motion deltas and adds native motion envelope v1. All players need the same build, even when the protocol number matches. Finish any interrupted run on the original build before upgrading.

- **Before joining:** The guest requests lobby metadata and checks the protocol, game, Mod Loader and compatibility digest. Missing, timed-out or incompatible data stops the join.
- **After joining:** Peers compare DLC, enabled content, mod IDs, versions and file digests in both directions. The compatibility check hashes relative paths and file bytes for scripts, assemblies, scenes, resources, JSON and CFG files. Hidden entries and this mod's `verification/` directory are excluded. Even different line endings can matter. External settings and dynamically generated content are not exhaustively covered.
- **Combat:** The host advances practice in 50 ms steps and sends snapshots every 100 ms. It assigns enemy IDs by simulation step and spawn order and decides damage, health and materials. Clients predict only their own movement for up to 250 ms and reconcile it against acknowledged inputs. Other actors use buffered interpolation. Prediction never becomes a save or handover frame.
- **Rapid host rejoin:** If the combat host reconnects before the lobby notices the absence, it waits for the room owner to publish a new host term. The host then collects the remaining players' snapshots and confirms the latest consistent frame before continuing. If the update fails, the host retries instead of restarting the wave. At least one player must still have a frame. This path has been tested in simulation, not across Steam clients.
- **Delivery:** Motion deltas and inputs up to 1,200 bytes, including the room prefix, use Steam's unreliable no-delay mode. A lost delta is skipped rather than retransmitted. Larger packets, full refreshes, handover messages and the final frame use reliable delivery. Each reliable checkpoint request carries its own host snapshot. Peers verify it before writing, even if their display is on a different frame.
- **Connection:** Steam provides P2P transport. `direct`, `relay` and `unknown` describe the path Steam reports. The mod does not run independent NAT traversal or benchmark and force a faster path.
- **Timing:** Both peers timestamp each probe on send and receive. The mod subtracts the time the peer spent handling the ping, but the round trip still includes queueing before the game reads each packet. The lowest recent round trip helps estimate the clock offset for playback and packet age. If one direction takes 30 ms longer than the other, the estimate can still be off by 15 ms.

### Native combat (development only)

Only the host runs enemy AI and ordinary enemy bullets. It maps local `instance_id` values to spawn numbers and timestamps snapshots with its monotonic clock. Guests estimate the clock offset from ping/pong probes and interpolate between buffered snapshots instead of running a second simulation. Host frame rate still matters, asymmetric delay can skew the clock estimate, and confirmation takes a network round trip.

Guest weapons can request hits against mirrored enemies. The host checks the target's spawn number before applying damage. For enemy contact and ordinary bullets, the host checks recent guest hit areas and retires a bullet on first contact. The affected guest applies armor, dodge and invincibility locally.

The host sends the first snapshot and every tenth snapshot after it reliably. It also uses reliable delivery for contact damage, materials, consumables, wave completion and packets over 1,200 bytes (including the room prefix). Other movement snapshots use no-delay delivery so that a lost position does not need to be retransmitted. Each snapshot identifies the last event it depends on. A guest discards movement that arrives before that event, but can finish the wave without the last movement update.

This is separate from the Steam practice wave. The local two-process test deliberately skips a movement snapshot and checks bullet motion, duplicate packets and damage to one guest. It does not measure Steam latency. An ordinary projectile observed by the host physics loop that disappears between snapshots can still appear once at its final position. This is visual only, subject to the snapshot limit and packet delivery; it does not repeat damage. Special barrages, evolution puddles and native combat host migration are not covered.

The development-only native run snapshots and restores the vanilla progress and run-data fields around a test session. Its two-process regression test reaches the second and third native waves, checks that each player's local gold remains separate, and verifies that the vanilla progress data and saved run state are unchanged when the run ends. This is local loopback coverage with saving disabled, not a guarantee for every third-party Mod or a real Steam session.

### Continue with fewer players (development only)

If a player leaves a native run, the remaining players can restart from a shared wave or shop checkpoint. This requires the editor build with vanilla saving disabled. It does not transfer a live battle or change the practice roster.

1. Stay in the same lobby. Wait for the departed player to leave the member list. A lost connection alone is not enough. At least two original players must remain, with no replacements.
2. Everyone selects the same empty slot for the smaller team and chooses the reduced-team recovery button. The group has 30 seconds to agree. Each client checks its own save and confirms the newest checkpoint everyone still has.
3. Each player copies their own state into the new team slot. The original files stay intact. Progress after the shared checkpoint is lost. If only some copies succeed, retry with another empty slot while still in the lobby.
4. After a successful recovery, the smaller team can use normal resume with the new slot, even after restarting the game.

The loopback test simulates the departure of a third player who was the combat host. Two processes restore different gold balances, complete two shops and reload the same third wave after restarting. This is not a three-client Steam test.

## Troubleshooting and test evidence

On Windows, check the newest log in `%APPDATA%\Brotato\logs` **before restarting**. Share only relevant `NetPotatoProbe:` lines, with Steam IDs and private information removed.

| Symptom | Next check |
| --- | --- |
| The lobby does not open | Confirm Steam is online, both absolute paths exist, the script came from the verified archive and the printed line includes `--netpotato-lobby`. |
| The guest keeps waiting | Check both SteamID64 values and repeat **Wait** before **Invite**. Record any invitation or metadata error on the guest. |
| Verification fails | Compare game, DLC and content settings, then verify both ZIPs against the same checksum. For a normal Mod Loader start, compare all enabled mods. |
| Latency is missing or expires | Wait for a fresh response. Probes run about every two seconds; six seconds without a response indicates a timeout. A path change invalidates the previous reading. |
| Resume is unavailable | Confirm the original roster, local files and version match. Do not start a new practice while diagnosing a missing save. |

For a two-PC test, capture `NetPotatoProbe: room_sample=` on **both** clients before starting. Look for matching sample IDs, distinct seats `1/2` and `2/2`, and exactly one owner. Only `relationship=none` on both sides confirms a non-friend test. In `phase=` lines, compare `host`, `owner` and `epoch` before and after a handover. `panel ready` alone only confirms local startup. Exclude any `SIMULATED` output.

## Development and releases

Place the checkout at `mods-unpacked/Yoko-NetPotatoProbe` in a compatible Brotato development project. The repository contains mod code, not a standalone Godot game. It targets Godot 3.x Mono and the Steam singleton loaded by Brotato. No separate C# assembly is required.

| Path | Purpose |
| --- | --- |
| `mod_main.gd`, `extensions/` | Mod Loader entry, main menu integration and guarded hooks into game services |
| `session/` | Invitations, compatibility, key verification and Steam path observations |
| `run/` | Practice simulation, timing, prediction, handover, local storage and experimental native adapters |
| `ui/` | Private lobby, practice arena and development-only shop integration |
| `verification/` | Build script, Steam probes, simulations and development tests |

Run the following from the repository root with PowerShell 7 on Windows in a clean checkout. Use the version in `manifest.json`:

```powershell
./verification/build_battle_worker.ps1
./verification/test_battle_worker.ps1
./verification/build_test_package.ps1 -ReleaseTag v0.4.35
```

The first two scripts compile and test the worker in `dist/`. The `.cs.txt` suffix keeps it out of the game's own C# project. The last script verifies the worker checksum and writes the bundled ZIP and its SHA-256 file to `dist/`. Omit `-ReleaseTag` for a local `Yoko-NetPotatoProbe-0.4.35-test.zip`. The package root is `mods-unpacked/Yoko-NetPotatoProbe/`. The build checks each file against its source and refuses to overwrite an existing output.

The [release workflow](https://github.com/CYoJkoY/Yoko-NetPotatoProbe/blob/main/.github/workflows/release.yml) tests the Windows worker before packaging it. It checks the greeting, raw fallback, gzip round trips through 256 KiB and shutdown, then compares the archived worker and checksum with those tested. After a squash merge, push a new `vX.Y.Z` tag matching `manifest.json`. GitHub Actions publishes a normal release with only the bundled ZIP and its checksum. Manual dispatch takes an unpublished tag containing the bundled packaging scripts. CI does not run Brotato or connect to Steam.

For a one-client Steam smoke test, remove only `--netpotato-lobby` from the printed launch options. The game should exit after checking callbacks, creating a private lobby and leaving it. Look for `PASS: SteamPlatform identity, automatic room callback, seats=8, clients=1, tree exit cleanup`. For development coverage, see `verification/live_wave_tests.gd`, `verification/sync_timing_tests.gd`, `verification/practice_recovery_tests.gd` and `verification/native_duo_tests.gd`. The [original developer test notes](https://github.com/CYoJkoY/Yoko-NetPotatoProbe/blob/main/docs/testing.zh-CN.md) are available in Chinese.
