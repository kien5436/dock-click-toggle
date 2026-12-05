# SwiftPM + Test Layout Plan

## Goal
One SwiftPM package with a pure-logic library target, a thin executable, and XCTest coverage — `main.swift` no longer knows about tests. `swift test` is the full unit-test command; `./scripts/test.sh` stays as the integration wrapper (unit + shell policy layers).

## Constraints
- Zero production behavior change; `local.dock-click-toggle` bundle id, signing identity, LaunchAgent path and `Info.plist` stay untouched.
- `.build/DockClickToggle.app` must keep being produced by `scripts/build.sh` (CI and `install.sh` depend on that path).
- `scripts/test.sh` policy checks (`Timer.scheduledTimer`, `asyncAfter`, `SIGUSR1`, recovery funcs) must keep passing after files move.
- `swift test` runs only package unit tests. It cannot run shell layers (launch-agent greps, `open -W` supervisor stub needing WindowServer, `diagnose.sh` fixture). Those stay in `scripts/test.sh`.

## Out of Scope
- Dependency-injecting `NSWorkspace`/AX/clock into `DockClickToggle` so the stateful class becomes unit-testable. That's milestone 2, after this layout lands.
- SwiftFormat/SwiftLint, universal binaries, XCTest UI tests.

## Verification Commands
- test (unit): `swift test --parallel` (repo root)
- test (full): `./scripts/test.sh`
- build: `swift build` (repo root)
- bundle: `./scripts/build.sh` then `codesign --verify --deep --strict .build/DockClickToggle.app`

## Useful `swift test` forms
- `swift test` — all test targets, all cases; non-zero exit on failure
- `swift test --filter DockGeometryTests` — one suite
- `swift test --parallel` — parallel across suites (default in script/CI)
- `swift test --enable-code-coverage` — coverage
- `swift test --xunit-output result.xml` — CI report

## Layout

```
Package.swift
Sources/DockClickToggleCore/      # pure, AppKit-only, public helpers
  DockGeometry.swift              # distance
  FileIdentity.swift              # sameFileURL
  ClickPolicy.swift               # shouldMinimize, needsTapRecovery, countsAsUnminimizedWindow
  RecoveryPolicy.swift            # recoveryDelay(forAttempt:), shouldRequestRecovery(...)
Sources/DockClickToggle/
  main.swift                      # only: import Core, LoginItemCommand dispatch, NSApplication bootstrap
  DockClickToggle.swift           # the class
  StatusStore.swift               # StatusStore, StatusPayload, appVersion()
  LoginItemCommand.swift
Tests/DockClickToggleCoreTests/
  DockGeometryTests.swift
  FileIdentityTests.swift
  ClickPolicyTests.swift
  RecoveryPolicyTests.swift
```

`tests/UnitTests.swift` is deleted; its 22 assertions move into the XCTest files.

```swift
// swift-tools-version: 5.9 (not 6.0: Swift 6 language mode rejects the
// AppKit/ApplicationServices patterns in DockClickToggle.swift)
import PackageDescription

let package = Package(
    name: "DockClickToggle",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "DockClickToggleCore"),
        .executableTarget(name: "DockClickToggle", dependencies: ["DockClickToggleCore"]),
        .testTarget(name: "DockClickToggleCoreTests", dependencies: ["DockClickToggleCore"]),
    ]
)
```

`scripts/build.sh:64-70` becomes:

```sh
/usr/bin/swift build --package-path "$repo_dir" -c release --scratch-path "$repo_dir/.build/spm" --product DockClickToggle
cp "$repo_dir/.build/spm/release/DockClickToggle" "$app_dir/Contents/MacOS/DockClickToggle"
```

Separate scratch path keeps SPM artifacts away from `.build/DockClickToggle.app`; `.build/` is already gitignored.

Branch: `refactor/swiftpm-layout` (base `main` at `1f6c0ab`, clean, level with `origin/main`).

## Tasks

### Task 1: Package skeleton + extract pure helpers

Files:
- create `Package.swift`
- create `Sources/DockClickToggleCore/DockGeometry.swift`
- create `Sources/DockClickToggleCore/FileIdentity.swift`
- create `Sources/DockClickToggleCore/ClickPolicy.swift`
- create `Tests/DockClickToggleCoreTests/DockGeometryTests.swift`
- create `Tests/DockClickToggleCoreTests/FileIdentityTests.swift`
- create `Tests/DockClickToggleCoreTests/ClickPolicyTests.swift`
- modify `Sources/DockClickToggle/main.swift`
- modify `scripts/build.sh`
- modify `scripts/test.sh`
- delete `tests/UnitTests.swift`

