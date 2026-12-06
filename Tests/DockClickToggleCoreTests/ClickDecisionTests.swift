import CoreGraphics
import Foundation
import Testing

@testable import DockClickToggleCore

private let down = CGPoint(x: 100, y: 100)
private let downAt = Date(timeIntervalSinceReferenceDate: 1_000_000)

@Test func clickCompletesWithinBounds() {
  #expect(
    clickCompletes(
      down: down, up: CGPoint(x: 103, y: 104), downAt: downAt,
      now: downAt.addingTimeInterval(0.3), downBundleID: "com.example.app",
      frontmostBundleID: "com.example.app"))
}

@Test func clickCompletesAtExactBoundary() {
  #expect(
    clickCompletes(
      down: down, up: CGPoint(x: 105, y: 100), downAt: downAt,
      now: downAt.addingTimeInterval(0.5), downBundleID: "com.example.app",
      frontmostBundleID: "com.example.app"))
}

@Test func clickFailsWhenMovedTooFar() {
  #expect(
    !clickCompletes(
      down: down, up: CGPoint(x: 106, y: 100), downAt: downAt,
      now: downAt.addingTimeInterval(0.3), downBundleID: "com.example.app",
      frontmostBundleID: "com.example.app"))
}

@Test func clickFailsWhenTooSlow() {
  #expect(
    !clickCompletes(
      down: down, up: down, downAt: downAt,
      now: downAt.addingTimeInterval(0.51), downBundleID: "com.example.app",
      frontmostBundleID: "com.example.app"))
}

@Test func clickFailsWhenFrontmostAppChanged() {
  #expect(
    !clickCompletes(
      down: down, up: down, downAt: downAt,
      now: downAt.addingTimeInterval(0.3), downBundleID: "com.example.app",
      frontmostBundleID: "com.example.other"))
}

@Test func clickGestureCompletesWithinBounds() {
  #expect(
    clickGestureCompletes(
      down: down, up: CGPoint(x: 103, y: 104), downAt: downAt,
      now: downAt.addingTimeInterval(0.3)))
}

@Test func clickGestureRejectsExcessMovement() {
  #expect(
    !clickGestureCompletes(
      down: down, up: CGPoint(x: 106, y: 100), downAt: downAt,
      now: downAt.addingTimeInterval(0.3)))
}

@Test func clickGestureRejectsExcessDuration() {
  #expect(
    !clickGestureCompletes(
      down: down, up: down, downAt: downAt, now: downAt.addingTimeInterval(0.51)))
}

@Test func cooldownElapsedAfterThreshold() {
  #expect(cooldownElapsed(since: downAt, now: downAt.addingTimeInterval(0.181)))
}

@Test func cooldownNotElapsedBelowThreshold() {
  #expect(!cooldownElapsed(since: downAt, now: downAt.addingTimeInterval(0.1)))
}

@Test func cooldownElapsedFromDistantPast() {
  #expect(cooldownElapsed(since: .distantPast, now: downAt))
}

private let dockItems = [
  DockItem(
    title: "App", url: URL(fileURLWithPath: "/Applications/App.app"),
    frame: CGRect(x: 100, y: 100, width: 48, height: 48))
]

@Test func dockHitAtCenter() {
  #expect(dockItem(at: CGPoint(x: 124, y: 124), in: dockItems)?.title == "App")
}

@Test func dockHitAtInsetEdge() {
  #expect(dockItem(at: CGPoint(x: 97, y: 124), in: dockItems)?.title == "App")
}

@Test func dockMissBeyondInset() {
  #expect(dockItem(at: CGPoint(x: 96, y: 124), in: dockItems) == nil)
}

@Test func dockMissEmptyCache() {
  #expect(dockItem(at: CGPoint(x: 124, y: 124), in: []) == nil)
}

@Test func dockItemIndexHit() {
  #expect(dockItemIndex(at: CGPoint(x: 124, y: 124), in: dockItems) == 0)
}

@Test func dockItemIndexHonorsInset() {
  #expect(dockItemIndex(at: CGPoint(x: 97, y: 124), in: dockItems) == 0)
  #expect(dockItemIndex(at: CGPoint(x: 96, y: 124), in: dockItems) == nil)
}

@Test func dockItemIndexMissEmpty() {
  #expect(dockItemIndex(at: CGPoint(x: 124, y: 124), in: []) == nil)
}

@Test func dockCacheStaleAfterTTL() {
  #expect(
    shouldRefreshDockCache(lastRefresh: downAt, now: downAt.addingTimeInterval(2.01), ttl: 2.0))
}

@Test func dockCacheFreshWithinTTL() {
  #expect(
    !shouldRefreshDockCache(lastRefresh: downAt, now: downAt.addingTimeInterval(1.9), ttl: 2.0))
}

@Test func dockCacheRefreshesFromDistantPast() {
  #expect(shouldRefreshDockCache(lastRefresh: .distantPast, now: downAt, ttl: 2.0))
}

@Test func tapRecoveryNotForcedBelowMax() {
  for count in [0, 1, 4] {
    #expect(!shouldForceTapRecovery(consecutiveTimeouts: count), "count \(count)")
  }
}

@Test func tapRecoveryForcedAtMax() {
  #expect(shouldForceTapRecovery(consecutiveTimeouts: 5))
}

@Test func minimizeHidesAppWhenAnyWindowMinimized() {
  #expect(minimizeOutcome(minimized: 1, failed: 0) == .hideApp)
  #expect(minimizeOutcome(minimized: 2, failed: 1) == .hideApp)
}

@Test func minimizeKeepsAppVisibleWhenAllFailed() {
  #expect(minimizeOutcome(minimized: 0, failed: 1) == .keepVisible)
}

@Test func minimizeSilentWhenNothingToDo() {
  #expect(minimizeOutcome(minimized: 0, failed: 0) == .hideApp)
}
