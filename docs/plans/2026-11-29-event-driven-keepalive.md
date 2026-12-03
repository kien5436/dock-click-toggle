# DockClickToggle: Event-Driven KeepAlive Plan

Revised December 1, 2026. Reviewed against source at `b6cc10c` on December 2, 2026.

## Goal

Remove both polling loops of the current design (the LaunchAgent that re-runs `start-via-open.sh` every 60 s, and the in-app 30 s heartbeat) so a healthy app causes zero scheduled wakeups. Tap recovery stays fully event-driven: `tapDisabled*` events, wake and unlock notifications, and an activation probe that catches a silently dead tap. launchd restarts the app only after an unexpected exit. Fatal failures are shown in a native alert and recorded in `status.json` and `err.log`; the app never sits silently broken.

## Revision decisions

- Implementation code blocks are removed from this plan. The launcher, recovery and alert contracts are specified in prose and enforced by tests; duplicating full implementations here invites drift from `main.swift`.
- The stale Terminal launcher is retired. `scripts/install.sh:37` already installs `start-via-open.sh`, so `start-via-terminal.sh`, its build copy, its CI check and the README fallback claims are dead code.
- The launcher still stamps `STARTING` before launching, but no previous-run state is carried in `status.json`. Crash history is left to `err.log`, where the launcher logs the final state on every exit.
- `lastEventAt` activity telemetry is removed. It does not drive recovery, and it cannot detect a silently dead tap; `status.json` writes are limited to state transitions.
- `statusAgeSeconds` is removed from `diagnose.sh --json`; no script consumes it. The human "last status write age" line remains diagnostic only and is never a failure signal.
- `Retry` loops in place by default. The `RETRY` relaunch fallback is added only if Spike 1 proves a fresh process is required for new permission grants.
- `ClickEligibility` is not introduced. Only `shouldMinimize` is extracted; the Dock lookup, frontmost check and window check remain staged in `handleMouseDown`.
- The `/tmp/dock-click-toggle.status` mirror is removed now. `Sources/DockClickToggle/main.swift:80` is its only writer; no script or doc reads it.
- The supervisor test stub gets its own process name and bundle identifier so LaunchServices cannot attach to the installed app.
- Absent docs are not dependencies and are not recreated. Only the new test files (`scripts/test.sh`, `tests/UnitTests.swift`) are created by the plan; everything else updates files that exist in the tree.

## Old vs revised at a glance

| Measure | Old (polling) | Revised |
| --- | --- | --- |
| Scheduled wakeups while healthy | 1 launcher run per minute plus 1 timer fire per 30 s (1,440 + 2,880 per day) | 0 |
| Processes while healthy | a fresh launcher run every minute | the app, one launcher shell and one long-lived `open -W` |
| `status.json` writes while idle | every 30 s (2,880 per day) | 0; written only on state transitions |
| Tap-death detection | up to 30 s, by timer | next app activation; wake and unlock on event |
| Input stall during recovery | up to \~6 s of sleeping, including inside the tap callback | none; recovery is deferred off the callback and never sleeps |
| Failure visibility | log and status file only | native alert, status file and log |
| Deliberate quit (`pkill`) | respawned within 60 s | stays stopped |
| Crash recovery | next 60 s tick | immediate after a long run; at most 60 s after a quick crash |

## Features

### 1. Blocking supervisor launcher

**What it does.** launchd runs `start-via-open.sh`. The script stops any previous instance, stamps `status.json`, starts the app with `/usr/bin/open -W -g`, and blocks until the app exits. It then reads `status.json` and maps the final state to an exit code: `STOPPED` or `FAIL` returns 0, anything else returns 1.

`scripts/install.sh:37` already installs this script. The change is the script's behavior, not the install path.

**Impact.** launchd sees one long-lived job instead of a job that fires every minute. The LaunchServices launch path is unchanged, so TCC trust, the signing identity and the `local.dock-click-toggle` bundle id are preserved. `-j` is dropped so the fatal alert is visible; TCC attribution is unchanged.

