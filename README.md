# NetPotatoProbe

## Changes in v0.4.75 — Online button activation

- Online activation no longer depends on whether the native 50 ms press-delay handler runs before the Mod's handler. An unavailable session still cannot open the panel.
- Reopening handles both hidden panels and panels waiting for deletion; unrelated modal dialogs still block activation.
- A real title-screen fixture checks mouse, Enter, `ui_accept`, simulated joypad input, focus return and both pressed-signal orders. See [the verification record](docs/testing.md#v0475--online-button-activation). Known test failures: the broader lobby readiness-click check and the simulated multi-client exact-20-ms RTT assertion. Real two-account Steam acceptance remains outstanding.

### Steam invitation acceptance and bounded C# compression

- Handle accepting invitations while running or after a Steam launch: ticket-based friend-picker and native lobby invitations now have explicit receive paths, including refreshed launch parameters.
- Native invitations use Steam's private-lobby admission, then request the room key from the current owner. The inviter need not be the owner. Duplicate callbacks preserve the pending request; manifest validation still gates joining.
- The existing C# worker now applies the minimum-savings policy before returning compressed data and reuses a bounded output buffer. GDScript retains response validation and raw fallback. This limits compression-buffer growth, not proven whole-game memory or frame time.
- See [the test record](docs/testing.md#v0475--steam-invitation-acceptance-and-c-compression) and [双机验收步骤](docs/testing.zh-CN.md#0475steam-邀请与-c-压缩). Real two-account Steam acceptance remains required.

## Changes in v0.4.74 — independent online choices and bounded delivery

- Characters and starting weapons are personal choices, not room-wide winning votes. The original character grid shows circular Steam avatars on the selected tiles; repeated clicks reposition the marker within the tile's bottom-right area. Unknown avatars use the Mod's fallback image.
- After everyone selects a character, maps appear in a two-column, vertically scrolling ballot. Voting alone never advances the room: the current host must confirm. The highest vote count wins; tied leaders are chosen randomly unless the host explicitly overrides the result with their own selection.
- Each player's weapon choice immediately opens their original difficulty screen, without waiting for other weapon selections. A vertically scrolling list below the native difficulty controls shows only difficulties that received votes and the voters' avatars. Difficulty confirmation requires all active participants' votes and host confirmation. Offline menus keep their original flow.
- Voting text uses translation keys from the thirteen-language CSV and compiled translation resources. See [testing status](docs/testing.md#unreleased--bounded-synchronization-issue-112) for the selection/layout and local dual-process evidence.

- Replaceable battle motion no longer switches to the reliable channel when it grows. Motion larger than 1,149 bytes, including its room prefix, uses bounded unreliable fragments; the 51-byte authenticated LAN/NAT envelope still fits a 1,200-byte datagram. Spawn, damage, baseline, reward and other reliable events retain their existing delivery semantics.
- Each recipient holds at most one active motion frame and one latest replacement. The sender shares a per-pump allowance of 28 fragments, 32 KiB and a 1.5 ms cooperative processing budget. Incomplete frames expire after 500 ms; fragment counts, sizes, serials and duplicate packets are checked before assembly. No partially assembled state reaches the battle decoder. Extremely large or repeatedly incomplete motion frames can be discarded rather than accumulating latency; this does not guarantee delivery over a bad connection.
- Persistent third-party Mod state uses round-robin fanout with per-flush limits of 8 messages, 32 KiB and a 1.5 ms cooperative budget. Unsent state coalesces to the latest revision, failed sends remain pending, and encoded state is reused across recipients. These limits apply to persistent state, not to one-shot game events. Account/session tokens remain recipient-specific and host changes invalidate cached envelopes.
- Native battle synchronization with per-player views retains shared-prefix encoding and bullet-interest filtering even when the optional Worker is requested. The unused native-path Worker is closed; other supported Worker paths keep their existing policy. This avoids skipping interest filtering and does not assume that either language is universally faster.
- Membership reads share one snapshot within a session pump; checks outside that pump still query the transport. Lobby layout requests are driven by viewport/content changes and coalesced instead of being scheduled by every periodic refresh. Existing translated text and gameplay rules are unchanged.

The wire protocol is now **12** for the bounded delivery and revised selection state. All participants must run a compatible build; older protocols are rejected during compatibility negotiation. Session diagnostics expose motion queue/assembly counts, sent bytes, superseded/expired frames, and Mod-state scheduling counters. Budgets are cooperative, not hard real-time deadlines: a single transport call cannot be preempted. This work is not a tagged release and does not establish cross-device Steam/NAT or eight-player weak-network readiness.

## Changes in v0.4.73

- Unchanged outfits no longer generate a reliable appearance publication every second. A five-second fallback scan preserves support for mods without notifications; changed appearances, newly observed peers, expired peers and battle epoch changes invalidate delivery tracking. Failed sends remain pending. Dependent mods can call `NetPotato.mark_appearance_dirty()` after changing the local character or outfit; feature-detect `appearance_change_notification` in `NetPotato.contract()`.
- Accepted player poses reuse their collision shape while the radius is unchanged. A radius change creates a new shape instead of mutating a shape retained by an older pose.
- Contact collection skips the projectile pool when no remote target can be hit, and uses conservative circular-projectile bounds before native shape collision checks. Unsupported shapes retain the native intersection path. Off-region circular projectiles no longer call damage getters.
- Lobby refreshes leave unchanged seats and layouts alone while still reacting to profiles, readiness, disconnections, latency, language and window changes. No new timers, native dependencies or wire formats are introduced.
- Local regression evidence: a one-minute unchanged-outfit fixture produces one reliable publication instead of 61; 1,001 accepted constant-radius poses share one collision shape. A synthetic 512-projectile/seven-target off-region fixture measured 2,845/3,452 microseconds median/p95 before versus 978/1,041 after on this machine. These are component measurements, not whole-game frame times, internet latency or cross-device validation. See [Testing](docs/testing.md).

## Changes in v0.4.72

- Invitation duration and recipient limits now use compact native-theme minus/value/plus controls instead of the default vertical spinner arrows. The centered number remains directly editable; Up/Down keys step the focused number, and unavailable minus/plus actions are visibly disabled at the limits.
- Input is committed on Enter, focus loss or invitation creation. Values remain bounded to 1–1440 minutes and 1–7 recipients; blank or invalid input restores the previous value. The controls react only to input signals and add no polling or per-frame work.
- UI regressions verify real pointer clicks, keyboard stepping, typed-input submission and the layout in thirteen languages at four window sizes. Invitation permissions, LAN behavior and network protocols are unchanged. See [Testing](docs/testing.md) for evidence and existing limitations.

## Changes in v0.4.71

- Steam-friend and invitation-code dialogs now use Brotato's native theme, panel, buttons and font resources instead of custom teal styling. Instructions appear immediately below the heading in a smaller wrapped font; friend names, field labels and numeric inputs use a consistent compact control font.
- The close button stays inside the background beneath the main action, outside the scrollable body. Content changes and window resizing recenter and fit the dialog; constrained friend names retain full-name tooltips and native selection feedback.
- Opening the dialog refreshes CSV-backed labels for the selected language. Local UI regressions cover both pages in all thirteen languages at four viewport sizes, actual pointer-close behavior, friend selection and configurable private codes. This UI fix does not claim new cross-device networking validation; see [Testing](docs/testing.md).

## Changes in v0.4.70

- The lobby follows the supplied portrait-card sketch: four columns and two rows, native game fonts and restrained dark panels. Every vacant portrait contains a small SVG invitation cross that rotates on hover or keyboard focus; the existing Steam-friend and invitation-code dialog remains the entry point. Smaller windows scroll vertically instead of squeezing text or controls outside their cards.
- Occupied cards show Steam profiles where available. LAN or unknown identities use a question-mark portrait and a short installation-derived guest alias. Names remain single-line and clipped, with the full name in a tooltip. Signal and millisecond text use the same quality color.
- Readiness is independent of the compatibility handshake. Guests toggle their own status; the host can mark a connected guest ready. Normal-run launch waits for all verified players to be ready and for retained disconnected seats to reconnect or be removed. These controls do not bypass character/map voting, checkpoint validation or original gameplay.
- Ready cards have green borders and a restrained animated edge highlight. Disconnected cards use red, preserve their seat for 60 seconds from detection, and can be removed earlier by the host. A reconnected guest must ready again. Presence is sampled four times per second and reliable updates are sent only when changed, with retry on failed sends; at most eight seats are retained.
- The grace period never delays existing host-loss detection or checkpoint recovery. Native mid-wave host recovery is still a checkpoint rollback, **not seamless migration**. Steam/NAT, physical LAN, actual overlay/profile callbacks and cross-device eight-player behavior still require real-device testing.
- New labels use the thirteen-language CSV and compiled translation resources; no translated UI text is embedded in scripts. Local UI, session and ENet loopback regressions are documented in [Testing](docs/testing.md).

## Changes in v0.4.69

- Normal `Main` combat keeps local movement immediate. A recorder runs after the original player's physics step and assigns sequence numbers to collision-resolved movement commands. The simulation host confirms those commands, and the client applies the confirmed position plus its still-unconfirmed movements without rerunning damage, collision callbacks, Stats or Mod effects.
- Movement history is a fixed 128-command ring. Each packet resends at most eight oldest unconfirmed commands; confirmation removes them without shifting the array. A missing acknowledgement is retried through subsequent replaceable movement packets. History exhaustion, teleportation or revival starts a new movement generation instead of growing the queue indefinitely.
- Remote player presentation uses an eight-snapshot ring, renders 100 ms behind confirmed samples and interpolates between the two surrounding positions. An underrun holds the newest known position rather than inventing movement. Enemy simulation, collision shapes and the local camera do not use this visual offset.
- Appearance data travels separately on the reliable channel. A large outfit or a full movement history no longer promotes routine player positions to reliable delivery. Only the simulation host receives the replay commands; other peers receive the lighter presentation snapshot. All movement and appearance messages remain bound to the current battle epoch and checkpoint.
- Network protocol **10** is required on every participant. This is cooperative movement confirmation, not a second host-side implementation of arbitrary native or third-party physics. Local movement still uses the actual installed game and Mods. Native mid-wave authority loss retains the existing checkpoint-recovery boundary.
- Deterministic tests cover correction/replay, acknowledgement loss, duplicates, reordering, stale epochs, packet budgets and bounded histories. A two-process ENet test loads original `Main` waves 1–3 with separate shops and verifies movement acknowledgement and remote presentation. These are local tests, not cross-device Steam/NAT or internet-latency claims. See [Testing](docs/testing.md).

## Changes in v0.4.68

- Native LAN combat no longer immediately discards its checkpoint when the ENet server disappears without a departure announcement. Before a failure, the current server distributes a private recovery reservation to the original combat participants. The designated surviving participant can reopen a LAN room; the other expected survivors rediscover it and must pass the normal compatibility handshake before checkpoint loading resumes.
- A reservation remains stable while its roster and exclusions are unchanged. Recovery validates the previous room, expected owner and survivor roster, preserves removals, and keeps the original twenty-second deadline across discovery/connection retries. It does not silently start an independent run if the expected survivors fail to reconnect.
- Local regressions cover a real two-process ENet disconnect during original `Main` combat, loading a replacement `Main` from the confirmed wave checkpoint, a running wave timer and personal-save restoration. A separate three-member ENet test checks both surviving sessions, invalid reservations, compatibility gating, retries and timeout cleanup.
- The invitation popup now uses the lobby's dark rounded panels, native font and restrained accent colors. Its close action handles pointer release in the popup itself and Escape, and a UI regression clicks the rendered close-button bounds and verifies that the invitation popup closes without leaving the room. This does not claim a manual hardware-mouse or Steam overlay test.
- This is checkpoint rollback, **not seamless migration**: progress after the confirmed checkpoint can be lost. Physical LAN broadcast/firewall behavior, partitions, simultaneous loss of the designated successor, and automatic ghost/shop re-entry for returning players remain unverified or unfinished under Issue #93. A newly recovered room has a new private invitation; old invitations do not grant access to it. No Steam/NAT migration claim follows from these local tests.

## Changes in v0.4.67

- Native wave results now remain in an in-memory per-recipient outbox until the recipient confirms acceptance. A failed initial send no longer aborts an otherwise valid local settlement. Retries reuse the frozen room-framed bytes, back off from 250 ms to at most one attempt every two seconds, and stop on acknowledgement, departure, blocking or room exit. The queue survives combat-scene cleanup, not a process crash; restart recovery still uses checkpoints.
- Accepted results are remembered independently of the combat scene. An exact retry receives another acknowledgement without applying damage, rewards, statistics or scene transitions twice. Unknown results still require the current authority, checkpoint, epoch, event ordering and a live combat stream; accepted-result receipts are bounded to eight entries.
- The two-second motion-packet freshness limit no longer rejects a reliable end-of-wave result arriving within the existing ten-second combat-stream silence allowance. This does not extend that allowance or permit old motion frames to revive an expired stream.
- A new two-process `shop-finish` regression discards results for over three seconds and loses the first acknowledgement, then verifies original `Main` combat, separate shops and matching wave-2/wave-3 checkpoints. These are local transport-fault simulations, not physical Steam/LAN/NAT reliability measurements.
- Automatic battle-ghost/shop re-entry and native LAN transport migration remain unfinished acceptance work under Issue #93. This release does not claim seamless host migration or automatic restoration of returning players.

## Changes in v0.4.66

- A live local combat authority no longer disconnects itself because its frame-processing deadline elapsed. Its stream lifetime follows the actual scene; a freed or retiring spawner still invalidates it.
- Remote combat streams allow up to ten seconds without an accepted frame, instead of terminating after two seconds. The separate two-second motion-packet age limit remains unchanged: delayed, malformed and duplicate motion packets cannot keep a stream alive. This bounded tolerance is not seamless recovery after an arbitrarily long outage. Reliable end-of-wave results have separate handling starting in v0.4.67.
- Two independent game processes now verify checkpoint rollback with two survivors after the former authority disappears, reloading real `Main` scenes and retaining separate inventories. The same fixture discards traffic for 2.6 seconds and verifies that player synchronization resumes.
- A real reward-selection regression holds the client's native upgrade choice for 33 seconds while the other player waits, then completes shopping and continues through wave 3. This does not establish automatic ghost/shop re-entry or physical-network reliability; the remaining limits under v0.4.65 still apply.
- The independent ENet LAN regression also passes original waves 1–3, separate shops, invitation address fallback and personal-save restoration. It runs on one machine, not on a physical LAN; native LAN transport migration is still unverified.

## Changes in v0.4.65

- The shop after wave 19 holds a normal/endless vote before anyone can ready up. A majority decides after a short host-decision window; a tie keeps the normal run. The host can explicitly choose either outcome or abstain without blocking the other participants' votes. Normal mode finishes after clearing the wave-20 bosses; endless mode can continue beyond that wave.
- Native combat now distinguishes a completed wave from a completed run. An entire team dying on or before wave 20 loses; dying after wave 20 records a win. A separate results page lists each original participant's recorded enemy damage and deaths, without writing the online run into personal progression. Death counters survive checkpoint reloads without counting the same death again.
- Finishing one player's rewards no longer starts a 30-second whole-match failure timer. Other players may continue reading or making selections; connection liveness remains a separate check. A sole remaining player can confirm the next wave without waiting for nonexistent peers.
- A compatible participant leaving no longer automatically destroys native combat. Losing the combat authority restarts from the agreed, locally saved wave checkpoint, including the normal/endless decision and available statistics. **This is a rollback, not seamless mid-combat authority migration.** It can lose progress since the checkpoint. Automatic mid-wave ghost re-entry, automatic re-entry into an already-open shop, split-network recovery and cross-device authority migration are not established capabilities of this release.
- Steam avatar callbacks update an open invitation list in place, preserving selected friends. New voting and results labels use the existing thirteen-language CSV and generated translation resources, not translated strings in gameplay scripts.

The lifecycle regressions use the real game `Main` and native shop scenes with controlled/local transports. They do not certify a full uninterrupted twenty-wave playthrough, real Steam/NAT connections, or eight physical machines. See [testing and remaining limits](docs/testing.md).

## Changes in v0.4.64

- Online native combat now owns Escape handling before the original pause menu can process it. Hosts and clients can inspect their inventory without globally pausing or leaving the room; offline pause behavior is unchanged.
- The lobby uses eight equal portrait cards in four columns and two rows, with the host first. Vacant portrait frames contain a small animated SVG **+** for Steam-friend or invitation-code sharing, rather than a separate invitation button. A guest toggles their own readiness; the host can mark a connected guest ready or remove a disconnected seat before its 60-second grace period expires.
- Hosts can select one or several Steam friends from the invitation chooser. Accepting a Mod-issued invitation automatically obtains permission from the current host and performs the normal compatibility checks, without asking the guest to paste a room key. A cold start queues the invitation until the startup Mod manifest is ready.
- Shareable Steam invitation codes have a configurable lifetime of 1–1,440 minutes and a limit of 1–7 distinct guests. Retries by the same admitted guest do not consume another place. Friend invitations are bound to their intended recipient. Revoking invitations or changing the host invalidates unused grants. Existing LAN invitation codes retain their original room lifetime; the Steam ticket controls are disabled for LAN rooms.
- Invitation tickets are temporary bearer credentials, not encrypted messages. Do not post them publicly. Revoking an invitation does not evict an already admitted player; use the seat moderation controls for that. Raw invitations from an external Steam overlay without a Mod-issued grant cannot bypass private-room admission.

These changes have local automated coverage. Real Steam friend delivery, cold-start launch behavior and cross-device connectivity still require testing with separate Steam accounts and machines; simulated callbacks do not establish those results.

An experimental Brotato online-co-op research Mod. It provides **private Steam and LAN rooms**, one independent game client per player, compatibility checks, native character/weapon/difficulty selection, synchronized native combat, and local checkpoint recovery. It does not require a public room browser or a self-hosted cloud game server. Native runs remain incomplete; see the limitations and validation scope below.

The room opens in a large rounded panel with a margin on every side. **Collapse** shrinks the panel into the top-right signal button without disconnecting. Click anywhere on that button or select **Online Co-op** again to expand the same panel. The button shows network round-trip time to the current host: **0 ms** with three green bars for a local host, measured ping for a remote host, or **-- ms** without a reading. **Leave Room** plays a short TV-style power-off animation before disconnecting. Changing scenes outside the online flow can still end the session.

Living remote teammates appear as translucent copies of their character sprites and outfits, with a character-name label. Sprite resources must exist on both clients; missing textures use a potato fallback. After defeat, move with the usual controls to explore as a ghost. **Q / E** cycle through living teammates; **F** switches between following and free movement. Losing a target returns you to free movement. Your camera follows one subject and does not zoom out to fit the team. Ghosts cannot attack, collect drops or attract enemies. Practice uses potato icons.

During an online native run, **Esc opens and closes the local pause menu without pausing the shared world or disconnecting**. Use the menu's explicit exit action to leave the run. Original offline single-player and local co-op pause behavior is unchanged.

Characters and starting weapons are **independent personal choices**. Circular avatars mark character selections in the original character grid. After everyone selects a character, a two-column, vertically scrolling map ballot opens; the host explicitly confirms the result. Each player then selects a weapon and immediately enters their original difficulty page, where a vertically scrolling list shows only difficulties with votes. Difficulty confirmation requires all active participants' votes and an explicit host confirmation. For map and difficulty ballots, the highest vote count wins and tied leaders are chosen randomly; the host may veto an option or override the result with their own selection before confirming. If every proposed option is vetoed, players must choose another option. All participants need the selected content installed; shops and player inventory remain independent. Offline menus retain the original flow.

[Download the release](https://github.com/CYoJkoY/Yoko-NetPotatoProbe/releases/latest) · [Build history](https://github.com/CYoJkoY/Yoko-NetPotatoProbe/actions/workflows/release.yml) · [Report a problem](https://github.com/CYoJkoY/Yoko-NetPotatoProbe/issues)

## Core audit — v0.4.63

- The online pause menu blocks local movement without stopping player physics. Speed decay and combat updates continue; closing the menu preserves earlier movement/physics locks and never re-enables a dead or cleaning-up player.
- Remote players remain visible as a default potato when all transmitted outfit resources are unavailable locally. Valid outfit parts and character captions are preserved, without changing the transmitted appearance.
- Remote rendering reuses its removal list, translates character captions only when their key or language changes, and retains the existing avatar and outfit on unchanged frames. These changes do not alter the wire protocol or introduce another worker round trip.
- Regression coverage includes original Main combat, local pause isolation, remote living/ghost transitions, packet-loss and settlement guards, and two local ENet processes advancing through waves 1–3 with separate shops. See [testing evidence and limitations](docs/testing.md); same-machine checks do not establish cross-device Steam/NAT/LAN performance or universal third-party Mod compatibility.

## Localization

All player-facing Mod text uses translation keys. `translations/NetPotatoProbe.csv`
is the single editable catalog: one `key` column followed by exactly thirteen
language columns: English (`en`), Simplified Chinese (`zh`), Traditional Chinese
(`zh_TW`), French (`fr`), German (`de`), Spanish (`es`), Italian (`it`), Portuguese
(`pt`), Russian (`ru`), Polish (`pl`), Turkish (`tr`), Japanese (`ja`) and Korean (`ko`).

At startup the Mod registers the thirteen bundled `NetPotatoProbe.<locale>.translation`
resources with Godot's `TranslationServer`; it never parses the CSV at runtime.
Menus follow the game's language. Network compatibility reasons carry keys and
formatting arguments, so the receiver displays them in its own language. Steam
names, IDs and Mod identifiers remain user or technical data, not translations.

After editing the CSV, run `verification/build_translations.gd` through the project's
locked Godot 3 runner. Commit the regenerated resources and
`verification/translation_resources.json` together. Run
`python verification/check_translations.py` to check locale columns, missing keys,
format placeholders, inline scene text and resource checksums. The release build
runs this check and includes both the CSV and all thirteen `.translation` files.

## Start a private game

1. **Everyone:** Install the same trusted `NetPotatoProbe-<version>-bundled.zip` in Mod Loader's `mods` folder and enable it. Keep the ZIP intact, with only one version installed. Use matching game builds, DLC and enabled Mods. Restore your normal launch options if you previously used the isolated test script. No NetPotato launch options or separate EXE download are needed.
2. **Host:** Open **Online Co-op** from the main menu. The Mod collects its compatibility manifest once during startup; opening this page reuses the cached result. Choose **Steam** for Internet play or **LAN** for a trusted local network. Create a private room and select the **+** tile. Choose Steam friends (one or several), or create and privately share an invitation code. Steam codes let you choose their lifetime and number of guests.
3. **Guest:** Copy the entire code, open **Online Co-op** and select **Join from clipboard**. The code selects the transport. You can also paste into the invitation field. Do not enter a separate IP address, room number or Steam ID.
4. **Host:** Wait for mutual verification and a latency reading, then select **Start Run**. Each player chooses their character and weapon using the original menus; the host chooses the shared zone and difficulty. The game loads the original battle scene, not the synthetic practice arena. For an unfinished session, see [recovery](#resume-after-everyone-exits).

Steam handles Internet routing, including direct or relay connections where available. The Mod never lists public rooms or forwards ports. Invitations sent from the **+** tile include a temporary, recipient-bound permission: accepting one requests admission from the current host and performs the normal compatibility checks automatically. No separate code is needed for that path. Privately shared codes remain available for non-friends. External overlay invitations without a Mod-issued permission cannot bypass the private-room check. Actual delivery and admission still need a two-PC Steam test.

Online co-op remains experimental. Private rooms start the original character, weapon and difficulty menus followed by native Main combat; the separate practice arena is a diagnostic mode, not a substitute for normal runs. Local two-client ENet tests cover original Main waves 1–3 and independent shops, but not every vanilla shop path or real Steam validation of all eight seats. The lobby follows the game's language through the thirteen bundled translation resources.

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
| Idle LAN lobby succession, sudden idle-host disconnect, fresh invitation secret, preserved removals and reconnection UI | Three session instances on loopback, plus the development menu regression; not physical LAN or seamless mid-combat migration |
| Eight-seat LAN queues, delivery and memory | [Local profiles](docs/testing.md#lan-memory-profiles) separate engine startup from traffic and room teardown. Closing a room clears its counters and sample history. |
| Compatibility checks, movement, host handover and checkpoint recovery | Local simulations with up to eight participants |
| Separate path comparison experiment (not enabled in play) | ENet loopback against simulated Steam with injected delay |
| Disk recovery with a different coordinator, delayed receipts and a failed write | Two and eight simulated players, separate write and restart processes |
| Native combat, individual shops after waves 1 and 2, and entry into wave 3 | Two development processes on one machine, with game saving disabled |
| Isolation of vanilla progress and run data during native tests | Development runtime with Mod Loader extensions enabled |

Non-friend invitation delivery, cross-machine P2P traffic, route comparison, real Steam host migration and recovery on real Steam clients still need testing. Eight seats describe the current lobby limit, not a measured player count. Optional independent NAT traversal is experimental: a direct path is not guaranteed to work or be faster than Steam relay transport.

## Mixed Steam, LAN and NAT routes (local validation)

Create a **private Steam room** and share its invitation as usual. The same room
can contain Steam-only, LAN-direct and NAT-direct peers simultaneously. Every
participant still needs Steam and must pass room membership and compatibility
checks. **Steam remains the reliable control and event path**, regardless of
the preferred route for replaceable battle motion.

- Choose **Auto**, **Steam**, **LAN** or **NAT** in the lobby. A member's route
  control overrides your default preference for that pair only.
- Each row exposes independent Steam, LAN and NAT RTT readings. Pending or
  unavailable paths never display a fabricated zero. Switching paths clears
  old motion pacing and clock samples.
- **Auto** compares RTT, jitter and recent probe failures for each peer pair.
  While the current path is healthy, a challenger must score at least 12 ms
  better on two distinct replies. Repeated frames do not count as new readings.
  When the path becomes unusable, Auto takes the best measured alternative
  without waiting for two more replies. Steam carries motion if no direct
  route qualifies or manual preferences conflict. Other peers keep their routes.
- Direct paths retry in the background. Identical candidate lists do not
  restart a handshake. A recovered path needs fresh measurements before use.
- LAN candidates are private IPv4 interfaces. NAT uses bounded, asynchronous
  public STUN discovery on the same UDP socket as direct gameplay, then
  exchanges candidates and proves both endpoints through the private room.
  STUN services see the public address and discovery traffic. Direct peers
  learn each other's advertised addresses. This is not anonymous networking.
- Direct motion and RTT probes use directional HMAC-SHA256 authentication.
  The key and fresh offer nonces are bound to both room members. This rejects
  invalid frames; **it does not encrypt gameplay traffic**.

No port-forwarding or separate signaling server is required. Symmetric NAT,
carrier-grade NAT, firewalls, IPv6-only networks and inaccessible STUN services
can prevent direct links. Steam then carries the traffic. Offline ENet LAN
rooms are a separate session type, not unauthenticated members of a Steam room.
Physical mixed-network and eight-player tests remain pending; loopback tests
are not evidence of successful Internet punching. See the
[networking design](docs/multi-link-plan.md) for boundaries and invariants.

## Third-party Mod integration

Matching game, content, Mod versions and file hashes remain mandatory. Matching
files **cannot automatically synchronize arbitrary AI, custom physics, local
timers, random generators or UI interactions**. Content using the existing
authoritative game hooks has the best chance of working, but still needs
testing. Custom shared state needs an explicit integration, similar to a
multiplayer-aware Mod rather than automatic object copying.

`session/netpotato_api.gd` exposes a version-1 facade independent of the
selected network route. Declare channels before creating or joining a room;
channel names and schema versions participate in compatibility checks. Up to
32 channels are supported, with an 8 KiB JSON-state limit per channel. Names
must be valid identifiers; use your Mod's namespace to avoid collisions.
Payloads accept bounded dictionaries, arrays, strings, booleans and finite
numbers, not Godot objects or `instance_id` references.

Use `NetPotato.api_version()`, `NetPotato.contract()` and
`NetPotato.session_info()` to feature-detect the interface without reaching into
the session node. The contract is intentionally small and additive: transport
selection is owned by the room session, shared channels are optional, and a
dependent Mod must continue to work when the API is unavailable. Do not call
`publish` from `_process`; bind low-frequency state or publish only on a real
game-state transition.

An installed dependent Mod can bind its state with two methods:

```gdscript
const NetPotato = preload("res://mods-unpacked/Yoko-NetPotatoProbe/session/netpotato_api.gd")

var current_stage := 0

func _ready() -> void:
    call_deferred("_register_online_state")

func _register_online_state() -> void:
    NetPotato.bind_state("Example_CustomState", 1, self, "get_shared_state", self, "apply_shared_state")

func get_shared_state() -> Dictionary:
    return {"stage": current_stage}

func apply_shared_state(data: Dictionary) -> void:
    current_stage = int(data.get("stage", current_stage))

func _exit_tree() -> void:
    NetPotato.unbind_state("Example_CustomState")
```

The **room owner**, which can differ from the combat host, polls bound state
every 250 ms. Only changed states are published. Reliable fanout retries failed
queues and includes new compatible members; receivers reject stale revisions
and states from non-owners. A new owner adopts the latest accepted state under
a fresh revision token. This interface is for low-frequency shared state, not
movement, arbitrary remote method calls or high-frequency projectiles.
Rebinding a declared channel during a room immediately seeds its applier with
the latest cached state, so scene replacement does not wait for a new change.

The session network pump keeps a fixed 20 ms cadence independent of the frame
rate: a late frame advances the schedule by whole intervals instead of
resetting it, and a stall does not produce a catch-up burst. Each tick also has
a receive budget of at most 64 Steam or 128 LAN packets, 256 KiB and 2 ms of
processing. A tick that reaches a limit leaves the remaining packets queued
for the next tick instead of freezing the game; nothing reliable is dropped.
Direct-route probing uses the same budget. `NetPotato.network_diagnostics()` reports ticks,
skipped intervals, the slowest pump, and the receive budget's packet, byte,
deferred-tick and p95/p99 cost.

Advanced integrations can use `register_channel`, `publish`, `read` and
`connect_state`, and inspect `is_online`, `is_room_owner`, player identities
and compatible peers. The facade returns safe defaults when the installed Mod
is disabled or no room exists. Shared channels are in-memory; they are **not
automatically part of native checkpoints**, and cannot make native mid-combat
host migration seamless.

## Private LAN mode (local validation)

Use a LAN invitation when **everyone** is on the same local network. For a
group that also includes Internet players, create a **Steam room** and use
Auto or LAN for nearby peers instead. Offline LAN rooms do not bridge to Steam.

Up to seven guests can join one host. A disconnected guest can reuse a valid
invitation once the host has removed the old connection. Duplicate identities
and players removed by the host are rejected. Rejoining a room does not by
itself restore an interrupted battle.

New LAN codes carry the private-room secret and up to eight local IPv4 address candidates. Treat the whole code as a credential; encoding does not encrypt it. Copying a code opens the host's discovery listener. Joining first tries bounded broadcast discovery on UDP `27463`, then tries the embedded addresses if discovery fails. Discovery uses a random challenge and a keyed proof rather than sending the secret. ENet on UDP `27462` still requires a separate membership and compatibility check. The address fallback does not bypass firewalls, network isolation or VLAN boundaries. Older address-free codes still depend on discovery. Steam invitations never start LAN discovery.

LAN uses a host-relayed ENet star topology. In an idle, fully verified lobby, a host who leaves through the room UI can offer succession to the next member. Remaining clients reconnect automatically, repeat compatibility checks and use a newly derived secret; old invitations become invalid and removed players stay excluded. A collapsed room keeps its return control during reconnection and displays an unavailable RTT rather than a fabricated reading. This is a new lobby, not seamless continuation of combat. Sudden host loss, departure during combat or recovery, and restoration of the original owner's permissions are not covered by this LAN succession path.

Independent LAN rooms have no Internet NAT traversal and no encryption of gameplay packets. The room key is challenge-checked but must be shared privately; this handshake is not a substitute for transport encryption. Windows Firewall, Wi-Fi client isolation, VLAN routing and multiple network adapters can prevent reconnection. The LAN identity is local to the installation, not an authenticated Steam identity.

If discovery times out, confirm both PCs share the same broadcast domain and permit Brotato on the private network, or create a new Steam room and send its code. There is no automatic Internet fallback from a private LAN invitation. Never forward these ports to the Internet.

## Battle updates (protocol 8)

Replaceable native motion frames use a **v1 binary envelope**: a bounded JSON metadata header followed by variable-length integer enemy deltas and bullet positions. Reliable combat events, damage, drops, wave completion and recovery remain the existing validated JSON messages. Unknown binary versions, truncation, trailing bytes and invalid coordinates are rejected, not reinterpreted as JSON. The Steam and LAN receivers dispatch decoded motion directly without serializing it back to JSON. The optional C# worker treats this envelope as opaque bytes; it does not become a combat authority.

Without the optional worker, native motion is selected per recipient. Far-away bullet positions may be omitted when a recent player pose is available, using a 1,600-pixel radius plus 350 ms of measured bullet travel. New, fast or uncertain bullets are retained; poses older than 250 ms disable culling. Reliable refreshes and authoritative collision/damage remain complete. **Enemies are not culled**: their identity baseline, targeting and lifecycle still require the complete roster. The worker keeps its existing shared-frame path rather than multiplying IPC requests for recipient variants.

Practice movement prediction exposes a bounded 128-sample correction-distance window (mean, p95, hard corrections and pending inputs). It remains visual-only, with the existing 250 ms prediction horizon and 100 ms correction fade. Native combat uses a separate movement contract: the original player moves immediately, collision-resolved movement commands are sequenced and confirmed by the simulation host, and the client replays only unconfirmed displacement. It never reruns native Stats, collisions or Mod effects. Teleports, revival and history exhaustion rebase the bounded history. Native AI/state cannot yet be reconstructed safely during mid-wave host handoff; checkpoint/reduced-roster recovery is the supported boundary.

Local v0.4.35 measurements: the mixed native codec fixture is 499 bytes versus 692 bytes of JSON (27.9% smaller). The GDScript codec round trip measured roughly 277/303 microseconds median/p95 versus 61/67 for JSON on this machine: compact encoding saves bandwidth, **not a demonstrated CPU speedup**. The prediction trace at 30 FPS and 100 ms snapshot delay reduced mean visual distance from 56.09 to 15.39 pixels. These are scripted local fixtures, not internet latency claims. Commands, limits and the cross-device checklist are in [Testing](docs/testing.md).

The host sends a reliable full practice state about once a second. Native combat sends one every tenth sample and on contact, drop or consumable events. Each intervening packet describes the current roster relative to that full state, **not** the preceding packet. An unchanged enemy costs one birth ID; a moving enemy needs only its ID and coordinates. New or otherwise changed enemies use complete rows. Omitted enemies disappear. Native bullets still use complete samples. In practice, omitted player rows come from the same anchor.

Guests ignore updates with a missing or stale anchor. Losing one motion packet does not break the next one. If a guest cannot expand a delta, it asks the host for a full baseline, at most once every 500 ms, so a lost anchor heals itself instead of waiting for the next scheduled full frame. Recovery writes use full confirmed state, never a delta. An authority change resets practice baselines. This does not add mid-wave migration to native combat.

- Each guest gets its own motion rate. Probe jitter of 35/80 ms or one/two missed probes reduces delivery to every second/third replaceable sample. A timeout or two consecutive failed sends also triggers the slow rate. Clean replies below 20 ms jitter restore one step at a time. Changing routes resets the rate.
- Input, reliable refreshes, events and save coordination do not wait for motion slots. The host simulation keeps its normal cadence. This is application-level pacing, not a measurement of available bandwidth.
- Remote enemy playback adapts to sustained packet spacing, jitter and clock samples. A short gap permits at most 50 ms or 32 pixels of visual lead, fading back to the confirmed position after 200 ms of underrun. Enemy collision bodies do not receive that offset. Remote native players instead use the fixed 100 ms interpolation buffer described above; they do not extrapolate beyond their newest sample.

**Local measurements, not internet benchmarks.** In a scripted 21-sample native trace with 128 enemies (three quarters moving), pre-compression JSON fell from 75,897 to 43,240 bytes (43.0%). A 100-sample two-player practice trace fell from 38,422 to 36,929 bytes (3.9%) with 81 worker requests, 10 reliable refreshes and 9 small packets. A separate synthetic 75-small/25-large workload made 25 worker requests. These are payload sizes before transport headers and retransmissions, not an RTT improvement. See `verification/sync_timing_tests.gd` and `verification/battle_backend_tests.gd`.

## Optional Windows snapshot compression

On Windows the combat host automatically tries the bundled .NET Framework 4.7.2 worker for replaceable snapshots of at least 320 bytes. Inputs, reliable events, shop transactions and saves do not pass through it. No manual extraction is needed. To opt out, use `--netpotato-no-worker`.

The build embeds the tested worker's SHA-256 in the packaged adapter. The adapter verifies `worker/NetPotato.Battle.exe`, caches a digest-named copy under `user://NetPotatoProbe/worker` and checks it again before starting it. This detects mismatches, not a malicious replacement of the entire Mod. Only install trusted releases; compare the ZIP with the release checksum if in doubt. Source checkouts do not automatically start an unpinned worker.

The host sends snapshots to one local process over a loopback socket. A missing executable, wrong digest, failed handshake, disconnect or late reply falls back to ordinary packets. The game polls for replies with a 50 ms deadline. Leaving closes the socket. The worker also exits after 30 seconds without a request. No worker runs for solo play or local co-op.

**Tradeoff:** a local 128-row test reduced a 3,277-byte packet to 1,112 bytes. The median worker round trip was 94 µs (p95 211 µs), versus about 50 µs on average for Godot's built-in gzip alone (1,009 bytes before framing). These are 100 local samples with immediate polling. Normal play can add a frame of scheduling delay. This option saves bandwidth on compressible packets; it is not a lower-ping mode.

The open-source [BrotatoOnline](https://github.com/xx666zz/BrotatoOnline) is a structural reference for separating LAN and Steam transports and using ENet channels, polling and transfer modes. Its discovery and transport choices are not proof that this Mod has equivalent behavior. Mixed direct routes in a Steam room are described above; an offline private LAN room remains a separate ENet session.

## Open Online Co-op from the main menu

With NetPotatoProbe enabled in Mod Loader, launch Brotato with your normal launch options. Select **Online Co-op** just below **Start** with the mouse or the menu's usual confirm action. The Mod collects and hashes its compatibility manifest once during startup; opening the private lobby reuses that cached result instead of starting another scan. The button does not create a room. Steam networking selects the private Steam path; without Steam, the panel can use private LAN when ENet is available. No function key is reserved.

The lobby opens from a central beam. Restoring it from the top-right latency button reuses the same panel and connection. Eight seats wrap into rows, with the room owner first and your own seat marked separately. Steam portraits and names appear when available; otherwise the seat uses the player ID. Remote latency is measured from this client, not a third party. The local seat has no network round trip. Hover over a remote reading for route details.

Only the owner sees **Kick** on other players' seats. In Steam rooms **Block** also saves the player's Steam ID and display name under `user://Yoko-NetPotatoProbe/blocked-<account>.json`. This is a local, per-account Mod setting, not a Steam block or cloud sync. It applies while you own a Steam room, including after taking over. The **Block list** lets you remove an entry for future rooms. Unblocking does not undo an existing room kick. Standalone LAN identities are not Steam accounts and support room kicks only.

After the startup manifest is ready, follow [Start a private game](#start-a-private-game). Joining still checks the cached game, protocol and Mod compatibility data against the room. The isolated test below is for developers only.

### Compatibility with custom menus

The button follows the Start control rather than a fixed screen position. The main menu extension also tries Options and Quit if Start is unavailable. It does not copy another button's callbacks, change its focus links or forward menu clicks between PCs. The lobby will not open over an existing modal.

Mods replacing the main menu can call `netp_mount_online_button(menu, anchor)` on `/root/ModLoader/Yoko-NetPotatoProbe` after their title screen becomes the current scene. Pass the menu control and an existing button inside a box or grid container. The call returns the existing or new button, or `null` for an unsupported layout. A replacement title scene must inherit `TitleScreen` or use the path registered in `MenuData.title_screen_scene`. Custom gameplay interactions still need separate multiplayer testing; matching manifests alone do not synchronize them.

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

`0 ms` on the local host means there is no network hop to the game authority. It does not measure local processing time or ping to Steam. Owning the room does not override a remote combat host's measured RTT. Changing Steam routes clears the old measurement; changing combat hosts selects the new host's peer probe. Hover over a remote signal for recent probe counts, timeouts and average RTT variation. Remote RTT includes queueing and game-loop scheduling. A probe timeout is not a measurement of gameplay packet loss.

The icons share a Magpie-generated source glyph for consistent outlines and geometry. To rebuild the five-state atlas, install Pillow in your development environment and run `python verification/build_signal_icons.py`. This is an artwork build step only; players do not need Python or Pillow.

## Isolated Steam test (developers only)

Use two PCs first. Each needs an online Steam account that owns Brotato, the same game build, matching DLC and enabled content, and the **same release ZIP**. To test non-friend invitations, use accounts that are not Steam friends. You do not need to install a separate Steam library, subscribe to a Workshop item or edit the game directory.

### 1. Verify and extract the release

On each PC, open [Releases](https://github.com/CYoJkoY/Yoko-NetPotatoProbe/releases) and download the same `NetPotatoProbe-<version>-bundled.zip` and matching `.zip.sha256` into a fresh `C:\Tests` folder. Use the named assets, **not** GitHub's source archives.

Run this in PowerShell. It checks the archive before extracting any launch script and prints a single line for Steam:

```powershell
$version = Read-Host 'Downloaded version without the v prefix (for example, 0.4.39)'
$zip = "C:\Tests\NetPotatoProbe-$version-bundled.zip"
$expected = ((Get-Content -LiteralPath "$zip.sha256" -Raw -ErrorAction Stop) -split '\s+')[0]
$actual = (Get-FileHash -LiteralPath $zip -Algorithm SHA256 -ErrorAction Stop).Hash
if ($actual -ne $expected) { throw 'Checksum mismatch. Download both assets again.' }
$folder = $zip -replace '\.zip$', ''
Expand-Archive -LiteralPath $zip -DestinationPath $folder -ErrorAction Stop
$mod = Join-Path $folder 'mods-unpacked\Yoko-NetPotatoProbe'
$options = "--disable-mods -s `"$mod\verification\steam_tree_smoke.gd`" `"--netpotato-zip=$zip`" --netpotato-sha256=$actual --netpotato-lobby"
$options
```

Keep both the ZIP and its extracted folder. Steam runs the external startup script, which checks the ZIP again and mounts it for this process only.

### 2. Open the lobby

In **Steam → Library → Brotato → Properties → General → Launch Options**, save your current options, temporarily replace them with the printed line, then start Brotato through Steam. The lobby opens directly. No room is created until you ask for one.

This isolated launch disables other mods. It tests the packaged mod and the game's Steam callbacks, not Workshop discovery or your usual mod list. Choose **Leave Room** to end the test; collapsing the panel keeps it running. **Restore your previous launch options when finished.**

### 3. Invite a player

Before joining, the action row shows room creation and invitation controls. The owner can share a single invitation code rather than exchanging SteamID64 and a separate room key. The code identifies the private lobby and carries its room key; it does not make the room public.

1. **Owner:** Select **Create**, then select **Copy private invitation code** and send the clipboard contents privately.
2. **Guest:** Paste the code into the invitation field or leave it empty and select **Join from clipboard**. Steam lobby metadata and the room key are checked before joining.
3. **Both:** Wait for mutual compatibility verification and a round-trip reading for the other player. Repeat with each guest before starting.

Invitation codes use a versioned `NP1.` representation, expire after 24 hours, and are **encoded, not encrypted**. Treat a code like a bearer credential: anyone who receives it can try to join that room while it remains valid and the room is open. The code is not stored by the Mod, and parsing clears its input field after use. The Mod does not write the plain key to logs, checkpoints or lobby metadata. Avoid sharing screenshots of the code or unredacted logs. Closing the room invalidates its room-bound key; copy a fresh code for each new room.

If a code leaks, use **Invalidate old invitation** while alone in an idle room and send a fresh code. During an active session, leave and create a new private room instead. The mod clears a matching clipboard entry after a successful join request from the clipboard, owner key rotation or panel removal. It leaves unrelated clipboard contents alone and cannot erase clipboard history or copies in chats.

### 4. Play or resume

After everyone passes verification, the owner can select **Start Run** to enter the original selection menus, or **Resume Practice** for legacy checkpoint recovery. Starting a new run can replace the previous shared progress for this group. The synthetic practice harness is no longer the normal room start action.

- Find your character by the green ring. Use your usual movement controls or a stick. Shooting is automatic. A downed player can watch until the timer expires or everyone falls.
- Open room management to invite a returning player or remove a member. This stops your own input without pausing other players. Select the same control again to return to the arena.
- The starting roster is locked. New players cannot fill empty seats mid-wave. Select **Kick** on the player's seat to prevent re-entry to that room on cooperating clients; this is not a platform ban.
- Each room supports one practice session. Create a new room for another attempt.

## When a player disconnects

**The room owner manages invitations and removals. The simulation host runs combat.** These roles can move independently.

If the host leaves the Steam lobby, the owner selects a remaining original player to take over. Clients exchange in-memory snapshots and agree on a starting frame before play resumes. Expect a pause. If the latest frames conflict or a required peer does not reply, the session waits rather than guessing. A temporary P2P outage alone does not trigger a transfer.

To bring the original Steam owner back, send a fresh code from the current owner. Once verified, they can regain room management without moving the simulation back. Do not remove the original owner to test this path: have them leave voluntarily.

### Resume after everyone exits

1. During play, wait for the group save acknowledgement. A local save only confirms that one PC could read its own file back.
2. After restarting, create a **new** room and invite the same players with the new key. Keep the same game, content and mod versions. Each player needs their previous local data.
3. Once everyone passes verification, the new owner selects **Resume Practice**. Allow up to ten seconds for checkpoint comparison. The group uses the newest matching, unfinished checkpoint available to everyone.

Practice data lives in `user://Yoko-NetPotatoProbe/practice`, separately from vanilla saves. The mod rotates two local slots, normally attempting a save about every three seconds while everyone is present. If a write fails, the group may fall back to an older slot. Missing files, a changed roster or no shared checkpoint can prevent recovery. Steam does not run the wave while everyone is offline or hold a backup of these slots.

## Compatibility and network behavior

Version 0.4.46 retains protocol 9 and native motion envelope v1. The recipient interest filter now uses squared-distance comparisons for bullet visibility, avoiding one square root per bullet/recipient check while preserving the inclusive range boundary. This is an operation-count optimization, not a measured end-to-end frame-time claim. Older protocol-8 clients cannot join. All players need the same build, even when the protocol number matches. Finish any interrupted run on the original build before upgrading.

Version 0.4.47 keeps protocol 9. It makes the network pump frame-rate independent, bounds each tick by bytes and processing time as well as packet count, adds a guest-requested full enemy baseline when a delta cannot be expanded, lets bound Mod state be marked dirty instead of waiting for the next sample, and measures before using the optional worker. These changes are covered by simulated-transport and in-memory fixtures only; they do not add a measured internet latency improvement.

Version 0.4.50 keeps protocol 9 and native motion envelope v1. During native motion fanout, the common metadata and enemy rows are encoded once per frame; each recipient packet appends only that recipient's filtered bullet view. The prefix is built lazily only after a peer passes its send pacing check, and invalid prefixes retain the existing JSON fallback. Codec tests verify byte-for-byte equivalence with full encoding, including filtered bullet views. A local synthetic 512-enemy/512-bullet, seven-recipient microbenchmark measured median encode-and-build time at about 1.97 ms for seven full encodes versus 0.28 ms for one shared prefix and seven bullet tails (about 86% lower). This is a local CPU microbenchmark, not a whole-game frame-time result or an Internet latency claim. The path remains in GDScript; moving it to the C# worker would add IPC and process costs without evidence that it would improve this optimized workload.

Version 0.4.51 keeps protocol 9 and native motion envelope v1. The per-recipient bullet interest filter stores squared visibility limits during the shared observation pass and retrieves each limit with one dictionary lookup, avoiding repeated square roots. New or unobserved bullets still bypass omission, preserving the existing conservative fallback. Exact output equivalence is checked against the previous filter across seven recipients and lifecycle/boundary cases. A local synthetic 512-bullet, seven-recipient benchmark measured median filter time at 1.449 ms legacy versus 0.853 ms optimized, with observation time at 0.292/0.300 ms and combined time at 1.765/1.158 ms (about 34% lower). This is a narrow same-machine CPU microbenchmark, not whole-game frame time, network latency or proof of better internet connectivity.

Version 0.4.52 keeps protocol 9 and native motion envelope v1. A receive-path regression test found that shared-prefix binary motion packets bypassed the room-ID envelope, so a valid recipient rejected the packet before decoding it. Native motion fanout now adds the cached room prefix to each binary packet; the same test verifies paced delivery, per-recipient bullet filtering, skipped-recipient pacing, stale-room rejection and JSON fallback by decoding the packets through the receiver. This fixes a delivery correctness issue and reuses the cached room prefix within each fanout; it is not a measured latency improvement or evidence of cross-device connectivity.

Version 0.4.49 keeps protocol 9. The session now caches the compatible peer list and its Steam probe map together, invalidating them only when compatibility changes. Room packet prefixes are built once per lobby ID and reused when packing messages. The direct UDP route reuses frame dictionaries up to its 32-packet limit, allocating slots only as needed, instead of creating a frame array and dictionary for every receive tick. The routed session also reuses its incoming and detached-peer arrays. Callers using the compatibility `poll()` method still receive detached dictionaries. Internal `frame_at()` views are borrowed until the next poll or close and must be consumed immediately. Closing a socket releases its frame storage. The tests cover cache invalidation, prefix changes, UDP frame-slot reuse and detached results. This reduces repeated allocations and bookkeeping in the local hot paths; it is not a measured network latency gain, and Godot's UDP packet buffer still supplies packet data for each received datagram.

Version 0.4.48 keeps protocol 9. Route quality statistics and the route cost are now recomputed only when a new measurement arrives instead of on every route decision, the per-peer punch and probe loops return early when there is nothing pending, and the router stops rebuilding its peer key list on each poll. The session keeps one cached list of handshake-complete peers and rebuilds it only when a handshake state changes. These reduce repeated per-tick work and short-lived allocations; they are verified with in-memory and loopback fixtures, not with a cross-device latency measurement.

Version 0.4.41 introduced protocol 9 and native motion envelope v1, independently selected Steam/LAN/NAT motion paths, per-path RTT and versioned shared Mod channels. After the host acknowledges a stop, practice guests send idle input every 200 ms instead of every 50 ms. Movement resumes at normal cadence without waiting for the next heartbeat.

- **Before joining:** The guest requests lobby metadata and checks the protocol, game, Mod Loader and compatibility digest. Missing, timed-out or incompatible data stops the join.
- **After joining:** Peers compare DLC, enabled content, mod IDs, versions and file digests in both directions. The compatibility check hashes relative paths and file bytes for scripts, assemblies, scenes, resources, JSON and CFG files. Only the Mod root's `.azflow` and `.git` development metadata entries are excluded from hidden-path scanning; other hidden files and nested hidden directories are included when their files have supported extensions. This mod's `verification/` directory remains excluded. Even different line endings can matter. External settings and dynamically generated content are not exhaustively covered.
- **Combat:** The host advances practice in 50 ms steps and sends snapshots every 100 ms. It assigns enemy IDs by simulation step and spawn order and decides damage, health and materials. Clients predict only their own movement for up to 250 ms and reconcile it against acknowledged inputs. Other actors use buffered interpolation. Prediction never becomes a save or handover frame.
- **Rapid host rejoin:** If the combat host reconnects before the lobby notices the absence, it waits for the room owner to publish a new host term. The host then collects the remaining players' snapshots and confirms the latest consistent frame before continuing. If the update fails, the host retries instead of restarting the wave. At least one player must still have a frame. This path has been tested in simulation, not across Steam clients.
- **Delivery:** Motion deltas and inputs up to 1,200 bytes, including the room prefix, use Steam's unreliable no-delay mode. A lost delta is skipped rather than retransmitted. Larger packets, full refreshes, handover messages and the final frame use reliable delivery. Each reliable checkpoint request carries its own host snapshot. Peers verify it before writing, even if their display is on a different frame.
- **Connection:** Steam provides reliable P2P transport and fallback. `direct`, `relay` and `unknown` describe Steam's reported route, not a verified custom direct path. Optional LAN/NAT links carry replaceable motion only and retain independent measurements.
- **Timing:** Both peers timestamp each probe on send and receive. The mod subtracts the time the peer spent handling the ping, but the round trip still includes queueing before the game reads each packet. The lowest recent round trip helps estimate the clock offset for playback and packet age. If one direction takes 30 ms longer than the other, the estimate can still be off by 15 ms.

### Native combat (development only)

Only the host runs enemy AI and ordinary enemy bullets. It maps local `instance_id` values to spawn numbers and timestamps snapshots with its monotonic clock. Guests estimate the clock offset from ping/pong probes and interpolate between buffered snapshots instead of running a second simulation. Host frame rate still matters, asymmetric delay can skew the clock estimate, and confirmation takes a network round trip.

Guest weapons can request hits against mirrored enemies. The host checks the target's spawn number before applying damage. For enemy contact and ordinary bullets, the host checks recent guest hit areas and retires a bullet on first contact. The affected guest applies armor, dodge and invincibility locally.

The host sends the first snapshot and every tenth snapshot after it reliably. It also uses reliable delivery for contact damage, materials, consumables, wave completion and packets over 1,200 bytes (including the room prefix). Other movement snapshots use no-delay delivery so that a lost position does not need to be retransmitted. Each snapshot identifies the last event it depends on. A guest discards movement that arrives before that event, but can finish the wave without the last movement update.

This is separate from the Steam practice wave. The local two-process test deliberately skips a movement snapshot and checks bullet motion, duplicate packets and damage to one guest. It does not measure Steam latency. An ordinary projectile observed by the host physics loop that disappears between snapshots can still appear once at its final position. This is visual only, subject to the snapshot limit and packet delivery; it does not repeat damage. Special barrages, evolution puddles and native combat host migration are not covered.

The native run snapshots and restores vanilla progress and run-data fields around the online session. The new two-process ENet regression uses the room start action, original selection menus, original Main waves 1–3 and separate shops. It checks independent weapons and gold, and restores personal progress and saved-run data with saving enabled. This is same-machine loopback evidence, not a physical-LAN or Steam validation, a complete 20-wave campaign, or a guarantee for arbitrary third-party Mods. Mid-wave host migration and final-wave handling remain restricted.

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
| The lobby does not open | Confirm the Mod is enabled once and no old isolated test options remain. Wait for the one-time startup compatibility check to finish. |
| The guest keeps waiting | Check the host is still present, request a fresh code and note the error. For LAN check private-network firewall permissions; for Steam check lobby access. |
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
./verification/build_test_package.ps1 -ReleaseTag v0.4.39
```

The first two scripts compile and test the worker in `dist/`. The `.cs.txt` suffix keeps it out of the game's own C# project. The last script verifies the worker checksum and writes the bundled ZIP and its SHA-256 file to `dist/`. Omit `-ReleaseTag` for a local `Yoko-NetPotatoProbe-0.4.39-test.zip`. The package root is `mods-unpacked/Yoko-NetPotatoProbe/`. The build checks each file against its source or pinned adapter and refuses to overwrite an existing output.

The [release workflow](https://github.com/CYoJkoY/Yoko-NetPotatoProbe/blob/main/.github/workflows/release.yml) tests the Windows worker before packaging it. It checks the greeting, raw fallback, gzip round trips through 256 KiB and shutdown, then compares the archived worker and checksum with those tested. After a squash merge, push a new `vX.Y.Z` tag matching `manifest.json`. GitHub Actions publishes a normal release with only the bundled ZIP and its checksum. Manual dispatch takes an unpublished tag containing the bundled packaging scripts. CI does not run Brotato or connect to Steam.

For a one-client Steam smoke test, remove only `--netpotato-lobby` from the printed launch options. The game should exit after checking callbacks, creating a private lobby and leaving it. Look for `PASS: SteamPlatform identity, automatic room callback, seats=8, clients=1, tree exit cleanup`. For development coverage, see `verification/live_wave_tests.gd`, `verification/sync_timing_tests.gd`, `verification/practice_recovery_tests.gd` and `verification/native_duo_tests.gd`. The [original developer test notes](https://github.com/CYoJkoY/Yoko-NetPotatoProbe/blob/main/docs/testing.zh-CN.md) are available in Chinese.
