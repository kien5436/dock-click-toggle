import ApplicationServices
import Testing

@testable import DockClickToggleCore

@Test func shouldMinimizeAllTrue() {
  #expect(
    shouldMinimize(
      hasModifierKeys: false, dockHit: true, isFrontmostMatch: true,
      hasUnminimizedWindow: true, cooldownElapsed: true))
}

@Test func shouldMinimizeModifiers() {
  #expect(
    !shouldMinimize(
      hasModifierKeys: true, dockHit: true, isFrontmostMatch: true,
      hasUnminimizedWindow: true, cooldownElapsed: true))
}

@Test func shouldMinimizeNonDockHit() {
  #expect(
    !shouldMinimize(
      hasModifierKeys: false, dockHit: false, isFrontmostMatch: true,
      hasUnminimizedWindow: true, cooldownElapsed: true))
}

@Test func shouldMinimizeNonFrontmost() {
  #expect(
    !shouldMinimize(
      hasModifierKeys: false, dockHit: true, isFrontmostMatch: false,
      hasUnminimizedWindow: true, cooldownElapsed: true))
}

@Test func shouldMinimizeNoUnminimizedWindow() {
  #expect(
    !shouldMinimize(
      hasModifierKeys: false, dockHit: true, isFrontmostMatch: true,
      hasUnminimizedWindow: false, cooldownElapsed: true))
}

@Test func shouldMinimizeTooSoon() {
  #expect(
    !shouldMinimize(
      hasModifierKeys: false, dockHit: true, isFrontmostMatch: true,
      hasUnminimizedWindow: true, cooldownElapsed: false))
}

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

@Test func countsAsUnminimizedWindowNilMinimized() {
  #expect(!countsAsUnminimizedWindow(role: kAXWindowRole as String, minimized: nil))
}