Steps:
1. Write tests: port every assertion from `tests/UnitTests.swift` into XCTest cases (`distance.zero`, `distance.3-4-5`, `sameFileURL.symlink`, the five `shouldMinimize.*` cases, the four `needsTapRecovery.*` cases, the five `countsAsUnminimizedWindow.*` cases), same names.
2. Run `swift test --parallel`; confirm it fails because the symbols are not in a target yet.
3. Implement: move `distance`, `sameFileURL`, `shouldMinimize`, `needsTapRecovery`, `countsAsUnminimizedWindow` into the core files verbatim, marked `public`, and delete them from `main.swift`.
4. Switch `scripts/build.sh` to `swift build` (snippet above) and `scripts/test.sh:run_unit_tests` to `swift test --parallel`.
5. Run `swift test --parallel` and `./scripts/test.sh`; confirm green and same assertion count.
6. Run `./scripts/build.sh` and `codesign --verify --deep --strict .build/DockClickToggle.app`; launch the app once to confirm Dock behavior is unchanged.

Done when: `swift test --parallel` passes 22 assertions and the signed bundle builds.

### Task 2: Extract recovery policy

Files:
- create `Sources/DockClickToggleCore/RecoveryPolicy.swift`
- create `Tests/DockClickToggleCoreTests/RecoveryPolicyTests.swift`
- modify `DockClickToggle` class file (after Task 3 split: `Sources/DockClickToggle/DockClickToggle.swift`; before split: `Sources/DockClickToggle/main.swift`)

Steps:
1. Write test: `recoveryDelay(forAttempt:)` returns `1, 3, 8, nil`; `shouldRequestRecovery(isRecovering:secondsSinceLastRecovery:)` is false at `< 2` and true otherwise.
2. Run `swift test --parallel`; confirm failure.
3. Implement: replace the inline `delays` array (`Sources/DockClickToggle/main.swift:239`) and the `Date().timeIntervalSince(lastRecoveredAt) < 2` guard (`Sources/DockClickToggle/main.swift:220`) with those functions.
4. Run `swift test --parallel` and `./scripts/test.sh`.

Done when: tests pass and the policy greps still find `requestRecovery`/`attemptRecovery`.

### Task 3: Split `main.swift` and remove test dispatch

Files:
- create `Sources/DockClickToggle/DockClickToggle.swift`
- create `Sources/DockClickToggle/StatusStore.swift`
- create `Sources/DockClickToggle/LoginItemCommand.swift`
- modify `Sources/DockClickToggle/main.swift`
- modify `scripts/test.sh`

Steps:
1. Move each type to its own file unchanged; `main.swift` keeps only the `NSApplication` bootstrap and login-item dispatch.
2. Delete the `#if DOCK_CLICK_TOGGLE_TEST` / `#else` / `#endif` block (`Sources/DockClickToggle/main.swift:819-829`).
3. Point `scripts/test.sh` greps at `Sources/DockClickToggle/DockClickToggle.swift` instead of `main.swift`.
4. Run `./scripts/test.sh`, `./scripts/build.sh`.

Done when: `main.swift` contains no `#if` and the full suite is green.

### Task 4: CI split + docs

Files:
- modify `.github/workflows/ci.yml`
- modify `README.md` (Testing section)
- modify `docs/plans/2026-11-29-event-driven-keepalive.md` pointer to `tests/UnitTests.swift` at line 20

Steps:
1. Add an explicit `swift test --parallel` step to `ci.yml` before `./scripts/test.sh`, so unit failures show as their own CI step.
2. Replace `swiftc -D DOCK_CLICK_TOGGLE_TEST ...` instructions in `README.md` with `swift test --parallel` (unit) and `./scripts/test.sh` (full).
3. Run `./scripts/test.sh` as the final full verification.

Done when: no doc references `tests/UnitTests.swift` or `DOCK_CLICK_TOGGLE_TEST`, and CI runs both steps.

## Risks / tradeoffs
- **`public` on five helpers** is required because the core is now a separate module. This is a module-boundary decision, not test-only widening; the alternative (testing an executable target) is unreliable in SwiftPM.
- **Build path changes**: `swift build` replaces the direct `swiftc` call. Frameworks are autolinked from imports; if `ServiceManagement` mis-links, add `linkerSettings: [.linkedFramework("ServiceManagement")]` to the executable target.
- **`swift build` needs Xcode/CLT Swift 6.0**; CI `macos-15` provides it. Local toolchain is 6.0.3.
