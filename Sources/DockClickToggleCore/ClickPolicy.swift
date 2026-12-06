import ApplicationServices

public func needsTapRecovery(tapExists: Bool, tapEnabled: Bool) -> Bool {
  !tapExists || !tapEnabled
}

// Finder lists its desktop as an AXScrollArea in AXWindows; only AXWindow elements are real windows.
public func countsAsUnminimizedWindow(role: String?, minimized: Bool?) -> Bool {
  role == kAXWindowRole as String && minimized == false
}

public func countsAsOpenWindow(role: String?, minimized: Bool?) -> Bool {
  role == kAXWindowRole as String && (minimized == true || minimized == false)
}

public enum DockClickAction: Equatable, Sendable {
  case passThrough
  case minimize
  case showExpose
}

public func dockClickAction(
  hasModifierKeys: Bool, dockHit: Bool, isFrontmostMatch: Bool, openWindowCount: Int,
  unminimizedWindowCount: Int, supportsExpose: Bool, cooldownElapsed: Bool
) -> DockClickAction {
  guard !hasModifierKeys && dockHit && cooldownElapsed else { return .passThrough }
  if openWindowCount >= 2 {
    return supportsExpose ? .showExpose : .passThrough
  }
  if isFrontmostMatch && openWindowCount == 1 && unminimizedWindowCount == 1 {
    return .minimize
  }
  return .passThrough
}
