import ApplicationServices
import Testing

@testable import DockClickToggleCore

@Test func needsTapRecoveryExistsEnabled() {
  #expect(!needsTapRecovery(tapExists: true, tapEnabled: true))
}

@Test func needsTapRecoveryExistsDisabled() {
  #expect(needsTapRecovery(tapExists: true, tapEnabled: false))
}

@Test func needsTapRecoveryNilEnabled() {
  #expect(needsTapRecovery(tapExists: false, tapEnabled: true))
}

@Test func needsTapRecoveryNilDisabled() {
  #expect(needsTapRecovery(tapExists: false, tapEnabled: false))
}

@Test func countsAsUnminimizedWindowWindow() {
  #expect(countsAsUnminimizedWindow(role: kAXWindowRole as String, minimized: false))
}

@Test func countsAsUnminimizedWindowFinderDesktop() {
  #expect(!countsAsUnminimizedWindow(role: kAXScrollAreaRole as String, minimized: false))
}

@Test func countsAsUnminimizedWindowMinimized() {
  #expect(!countsAsUnminimizedWindow(role: kAXWindowRole as String, minimized: true))
}

@Test func countsAsUnminimizedWindowNilRole() {
  #expect(!countsAsUnminimizedWindow(role: nil, minimized: false))
}

@Test func countsAsOpenWindowVisible() {
  #expect(countsAsOpenWindow(role: kAXWindowRole as String, minimized: false))
}

@Test func countsAsOpenWindowMinimized() {
  #expect(countsAsOpenWindow(role: kAXWindowRole as String, minimized: true))
}

@Test func countsAsOpenWindowFinderDesktopExcluded() {
  #expect(!countsAsOpenWindow(role: kAXScrollAreaRole as String, minimized: false))
  #expect(!countsAsOpenWindow(role: kAXScrollAreaRole as String, minimized: true))
}

@Test func countsAsOpenWindowOtherRoleExcluded() {
  #expect(!countsAsOpenWindow(role: "AXUnknown", minimized: false))
}

@Test func countsAsOpenWindowNilStateExcluded() {
  #expect(!countsAsOpenWindow(role: kAXWindowRole as String, minimized: nil))
  #expect(!countsAsOpenWindow(role: nil, minimized: false))
}

@Test func dockClickActionFrontmostMultiWindowExpose() {
  #expect(
    dockClickAction(
      hasModifierKeys: false, dockHit: true, isFrontmostMatch: true, openWindowCount: 2,
      unminimizedWindowCount: 2, supportsExpose: true, cooldownElapsed: true) == .showExpose)
}

@Test func dockClickActionBackgroundMultiWindowExpose() {
  #expect(
    dockClickAction(
      hasModifierKeys: false, dockHit: true, isFrontmostMatch: false, openWindowCount: 2,
      unminimizedWindowCount: 2, supportsExpose: true, cooldownElapsed: true) == .showExpose)
}

@Test func dockClickActionMixedVisibleMinimizedExpose() {
  #expect(
    dockClickAction(
      hasModifierKeys: false, dockHit: true, isFrontmostMatch: true, openWindowCount: 2,
      unminimizedWindowCount: 1, supportsExpose: true, cooldownElapsed: true) == .showExpose)
}

@Test func dockClickActionFrontmostSingleWindowMinimize() {
  #expect(
    dockClickAction(
      hasModifierKeys: false, dockHit: true, isFrontmostMatch: true, openWindowCount: 1,
      unminimizedWindowCount: 1, supportsExpose: true, cooldownElapsed: true) == .minimize)
}

@Test func dockClickActionBackgroundSingleWindowPassThrough() {
  #expect(
    dockClickAction(
      hasModifierKeys: false, dockHit: true, isFrontmostMatch: false, openWindowCount: 1,
      unminimizedWindowCount: 1, supportsExpose: true, cooldownElapsed: true) == .passThrough)
}

@Test func dockClickActionUnsupportedExposePassThrough() {
  #expect(
    dockClickAction(
      hasModifierKeys: false, dockHit: true, isFrontmostMatch: true, openWindowCount: 2,
      unminimizedWindowCount: 2, supportsExpose: false, cooldownElapsed: true) == .passThrough)
}

@Test func dockClickActionModifiersPassThrough() {
  #expect(
    dockClickAction(
      hasModifierKeys: true, dockHit: true, isFrontmostMatch: true, openWindowCount: 2,
      unminimizedWindowCount: 2, supportsExpose: true, cooldownElapsed: true) == .passThrough)
}

@Test func dockClickActionDockMissPassThrough() {
  #expect(
    dockClickAction(
      hasModifierKeys: false, dockHit: false, isFrontmostMatch: false, openWindowCount: 2,
      unminimizedWindowCount: 2, supportsExpose: true, cooldownElapsed: true) == .passThrough)
}

@Test func dockClickActionZeroWindowsPassThrough() {
  #expect(
    dockClickAction(
      hasModifierKeys: false, dockHit: true, isFrontmostMatch: true, openWindowCount: 0,
      unminimizedWindowCount: 0, supportsExpose: true, cooldownElapsed: true) == .passThrough)
}

@Test func dockClickActionCooldownPassThrough() {
  #expect(
    dockClickAction(
      hasModifierKeys: false, dockHit: true, isFrontmostMatch: true, openWindowCount: 2,
      unminimizedWindowCount: 2, supportsExpose: true, cooldownElapsed: false) == .passThrough)
}