**Performance.** `open -W` waits in `kevent`, so the supervisor costs nothing while the app is healthy. It removes 1,440 launcher runs per day.

Hardening built into the launcher:

- Stops the old instance with SIGTERM, waits up to \~3 s in 0.2 s steps, then SIGKILL. `kickstart -k` can never attach to a half-dead instance.
- Runs `open -W` in the background and `wait`s, with a TERM/INT trap installed before `open -W` starts that stops the app and the `open` process. The app is started by LaunchServices, not as a child of the job, so without the trap `launchctl bootout` would leave it running. The trap tolerates an unset `open_pid`.
- Sets `status.json` to `STARTING` before launching, so a failed launch cannot be mistaken for a clean stop, and logs `app exited, state=X` to stderr, so every restart leaves a trace in `err.log`.
- The process name is configurable (`DOCK_CLICK_TOGGLE_PROCESS_NAME`), so supervisor tests can run beside the real app.

### 2. Crash-only KeepAlive

**What it does.** The plist gets a `KeepAlive` dictionary with `SuccessfulExit = false` and `ThrottleInterval = 60`. `StartInterval` is removed and `RunAtLoad` stays.

**Impact.** launchd restarts the job only when the launcher exits 1. A deliberate stop or a declined fatal report stays down, so the alert can never turn into a once-a-minute popup.

**Performance.** The periodic run is gone. `ThrottleInterval` is a minimum gap between launches: a crash after a long run restarts immediately, and a launch that keeps failing is limited to one attempt per minute.

### 3. Status states

**What it does.** `status.json` carries one explicit state, and the launcher exit code follows from it.

The launcher is normally blocked in `open -W` while the app runs. The exit-code column applies only after the app has exited and the launcher reads the final state. It is not a state the launcher is in while the app is healthy.

| State | Meaning | Launcher exit after app exits |
| --- | --- | --- |
| `STARTING` | launching | 1 |
| `OK` | tap active | 1 if the app died without writing `STOPPED` or `FAIL` |
| `RECOVERING` | re-creating the tap | 1 |
| `ATTENTION` | fatal alert is on screen | 1 |
| `RETRY` | startup or recovery failed with no GUI session | 1 (launchd retries at the throttle interval) |
| `FAIL` | user chose Quit after a report | 0 |
| `STOPPED` | clean stop by SIGTERM or SIGINT | 0 |

**Impact.** A crash while the alert is up restarts the app instead of leaving the job dead. A transient failure at early login retries instead of stopping permanently. Only an explicit user decision (Quit) or a clean stop keeps the job down.

**Performance.** No cost. The states replace age-based health checks.

**Crash history.** `status.json` reflects only the current run. `err.log` is the crash history: the launcher logs `app exited, state=X` after every run, and the app logs recovery and fatal errors. No previous-run fields are added to `status.json`.

### 4. Activation probe (event-driven liveness)

**What it does.** On `NSWorkspace.didActivateApplicationNotification` the app evaluates `needsTapRecovery(tapExists:tapEnabled:)` (tap is nil, or `CGEvent.tapIsEnabled` is false) and calls `requestRecovery(reason: "activation_probe")` if needed. This is the same check the heartbeat ran, now triggered by an event. The `tapDisabled*`, wake and unlock handlers stay.

**Impact.** A lost tap is found at the next app switch, which is the moment a Dock click on another app matters. A click on the already-frontmost app's icon cannot be observed, so it gets native Dock behavior instead of minimize. It also produces no app-activation event, so the tap stays dead until another app activates or a wake, unlock or relaunch occurs. A tap that is silently dead while `tapIsEnabled` still reports true is not detected by this probe; see residual risks. Restoring a minimized app is unaffected: DockClickToggle does not consume that click when there is no unminimized window, so the Dock restores the app natively whether or not the tap is alive. If that app was already frontmost, the restore does not change the frontmost app and therefore does not trigger the probe. Intercepting the restore click to check the tap would not help: a dead tap delivers no callback, and a tap that delivers the callback is already enabled.

