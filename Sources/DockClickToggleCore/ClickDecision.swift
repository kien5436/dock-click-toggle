import CoreGraphics
import Foundation

public let maxClickMovement: CGFloat = 5
public let maxClickDuration: TimeInterval = 0.50
public let actionCooldown: TimeInterval = 0.18
public let dockHitInset: CGFloat = 3

public struct DockItem: Sendable {
  public let title: String
  public let url: URL
  public let frame: CGRect

  public init(title: String, url: URL, frame: CGRect) {
    self.title = title
    self.url = url
    self.frame = frame
  }
}

public func dockItemIndex(at point: CGPoint, in items: [DockItem]) -> Int? {
  items.firstIndex { $0.frame.insetBy(dx: -dockHitInset, dy: -dockHitInset).contains(point) }
}

public func dockItem(at point: CGPoint, in items: [DockItem]) -> DockItem? {
  guard let index = dockItemIndex(at: point, in: items) else { return nil }
  return items[index]
}

public func shouldRefreshDockCache(lastRefresh: Date, now: Date, ttl: TimeInterval) -> Bool {
  now.timeIntervalSince(lastRefresh) > ttl
}

public let maxConsecutiveTimeouts = 5

public func shouldForceTapRecovery(consecutiveTimeouts: Int) -> Bool {
  consecutiveTimeouts >= maxConsecutiveTimeouts
}

public enum MinimizeOutcome: Equatable, Sendable {
  case hideApp
  case keepVisible
}

public func minimizeOutcome(minimized: Int, failed: Int) -> MinimizeOutcome {
  minimized == 0 && failed > 0 ? .keepVisible : .hideApp
}

public func cooldownElapsed(since lastActionAt: Date, now: Date) -> Bool {
  now.timeIntervalSince(lastActionAt) > actionCooldown
}

public func clickGestureCompletes(down: CGPoint, up: CGPoint, downAt: Date, now: Date) -> Bool {
  distance(down, up) <= maxClickMovement
    && now.timeIntervalSince(downAt) <= maxClickDuration
}

public func clickCompletes(
  down: CGPoint, up: CGPoint, downAt: Date, now: Date, downBundleID: String,
  frontmostBundleID: String?
) -> Bool {
  clickGestureCompletes(down: down, up: up, downAt: downAt, now: now)
    && frontmostBundleID == downBundleID
}
