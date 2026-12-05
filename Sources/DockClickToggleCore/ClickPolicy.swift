import ApplicationServices

public func shouldMinimize(
  hasModifierKeys: Bool, dockHit: Bool, isFrontmostMatch: Bool, hasUnminimizedWindow: Bool,
  cooldownElapsed: Bool
) -> Bool {
  !hasModifierKeys && dockHit && isFrontmostMatch && hasUnminimizedWindow && cooldownElapsed
}

public func needsTapRecovery(tapExists: Bool, tapEnabled: Bool) -> Bool {
  !tapExists || !tapEnabled
}

// Finder lists its desktop as an AXScrollArea in AXWindows; only AXWindow elements are real windows.
public func countsAsUnminimizedWindow(role: String?, minimized: Bool?) -> Bool {
  role == kAXWindowRole as String && minimized == false
}
