# Testing and cross-device readiness

## v0.4.76 — Session test failure reporting

`verification/run_script_test.ps1` runs a GDScript fixture through the configured Godot 3 project runner and fails on a nonzero process exit, a script/assertion/parse error, a missing exact success marker, the five-minute default process timeout, or output beyond 262,144 combined characters. It streams stdout and stderr concurrently, terminates the process tree on timeout or output overflow, and bounds post-termination pipe draining. PowerShell `-TimeoutSeconds` can set another timeout from 1 to 3,600 seconds. This is necessary because a Godot assertion can report a script error while the process still exits zero. From the task worktree, replace the quoted project and configured runner paths in this PowerShell example:

```powershell
pwsh -File verification/run_script_test.ps1 -ProjectRoot 'C:\path to\Brotato' -RuntimeRunner 'C:\path to\configured\project-runtime.ts' -TestScript private_lobby_session_tests.gd -SuccessMarker 'NetPotatoProbe: private lobby session tests complete'
```

The 2–8 player fake-network fixture advances a simulated clock by 10 ms per tick. The normal 2 ms real-time receive limit can defer packets to a later simulated tick on slow machines, so the fixture raises only that time limit and keeps the production packet and byte limits. It runs at least five polling rounds and stops once every peer has a measured RTT, with a hard cap of 20 rounds. The final assertion still requires exactly 20 ms with no timeout; a missing or wrong sample logs both peer IDs. Production receive limits are unchanged. This tests the simulation, not Steam invitation delivery or live network RTT.

The wrapper requires the requested fixture to exist in its own worktree and compares both file inventories and hashes for the manifest, Mod entry points, and files under `extensions`, `run`, `session`, `ui`, `translations`, and `verification`. It excludes the three host-side runner and wrapper-test files and engine-generated `.import` sidecars. A worktree invocation fails before starting Godot if the canonical Mod directory differs on checked inputs, including extra or missing fixture files. The success marker must be a non-empty, single-line message and must match a complete, case-sensitive output line. Before the independent-review fixes, the bounded-drain fixture passed 25 consecutive wrapper runs on Godot `3.7.dev1.mono.official.0a9011743`; after those fixes, five additional consecutive runs passed, followed by a fresh 25/25 run on the same engine using the configured `project-runtime.ts` runner. The latest 25-run log is retained at `.azflow/stage1-r3-session-runs.log` in the task's canonical repository. Each run required exit zero, the exact final completion line, and no script, assertion, or parse errors. Godot still logged image-loading and shutdown resource diagnostics. Restore staged files after testing; a run against another checkout is not branch evidence.

The wrapper requires Windows and PowerShell 7. It assigns a stdin-gated Node bootstrap to a kill-on-close Windows job before allowing the configured runner to start. Timeout and overflow terminate the job, and every exit closes it, including when the runner exits before its descendants. This covers descendants that can no longer be reached through a live parent process.

The same locked runner also passed `peer_route_tests.gd` (requiring `NetPotatoProbe: resolver lifecycle passed`) and `latency_indicator_tests.gd` (requiring its exact final PASS line). These are simulated/local-loopback and UI-resource checks, not real Steam acceptance. These runs additionally logged Mono debugger-listener warnings; they do not establish a warning-free engine shutdown.

After staging the checked Mod inputs, run `pwsh -File verification/run_script_test_wrapper_tests.ps1 -ProjectRoot 'C:\path to\Brotato'`, replacing the quoted path with the real project root. Its fake Node runner verifies exact-marker success, nonzero exit, wrong-case or partial markers, a zero-exit script assertion with a valid marker, an absent fixture, output overflow, bounded timeout handling, and cleanup after the runner exits before its child. The descendant cases report child PIDs and require those processes to be gone, whether inherited output pipes close immediately or remain open until timeout. This suite passed after the independent-review fixes and again before the latest 25-run session check. It uses a trailing separator on the project path and does not need Steam.