**Performance.** Zero cost while idle. The check is two cheap calls per activation, versus 2,880 timer fires per day.

### 5. Non-blocking recovery with coalescing and backoff

**What it does.** Every recovery request goes through one entry point, `requestRecovery(reason:)`, and is deferred with `DispatchQueue.main.async`. A request is ignored while `isRecoveringEventTap` is true or within 2 s of the last successful recovery. Otherwise the app writes `RECOVERING`, logs the reason, detaches the tap and calls `attemptRecovery(attempt: 0)`.

`attemptRecovery` calls `createAndAttachEventTap()` once, with no sleep. On success it records `lastRecoveredAt`, clears the flag and writes `OK`. On failure it schedules one-shot retries at 1 s, 3 s and 8 s. After the last failure it derives the error from `checkRequiredPermissions()` (falling back to `event_tap_recreate_failed`) and calls `promptFatalError`; if that returns false the app exits 1.

Startup keeps its bounded retry through `createAndAttachEventTapWithRetries()`: three attempts, 2 s apart, used only by `start()`.

The existing `tapDisabled*` handler keeps its immediate re-enable attempts. Only the fifth consecutive failed re-enable calls `requestRecovery`; normal `tapDisabled*` events must not rebuild a tap that recovered in place. Wake, screen wake, session active, unlock and the activation probe call `requestRecovery` directly.

Recovery is the tap-lifecycle path, not the permission path:

| Trigger | Calls `requestRecovery`? | Handled by |
| --- | --- | --- |
| Wake, screen wake, session active, unlock | Yes | Recovery |
| App activation with tap nil or disabled | Yes | Recovery |
| Fifth consecutive failed `tapDisabled*` re-enable | Yes | Recovery |
| First four `tapDisabled*` re-enable failures | No | Immediate re-enable |
| Startup tap creation failure | No | 3-attempt startup retry, then fatal alert |
| Missing permissions at startup | No | Fatal alert |
| Missing permissions during recovery | Recovery attempt fails | Fatal alert after backoff |
| Healthy Dock click | No | Normal click handling |
| `kill -USR1` | No | Detaches the tap; the next recovery trigger recovers it |

Missing permissions do not trigger automatic recovery. They are a fatal condition handled by the alert and Retry path; recovery only reaches that path if tap creation still fails after the backoff.

**Impact.** A wake that arrives before WindowServer is ready no longer escalates to an alert. Five wake and unlock notifications cause one tap rebuild instead of five.

**Performance.** The old recovery slept up to \~6 s on main, and from inside the tap callback after five consecutive disables, which stalls input handling. The revised path never sleeps and never recovers inside the callback. The retry timers exist only after a failure, so idle stays at zero wakeups.

### 6. In-app fatal report with Retry and Quit

**What it does.** Any fatal condition writes `ATTENTION` and stderr first, then shows a native modal alert. The text names the missing permissions when there are any, since the error is derived from the permission check before falling back to a generic code. `Retry` re-checks permissions and recreates the tap; on success the app returns to `OK` and keeps running. `Quit` writes `FAIL` and returns false; the caller exits 1, and the launcher then exits 0. With no GUI session the app writes `RETRY` and returns false; the caller exits 1, so launchd retries. `SIGTERM` and `SIGINT` go through `teardown()`, which writes `STOPPED` and ends with `Darwin.exit(0)`.

**Retry decision.** While a GUI session exists, `Retry` stays in the alert loop if permissions are still missing or tap creation still fails. If Spike 1 shows that a permission grant only applies to a fresh process, add the `RETRY` fallback: after a failed Retry with permissions reported granted, write `RETRY` and exit 1 so launchd relaunches. Do not add that fallback speculatively. Auto-dismissing the alert when Accessibility changes is out of scope; Retry is the only recovery path.

**Impact.** The user sees why clicks stopped and can fix it in place. There is no silent failure and no respawning popup.

