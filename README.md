# macOS Dock Icon Auto Minimize

> **Maintainer note:** Originally created by [@daiqingyuan](https://github.com/daiqingyuan) (original repo deleted). This is a community-maintained continuation at [`kien5436/dock-click-toggle`](https://github.com/kien5436/dock-click-toggle), published under the original MIT license (see `LICENSE`).

DockClickToggle is a small macOS utility that makes the macOS Dock, the bottom app navigation bar, behave more like a Windows taskbar:

- Click the frontmost app's Dock icon to minimize that app's visible windows.
- Click the same Dock icon again while it is minimized to let Dock restore it normally.

It is intentionally tiny, local-only, and dependency-free.

The app includes a custom icon that represents a macOS Dock shelf and a minimize action. The design source is in `assets/icon.svg`, and the build script renders the final `.icns` file automatically.

## Privacy

DockClickToggle does not send data anywhere. It does not use networking, analytics, telemetry, or cloud services.

It needs macOS permissions because of how the feature works:

- Accessibility: read Dock item metadata and minimize app windows.
- Input Monitoring: intercept the mouse down/up pair before Dock reopens the app immediately.

All logic runs locally on the Mac.

## Requirements

- macOS 14 or later
- Swift toolchain available at `/usr/bin/swiftc`
- Accessibility permission
- Input Monitoring permission

## Install

Clone the repo, then run:

```bash
./scripts/install.sh
```

The default install location is `/Applications`. To install somewhere else:

```bash
INSTALL_DIR="$HOME/Applications" ./scripts/install.sh
```

Then enable both permissions in System Settings:

- Privacy & Security > Accessibility > DockClickToggle
- Privacy & Security > Input Monitoring > DockClickToggle

The background launcher does not open permission prompts automatically. If you want macOS to show the permission prompts, run:

```bash
/Applications/DockClickToggle.app/Contents/MacOS/DockClickToggle --request-permissions
```

To check the current permission state without opening prompts:

```bash
/Applications/DockClickToggle.app/Contents/MacOS/DockClickToggle --permission-status
```

On a clean Mac, the first launch shows a native permission alert naming the missing permissions. Click Retry after granting them, or Quit to stop. After enabling permissions, restart the LaunchAgent if needed:

```bash
launchctl kickstart -k gui/$(id -u)/local.dock-click-toggle
sleep 10
cat "$HOME/Library/Application Support/DockClickToggle/status.json"
```

By default, the installer creates:

- `/Applications/DockClickToggle.app`
- `~/Library/LaunchAgents/local.dock-click-toggle.plist`
- `~/Library/Application Support/DockClickToggle/status.json`
- `~/Library/Logs/DockClickToggle/err.log`
- `~/Library/Logs/DockClickToggle/out.log`

## Experimental SMAppService Login Item Test

DockClickToggle also includes experimental `SMAppService.mainApp` commands:

```bash
/Applications/DockClickToggle.app/Contents/MacOS/DockClickToggle --login-item-status
/Applications/DockClickToggle.app/Contents/MacOS/DockClickToggle --register-login-item
/Applications/DockClickToggle.app/Contents/MacOS/DockClickToggle --unregister-login-item
```

Use the wrapper script for safer testing:

```bash
./scripts/test-smappservice-login-item.sh
```

Default mode prepares a real log out / log in test:

- disables the normal LaunchAgent
- renames `~/Library/LaunchAgents/local.dock-click-toggle.plist` to `~/Library/LaunchAgents/local.dock-click-toggle.plist.disabled`
- stops the current DockClickToggle process
- registers the app as an `SMAppService.mainApp` login item
- verifies `loginItemStatus=enabled`

It intentionally skips the same-session `open` probe. The probe is not a pass/fail gate because the real question is whether macOS starts the app correctly during the next login session.

After running the script, log out / log in and then run:

```bash
./scripts/diagnose.sh --json
```

If the login test fails, or if you want to return to the normal launcher:

```bash
./scripts/test-smappservice-login-item.sh --restore
```

This is intentionally experimental. On the current test machine, `SMAppService.mainApp` successfully registers as a login item, but the real log out / log in test still starts DockClickToggle without Accessibility and Input Monitoring trust. This remained true after switching from ad-hoc signing to the local stable signing identity. The result is `event_tap_create_failed`, so `SMAppService.mainApp` should not replace the installed LaunchAgent yet.

Notes:

- `loginItemStatus=enabled` means macOS accepted the app as a login item.
- `loginItemStatus=notRegistered` or `loginItemStatus=notFound` means there is no active `SMAppService` registration.
- The same-session open probe is intentionally ignored; the real proof is the log out / log in test.
- If the real login test reports `accessibilityTrusted: false`, `inputMonitoringGranted: false`, and `event_tap_create_failed`, restore the normal launcher. The next practical experiment is a dedicated LoginItem helper app, with Developer ID signing reserved for formal distribution testing.

## Experimental LoginItem Agent Test

The app bundle also contains a dedicated helper login item:

```text
/Applications/DockClickToggle.app
└── Contents/Library/LoginItems/DockClickToggleAgent.app
```

The main app can register and inspect that helper with:

```bash
/Applications/DockClickToggle.app/Contents/MacOS/DockClickToggle --agent-login-item-status
/Applications/DockClickToggle.app/Contents/MacOS/DockClickToggle --register-agent-login-item
/Applications/DockClickToggle.app/Contents/MacOS/DockClickToggle --unregister-agent-login-item
```

Use the wrapper script for the real log out / log in test:

```bash
./scripts/test-agent-login-item.sh
```

The script disables the normal LaunchAgent, registers `DockClickToggleAgent.app`, verifies `agentLoginItemStatus=enabled`, and stops there. It intentionally does not run a same-session probe. After logging out and back in, run:

```bash
./scripts/diagnose.sh --json
```

If the test fails or you want to return to the stable launcher:

```bash
./scripts/test-agent-login-item.sh --restore
```

Because the helper has its own bundle id, macOS may require separate permissions for `Dock Click Toggle Agent`. Check or request the helper-specific permission state with:

```bash
/Applications/DockClickToggle.app/Contents/Library/LoginItems/DockClickToggleAgent.app/Contents/MacOS/DockClickToggleAgent --permission-status
/Applications/DockClickToggle.app/Contents/Library/LoginItems/DockClickToggleAgent.app/Contents/MacOS/DockClickToggleAgent --request-permissions
```

On the current test machine, the real log out / log in test launched the helper, but it still wrote `accessibilityTrusted: false`, `inputMonitoringGranted: false`, and `eventTapCreated: false`, then exited. Running the helper binary manually from Terminal can report `true` permissions, but that is not proof that the login item receives the same privacy context. The installed LaunchAgent remains the default.

## Check Status

```bash
cat "$HOME/Library/Application Support/DockClickToggle/status.json"
pgrep -afil DockClickToggle
launchctl print gui/$(id -u)/local.dock-click-toggle | grep -E 'state =|runs =|last exit code|run interval'
```

Healthy status:

- `status.json` has `"state" : "OK"`
- A `DockClickToggle` or `DockClickToggleAgent` process is running, `eventTapCreated` is `true`, and the `pid` matches
- The LaunchAgent job is `state = running` while the app lives (the launcher blocks in `open -W`); it only exits when the app exits

The status file also reports whether Accessibility, Input Monitoring, and the event tap are active. It is written only on state transitions, so an unchanged file while idle is healthy.

Possible status states:

- `STARTING`: the app is launching.
- `OK`: the event tap is active.
- `RECOVERING`: the app is re-creating the event tap.
- `ATTENTION`: a fatal alert is on screen (for example missing permissions).
- `RETRY`: startup or recovery failed with no GUI session; launchd retries.
- `FAIL`: the user chose Quit after a fatal report; the job stays down.
- `STOPPED`: the app received a termination signal and shut down cleanly.

## Error Reporting

A fatal condition (missing permissions, or an event tap that cannot be re-created) is never silent: the app records `ATTENTION` in `status.json`, writes to `err.log`, and shows a native alert naming the missing permissions. Click Retry to re-check permissions and re-create the tap in place, or Quit to stop (the job stays down). With no GUI session the app records `RETRY` instead so launchd retries. To restart after fixing permissions, `kickstart` the job (see Manual Restart).

## Manual Restart

`kickstart -k` restarts the job immediately:

```bash
launchctl kickstart -k gui/$(id -u)/local.dock-click-toggle
sleep 10
cat "$HOME/Library/Application Support/DockClickToggle/status.json"
```

- `launchctl bootout gui/$(id -u)/local.dock-click-toggle` stops the job and the app.
- `pkill DockClickToggle` is a clean stop: the app writes `STOPPED` and the job stays down (no respawn).
- `kill -9` simulates a crash: the launcher exits 1 and launchd restarts the app (immediately after a long run, at most 60 s after a quick crash).

## Build Only

```bash
./scripts/build.sh
```

The built app is written to:

```text
.build/DockClickToggle.app
```

The build also embeds the experimental helper at:

```text
.build/DockClickToggle.app/Contents/Library/LoginItems/DockClickToggleAgent.app
```

## Local Stable Signing

For local development, create a stable self-signed code signing identity:

```bash
./scripts/create-local-signing-identity.sh
```

This creates a local identity named:

```text
DockClickToggle Local Code Signing
```

After it exists, `scripts/build.sh` and `scripts/install.sh` automatically use it. Without that identity, the scripts fall back to ad-hoc signing.

To force a specific signing identity:

```bash
SIGN_IDENTITY="DockClickToggle Local Code Signing" ./scripts/install.sh
```

To force ad-hoc signing:

```bash
SIGN_IDENTITY=- ./scripts/install.sh
```

Stable local signing is useful for testing macOS privacy permissions because TCC is sensitive to the app's code identity. On the current test machine, local stable signing did not make `SMAppService.mainApp` login startup inherit Accessibility or Input Monitoring trust. It is not a substitute for Developer ID signing and notarization when distributing to other people.

## Uninstall

```bash
./scripts/uninstall.sh
```

The uninstall script removes the LaunchAgent and the installed app from `INSTALL_DIR`, which defaults to `/Applications`. It does not reset macOS privacy permissions.

To remove support files and logs too:

```bash
./scripts/uninstall.sh --purge
```

If you installed to a custom directory, pass the same `INSTALL_DIR` when uninstalling:

```bash
INSTALL_DIR="$HOME/Applications" ./scripts/uninstall.sh --purge
```

## Known Limitations

- The app re-creates its event tap on wake, unlock, and app activation without polling; if clicks stop working, check `status.json` (`ATTENTION` means a fatal alert is up, `RETRY` means launchd will retry) and see Troubleshooting.
- Dragging the current frontmost app's Dock icon may not behave exactly like the native Dock because DockClickToggle consumes the initial mouse-down event for eligible clicks.
- Some apps with unusual Accessibility window metadata may not minimize every window exactly like a native Dock action.

## Troubleshooting

Start with the diagnose script:

```bash
./scripts/diagnose.sh
```

For issue reports or automation, use JSON output:

```bash
./scripts/diagnose.sh --json
```

If you installed to a custom directory, pass the same `INSTALL_DIR`:

```bash
INSTALL_DIR="$HOME/Applications" ./scripts/diagnose.sh
```

Read the error log:

```bash
tail -80 "$HOME/Library/Logs/DockClickToggle/err.log"
```

Permission failures surface as `ATTENTION` (alert on screen) or `RETRY` (no GUI session), not `FAIL`. If permissions look enabled but the alert keeps returning, toggle DockClickToggle off and back on in:

- System Settings > Privacy & Security > Accessibility
- System Settings > Privacy & Security > Input Monitoring

Then restart:

```bash
launchctl kickstart -k gui/$(id -u)/local.dock-click-toggle
```