Stage 1 status (Issue #119, T-0001): local RTT and wrapper failure-path verification passed, and the temporarily staged canonical inputs were restored with their original hashes. Changes remain uncommitted; final-head review, PR/merge and post-merge acceptance are pending. No package was published or tag created. This is local verification evidence, not a release announcement.

Continue in the requested order only after stage 1 acceptance: stage 2 reproduces and fixes the full `lobby_ui_tests.gd` readiness-button click failure, using the isolated test directory described below; stage 3 requires two real Steam accounts to test warm/cold invite acceptance, same-room admission, character selection and a battle wave. Only after that boundary is satisfied should stages 6 (CI/release gates), 4 (disconnect/owner recovery) and 5 (measure candidate C# hotspots before migration) proceed. Local fake-Steam or loopback results cannot satisfy stage 3. Packaging and remote tags require separate authorization.

## v0.4.75 — Online button activation

Historical v0.4.75 release recheck: invitation-ticket and native-menu fixtures passed, as did translation/resource checks and the real C# socket fixture. `private_lobby_session_tests.gd` failed `netp_test_multiclient_exchange` at its exact `member.rtt_ms == 20` assertion (then line 900), despite exit 0 and a completion message. Treat that run as failed; it motivated the newer T-0001 fixes and local verification recorded above, which still await independent acceptance. The broader lobby readiness-click failure remains open.

The native menu button temporarily sets `disabled = true` during its 50 ms press delay. A regression fixture reproduced a lost Online click when that handler ran before the Mod's handler. The Mod now distinguishes this temporary cooldown from an inactive/unavailable button, and rechecks availability when deferred opening runs. The default signal order also remains covered. Hidden panel reuse and replacement of a queued-for-deletion panel are tested separately; modal blocking is preserved.

`verification/native_menu_tests.gd` uses the actual title-screen scene, native main-menu extension and native button scripts, not a synthetic standalone button. With `--disable-mods`, `verification/isolated_ui_fixture.gd` mounts only this Mod's entry point and main-menu extension, with its own manifest, without changing the selected Mod profile. It disables normal save writes before constructing the title scene. This is not a full Mod Loader installation test.

Run through the configured Godot 3 project runner with `--no-window --audio-driver Dummy --disable-mods --script res://mods-unpacked/Yoko-NetPotatoProbe/verification/native_menu_tests.gd`. Require exit 0, no script/assertion errors, and `PASS Online activation through pointer, ui_accept, Enter and joypad button`. The local run passed first mouse opening, native close animation, focus restoration, subsequent accept/Enter/simulated joypad opening, reversed signal order, modal blocking, availability loss before deferred opening, explicitly disabled buttons, hidden reuse and immediate reopen during deletion. Physical controller and Steam overlay testing remain manual.

The broader `lobby_ui_tests.gd` also supports this isolated mount. Its local run passed title injection, manifest reuse, invitation opening and invitation-control checks, but failed the existing readiness-button mouse-click check (`Readiness click failed`); the full suite is **not** passing. The local engine still emits image-loading and shutdown resource-leak diagnostics. Those checks and real two-account Steam acceptance are not certified by the focused Online-button pass. Keep `NETPOTATO_TEST_BLOCK_DIR` pointed to an isolated, registered test location when running the broader suite.

## v0.4.75 — Steam invitation acceptance and C# compression

Use the same updated Mod on both Steam accounts. With a private room open, accepting a friend-picker invitation should automatically join once the recipient's manifest scan finishes. Test both an already-running game and a game started by accepting the invite. Repeat using the Steam lobby overlay and an invitation sent by a non-owner member. Steam startup must still load this Mod; these changes do not configure the game's Steam depot or launch options.

The receive path handles legacy raw tickets, an explicit `--netpotato-invite=` argument, `+connect_lobby`, `join_game_requested`, `lobby_join_requested` and refreshed `getLaunchCommandLine()` parameters. Optional APIs/signals are feature-detected.

Native lobby admission and ticket redemption have different trust evidence. A native invite first asks Steam to admit the recipient to the private lobby. Only a Steam-reported member of that same lobby can request an unticketed room-key grant from its current owner; a nonce binds the response to the pending request. Knowledge of a lobby ID, an inviter ID or a callback does not authorize a key. Ticket-based requests retain expiry, recipient and use checks. The eighth member can finish their grant after filling the last slot. Provisional membership is left on grant timeout, failed validation or cancellation.

Local regression coverage includes launch parsing, manifest deferral, duplicate callbacks, recipient grants and rollback, an overlay-style member grant without a preissued ticket, a non-owner inviter, full-room final admission, rejection of a non-member and a forged responder, and timeout cleanup. These are simulated Steam fixtures, not a completed two-account acceptance test.

The C# worker remains the supported managed integration: a Mono executable alone does not make new C# scripts loadable by the exported game's assembly registry. Compression and minimum-savings decisions run in C#; scene ownership, UI and networking validation stay in GDScript. A reusable bounded sink replaces the growable `MemoryStream`, keeping the same worker and wire protocols. Results that cannot save at least 64 bytes and 10%, including framing, are discarded inside the worker before unnecessary IPC transfer. GDScript independently validates the response and preserves raw fallback and cooldowns.

`worker_compression_tests.cs.txt` compares the old and new kernels and exercises tiny/boundary/maximum sizes, random and repetitive data, GZip round trips and repeated buffer reuse; Windows CI compiles and runs it. On the local .NET Framework runtime, the maximum-noise workload retained 262,592 bytes of legacy output-buffer capacity versus 235,928 bytes with the bounded sink (10.2% less output-buffer capacity; the 262,144-byte input buffer is unchanged). These numbers exclude GZip internals and process overhead. Tiny-packet bypass timing is a kernel check: GDScript already avoids submitting tiny packets, so it is not an end-to-end speedup claim. Whole-game RSS, frame times and further migration candidates still require profiling during a real multi-account run.

Manual acceptance still required: running/closed-game invitations on two accounts; repeated accepts; the last free slot; an expired invitation; a blocked or incompatible recipient; cancellation while Steam admission or the key grant is pending; and leaving/rejoining after the host changes. Confirm both seats enter the same room and progress through setup and a wave, rather than counting an invitation notification as success.

Local checks for this change: invitation tickets, private lobby sessions, worker policy, network budgets, peer routes, checkpoints, live-wave simulation, send scheduling, battle hot paths and native-LAN recovery passed in the locked Godot 3.7 Mono runtime. The real C# socket fixture passed checksum/handshake/raw fallback/GZip/shutdown, and the Godot-to-worker fixture passed mixed-size traffic, round trips, disconnect, timeout and single replay. A representative 200-packet mixed useful/noise kernel run measured 616.655 ms legacy versus 591.020 ms bounded; this single local run excludes IPC and is not evidence of a large game-wide speedup. The targeted static checker still reports two signal-resolution errors (`session.emit_signal` in the delegated invitation helper and the nested fixture's `new_launch_url_parameters`) and an unknown-base-class warning for the nested fake Steam class; runtime regression exercises these constructs. See [Online button activation](#v0475--online-button-activation) for the passing focused UI fixture and the remaining full-lobby readiness-click failure. Two-account Steam acceptance remains outstanding.

## v0.4.74 — bounded synchronization (Issue #112)

The network scheduling fixtures, native selection/layout checks and two-process native LAN regression pass locally. The latter completes independent character and weapon selections, explicitly host-confirmed map and difficulty ballots, original Main waves 1–3, remote appearances, online ESC checks, separate shops and personal-save restoration. This is real ENet traffic between two local processes, not a cross-device network test.

### Online selection validation (Issue #113)

- `native_ballot_tests.gd` passes independent character choices, explicit confirmation, random tie resolution, veto, host override and appearance validation.
- `native_ballot_ui_tests.gd` passes independent character markers with circular avatars and bounded click jitter, host-confirmed two-column map voting, independent weapon progression and voted-only difficulty rows. Its dedicated viewport cases are 800×600, 1024×720 and 1920×1080; maps and difficulty votes scroll vertically, not horizontally. The native grid uses the viewport width rather than its previously expanded content width, and online roots reset their bounds on resize. The fixture checks actual control bounds without altering the game's root stretch configuration.
- Map choices use enabled native zone IDs, exclude the random pseudo-entry and reject missing/fallback IDs. Map avatar markers stay within each card's bottom-right region.
- The final focused static check covers 18 changed/new scripts and scenes: zero errors and two base-class-index warnings in test subclasses (`InvitationTests.InviteSteam` and `Session`). Both scripts are project-local test dependencies, not engine classes.
- Both focused runtime tests exit with code zero and their completion markers. Existing Loader `duplicate` and engine shutdown/resource diagnostics are not claimed fixed. A successful assertion set is not a clean engine log or evidence of cross-device readiness.
- `run_duo_tests.ps1 -Mode native-lan` passes both clients' complete three-wave markers, rather than only their selection-stage markers. The guest fixture awards enough XP for exactly one real upgrade and asserts it before exercising rewards. Registered temporary save paths must also leave room for checkpoint filenames and their `.pending` suffix within the Windows path limit. The harness supports task-owned directories under either the game root or this Mod checkout. Temporary diagnostic prints have been removed; no new tag is authorized.

Run focused scripts through the project-locked 3.x runner from the Brotato root:

```powershell
node E:/Scoop/persist/chatgpt/UserProfile/.codex/plugins/cache/azskills/godot-dev/2.5.2/scripts/project-runtime.mjs --project . -- --no-window --disable-mods -s res://mods-unpacked/Yoko-NetPotatoProbe/verification/send_scheduling_tests.gd
```

- `send_scheduling_tests.gd` checks full motion reassembly through the session decoder, reverse ordering, duplicate and malformed fragments, lost-fragment expiry, expired-serial rejection, monotonic serials across reset, stale/fresh replacements after a stall, bounded peer queues, round-robin progress and sender packet/byte limits. The 1,149-byte ceiling reserves the authenticated direct-route overhead; a 1,180-byte motion frame must fragment even though Steam could send it unfragmented. Wrong-room/unauthorized input is rejected; reliable event frames remain reliable and unfragmented.
- The same fixture exercises seven recipients and all 32 persistent Mod channels with near-limit state, verifies bounded fanout, JSON escaping, eventual delivery, latest-revision coalescing, cached encoding, reconnect token changes and authority changes. It checks that requesting the Worker does not bypass native per-player interest filtering, and that transport membership is cached only inside a pump. The transports and timestamps are simulated; wall-clock processing budgets are cooperative and are not asserted as hard upper bounds.
- Re-run `native_motion_codec_tests.gd`, `native_motion_interest_tests.gd`, `worker_policy_tests.gd`, `network_budget_tests.gd`, `peer_route_tests.gd`, `private_lobby_session_tests.gd`, and `sync_timing_tests.gd` with the same runner and `--disable-mods`.
- Run `lobby_ui_tests.gd` without `--disable-mods`. It asserts that repeated unchanged refreshes do not schedule layout work and multiple explicit requests coalesce. Resize checks temporarily disable the game's fixed 2D stretch and resize the actual test viewport/window, then restore both; changing only the nominal root size is not a valid resize under the native stretch configuration. Invitation clipboard checks run immediately around copying/closing, not across the long localization pass, to avoid unrelated desktop clipboard changes.
- Run the targeted `check-godot-3x.ts` on changed scripts and `git diff --check`. Require success markers as well as exit codes: this engine can exit with code zero after a script parse error. Existing Loader `duplicate` diagnostics and exit-time resource warnings must not be confused with a newly failing assertion.

These tests establish local protocol/scheduling behavior, not a measured cross-device latency or CPU improvement. Before claiming network readiness, repeat Steam, physical LAN and NAT route-switch tests with loss, duplication, reordering, reconnects and eight independent clients; record p95/p99 frame and network processing time, sent bytes, queue age, recovery time and sustained memory growth.

## v0.4.73 — Battle and lobby work suppression (Issue #110)

- Run `verification/battle_hotpath_tests.gd` through the project-locked 3.x runner with `--no-window --disable-mods`. It checks appearance changes, per-peer catch-up, removal/expiry, epoch changes and fallback capture; a 60-second unchanged fixture records one publication versus the former 61. Publication counts model the stream's delivery tracking, not observed network traffic. The test also confirms 1,001 accepted poses reuse one same-radius shape while radius changes leave retained poses untouched.
- Contact tests compare the optimized collector with the previous implementation across 32 deterministic fixtures, including circles, non-circle shapes, transformed projectiles, multiple targets and hit consumption. The no-target case must not query the projectile pool; off-region candidates must not evaluate damage. A warmed-up, alternating 32-round synthetic benchmark of 512 circular off-region projectiles and seven targets measured legacy 2,845/3,452 microseconds median/p95 and candidate 978/1,041 on this machine. This favorable distribution is not a universal speedup; dense intersecting scenes still use native shape tests. No whole-game p95/p99, live bandwidth, process memory-growth or cross-process C# comparison is claimed.
- `lobby_ui_tests.gd` checks 100 unchanged report refreshes preserve seat mutation counters and layout, equivalent copied dictionaries are suppressed, and ready/offline/RTT transitions invalidate caches. Existing thirteen-language/four-resolution, profile, invitation, pointer-input, animation and removal checks remain enabled. Avatar callbacks and locale/window changes remain authoritative invalidation inputs.
- Also run `player_appearance_tests.gd`, `native_prediction_tests.gd`, `network_budget_tests.gd`, `private_lobby_session_tests.gd` and `native_wave_tests.gd`. The native wave test still checks pooled projectile retirement/rebirth; an empty-target collection now explicitly leaves the projectile pool unqueried before a subsequent query enrolls the reused projectile. The detached-seat session fixture now supplies the missing invitation child and an explicit layout/name-fitting pass rather than requiring a full unclipped nickname before layout. All these suites pass; the earlier session-fixture limitation documented under v0.4.71 is resolved.
- The thirteen-locale translation/resource validator passes (252 keys); no translations, protocol versions or native gameplay resources change. Targeted static checks cover twelve scripts: zero errors and the existing nested FakeSteam base-index warning. Loader `duplicate` diagnostics and engine exit-resource warnings remain separate from assertion failures. No additional physical LAN, NAT, Steam or eight-device proof is claimed. C# offloading is deferred because no end-to-end evidence justifies additional marshaling or worker scheduling for these changes.

## v0.4.72 — Native invitation number controls (Issue #108)

- `ui/invitation_number.gd` composes native-theme buttons and a centered 22-point LineEdit because the default SpinBox has no matching horizontal minus/value/plus presentation. It references the original `resources/themes/base_theme.tres` and font resource without changing either; no translated strings, timers, worker requests or process callbacks were added.
- `lobby_ui_tests.gd` clicks both buttons, tests minimum/maximum disabled states, Up/Down keyboard input, empty/invalid/negative/oversized values and creation of a ticket from pending text. The resulting ticket must preserve the selected duration and recipient limit. Both invitation pages are checked in thirteen locales at 800×600, 1024×720, 1280×900 and 1920×1080, including containment of every number-control child. The entire UI fixture passes; screenshot capture remains available through `NETPOTATO_INVITATION_CAPTURE`.
- Targeted script checks report no errors; the UI fixture's pre-existing nested FakeSteam base produces one static-index warning. The runtime retains existing Mod Loader `duplicate` diagnostics and engine exit-resource warnings. The unrelated detached-seat assertion documented under v0.4.71 is not changed by this UI-only release. No new real-device Steam/LAN/NAT validation is claimed.

## v0.4.71 — Native invitation dialogs (Issue #106)

- Both invitation pages share Brotato's native theme and panel style, 26-point heading, 22-point controls and 17-point wrapped instructions immediately below the heading. The friend list uses native button backgrounds and selection styles, constrained names and full-name tooltips.
- Content changes resize and recenter the dialog within the viewport; a vertically scrollable body keeps the close button outside the scroll area, beneath the primary action and inside the panel. Opening the dialog refreshes existing CSV-backed labels for the selected language; no translations are embedded in scripts.
- `lobby_ui_tests.gd` covers both pages in all thirteen locales at 800×600, 1024×720, 1280×900 and 1920×1080, asserting panel/notice/close containment, field separation, native resources and compact font sizes. Existing real pointer-close, multi-friend selection, expiring-code and retained-room assertions remain enabled. Set `NETPOTATO_INVITATION_CAPTURE` to an absolute capture prefix to inspect Chinese friend/code screenshots.
- Run `invitation_ticket_tests.gd` and `private_lobby_session_tests.gd` alongside the UI suite. These are local simulated regressions, not proof of cross-device Steam delivery or physical LAN operation.
- Verification outcome: the UI, invitation-ticket and thirteen-language localization suites pass. The unchanged `private_lobby_session_tests.gd` fails its detached-seat full-nickname assertion in `netp_test_lobby_panel`: the current seat clips its visible name to the available width, while that fixture has not entered a scene tree or received a layout pass. Its preceding invitation/preflight assertions pass, but the entire session suite must not be reported as passing. Existing loader `duplicate` diagnostics and exit resource warnings are also retained separately from assertion failures.

## v0.4.70 — Portrait seats and independent readiness (Issue #104)

- `lobby_presence_tests.gd` checks owner-only readiness changes, no-change suppression, retry after failed sends, malformed/duplicate presence rejection, readiness reset on reconnect, the 60-second detection-relative grace boundary, timed-out member removal and ownership changes. The retained state is bounded to eight seats; client updates must come from the current owner.
- `lobby_ui_tests.gd` checks eight equal portrait cards at 800×600, 1024×720, 1280×900 and 1920×1080, all thirteen locales, clipped names, contained controls, matching signal/text colors, actual pointer hover/click input for the small rotating invitation cross, ready/disconnected border states and the host's readiness action. It preserves invitation-dialog close, collapse/restore and native input-isolation regressions. The FakeSteam session is advanced explicitly, with presence sampling at its scheduled deadline and pointer input after layout completion; screenshot time must not expire non-networked peers. Screenshots are inspected before delivery; Steam profiles are simulated, not live callbacks.
- `private_lobby_session_tests.gd` retains compatibility, moderation, invitation and route-status coverage with the new card layout. `lan_transport_tests.gd` checks independent remote ready requests, owner override, replicated readiness, readiness-gated original-run launch, eight loopback ENet seats, voting, private-lobby succession and sudden idle-host loss without waiting for the 60-second seat grace period.
- The new grace period does not replace existing LAN/Steam authority-loss handling. Sudden mid-wave server loss is recovered only within the existing confirmed-checkpoint boundary. No result here proves seamless migration, physical broadcast/firewall behavior, internet performance or real eight-device gameplay.
- Run each fixture through the project's locked 3.x runner; use `--disable-mods` except for the lobby UI fixture. `python verification/check_translations.py` verifies CSV keys, thirteen compiled resources and absence of inline translated strings. Engine shutdown resource warnings must be distinguished from assertion/parser/script errors.

## v0.4.69 — Native movement prediction and confirmation (Issue #102)

The native player still executes the installed game's original physics and movement immediately. The added recorder captures collision-resolved displacement after that step. Commands have a generation and monotonic sequence; the host confirms a bounded prefix, and the client rebases onto the confirmed position and replays the outstanding displacement. This does **not** reproduce arbitrary third-party physics on the host, rerun effects or make local movement depend on the practice simulation. Death, revival, teleports and the next wave cannot reuse the previous command generation accidentally. Protocol 10 rejects incompatible older peers before starting.

Focused commands, run through the project-locked 3.x runtime from the game directory:

```powershell
$runner = 'E:/Scoop/persist/chatgpt/UserProfile/.codex/plugins/cache/azskills/godot-dev/2.5.2/scripts/project-runtime.mjs'
node $runner --project . -- --no-window --disable-mods -s res://mods-unpacked/Yoko-NetPotatoProbe/verification/native_prediction_tests.gd
node $runner --project . -- --no-window --disable-mods -s res://mods-unpacked/Yoko-NetPotatoProbe/verification/sync_timing_tests.gd
node $runner --project . -- --no-window --disable-mods -s res://mods-unpacked/Yoko-NetPotatoProbe/verification/private_lobby_session_tests.gd
node $runner --project . -- --no-window --disable-mods -s res://mods-unpacked/Yoko-NetPotatoProbe/verification/network_budget_tests.gd
node $runner --project . -- --no-window -s res://mods-unpacked/Yoko-NetPotatoProbe/verification/native_wave_tests.gd
```

- `native_prediction_tests.gd`: correction plus pending-command replay; duplicate/lost/out-of-order confirmations; invalid numeric data and foreign generations; teleport, death and revival; eight-frame/100 ms interpolation and stall holding; 128-command storage and eight-command wire batches. Simulated session delivery checks epoch rejection and real packet routing. A maximum 32-part outfit uses a separate reliable packet while a full-history movement snapshot stays within the unreliable packet limit. Appearance duplicates and foreign checkpoints/epochs are rejected.
- The synthetic seven-peer, 3,600-step soak records elapsed time, p95/p99/worst step cost, maximum pending commands and sampled JSON size. It deliberately drops requests and acknowledgements, sends stale data and holds acknowledgements long enough to exhaust history. This measures the movement helper, not complete game CPU, process memory or real network latency. The fixed rings establish storage bounds but are not a measured process-memory claim.
- One local debug-runtime run took 299,778 microseconds in total, with p95 310 microseconds, p99 432 microseconds and a worst seven-peer step of 630 microseconds. The maximum retained history was 128 commands and the largest sampled command-only JSON body was 169 bytes with this simple synthetic movement. These numbers are a reproducibility record, not a comparison against the old release or a bound for arbitrary game snapshots. The separate session test checks the actual wrapped motion packet against the transport limit.
- `sync_timing_tests.gd`: existing clocks, pacing, enemy playback and native player 100 ms interpolation. The native wave regression verifies that old extrapolation is not applied to player presentation.
- The registered `native-lan` duo runner additionally loads original `Main` waves 1–3, checks the local movement recorder, host confirmation, bounded command history and the remote appearance, then proceeds through separate shops. Both processes preserve pause, speed-decay, movement locks and personal-save restoration.

Real Steam/NAT links, physical LAN, gamepad/keyboard feel at high internet latency and eight-machine CPU/memory profiles remain separate acceptance tests. Existing native mid-wave checkpoint recovery limits remain unchanged. No C# round trip was added to per-physics-step movement: replay is bounded, and another process would add scheduling and serialization overhead.

## v0.4.68 — Native LAN checkpoint recovery (Issues #93, #99)

- The initial red `native-lan-handover` run reproduced `NETP_ERR_LAN_DISCONNECTED` followed by the guest losing its native checkpoint. The guest now retains that checkpoint and the isolated run while the reserved successor reopens the LAN transport.
- `run_duo_tests.ps1 -Mode native-lan-handover -CheckpointPrefix <new-registered-temporary-prefix>` uses separate game processes, real ENet sockets, original character/weapon/difficulty scenes and original `Main`. The host closes its ENet server without sending succession. The survivor must become the new transport and combat authority, load a different `Main` scene at the same confirmed checkpoint, run its wave timer for another two seconds and restore personal saves on exit. This is a local single-survivor transport regression, not a physical-network test.
- As with `native-lan`, register the new temporary root before running and set `NETPOTATO_TEST_TEMP_HELPER` and `NETPOTATO_TEST_TEMP_OWNER`. The fixture registers its readiness markers and generated checkpoints before writing them. `native-lan` still checks normal original waves 1–3 and independent shops.
- `native_lan_recovery_tests.gd` runs three real ENet sessions in one process. It checks a stable reservation, invalid owner/duplicate-member rejection, both survivors, compatibility gating, discovery retry without deadline extension, and timeout cleanup without electing a second candidate. Its combat streams are fixtures, not three running `Main` scenes. Run with the locked runner and `--no-window --disable-mods -s res://mods-unpacked/Yoko-NetPotatoProbe/verification/native_lan_recovery_tests.gd`.
- Reservations are limited to the combat roster known by the original server. Recovery rolls back to a confirmed checkpoint and waits at most twenty seconds for the designated survivors. There is no partition consensus, alternate-successor election or guarantee after simultaneous failures. Returning former hosts still need a fresh invitation; automatic battle-ghost/shop re-entry remains open. Physical LAN discovery, Steam/NAT routing and cross-device persistence require separate-machine evidence.
- `lobby_ui_tests.gd` opens the invitation popup, sends mouse-button press/release events at the close control's rendered global rectangle, and verifies that the popup closes while the room remains active. The popup also handles Escape. These are engine input-event regressions, not a manual hardware-mouse or Steam-overlay test.

## v0.4.67 — Acknowledged native settlement (Issues #93, #97)

- Before the fix, `native_finish_delivery_tests.gd` reproduced rejection of a reliable result arriving 3.3 seconds after its timestamp, despite a live ten-second stream. Run it with the locked runner, `--no-window --disable-mods -s res://mods-unpacked/Yoko-NetPotatoProbe/verification/native_finish_delivery_tests.gd`. It now covers initial send failure, scene/checkpoint cleanup before delivery, delayed acceptance, lost acknowledgement, exact retransmission, rejection of an incorrect acknowledgement or epoch, no duplicate settlement, bounded backoff and cleanup on departure or room exit. It uses two in-memory sessions and synthetic time, not a physical network.
- `run_duo_tests.ps1 -Mode shop-finish -CheckpointPrefix <registered-temporary-prefix>` discards the authority's native results for at least 3.3 seconds and drops the guest's first result acknowledgement. Both independent game processes must complete their real reward/shop flows, retain distinct gold balances and load original `Main` waves 2 and 3 with matching checkpoints. Set `NETPOTATO_TEST_TEMP_HELPER` and `NETPOTATO_TEST_TEMP_OWNER` and register the two checkpoint directories before running, as for `shop-wait`; all generated checkpoint/pending files are registered before creation.
- A finish retry remains valid only for the matching authority, checkpoint, epoch, sequence and reliable-event boundary while the remote stream remains live. Unlike motion updates, a reliable result is not rejected solely because its timestamp is over two seconds old. Cached receipts only acknowledge exact previously accepted payloads; they cannot revive an expired stream or apply a result to a different wave. Leaving the room clears both outbox and receipts.
- Keep the lifecycle, prolonged reward-selection, authority-checkpoint recovery, native-save isolation, session, timing, receive-budget and thirteen-language regressions. No new player-facing text or runtime translation literals are introduced by this change.
- This is incremental progress on Issue #93, not completion of automatic re-entry, partition reconciliation, native LAN transport migration or cross-device validation. The ten-second silence bound is unchanged; no arbitrary-duration outage or seamless migration is promised.

## v0.4.66 — Bounded silence and recovery regressions (Issues #93, #95)

- `native_handover_duo_tests.gd`, through `run_duo_tests.ps1 -Mode native-handover`, starts two independent game processes representing the survivors of an absent third authority. Each starts real `Main`, removes the old authority, agrees on its saved wave boundary and reloads `Main`. Distinct gold balances and personal-save isolation are asserted. The test then discards traffic for 2.6 seconds, resumes it and checks remote poses. The former authority and transport are simulated; this is not an actual three-device Steam migration.
- That fixture reproduced `NETP_ERR_ENEMY_STREAM` before the fix when the new local authority's previous processing deadline was expired. It passes after the fix. Source lifetime now follows a live, non-retiring scene rather than a receiver's silence timer.
- `native_wave_tests.gd` separately checks stale-packet rejection, resumption inside the ten-second receiver silence bound, no deadline extension on invalid packets, rejection at the deadline and invalidation when the authoritative spawner is freed. Motion-packet freshness is still limited to two seconds when a calibrated path clock is available; an uncalibrated connection still relies on the existing ordering/epoch checks. Reliable finish receipts have separate handling from v0.4.67 onward.
- `run_duo_tests.ps1 -Mode shop-wait -CheckpointPrefix <registered-temporary-prefix>` holds the guest's native upgrade choice for 33 seconds. The host must remain on the existing arena for more than 30 seconds; both processes then reach matching wave-2 and wave-3 checkpoints through the real shop. Register the two checkpoint directories before running, as for `-Mode shop`, and set `NETPOTATO_TEST_TEMP_HELPER` and `NETPOTATO_TEST_TEMP_OWNER`; the harness registers the checkpoint and pending files before either can be written.
- `run_duo_tests.ps1 -Mode native-lan -CheckpointPrefix <registered-temporary-prefix>` passes original Main waves 1–3 and separate shops over real ENet loopback sockets, including invitation address fallback and restoration of personal saves. Register a new directory under the game project root first, and set `NETPOTATO_TEST_TEMP_HELPER` and `NETPOTATO_TEST_TEMP_OWNER` for registration of its contents. The runner now rejects missing registration settings before launching either process; the harness uses project-relative rather than Mod-relative temporary paths. No test log files are left behind by this runner.
- The focused wave, lifecycle, mode-rule, selection-ballot, offline-pause, session, timing and receive-budget suites remain required. Lifecycle coverage includes the wave-19 shop vote, native wave-20 loading, result boundaries at waves 19/20/21, final-boss victory, a simulated 120-second reward wait and personal-save isolation. These assertions load real scenes but deliberately trigger transitions; they do not play twenty consecutive waves.
- These are correctness regressions, not CPU/bandwidth benchmarks or proof of physical LAN, Steam or NAT behavior. Automatic mid-wave ghost/shop re-entry, partition reconciliation and seamless combat migration remain outside the verified feature set. Issue #93 remains open for the unfinished acceptance work.

## v0.4.65 — Native run lifecycle (Issue #93)

- `native_run_rules_tests.gd` checks wave-19 voting, majority/tie behavior, the host's explicit choice or abstention, waiting for non-host voters, late/invalid votes, the wave-20 result boundary, bounded statistics, malformed snapshots, exact Steam identities after JSON round trips and death-count idempotency after restoration. Votes operate on connected original members; they are not an authorization mechanism for new participants.
- `native_lifecycle_tests.gd` loads real `Main` instances for team deaths on waves 19, 20 and 21 and for a surviving normal-mode wave-20 finish. It checks the result view and restored personal save. It also exercises the actual wave-19 shop: ready is blocked until the vote completes, and normal/endless choices each load native wave 20 with the agreed mode restored.
- The same fixture removes a participant during combat, checks that `Main` and its stream remain alive, and advances the reward-wait clock by 120 seconds after settlement without ending the run. Removing the authority rebuilds a real `Main` from the locally agreed checkpoint. This last case is a controlled single-survivor transport fixture, not a proof of concurrent, multi-survivor recovery across a network partition.
- `native_wave_tests.gd` separates last-known defeat from expiring ghost presentation: a stale pose cannot resurrect a peer, an accepted live pose can, and disconnect cleanup removes the peer. `private_lobby_session_tests.gd` covers checkpoint, transport and room-state regressions. `offline_pause_tests.gd` still runs original one- and two-player pause/resume paths outside the online mode.
- `native_lan_duo_tests.gd` passed in two independent processes using real ENet on loopback: original selection menus, separate equipped weapons, online Escape, three actual `Main` scenes and two independent shopping rounds. Both processes agreed on wave-2 and wave-3 checkpoint IDs; their saved gold remained separate (88/127 and 97/134 respectively). The fixture now reports session and checkpoint-store failures. Its registered temporary prefix must keep the complete checkpoint `.pending` path below the runtime's Windows path limit; an overlong test prefix initially failed file creation and was shortened before the successful rerun. This is not a physical-LAN test.
- `lobby_ui_tests.gd` checks that an invitation avatar arriving after the list opens replaces that row's icon without clearing friend selection. `verification/check_translations.py` verifies all thirteen CSV language columns, runtime keys and generated-resource coverage.
- The existing Mod Loader `duplicate` diagnostic and engine resource warnings at fixture shutdown are distinguished from script errors and failed assertions. The static analyzer cannot resolve the existing cross-fixture `InvitationTests.InviteSteam` base and emits one warning for that test helper; the UI runtime regression executes it.
- One UI run encountered Windows clipboard contention (`Unable to open clipboard`) and failed its clipboard assertion; the complete UI rerun passed. This is recorded separately from the avatar-refresh assertions and is not evidence of reliable desktop clipboard access under contention.

Remaining acceptance work: full-length native runs with ordinary and Mod-added rewards; eight real devices; physical LAN and Steam weak-network tests; automatic mid-wave ghost/shop re-entry; simultaneous authority loss with several survivors; partition reconciliation; durable final-result replay. Returning participants must not be described as automatically synchronized merely because their Mod manifests match. The current host-recovery path can roll back to a saved wave boundary and is not advertised as seamless migration. No benchmark in this change demonstrates a CPU or bandwidth reduction.

## v0.4.64 — Client Escape isolation and invitation seats (Issue #91)

- `invitation_ticket_tests.gd` checks room and recipient binding, expiry, distinct-guest limits, retry idempotency, rejection of wrong-sender grants, manifest-ready queuing, automatic private join preflight, batch friend delivery, failed-send cleanup and revocation. Failed native invitations or admission-grant sends must not consume guest slots. Its Steam interface is simulated.
- `lobby_ui_tests.gd` checks the tall host card, square client cards, hidden vacancies, SVG invitation tile, friend multi-selection, configurable code expiry and guest limit, and revocation. Invitation UI waits for the title scene instead of attaching to a transient startup scene. Existing four-resolution bounds and dock/animation checks remain required.
- Code generation is checked independently of operating-system clipboard availability. When clipboard access is unavailable, the UI test checks the localized failure notice and reports clipboard persistence as skipped, not passed.
- `native_lan_duo_tests.gd` requires that the original pause menu's own input callback is disabled during online combat. Both local ENet processes must still open/close it with real Escape input, remain in the room and complete native Main waves 1–3 and independent shops. The native binding routes Escape itself, avoiding the engine's inherited input callback chain. Original offline pause remains covered by `offline_pause_tests.gd`.
- Local validation completed for the invitation, lobby UI, session, LAN transport, localization and offline pause suites. Both ENet processes printed the waves 1–3 completion marker, with shared checkpoint IDs and distinct gold balances (wave 2: 88/127; wave 3: 97/134). Offline pause passed with one and two local players. Targeted checks covered 15 scripts/scenes with no errors; two nested test-fixture base classes required runtime confirmation and were exercised by the passing suites. Existing loader `duplicate` diagnostics and exit-time resource warnings remain present.
- The online binding disables the pause node's original input callback using its scene path during child initialization, before the parent Main initializes its cached node references. This lifecycle ordering is covered by actually loading the native arena, not only by calling pause handlers on a prepared fixture.
- Run native LAN and transport tests sequentially, because they share the listener port. For repository-scoped temporary artifacts, pass `--netpotato-test-dir=res://mods-unpacked/Yoko-NetPotatoProbe/<registered-session-directory>` to both native LAN processes. Set `NETPOTATO_TEST_TEMP_HELPER` and `NETPOTATO_TEST_TEMP_OWNER` to the temporary manifest helper and current owning session before running them.
- New player-facing text comes exclusively from the thirteen-language CSV and generated translation resources. Regenerate them using `verification/build_translations.gd` and verify with `verification/localization_tests.gd`.
- Physical LAN, Steam friend acceptance on another account, launching an initially closed game from an invitation, NAT reachability and eight-machine load are separate manual acceptance gates. This release does not claim those were established by local fixtures.

## v0.4.63 — Native combat boundaries and remote presentation (Issue #89)

- `player_appearance_tests.gd` covers missing/empty/mixed outfits, fallback replacement, transform/flip preservation, unchanged input and caption survival. It also exercises 1,000 render updates without replacing the avatar or outfit, language invalidation, living-to-ghost transitions and cache removal.
- `native_lan_duo_tests.gd` checks real Escape open/close input without ending the run, active physics and speed decay during the local menu, preservation of earlier physics/movement locks, and death/cleanup guards. Both local ENet processes must reach Main waves 1–3, separate shops and personal save restoration.
- The previously stale `native_wave_tests.gd` now requires the Mod Loader and enters the same progress isolation boundary as a normal online run. Its rendering assertions cover composite avatars and the bounded extrapolation already present in the player timeline rather than assuming a single Sprite or a motionless final sample.
- Existing network budget, timing, session and setup-vote regressions remain required. `offline_pause_tests.gd` verifies that normal single-player still pauses globally.
- Run `lan_transport_tests.gd` and the `native-lan` duo runner sequentially: both bind UDP port 27462. Concurrent runs compete for the same listener and fail the host-open assertion before testing transport behavior.
- This is local regression evidence, not a new CPU benchmark, a cross-device test, a claim of seamless live combat migration, or a promise that arbitrary third-party Mod state synchronizes automatically. The localized UI and network protocol remain unchanged.

## v0.4.62 — Owner decisions without a local vote (Issue #87)

- The setup controller now tracks the active original selection page independently of whether the local player has voted. Published owner decisions therefore advance an idle player, while weapon selection remains independent and late submissions for an inactive stage are ignored.
- The revised native LAN duo intentionally leaves the guest's character/map and difficulty ballots empty, lets the owner decide all fields, and verifies the selected character, separate weapons and original Main waves 1–3. The previous implementation failed the new pre-vote stage check before entering combat.
- Run this duo separately from the LAN transport unit tests because they share a UDP port. It is a local two-process ENet fixture, not physical-LAN, NAT or Steam validation. The v0.4.61 majority/veto, offline pause, appearance and localization checks remain relevant.
- Follow-up results: native duo, ballot, private-session and loopback LAN tests passed; original offline Main pause/resume passed with one and two players. The offline fixture now uses the game's mapped keyboard/gamepad device IDs instead of an uninitialized debug device. Thirteen locales / 221 keys and resource hashes passed. Existing loader `duplicate` diagnostics and engine-exit resource warnings remain; they are not claimed fixed here.

## v0.4.60 localization contract

- `translations/NetPotatoProbe.csv` owns all player-facing Mod translations: one key and thirteen non-empty language values per row. Runtime scripts and scenes use keys rather than inline translations.
- Run `verification/build_translations.gd` through the project-locked Godot 3 runner to regenerate the thirteen `.translation` resources and their CSV-bound checksum inventory.
- Run `python verification/check_translations.py` from the repository. CI checks complete locale columns, unique keys, matching format placeholders, runtime key coverage, inline scene text and resource hashes.
- Run `verification/localization_tests.gd` with Mods disabled. It compares every generated resource message with every CSV cell, switches all thirteen locales, and tests deferred compatibility-message formatting and malformed arguments.
- Run `compatibility_manifest_tests.gd`, `private_lobby_session_tests.gd` and `lan_transport_tests.gd` with Mods disabled. Run `lobby_ui_tests.gd` with Mod Loader enabled. These remain local/simulated checks, not proof of cross-device Steam connectivity or professional translation review.
- The lobby regression switches all thirteen locales at 800×600 and 1280×900, verifies translated headings and actions, checks containment, and keeps the invitation buttons equal-width. Long invitation labels are clipped within the button; their full meaning remains available through localized tooltips.
- Local validation also passes `latency_indicator_tests.gd`, `live_wave_tests.gd` and `practice_recovery_tests.gd`. `checkpoint_tests.gd` was exercised in dry-run mode only; its on-disk shop round trip was not revalidated in this localization change. The two-process native LAN harness did not complete: it accesses a missing `DifficultyData.item` property at line 91. This is not evidence of a successful native multiplayer session.
- Inspect the release ZIP for `translations/catalog.gd`, the CSV and exactly thirteen `.translation` resources. No CSV parsing occurs during gameplay.

## v0.4.61 — Native lifecycle, selection votes and teammate appearance (Issue #85)

- The supplied log contains `NETP_ERR_RUN_CHANGED`, not a native crash stack. During shop-to-Main handover, the personal-progress isolation guard previously saw neither scene as active and restored the offline run before the next wave bound. A dedicated transition state now keeps isolation until the next Main is attached; cancellation and teardown still restore personal data.
- The inherited offline pause implementation pauses the entire tree. In an online run this also prevents network pumping while the remote battle continues. The online-only extension keeps the tree running and handles Esc locally; offline pause methods still delegate to the original implementation.
- `native_ballot_tests.gd` covers invalid and duplicate ballots, majority/tie resolution, veto, owner decisions, grace deadlines and nested outfit capture. `lan_transport_tests.gd` sends ballots through real loopback ENet, rejects guest moderation and checks that adding the owner to the ballot roster does not mutate the cached peer list.
- `native_lan_duo_tests.gd` exercises original selections, remote appearance receipt, an open pause menu for more than two seconds, Esc closure and Main waves 1–3 with independent shops and personal-save restoration. Random enemy spawning is disabled in this short fixture so incidental loot cannot invalidate its exact harvest assertions; it is not a full gameplay or cross-device stress test. Run it separately from `lan_transport_tests.gd`, which binds the same UDP port.
- `native_menu_tests.gd`, `native_isolation_tests.gd` and `lobby_ui_tests.gd` require the Mod Loader. `private_lobby_session_tests.gd`, `localization_tests.gd` and the translation checker cover protocol regressions and the thirteen-language CSV/translation contract. Existing engine resource-leak warnings at shutdown must not be mistaken for successful test markers or new script errors.
- `offline_pause_tests.gd` loads original Main with one local player and two local players, verifies that the original pause still pauses the scene tree, and closes it with real Escape input. The native LAN duo also checks the rendered remote outfit, translucent living-player tint and localized character caption, not only receipt of pose packets.
- Living remote sprites use bounded, validated resource descriptions; appearance is cached separately from motion. The proxy includes the base burning-state property expected by weapon hit hooks. This is not a guarantee of compatibility with arbitrary third-party scripts or dynamically generated textures.
- Still required: real Steam and physical-LAN devices, full-length runs, distinct installed Mod sets, and native engine crash diagnostics if an actual process crash recurs.

## Native run start and LAN address fallback (Issue #81)

- `native_lan_duo_tests.gd` runs two independent development clients through real ENet on loopback. Both enter the original character, weapon and difficulty menus, load original Main waves 1–3, retain separate weapons and shop balances, and restore personal progress and saved-run data with saving enabled. Both clients must print `PASS real ENet LAN original Main waves 1-3` and exit successfully.
- The same test disables the discovery responder and joins through an address-bearing invitation. This demonstrates the address fallback without broadcast on one machine; it does not demonstrate physical-LAN connectivity.
- `lan_transport_tests.gd` covers eight local seats, admission, compatibility checks, reliable native start/configure/cancel control messages, kick/rejoin and idle succession. Run it separately from the dual-client test because both bind UDP `27462`.
- Targeted script/scene checks, `invitation_code_tests.gd`, `private_lobby_session_tests.gd` and the loader-enabled `lobby_ui_tests.gd` cover parsing, session behavior and the updated normal start action.
- Still required: two physical devices, blocked broadcast with permitted direct UDP, multiple NICs, firewall rejection, real Steam gameplay and full final-wave/endless handling. Same-machine success does not establish these capabilities.

## v0.4.59 — Steam seats and moderation

- `private_lobby_session_tests.gd` uses a fake Steam binding to test friend dialog dispatch, disabled overlay, owner changes, self/guest restrictions, stale seat selection, cached avatars, account separation, persisted removal and re-entry rules. A room kick survives unblocking until the room changes.
- `lobby_ui_tests.gd` requires the Mod Loader. Check the opening beam, eight cards, long names, seat block and list unblock clicks, collapse, restoration and shutdown. Layout checks use 800×600, 1024×720, 1280×900 and 1920×1080.
- On two real Steam accounts, check overlay availability, profile delivery and joining with a privately shared code. Block the guest, start another lobby with the same owner and confirm the guest cannot complete admission. Unblock, start a fresh room and retry. Repeat on another owner account on the same PC. These platform checks are not covered by the simulated tests.

## v0.4.36 contract

Only replaceable native enemy/bullet motion uses binary v1. It contains a metadata header, up to 512 enemy rows and 512 bullet rows, bounded signed coordinates and an explicit version marker. Each motion frame still depends on its last reliable event and reliable enemy identity baseline. Binary decoding does not bypass those checks. JSON remains the path for reliable events and control messages. Tests exercise mixed row types, coordinate boundaries, every truncation point, unknown versions, trailing bytes, malformed values and wrong room prefixes.

Per-recipient interest is a presentation optimization for native bullet motion, not enemy simulation or damage. The 1,600-pixel radius includes travel measured over the preceding sample projected 350 ms forward. Unknown/new bullets and stale/absent player poses disable omission. Full reliable refreshes retain all bullets. Fast custom bullets can still change velocity abruptly; this heuristic does not guarantee flawless visuals for every Mod. Enemy membership cannot be culled safely with the current shared baseline and lifecycle contract. The optional worker continues to compress one shared complete frame.

Movement prediction remains the practice-mode implementation. Its diagnostics retain at most 128 correction-distance samples and report mean/p95, hard corrections and queued inputs. The deterministic trace varies rendering cadence (30/60/144 FPS), snapshot delay (40/100/220 ms), jitter and every-seventh missing snapshot. It compares display position to current host truth, checks bounded queues, stale-state fade, teleport correction and immutable authoritative rows. It does not emulate native movement physics or measure real RTT.

Native mid-combat host handoff remains unsupported. Enemy AI timers, custom effects, physics contacts and random state cannot yet be reconstructed from the current presentation snapshots. Adding a cosmetic role switch would risk divergent damage/rewards. Existing validated checkpoints, shop barriers and explicit reduced-roster recovery remain unchanged.

## Local commands

Run from the Brotato development project root using its configured Godot **3.x Mono** runner. Do not use Godot 4 or a different downloaded executable. Substitute your configured runner path for `<runner>`; this path belongs to local development tooling, not the Mod:

```powershell
node <runner> --project . -- --no-window -s res://mods-unpacked/Yoko-NetPotatoProbe/verification/lobby_ui_tests.gd
node <runner> --project . -- --no-window -s res://mods-unpacked/Yoko-NetPotatoProbe/verification/native_menu_tests.gd
node <runner> --project . -- --no-window --disable-mods -s res://mods-unpacked/Yoko-NetPotatoProbe/verification/private_lobby_session_tests.gd
node <runner> --project . -- --no-window --disable-mods -s res://mods-unpacked/Yoko-NetPotatoProbe/verification/peer_route_tests.gd
node <runner> --project . -- --no-window --disable-mods -s res://mods-unpacked/Yoko-NetPotatoProbe/verification/lan_transport_tests.gd
node <runner> --project . -- --no-window --disable-mods -s res://mods-unpacked/Yoko-NetPotatoProbe/verification/live_wave_tests.gd
node <runner> --project . -- --no-window --disable-mods -s res://mods-unpacked/Yoko-NetPotatoProbe/verification/native_motion_codec_tests.gd
node <runner> --project . -- --no-window --disable-mods -s res://mods-unpacked/Yoko-NetPotatoProbe/verification/motion_stage_tests.gd
node <runner> --project . -- --no-window -s res://mods-unpacked/Yoko-NetPotatoProbe/verification/native_wave_tests.gd
node <runner> --project . -- --no-window --disable-mods -s res://mods-unpacked/Yoko-NetPotatoProbe/verification/player_appearance_tests.gd
node <runner> --project . -- --no-window --disable-mods -s res://mods-unpacked/Yoko-NetPotatoProbe/verification/network_budget_tests.gd
node <runner> --project . -- --no-window --disable-mods -s res://mods-unpacked/Yoko-NetPotatoProbe/verification/worker_policy_tests.gd
```

Use the retained two-process harness with PowerShell 7. It captures output in memory, stops both processes on failure, restores test environment values and rejects script errors even when Godot exits with code zero:

```powershell
./mods-unpacked/Yoko-NetPotatoProbe/verification/run_duo_tests.ps1 -RuntimeRunner <runner> -Mode native
./mods-unpacked/Yoko-NetPotatoProbe/verification/run_duo_tests.ps1 -RuntimeRunner <runner> -Mode native-impaired
./mods-unpacked/Yoko-NetPotatoProbe/verification/run_duo_tests.ps1 -RuntimeRunner <runner> -Mode lan
```

For the Windows source-only worker test, build and test the worker in the Mod repository first. Unlike a packaged adapter, the source checkout has no pin. Run from the game project root with your own tested binary:

```powershell
$mod = 'mods-unpacked/Yoko-NetPotatoProbe'
$digest = (Get-FileHash -LiteralPath "$mod/dist/NetPotato.Battle.exe" -Algorithm SHA256).Hash.ToLowerInvariant()
node <runner> --project . -- --no-window --disable-mods -s "res://$mod/verification/battle_backend_tests.gd" --netpotato-managed-battle "--netpotato-worker-sha256=$digest"
& "./$mod/verification/run_duo_tests.ps1" -RuntimeRunner <runner> -Mode lan-managed
```

The native impaired mode delays only replaceable motion by 40/120 ms, drops every seventh packet, duplicates every fifth with a 160 ms delay and allows reordered delivery. Reliable damage, materials and control messages retain their delivery contract. The native test checks real game entities, bullet contact, duplicate damage suppression and guest death. This is impairment above a localhost TCP fixture, not a real packet-loss measurement. The LAN mode uses two real ENet endpoints on `127.0.0.1`, verifies independent practice progress and RTT samples, then closes and reuses the host port; it is not physical LAN evidence.

For the optional Windows worker, run `verification/build_battle_worker.ps1` then `verification/test_battle_worker.ps1` from the Mod root (remove only a confirmed disposable previous build if present). Add `-Mode native-managed` or `-Mode lan-managed` to the duo harness. Checksum, handshake, raw fallback, gzip round trip and shutdown must pass. `-Mode shop -CheckpointPrefix .tmp_<new-name>` exercises the existing two-wave native shop loop with Mod Loader enabled and saving disabled. Register `.tmp_<new-name>-host-checkpoints` and `.tmp_<new-name>-guest-checkpoints` and their checkpoint files before running, and clean them after both processes stop. Save/restart scenarios remain in the [historical guide](testing.zh-CN.md).

Require every expected PASS marker and no `SCRIPT ERROR`/failed assertion. Static checks do not replace runtime tests. Existing CI verifies packaged file contents and checksums, PowerShell syntax and optional Windows worker behavior. It cannot run proprietary Brotato scenes without the local game project.

## Recorded local evidence

- With Mod Loader enabled, `lobby_ui_tests.gd` checks initialization without Steam or custom launch flags, no sockets on entry, then the main menu and simulated lobby. Seven rows survive twenty refreshes without recreation. Earlier clipboard controls used a substitute; the current invitation-dialog copy check accesses the desktop clipboard and can encounter operating-system contention.

### LAN memory profiles

From v0.4.58, run these separately in PowerShell 7.2+ from the Mod directory. Set `$runner` to the configured `project-runtime.mjs`. Start with `-Seconds 10` for a short check, then use 120 or longer. Do not run competing LAN fixtures on the same port.

```powershell
./verification/run_lan_soak.ps1 -RuntimeRunner $runner -Seconds 120
./verification/run_lan_soak.ps1 -RuntimeRunner $runner -Seconds 120 -FullProject
```

The default `MainLoop` skips project autoloads. `-FullProject` restores the original `SceneTree` startup with Mods disabled. Both run the same eight-endpoint workload, not a rendered battle. The sampler verifies the engine PID, executable, start time and direct parent against the project runner. `startup_peak_ws` is the process high-water mark before opening sockets, not the peak of the load phase. Compare the **load** deltas and 200 ms samples separately from startup, two seconds idle, two seconds connected idle, drain and post-close. The script checks both application and native receive queues and verifies by weak reference that the transports and sockets are released. A passing run does not imply a clean engine shutdown.

The process working set is resident memory; private bytes measure private committed memory, not residency. The engine allocator covers only part of either. In the full-project profile, working set fell from 2,326,929,408 to 884,736 bytes during idle while private bytes stayed at 2,409,078,784. The large peak in #77 is reproducible **before opening a LAN room**. A sampler starting only after the handshake can miss that peak. This comparison does not isolate individual game resources or demonstrate a reduction in players' RAM use.

Local Windows results, 120 seconds of load per run, bytes unless noted:

| Profile | Startup peak WS | Sampled load peak WS | Load private delta | Load CPU | Motion delivered | Reliable |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Full project | 2,327,379,968 | 2,327,666,688 | −552,960 | 10.72 s | 85,008/85,008 | 840/840 |
| Transport only | 433,688,576 | 434,294,784 | −32,768 | 11.12 s | 85,008/85,008 | 840/840 |

Both completed 6,000 ticks, reached 56 queued packets and drained completely. The allocator delta was +34,508 at every ten-second checkpoint, peaked at +133,912 in fixture samples and returned to within 128 bytes of initial idle after close. Neither run shows sustained growth over this window. Full-project shutdown still reports live engine resources.

Two earlier 10-second full-project trials with a 2 ms handshake pump delivered 6,906 and 6,929 of 7,084 motion messages, failing the 98% gate. With the handshake using the same 20 ms cadence as the load, three short runs (two full, one isolated) each delivered 7,084/7,084 motion and 70/70 reliable messages. The gate is unchanged. These are loopback observations, not proof of long-term leak freedom, a CPU speedup or physical LAN/Steam behavior.

### Version 0.4.57 continuity, LAN succession and sustained load

- `sync_timing_tests.gd`: bounded visual-only extrapolation (50 ms, 32 units), adaptive jitter buffering, gradual blending on fresh samples and freeze after a prolonged gap. Rendered positions must not alter snapshot rows or local collision/damage positions. A valid frame on a new route changes the timing probe without clearing combat state; stale duplicates must not change it.
- `lan_transport_tests.gd`: three session instances hand off an idle, verified private lobby, derive a fresh secret, reject the old secret and retain removals. Discovery and compatibility checking run again. Solo-host and active-practice departure cannot use this path. Sudden disconnection and native mid-combat migration remain unsupported.
- `lobby_ui_tests.gd`: collapsed rooms survive the temporary no-room-ID discovery interval, show reconnection with unavailable RTT and restore the same panel. A cancelled/failed reconnect still cleans up normally.
- LAN application reads keep their packet/byte/time budgets. If processing a round queued relay or control output, one additional native pump sends it without waiting for the next session tick; idle rounds do not add a pump. `receive_stats()` exposes `flushed_ticks`, accepted outgoing bytes/packets and peak application queue size. These counts do not include ENet framing, retransmissions or Steam traffic.
- `lan_soak_tests.gd`: eight real ENet endpoints in one process exchange 512-byte motion payloads and ordered reliable markers. Every five seconds, a fourfold burst and four ticks without application draining exercise queue limits. Each receiver checks sender, destination and consecutive reliable sequence, not just aggregate counts. The generator skips overdue slots rather than issuing an unlimited catch-up burst. The acceptance thresholds remain at least 45 ticks/second, 98% motion delivery, all reliable markers, empty final queues, queue peak at most 64 and bounded diagnostic samples. Timed work, memory delta, enqueue bytes and queue residence are fixture metrics, not Internet RTT or wire traffic.
- Historical full-project sample after the bounded output pump: 6,000 ticks in 120 seconds; 84,348/85,008 motion deliveries (99.22%); 840/840 ordered reliable markers; final queues empty; peak queue 56; maximum application residence 80 ms. Accepted outgoing bytes total 45,185,007. Allocator usage stayed at +63,180 bytes in every ten-second sample and ended at +64,860 bytes; sampled allocator peak was +162,584 bytes. The old sampler measured 9.05 CPU seconds over 122.3 seconds including teardown and 2,327,277,568 bytes peak working set. See [LAN memory profiles](#lan-memory-profiles) for the startup control.
- Earlier instrumented 120-second attempts delivered 83,022 and 81,737 motion packets and failed the unchanged 98% threshold, despite delivering every reliable marker. An extra-channel experiment did not establish a benefit and was removed. The bounded output-pump sample passes, but one passing smoke soak does not establish robustness across machines. Existing engine teardown warnings about live resources/memory pools remain visible in captured output; they are not counted as a clean leak test.

### Version 0.4.56 mixed routes and LAN

- `peer_route_tests.gd`: three simulated peers select Steam, LAN and NAT independently. Verify the 12 ms cost margin, distinct replies, reset on interruption, immediate failover, and retry after stale probes. Repeated candidate offers must preserve the pending handshake.
- The same suite uses two loopback UDP sockets with staggered startup, discards datagrams for 9.3 seconds of simulated time, then restores delivery. Reliable events and fallback motion reach a **fake** Steam sender. Recovered motion reaches the other socket without an extra Steam send.
- `lan_transport_tests.gd`: seven concurrent loopback discovery requests, replies queued at the deadline, mismatched manifest rejection, eight ENet endpoints in one process, guest-to-guest relay, removal of queued messages on departure, duplicate rejection, rejoin and kick enforcement.
- `run_duo_tests.ps1 -Mode lan` checks two independent processes, practice tick 80, RTT, departure and port reuse. Run these tests sequentially: LAN uses fixed ports.

Before calling these routes stable on physical networks, repeat the tests on separate machines. In one private Steam room, keep a Steam-only peer, a local peer and a remote NAT peer active together. Record per-peer route, RTT, jitter, loss and time to recovery as each direct path is interrupted separately. Verify control events and rewards arrive once, other peers stay connected, and restored paths have fresh measurements. Repeat offline LAN discovery and rejoin over wired and wireless adapters with seven guests. Local tests do not establish these results.

## Lobby layout

### Version 0.4.55 local coverage

- `latency_indicator_tests.gd` checks full green bars and `0 ms` for the local host, a remote combat host while the local player owns the lobby, and unknown, pending and timed-out endpoints. Unknown identities must never be treated as a local host.
- `lobby_ui_tests.gd` checks the expanded panel and the collapsed badge across simulated host changes. `native_wave_tests.gd` checks the battle HUD. The LAN duo test compares the guest display against its probe, not a hard-coded delay.

### Version 0.4.54 local coverage

- `lobby_ui_tests.gd` checks that hover, press and focus do not extend the signal button outline. It observes the panel shrinking toward the button without disconnecting, then restores the same panel and verifies that the power-off beam is centered and shrinks before the room disconnects. A second action during either transition must not interrupt it.
- `native_menu_tests.gd` closes an idle panel through the power-off animation and checks that the online menu remains usable afterward.

### Version 0.4.53 local coverage

The inset panel supersedes the previous edge-to-edge layout. Check that collapsing releases the modal layer, the single host reading follows a simulated host change, and a click expands the original panel and wave instance. Explicit leave must release membership. Practice checks keyboard selection, free movement, revival and constant camera scale. Native tests cover local sprite copying, ghost-only poses, loss of the followed peer, simulated revival and two-process defeat/retargeting. These checks do not establish hardware network quality or visual fidelity for custom character renderers.

- `lobby_ui_tests.gd` checks the inset, rounded lobby at 800×600, 1024×720, 1280×900 and 1920×1080. It verifies full-width Chinese hints, equal-width invitation actions, a responsive seat grid, latency bounds and keyboard focus. In a simulated eight-seat room, the collapsed indicator must not query any peer routes for a local host. After a host change it must query only the new host. Set `NETPOTATO_IDLE_CAPTURE`, `NETPOTATO_LOBBY_CAPTURE` and `NETPOTATO_PRACTICE_CAPTURE` to save rendered screenshots. These are local simulations, not Steam multi-device validation.
- `lan_transport_tests.gd` uses UDP loopback for discovery (including a wrong key and bounded timeout), then ENet for membership and payloads. `-Mode lan` and `lan-managed` exercise two local processes with the broadcast destination replaced by loopback. Neither proves Wi-Fi broadcast or firewall behavior.
- `live_wave_tests.gd` feeds 40 input opportunities over two simulated seconds. The acknowledged idle guest sent 11 packets (1,982 application bytes); movement and unconfirmed stop inputs remain at full cadence. This is not a whole-game bandwidth or CPU measurement.
- On Windows, after building the worker and running `verification/build_test_package.ps1` without `-ReleaseTag`, run `node <runner> --project . -- --no-window --disable-mods -s res://mods-unpacked/Yoko-NetPotatoProbe/verification/bundled_worker_tests.gd`. Require the mounted ZIP handshake without worker flags and rejection of a missing binary and wrong digest. `-Mode lan-managed` separately checks continued play after disconnect. CI checks the embedded digest against the tested Windows binary.

- Binary fixture: 499 vs 692 JSON bytes (27.9% reduction). At 100 iterations, approximately 277/303 us median/p95 for binary encode/decode vs 61/67 us for JSON. Timings are machine-dependent and include validation, not network traffic.
- Prediction trace: all nine cadence/delay combinations preserve authoritative rows, bound pending input and fade stale prediction. At 30 FPS/100 ms snapshot delay, mean display error was 15.39 pixels vs 56.09 without prediction; correction-distance p95 was 23 pixels.
- Recipient fixtures: distinct near/far bullet lists, re-entry, retained fast/new bullets, stale-pose fallback and unmodified enemy/event rows. The host remains authoritative for hits when bullet visuals are omitted.
- Local native impaired trace: both processes completed material pickup, bullet contact and death/retargeting. The host observed 37 binary motion packets and six intentional omissions. Counts depend on frame scheduling.
- Network budget fixture (simulated transport): 30/60/144 FPS frames produce the same 50 ticks per second with skipped intervals after a stall; the receive budget stops on packet count, bytes or elapsed time, keeps the LAN backlog in order, and stamps deferred packets with their original arrival time. Worker policy fixture (in-memory, no process): the worker is used only when it saves bytes, is bypassed during a per-size cooldown and after a slow reply, and a superseded response is discarded. These fixtures measure policy, not the real worker or a network.

These are local simulations. Do not advertise low internet latency, arbitrary-Mod compatibility, eight-player native completion, NAT traversal or seamless native combat migration as verified.

## Cross-device release checklist

### Version 0.4.45 local coverage

- Godot 3 static checks passed for the changed session, socket, facade, entry
  point and compatibility test scripts with zero errors or warnings.
- The compatibility suite passed the versioned public API contract, offline
  safe defaults and the 20 ms session tick contract. The private-room suite
  passed simulated two-to-eight member fanout, retry, ownership changes and
  cleanup. The sync timing suite passed native cadence, bounded prediction,
  route reset and no-post-stall-burst checks.
- These results are local simulations and parser/runtime checks. They do not
  establish cross-router NAT traversal, Internet Steam quality, or a physical
  eight-player frame-time budget.

### Version 0.4.50 local coverage

- `native_motion_codec_tests.gd` passed byte-for-byte shared-prefix equivalence, independently filtered bullet decoding, truncation and room-framing checks. A local synthetic 512-enemy/512-bullet seven-recipient microbenchmark measured a median of about 1.97 ms for seven complete encodes versus 0.28 ms for one shared prefix plus seven bullet tails. This is codec/build CPU time on one machine, not full game frame time or cross-device latency.
- `private_lobby_session.gd` now builds the common prefix lazily after a recipient passes its motion pacing gate. Invalid binary prefixes still use the existing JSON fallback. No protocol fields or version changed. This path runs in GDScript; the measured repeated enemy-row encoding was removed before considering a C# IPC migration.

### Version 0.4.51 local coverage

- `native_motion_interest_tests.gd` passed exact output comparisons against the old implementation over seven recipient positions, float radius boundaries, first/repeated/backward timestamps, empty frames, removed/reappearing IDs, stale/future/missing poses, full-refresh messages, counters and immutable event rows. On this machine, the 512-bullet/seven-peer median filter was 1.449 ms legacy versus 0.853 ms optimized; observation was 0.292/0.300 ms; combined work was 1.765/1.158 ms (about 34% lower). Synthetic benchmark sizes also include 128 and 1,024 bullets with one and seven peers. Measurements cover this path only, not whole-game frame time, real Mods or network quality.
- `motion_stage_tests.gd` retains coverage for stale/missing poses, boundary distance, fast/new bullet fallback and immutable event rows. No protocol fields changed. This local synthetic result does not establish performance with real Mods or cross-device gameplay.

### Version 0.4.52 local coverage

- `native_motion_codec_tests.gd` now exercises the paced sender and receiver together. It confirms room-prefixed binary packets decode for individually filtered recipient views, packets skipped by pacing are absent, old-room packets are rejected after a room change, and invalid binary input uses the room-framed JSON fallback. This caught and fixed a sender path that omitted the room prefix on shared binary motion packets. The result is local protocol correctness coverage, not cross-device Steam, LAN or NAT validation; no latency claim is made.

### Version 0.4.49 local coverage

- `private_lobby_session_tests.gd` passed cache invalidation checks for the compatible peer list and its probe map. Incompatible repeated offers do not rebuild the cache; completed compatibility and peer departure do. Cached room prefixes remain unchanged when a payload is packed and refresh when the lobby ID changes.
- `peer_route_tests.gd` passed direct UDP frame-slot reuse: slots allocate on demand up to the receive limit, retain dictionary identity, hold the latest endpoint and payload, and report zero frames after an empty poll. Real local UDP loopback verifies a zero poll limit, detached compatibility `poll()` results across later polls, router output clearing, and storage release on close. Authenticated UDP loopback, route, replay and tamper checks still passed.
- `private_lobby_session_tests.gd` additionally verified a compatible peer's cached probe identity, handshake rejection and reconnect invalidation, unchanged compatibility after a repeated accepted decision, non-ASCII room-prefix packing, and native frame prefixing.
- Static checks passed for the five changed scripts with zero errors and warnings. Results are local fixtures; no cross-device timing or memory benchmark was made. Each direct socket retains at most 32 frame dictionaries once populated; packet data itself still comes from Godot's UDP API.

### Version 0.4.48 local coverage

- `peer_route_tests.gd` passed the new probe cache check: the route cost and quality statistics match an independent reference calculation, stay unchanged and unrebuilt across repeated calls, update after a new sample, and return `-1` for stale, timed-out and reset states. The existing loopback, tamper, replay, preference and mixed-route checks still passed.
- `private_lobby_session_tests.gd` passed the new compatible-peer cache check: the list is not rebuilt while nothing changes, is rebuilt after an offer, after an accepted decision and after a peer is forgotten. All earlier session, preflight, fanout and handover checks still passed.
- `sync_timing_tests.gd`, `network_budget_tests.gd` and `compatibility_manifest_tests.gd` passed unchanged. All results are in-memory or loopback fixtures; no cross-device run was made.

### Version 0.4.47 local coverage

- `network_budget_tests.gd` passed the 30/60/144 FPS cadence, packet/byte/time budgets, ordered LAN backlog with preserved arrival timestamps and bounded diagnostics. `worker_policy_tests.gd` passed the measured-savings gate, size-bucket cooldown, latency threshold and superseded-response rule. `sync_timing_tests.gd` passed the lost-baseline request, throttled full refresh and event/epoch guards. `lobby_ui_tests.gd` passed with Mod Loader enabled. All are simulated transport or in-memory fixtures; no cross-device run was made.

### Version 0.4.46 local coverage

- `motion_stage_tests.gd` passed recipient filtering, immutable frame checks, prediction cases at 30/60/144 FPS and 40/100/220 ms snapshot delays, plus an exact-radius inclusion/outside-radius exclusion regression.
- The bullet visibility loop now compares squared distances, removing per-recipient square roots while preserving the inclusive radius boundary. This is a focused CPU-work reduction, not a measured whole-game performance gain; no cross-device latency test was run.

### Version 0.4.44 local coverage

- The project-locked Godot 3 Mono runtime passed `lobby_ui_tests.gd` with ten active Mods. The empty-room Chinese notice stayed full-width with at most three lines, and the stacked header stayed within two subtitle lines. Eight simulated seats kept at least 240 pixels for identity text beside latency values (including disconnected and four-digit readings). At 800×600 the grid used one column; at 1024×720 and 1280×900 it used two; at 1920×1080 it used four. The full-window panel, button, member and latency bounds passed without horizontal body overflow. A rendered lobby PNG was produced and confirmed as a valid image. This does not establish real Steam or physical-LAN multiplayer behavior.
- `native_menu_tests.gd` passed first mouse-click opening, keyboard reopening and cooldown handling using the real extended main-menu scene. Static checks of all five changed GDScript and scene files passed without errors or warnings.

### Version 0.4.42 local coverage

The native-menu regression test starts Brotato's title screen and obtains the
Online Co-op button through the real main-menu extension. It exercises mouse
activation, keyboard accept, reopen after the button press cooldown, and opens
the lobby without manually bypassing the title screen's popup stack. Lobby
creation is deferred until the menu's own pressed handler has completed.

### Version 0.4.41 local coverage

The retained peer-route suite verifies STUN transaction/source checks and XOR
address decoding, a real authenticated UDP loopback, signed RTT probes,
tamper/replay rejection and preference negotiation. A deterministic room
fixture simulates independent Steam/LAN/NAT choices, one-peer outage, unchanged
routes for the other peers and fresh clock samples after recovery. It does not
cross real routers or use live Steam sockets.

The private-room suite simulates two through eight members for shared-state
fanout, unchanged-state suppression, failed-send retry, late admission,
ownership changes and stale publication rejection. The native UI suite checks
channel registration, binding, safe defaults, route controls and missing
measurements. These are integration contracts, not arbitrary-Mod compatibility
or full eight-player native-run evidence.

The session pump is intentionally bounded rather than frame-driven: it runs at
20 ms, reads at most 64 Steam packets and 128 LAN packets per tick, and leaves
additional LAN packets queued for the next tick. Bound Mod channels are sampled
every 250 ms but are encoded and published only after a deep state change or a
new room owner. The direct socket has its own 32-packet read budget. These
contracts are covered by static checks and the private-room suite; they are not
a substitute for frame-time measurements on physical eight-player clients.

Use the same bundled release ZIP and verified SHA-256 on each installation. Do not publish room invitations or credentials in logs.

For packaging checks, follow the [Windows build sequence](../README.md#development-and-releases). Verify that `worker/NetPotato.Battle.exe`, its checksum and the bundled adapter pin match the tested binary. Start a private practice session through Mod Loader with no custom arguments; only the combat host should start the worker. Restart with `--netpotato-no-worker` and verify the same scenario without the helper. Never put a separate EXE beside the ZIP for this test.

| Scenario | Required evidence | Status |
| --- | --- | --- |
| Two Steam clients, separate PCs/accounts, not friends | Private invitation, version/Mod rejection, stable motion/events and RTT display | Pending physical test |
| Two PCs on trusted Ethernet/Wi-Fi | Private LAN join, firewall guidance, measured jitter/loss, guest departure and host port reuse | Pending physical test |
| Steam invitation on the same LAN | Compare Steam and authenticated LAN motion; no broadcast invitation discovery for Steam codes | Pending physical test |
| Different internet NATs | Verify STUN discovery and authenticated punching, independent RTT and fallback with blocked/symmetric NAT | Pending physical test |
| One room with all three motion routes | Keep Steam, LAN and NAT clients active together; change one preference and disconnect one peer without resetting the others | Pending physical test |
| Third-party shared-state channel | Check identical and mismatched schemas, late admission, retry, owner change and custom game behavior on real clients | Pending physical test |
| Two through eight independent clients | Native combat/shop performance, entity load, bytes/s and frame-time p95 | Pending physical test |
| Abrupt native host loss | Safe stop/checkpoint recovery without duplicated rewards, not cosmetic live authority switching | Pending physical test |

Record build/ZIP digest, platform, player count, route, frame-time median/p95, RTT/jitter/loss window, reconnect/recovery outcome and exact failures. Redact Steam IDs and invitations before sharing. Compare worker on/off and interest on/off where supported using the same scenario; do not infer a network speedup from byte savings alone.