**Performance.** No cost until a failure occurs. `checkRequiredPermissions() -> String?` is pure (it returns the error text and writes no status), and `missingPermissions() -> [String]` supplies the alert text.

### 7. Diagnostics

**What it does.** `diagnose.sh` resolves the launcher from the installed plist's `ProgramArguments` instead of hard-coding `start-via-terminal.sh`, falling back to the bundle's `Contents/Resources/start-via-open.sh` when the plist is missing. It reports `launchAgentProgramArguments`, `launchAgentKeepAlive`, `launchAgentStartInterval` (`none` when absent) and `launchAgentThrottleInterval`. The human status-age line becomes "last status write age", and age is never a failure signal. Remove the `statusAgeSeconds` JSON field; no script consumes it.

**Impact.** One command shows the real supervisor policy and the current run's status. The `/tmp/dock-click-toggle.status` mirror is removed now: `main.swift:80` is its only writer, and no script or doc reads it. `status.json` becomes the single source of truth.

**Performance.** None; this is observability only.

## Constraints and scope

- Preserve TCC trust: LaunchServices `open` path, stable signing identity, bundle id `local.dock-click-toggle`.
- macOS 14+.
- In scope: retiring the stale Terminal launcher (`scripts/start-via-terminal.sh`), its build copy, CI check and README claims. `install.sh` already uses `start-via-open.sh`.
- Out of scope: SMAppService login items (they lose TCC trust), a menu bar item or preferences, changing minimize behavior, the Dock item cache TTL, and moving Dock AX lookups out of the tap callback. The fatal alert is error reporting, not product UI.

## Test suite

One entry point, `./scripts/test.sh`, with no new dependencies. It prints `ok:`, `FAIL:` and `skip:` lines and exits non-zero on failure. It replaces `scripts/test-open-launcher.sh`.

1. **Unit (Swift, no TCC).** Compile `main.swift` and `tests/UnitTests.swift` with `-D DOCK_CLICK_TOGGLE_TEST`. Hoist `distance` and `sameFileURL` to internal file-scope functions so tests need no instance. Covers `distance`, `sameFileURL` symlink equivalence, the `shouldMinimize` truth table, and `needsTapRecovery` for all four combinations. `shouldMinimize` only decides; the Dock lookup, frontmost-app check and `hasUnminimizedWindow` stay staged in `handleMouseDown` so the AX calls still short-circuit in the existing order.
2. **Policy (shell).** Render the plist as `install.sh` does and assert: no `StartInterval`, `KeepAlive.SuccessfulExit` raw `false`, `ThrottleInterval` raw `60`. The launcher contains `open -W`, reads `status.json` and, after Task 3, maps `FAIL|STOPPED` to 0. In `main.swift`, with comments stripped, there is no `Timer.scheduledTimer` or `makeTimerSource` in the normal path, no `startHeartbeat`, no `heartbeatTimer`, and `asyncAfter` appears only in the recovery code; the only permitted timer is the Task 0.4 modal-alert fallback inside `promptFatalError`. `signal(SIGUSR1, SIG_IGN)` precedes the SIGUSR1 source.
3. **Supervisor policy (shell).** Build a minimal AppKit stub with its own process name, executable name and unique `CFBundleIdentifier`. It reads its target status path and chosen state from a config file inside its bundle, because LaunchServices does not forward the caller's environment. Run the launcher with `DOCK_CLICK_TOGGLE_APP_PATH`, `DOCK_CLICK_TOGGLE_PROCESS_NAME` and a sandbox `HOME`. Assert: `STOPPED` gives 0, `OK` gives 1, `ATTENTION` gives 1, no status gives 1 (the stub deletes the status file), and `FAIL` gives 1 in Task 1, flipping to 0 in Task 3; the `FAIL` case blocks for at least 1 s (proves `open -W` waits); a stub that ignores SIGTERM is killed within about 4 s. Print an explicit `skip:` line when there is no Aqua session. Because the process name and bundle id differ, this layer can run while the real app is running.
4. **Diagnose fixture (shell).** Sandboxed `HOME`, rendered plist, fake `INSTALL_DIR` app and a `status.json` fixture; run `diagnose.sh --json` and assert the new launcher, KeepAlive, StartInterval and ThrottleInterval fields, and that `statusAgeSeconds` is absent.

