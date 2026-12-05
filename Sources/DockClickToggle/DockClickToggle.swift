import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import DockClickToggleCore
import Foundation

struct DockItem {
  let title: String
  let url: URL
  let frame: CGRect
}

struct PendingClick {
  let bundleIdentifier: String
  let downPoint: CGPoint
  let downAt: Date
}

final class DockClickToggle {
  private var eventTap: CFMachPort?
  private var runLoopSource: CFRunLoopSource?
  private var signalSources: [DispatchSourceSignal] = []
  private var sessionObservers: [NSObjectProtocol] = []
  private var pendingClick: PendingClick?
  private var dockItemCache: [DockItem] = []
  private var lastDockCacheRefresh = Date.distantPast
  private var lastActionAt = Date.distantPast
  private var lastAXPermissionLogAt = Date.distantPast
  private var consecutiveTimeouts = 0
  private var isRecoveringEventTap = false
  private var isTearingDown = false
  private var lastRecoveredAt = Date.distantPast
  private let statusStore = StatusStore()
  private let maxConsecutiveTimeouts = 5
  private let maxClickMovement: CGFloat = 5
  private let maxClickDuration: TimeInterval = 0.50
  private let dockCacheTTL: TimeInterval = 2.0
  private let axPermissionLogInterval: TimeInterval = 30

  func start() {
    installSignalHandlers()
    writeStatus(state: "STARTING", eventTapCreated: false, lastError: nil)

    if let error = checkRequiredPermissions() {
      if !promptFatalError(error: error) {
        Darwin.exit(1)
      }
    } else if !createAndAttachEventTapWithRetries() {
      let error = checkRequiredPermissions() ?? "event_tap_create_failed"
      if !promptFatalError(error: error) {
        Darwin.exit(1)
      }
    }

    registerSessionObservers()
    registerActivationProbe()
    writeStatus(state: "OK", eventTapCreated: true, lastError: nil)
    fputs("DockClickToggle: running.\n", stderr)
    CFRunLoopRun()
  }

  private func eventTapMask() -> CGEventMask {
    let mask =
      (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue)
      | (1 << CGEventType.leftMouseDragged.rawValue)
      | (1 << CGEventType.tapDisabledByTimeout.rawValue)
      | (1 << CGEventType.tapDisabledByUserInput.rawValue)
    return CGEventMask(mask)
  }

  private func eventTapCallback() -> CGEventTapCallBack {
    { _, type, event, userInfo in
      guard let userInfo else { return Unmanaged.passUnretained(event) }
      let instance = Unmanaged<DockClickToggle>.fromOpaque(userInfo).takeUnretainedValue()
      return instance.handle(type: type, event: event)
    }
  }

  private func createAndAttachEventTap() -> Bool {
    let callback = eventTapCallback()
    guard
      let tap = CGEvent.tapCreate(
        tap: .cgSessionEventTap,
        place: .headInsertEventTap,
        options: .defaultTap,
        eventsOfInterest: eventTapMask(),
        callback: callback,
        userInfo: UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
      )
    else {
      return false
    }
    eventTap = tap
    consecutiveTimeouts = 0
    let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
    runLoopSource = source
    CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    return true
  }

  private func createAndAttachEventTapWithRetries() -> Bool {
    for attempt in 0..<3 {
      if createAndAttachEventTap() {
        return true
      }
      fputs(
        "DockClickToggle: event tap attempt \(attempt + 1) failed, retrying in 2s...\n",
        stderr)
      Thread.sleep(forTimeInterval: 2)
    }
    return false
  }

  private func detachEventTap() {
    if let eventTap {
      CGEvent.tapEnable(tap: eventTap, enable: false)
      CFMachPortInvalidate(eventTap)
      self.eventTap = nil
    }
    if let runLoopSource {
      CFRunLoopRemoveSource(CFRunLoopGetCurrent(), runLoopSource, .commonModes)
      self.runLoopSource = nil
    }
  }