TCC-dependent behavior (real Dock clicks, permission revocation, alert interaction, sleep and wake) stays manual.

## Implementation tasks

### Task 0: Spikes (before Task 3)

Time-boxed checks that fix the design of the alert path:

1. **Retry in place.** Revoke then re-grant Input Monitoring and Accessibility on a running process. Does `tapCreate` succeed without a relaunch? If yes, Retry loops in place. If no, implement the `RETRY` relaunch fallback from feature 6.
2. **Alert visibility.** Show the `NSAlert` from the real app under `CFRunLoopRun()` launched with `open -W -g`. Confirm it appears on top and takes keyboard focus.
3. **Bootout behavior.** Confirm `launchctl bootout` leaves the LaunchServices-started app running (this justifies the launcher trap).
4. **SIGTERM under the alert.** Confirm the dispatch signal source runs while `NSAlert.runModal()` is up. If it does not, add a short modal timer that checks a termination flag so `pkill` still writes `STOPPED` and exits 0.

### Task 1: Harness, crash-only LaunchAgent, supervising launcher

Files: create `scripts/test.sh` and `tests/UnitTests.swift` (both absent); update `Sources/DockClickToggle/main.swift`, the plist template and `scripts/start-via-open.sh`.

1. Add the `DOCK_CLICK_TOGGLE_TEST` entry point ahead of the agent and app branches; hoist `distance` and `sameFileURL` as internal file-scope functions.
2. Write the unit harness and `scripts/test.sh` with `run_unit_tests`, `check_launch_agent` and `check_supervisor_policy`, using `mktemp -d` and a `trap` cleanup. The Task 1 policy contract maps only `STOPPED` to 0 (`FAIL` still maps to 1); confirm this layer fails on the old plist.
3. Update the plist template: remove `StartInterval`, use crash-only `KeepAlive`, set `ThrottleInterval` to 60, keep `ProgramArguments` and `RunAtLoad`.
4. Install the launcher from feature 1. It stamps `STARTING`; it does not preserve prior-run state, because `err.log` is the crash history. Until Task 3 lands, map only `STOPPED` to 0: the app still writes `FAIL` on missing permissions, and mapping it now would turn a permission failure into a silent permanent stop. Add `FAIL` to the mapping in Task 3.
5. Reinstall and verify: `plutil -lint` passes; exactly one long-lived `open -W -g`; idle 3 minutes with `runs` unchanged; `kill -9` restarts within 70 s; `pkill` leaves the state `STOPPED` with no respawn for 2 minutes; `kickstart -k` returns `OK`; `launchctl bootout` stops the app too.

Done when: the suite is green, the plist is crash-only, `kill -9` restarts, and `pkill` stays down.

### Task 2: Remove the heartbeat

1. Add the policy assertion for no repeating timer; it fails on the heartbeat.
2. Delete `heartbeatTimer` (`main.swift:87`), `startHeartbeat()` (`main.swift:348-377`), its call (`main.swift:125`) and its invalidation (`main.swift:404-405`).
3. Reinstall and verify: idle for 2 minutes leaves the `status.json` mtime unchanged and the state `OK`.

Done when: no timer remains and `status.json` writes stop while idle.

### Task 3: Event-driven recovery, activation probe, fatal report

1. Write unit tests first for `shouldMinimize` (modifiers, non-Dock hit, non-frontmost, URL mismatch, no unminimized window, too soon under 0.18 s, all true) and `needsTapRecovery`.
2. Extract `shouldMinimize` without changing lookup order; add `needsTapRecovery`. Do not introduce `ClickEligibility`.
3. Split tap creation into `createAndAttachEventTap()` (one attempt, no sleep) and `createAndAttachEventTapWithRetries()` (3 attempts, 2 s apart, used only by `start()`).
4. Make `checkRequiredPermissions() -> String?` pure and add `missingPermissions() -> [String]`.
5. Add `requestRecovery`, `attemptRecovery` and `promptFatalError` as in features 5 and 6. Route wake, screen wake, session active, unlock, probe and the fifth-failed-`tapDisabled*` fallback (`main.swift:242`) through `requestRecovery`.
6. Rework `start()`: permission error or create failure goes to `promptFatalError`. It returns true only after a tap exists, so startup must not create it again; on false, `start()` exits 1.
7. Add the activation-probe observer on `didActivateApplicationNotification`, calling `requestRecovery(reason: "activation_probe")` when `needsTapRecovery` is true.
8. Make `teardown()` end with `Darwin.exit(0)`, and add the `SIGUSR1` test hook: `signal(SIGUSR1, SIG_IGN)`, then a dispatch source retained in `signalSources` that calls `detachEventTap()` and logs a line. It simulates silent tap death. Add the Task 0 fallback if the signal source does not run under the modal alert.
9. Enable `FAIL` in the launcher mapping and update the policy and supervisor assertions from `FAIL -> 1` to `FAIL -> 0`. Implement the `RETRY` relaunch fallback only if Spike 1 requires it.
10. Manual checks: ten app switches leave no `activation_probe` in `err.log`; `kill -USR1` plus an app switch recovers and the next Dock click works; revoke Input Monitoring, then USR1 and switch: the permission alert appears, Retry re-shows it while missing, and Retry after re-grant returns `OK` (or the `RETRY` relaunch path completes); Quit leaves `FAIL` and no respawn for 2 minutes; `pkill` while the alert is up exits cleanly; `kill -9` while the alert is up restarts; sleep and wake still recover.

Done when: the probe recovers a detached tap, normal switching causes no recovery, and every fatal error gives an alert plus status and stderr, with Quit staying down and Retry recovering in place.

### Task 4: Diagnostics, cleanup, README, CI

1. Update `diagnose.sh` as in feature 7, including removing the `statusAgeSeconds` JSON field, and add the diagnose fixture layer to `test.sh`.
2. Remove the `age <= 120` gate from `test-agent-login-item.sh` (line 122) and `test-smappservice-login-item.sh` (line 116).
3. Delete `scripts/test-open-launcher.sh`, `scripts/start-via-terminal.sh`, the README "Experimental Open Launcher Test" section and the stale Terminal-fallback claims. Remove the Terminal script copy from `scripts/build.sh:89-90`; change the CI bundle check from `start-via-terminal.sh` to `start-via-open.sh`; remove the `/tmp/dock-click-toggle.status` write from `main.swift:80` and remove that path from the cleanup lists in `install.sh:46` and `uninstall.sh:19` without dropping the `status.json` reset.
4. Add `./scripts/test.sh` to CI after the "Validate plists" step.
5. README: add an "Error Reporting" section (alert, Retry, Quit, `kickstart` to restart); rewrite the launcher section as "Why The Launcher Uses `open -W -g`"; update Install (first launch shows the permission alert, not `FAIL`), Check Status (healthy means `state=OK`, process running, tap created, pid match; the job is `running` while the app lives), Manual Restart (`kickstart -k`, `bootout`, `pkill` is a clean stop, `kill -9` simulates a crash), status states (`ATTENTION`, `RETRY`), Troubleshooting (permission failures surface as `ATTENTION`/`RETRY`, not `FAIL`) and Known Limitations; remove all 30 s / 120 s / 60 s polling text and fix the SMAppService/LoginItem Agent sections that still call the Terminal launcher the default. Drop the README "Manual Testing" link when its target is absent.
6. Run the full verification below, then `uninstall.sh`, `install.sh` and repeat the Task 1 runtime checks.

Done when: `./scripts/test.sh` is green and wired into CI, diagnose reports the real launcher and crash-only policy, no Terminal launcher or `/tmp` mirror references remain, and the README describes the alert and no-respawn behavior.