  private func requestRecovery(reason: String) {
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      guard
        shouldRequestRecovery(
          isRecovering: self.isRecoveringEventTap,
          secondsSinceLastRecovery: Date().timeIntervalSince(self.lastRecoveredAt)
        )
      else { return }
      self.isRecoveringEventTap = true
      self.writeStatus(state: "RECOVERING", eventTapCreated: false, lastError: reason)
      fputs("DockClickToggle: recovering event tap (\(reason))...\n", stderr)
      self.detachEventTap()
      self.attemptRecovery(attempt: 0)
    }
  }

  private func attemptRecovery(attempt: Int) {
    if createAndAttachEventTap() {
      lastRecoveredAt = Date()
      isRecoveringEventTap = false
      consecutiveTimeouts = 0
      writeStatus(state: "OK", eventTapCreated: true, lastError: nil)
      fputs("DockClickToggle: event tap recovered.\n", stderr)
      return
    }
    // One-shot backoff: 1s, 3s, 8s. Timers exist only after a failure.
    if let delay = recoveryDelay(forAttempt: attempt) {
      DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
        self?.attemptRecovery(attempt: attempt + 1)
      }
      return
    }
    isRecoveringEventTap = false
    let error = checkRequiredPermissions() ?? "event_tap_recreate_failed"
    if promptFatalError(error: error) {
      lastRecoveredAt = Date()
      consecutiveTimeouts = 0
      writeStatus(state: "OK", eventTapCreated: true, lastError: nil)
    } else {
      Darwin.exit(1)
    }
  }

  private func hasGUISession() -> Bool {
    CGSessionCopyCurrentDictionary() != nil
  }

  private func promptFatalError(error: String) -> Bool {
    writeStatus(state: "ATTENTION", eventTapCreated: false, lastError: error)
    fputs("DockClickToggle: FATAL: \(error)\n", stderr)
    guard hasGUISession() else {
      writeStatus(state: "RETRY", eventTapCreated: false, lastError: error)
      return false
    }
    let missing = missingPermissions()
    let detail =
      missing.isEmpty
      ? "Error: \(error). Check System Settings > Privacy & Security."
      : "Missing permission(s): \(missing.joined(separator: ", ")). Enable them in System Settings > Privacy & Security, then click Retry."
    while true {
      let alert = NSAlert()
      alert.messageText = "DockClickToggle needs attention"
      alert.informativeText = detail
      alert.alertStyle = .critical
      alert.addButton(withTitle: "Retry")
      alert.addButton(withTitle: "Quit")
      // Modal fallback: the dispatch signal source may not run while the
      // modal loop is up, so poll the termination flag to honor SIGTERM.
      let timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) {
        [weak self] _ in
        if self?.isTearingDown == true {
          NSApplication.shared.abortModal()
        }
      }
      let response = alert.runModal()
      timer.invalidate()
      if isTearingDown {
        return false
      }
      if response == .alertFirstButtonReturn {
        if checkRequiredPermissions() == nil, createAndAttachEventTap() {
          writeStatus(state: "OK", eventTapCreated: true, lastError: nil)
          return true
        }
        continue
      } else {
        writeStatus(state: "FAIL", eventTapCreated: false, lastError: error)
        return false
      }
    }
  }

  private func registerSessionObservers() {
    let center = NSWorkspace.shared.notificationCenter
    let wakeNames: [NSNotification.Name] = [
      NSWorkspace.didWakeNotification,
      NSWorkspace.screensDidWakeNotification,
      NSWorkspace.sessionDidBecomeActiveNotification,
    ]
    for name in wakeNames {
      let observer = center.addObserver(forName: name, object: nil, queue: .main) {
        [weak self] _ in
        self?.requestRecovery(reason: "session_wake")
      }
      sessionObservers.append(observer)
    }

    let distributed = DistributedNotificationCenter.default()
    for name in ["com.apple.screenIsUnlocked", "com.apple.screensaver.didstop"] {
      let observer = distributed.addObserver(
        forName: NSNotification.Name(name),
        object: nil,
        queue: .main
      ) { [weak self] _ in
        self?.requestRecovery(reason: "screen_unlocked")
      }
      sessionObservers.append(observer)
    }
  }

  private func registerActivationProbe() {
    let observer = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      guard let self else { return }
      let tap = self.eventTap
      if needsTapRecovery(
        tapExists: tap != nil, tapEnabled: tap.map(CGEvent.tapIsEnabled) ?? false)
      {
        self.requestRecovery(reason: "activation_probe")
      }
    }
    sessionObservers.append(observer)
  }

  private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      if let eventTap {
        CGEvent.tapEnable(tap: eventTap, enable: true)
        if CGEvent.tapIsEnabled(tap: eventTap) {
          consecutiveTimeouts = 0
        } else {
          consecutiveTimeouts += 1
          fputs(
            "DockClickToggle: event tap still disabled after re-enable (\(consecutiveTimeouts)).\n",
            stderr)
          if consecutiveTimeouts >= maxConsecutiveTimeouts {
            consecutiveTimeouts = 0
            requestRecovery(reason: "event_tap_disabled")
          }
        }
      }
      return Unmanaged.passUnretained(event)
    }
    consecutiveTimeouts = 0

    switch type {
    case .leftMouseDown:
      return handleMouseDown(event)
    case .leftMouseUp:
      return handleMouseUp(event)
    case .leftMouseDragged:
      if pendingClick != nil {
        pendingClick = nil
      }
      return Unmanaged.passUnretained(event)
    default:
      return Unmanaged.passUnretained(event)
    }
  }

  private func handleMouseDown(_ event: CGEvent) -> Unmanaged<CGEvent>? {
    pendingClick = nil

    let modifiers = hasModifierKeys(event)
    let point = event.location
    let item = dockItem(at: point)
    let frontmost = NSWorkspace.shared.frontmostApplication
    let bundleIdentifier = frontmost?.bundleIdentifier
    let bundleURL = frontmost?.bundleURL
    let isFrontmostMatch: Bool = {
      guard let item, let bundleURL else { return false }
      return sameFileURL(item.url, bundleURL)
    }()
    let hasWindow = bundleIdentifier.map { hasUnminimizedWindow(bundleIdentifier: $0) } ?? false
    let cooldownElapsed = Date().timeIntervalSince(lastActionAt) > 0.18
    guard
      shouldMinimize(
        hasModifierKeys: modifiers,
        dockHit: item != nil,
        isFrontmostMatch: isFrontmostMatch,
        hasUnminimizedWindow: hasWindow,
        cooldownElapsed: cooldownElapsed
      ),
      let bundleIdentifier
    else {
      return Unmanaged.passUnretained(event)
    }

    pendingClick = PendingClick(
      bundleIdentifier: bundleIdentifier,
      downPoint: point,
      downAt: Date()
    )
    return nil
  }

  private func handleMouseUp(_ event: CGEvent) -> Unmanaged<CGEvent>? {
    guard let pending = pendingClick else {
      return Unmanaged.passUnretained(event)
    }
    pendingClick = nil

    let upPoint = event.location
    let duration = Date().timeIntervalSince(pending.downAt)
    guard distance(pending.downPoint, upPoint) <= maxClickMovement,
      duration <= maxClickDuration,
      NSWorkspace.shared.frontmostApplication?.bundleIdentifier == pending.bundleIdentifier
    else {
      return Unmanaged.passUnretained(event)
    }

    lastActionAt = Date()
    minimizeWindows(bundleIdentifier: pending.bundleIdentifier)
    return nil
  }

  private func writeStatus(state: String, eventTapCreated: Bool, lastError: String?) {
    statusStore.write(
      state: state,
      accessibilityTrusted: AXIsProcessTrusted(),
      inputMonitoringGranted: CGPreflightListenEventAccess(),
      eventTapCreated: eventTapCreated,
      lastError: lastError
    )
  }

  private func missingPermissions() -> [String] {
    var missing: [String] = []
    if !AXIsProcessTrusted() {
      missing.append("Accessibility")
    }
    if !CGPreflightListenEventAccess() {
      missing.append("Input Monitoring")
    }
    return missing
  }

  private func checkRequiredPermissions() -> String? {
    let missing = missingPermissions()
    guard missing.isEmpty else {
      return
        missing
        .map { $0.lowercased().replacingOccurrences(of: " ", with: "_") + "_not_granted" }
        .joined(separator: "+")
    }
    return nil
  }

  private func installSignalHandlers() {
    signal(SIGTERM, SIG_IGN)
    signal(SIGINT, SIG_IGN)
    signal(SIGUSR1, SIG_IGN)

    let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    term.setEventHandler { [weak self] in
      self?.teardown()
    }
    term.resume()

    let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
    interrupt.setEventHandler { [weak self] in
      self?.teardown()
    }
    interrupt.resume()

    let usr1 = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
    usr1.setEventHandler { [weak self] in
      self?.detachEventTap()
      fputs(
        "DockClickToggle: detached event tap for activation-probe test (SIGUSR1).\n", stderr
      )
    }
    usr1.resume()

    signalSources = [term, interrupt, usr1]
  }

  private func teardown() {
    guard !isTearingDown else {
      return
    }

    isTearingDown = true

    for observer in sessionObservers {
      NSWorkspace.shared.notificationCenter.removeObserver(observer)
      DistributedNotificationCenter.default().removeObserver(observer)
    }
    sessionObservers.removeAll()

    detachEventTap()

    writeStatus(state: "STOPPED", eventTapCreated: false, lastError: nil)
    for source in signalSources {
      source.cancel()
    }
    signalSources.removeAll()
    CFRunLoopStop(CFRunLoopGetMain())
    Darwin.exit(0)
  }

  private func hasModifierKeys(_ event: CGEvent) -> Bool {
    let flags = event.flags
    return flags.contains(.maskCommand) || flags.contains(.maskAlternate)
      || flags.contains(.maskControl) || flags.contains(.maskShift)
  }

  private func dockItem(at point: CGPoint) -> DockItem? {
    refreshDockItemCacheIfNeeded()

    return dockItemCache.first {
      $0.frame.insetBy(dx: -3, dy: -3).contains(point)
    }
  }

  private func refreshDockItemCacheIfNeeded() {
    guard Date().timeIntervalSince(lastDockCacheRefresh) > dockCacheTTL else {
      return
    }

    dockItemCache = loadDockItems()
    lastDockCacheRefresh = Date()
  }

  private func loadDockItems() -> [DockItem] {
    guard
      let dock = NSRunningApplication.runningApplications(
        withBundleIdentifier: "com.apple.dock"
      ).first
    else {
      return []
    }

    let dockAX = AXUIElementCreateApplication(dock.processIdentifier)
    let items = collectDockItems(from: dockAX)

    return items.compactMap { element in
      guard
        axValue(element, kAXSubroleAttribute) as String? == kAXApplicationDockItemSubrole
          as String,
        let title: String = axValue(element, kAXTitleAttribute),
        let url: URL = axValue(element, "AXURL"),
        let frame = axFrame(element)
      else {
        return nil
      }
      return DockItem(title: title, url: url, frame: frame)
    }
  }

  private func collectDockItems(from root: AXUIElement) -> [AXUIElement] {
    var result: [AXUIElement] = []
    var queue: [AXUIElement] = [root]
    var index = 0

    while index < queue.count {
      let element = queue[index]
      index += 1

      if axValue(element, kAXSubroleAttribute) as String? == kAXApplicationDockItemSubrole
        as String
      {
        result.append(element)
        continue
      }

      if let children = axArray(element, kAXChildrenAttribute) {
        queue.append(contentsOf: children)
      }
    }

    return result
  }

  private func unminimizedWindows(of app: NSRunningApplication) -> [AXUIElement] {
    guard let windows = appWindows(app) else {
      return []
    }

    return windows.filter { window in
      countsAsUnminimizedWindow(
        role: axValue(window, kAXRoleAttribute) as String?,
        minimized: axValue(window, kAXMinimizedAttribute) as Bool?
      )
    }
  }

  private func hasUnminimizedWindow(bundleIdentifier: String) -> Bool {
    guard let app = runningApplication(bundleIdentifier: bundleIdentifier),
      !app.isHidden
    else {
      return false
    }

    return !unminimizedWindows(of: app).isEmpty
  }

  private func minimizeWindows(bundleIdentifier: String) {
    guard let app = runningApplication(bundleIdentifier: bundleIdentifier) else {
      return
    }

    var minimized = 0
    var failed = 0
    for window in unminimizedWindows(of: app) {
      let result = AXUIElementSetAttributeValue(
        window,
        kAXMinimizedAttribute as CFString,
        kCFBooleanTrue
      )
      if result == .success {
        minimized += 1
      } else {
        failed += 1
      }
    }

    if minimized == 0 && failed > 0 {
      fputs(
        "DockClickToggle: failed to minimize visible windows for \(bundleIdentifier); not hiding app.\n",
        stderr)
    }
  }

  private func runningApplication(bundleIdentifier: String) -> NSRunningApplication? {
    NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == bundleIdentifier }
  }

  private func appWindows(_ app: NSRunningApplication) -> [AXUIElement]? {
    let axApp = AXUIElementCreateApplication(app.processIdentifier)
    return axArray(axApp, kAXWindowsAttribute)
  }

  private func axArray(_ element: AXUIElement, _ attribute: String) -> [AXUIElement]? {
    var value: CFTypeRef?
    let result = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
    guard result == .success else {
      if result == .apiDisabled {
        logAXPermissionIssue(attribute: attribute, result: result)
      }
      return nil
    }
    return value as? [AXUIElement]
  }

  private func logAXPermissionIssue(attribute: String, result: AXError) {
    let now = Date()
    guard now.timeIntervalSince(lastAXPermissionLogAt) > axPermissionLogInterval else {
      return
    }

    lastAXPermissionLogAt = now
    fputs(
      "DockClickToggle: Accessibility API error \(result.rawValue) while reading \(attribute). Check System Settings > Privacy & Security > Accessibility.\n",
      stderr
    )
  }

  private func axValue<T>(_ element: AXUIElement, _ attribute: String) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success
    else {
      return nil
    }
    return value as? T
  }

  private func axFrame(_ element: AXUIElement) -> CGRect? {
    var position = CGPoint.zero
    var size = CGSize.zero

    var positionValue: CFTypeRef?
    guard
      AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionValue)
        == .success,
      let positionValue,
      CFGetTypeID(positionValue) == AXValueGetTypeID(),
      AXValueGetValue(positionValue as! AXValue, .cgPoint, &position)
    else {
      return nil
    }

    var sizeValue: CFTypeRef?
    guard
      AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeValue)
        == .success,
      let sizeValue,
      CFGetTypeID(sizeValue) == AXValueGetTypeID(),
      AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
    else {
      return nil
    }

    return CGRect(origin: position, size: size)
  }
}