## Verification

- `./scripts/test.sh`, `./scripts/build.sh`, `./scripts/diagnose.sh --json`
- `/usr/bin/plutil -lint ~/Library/LaunchAgents/local.dock-click-toggle.plist`
- `launchctl print gui/$(id -u)/local.dock-click-toggle | grep -E 'runs =|state =|last exit code'`
- Idle cost, measured directly: `top -pid <pid> -stats pid,command,idlew -l 3` for the app, the `open` process and the launcher should show near-zero idle wakeups; `runs` unchanged for 3 minutes; `status.json` mtime unchanged while idle.
- Cleanup check: outside this plan, no references to `start-via-terminal`, `test-open-launcher` or `/tmp/dock-click-toggle.status` remain.

## Residual risks (state in docs)

- A tap that stops delivering while `CGEvent.tapIsEnabled` returns true cannot be detected without a timer or a second tap. Recovery is wake, unlock or relaunch. The old heartbeat had the same blind spot.
- The `SIGUSR1` hook tests the probe mechanism with a simulated failure that may be rare in practice. It is a test-only facility.
- The probe fires only when another app activates; a click on the already-frontmost app's Dock icon with a dead tap is lost.
- Runtime permission loss is not polled. If Accessibility is revoked while the tap still delivers, AX calls fail and are logged, but no alert appears until a recovery or startup permission check runs. Input Monitoring loss that disables the tap is caught only if a recovery trigger runs.
- A quick crash loop restarts at most once per 60 s (`ThrottleInterval`); `kickstart` is immediate.
- `open -W -g` keeps the job in `state = running` while the app is alive, so anything that parses the old "run interval" output must be updated.
- The fatal alert requires the app to stay alive while it is displayed. With no GUI session the app falls back to `RETRY` plus `err.log` and launchd retries.
- `SIGTERM` handling during the modal alert depends on the dispatch source being serviced by the modal run loop; Task 0 and Task 3 verify it. If it is not, the alert needs a short modal timer for the termination flag.
- The supervisor test depends on LaunchServices and an Aqua session; CI skips that layer when no GUI session is available.

## Next version follow-ups

- Close the minimized-frontmost restore gap. When all windows of the frontmost app are minimized, a Dock restore click does not produce an activation event, so a dead tap is not recovered and the next minimize click is lost. Fix this with an Accessibility observer for `kAXWindowDeminiaturizedNotification` on the frontmost app, calling `requestRecovery` when the tap is nil or disabled. Do not try to intercept the restore click inside the dead tap: a dead tap delivers no callback, and a tap that delivers the callback is already enabled.
- If the AX notification proves unreliable, the fallback is a second input monitor used only to trigger recovery, not to handle clicks. That costs another input path and needs its own manual coverage.
- Acceptance check for the fix: minimize the frontmost app, kill the tap with `kill -USR1`, restore the app from its Dock icon, then click the icon again to minimize. Recovery must happen without a timer or a second input tap, and the AX observer must be removed on app switch and teardown.

## Overall done criteria

- `./scripts/test.sh` passes (unit, policy, supervisor, diagnose).
- Installed plist: no `StartInterval`, `KeepAlive.SuccessfulExit=false`, `ThrottleInterval=60`.
- 3 minutes idle: `runs` unchanged, no `status.json` writes, near-zero idle wakeups.
- `kill -9` restarts within 70 s; `pkill` gives `STOPPED` with no respawn; `bootout` stops the app.
- `kill -USR1` plus an app switch triggers `activation_probe` recovery; sleep and wake recover.
- Revoked permissions show the alert; Retry after re-grant returns `OK` (or relaunches via `RETRY`); Quit gives `FAIL` and the job stays down.
- `./scripts/diagnose.sh --json`: `state=OK`, `eventTapCreated=true`, pid match.
- Outside this plan, no `start-via-terminal`, `test-open-launcher` or `/tmp/dock-click-toggle.status` references remain.
