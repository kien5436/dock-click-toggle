import Foundation

// Single source of truth for the reported version is the bundle's
// Info.plist. Outside an app bundle (unit tests) this falls back to "unknown".
func appVersion() -> String {
  Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
}

func statusSupportDirectory() -> URL {
  if let override = ProcessInfo.processInfo.environment["DOCK_CLICK_TOGGLE_SUPPORT_DIR"],
    !override.isEmpty
  {
    return URL(fileURLWithPath: override, isDirectory: true)
  }
  return FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(
      "Library/Application Support/DockClickToggle", isDirectory: true)
}

struct StatusPayload: Codable {
  let state: String
  let pid: Int32
  let version: String
  let accessibilityTrusted: Bool
  let inputMonitoringGranted: Bool
  let eventTapCreated: Bool
  let lastStartedAt: String
  let lastUpdatedAt: String
  let lastUpdatedUnix: Int
  let lastError: String?
  let recoveryCount: Int
  let lastRecoveredAt: String?
}

final class StatusStore {
  private let startedAt = ISO8601DateFormatter().string(from: Date())
  private var recoveryCount = 0
  private var lastRecoveredAt: Date?
  private let encoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return encoder
  }()

  private var supportDirectory: URL {
    statusSupportDirectory()
  }

  func noteRecovery(at date: Date = Date()) {
    recoveryCount += 1
    lastRecoveredAt = date
  }

  var statusURL: URL {
    supportDirectory.appendingPathComponent("status.json")
  }

  func write(
    state: String,
    accessibilityTrusted: Bool,
    inputMonitoringGranted: Bool,
    eventTapCreated: Bool,
    lastError: String?
  ) {
    let now = Date()
    let payload = StatusPayload(
      state: state,
      pid: getpid(),
      version: appVersion(),
      accessibilityTrusted: accessibilityTrusted,
      inputMonitoringGranted: inputMonitoringGranted,
      eventTapCreated: eventTapCreated,
      lastStartedAt: startedAt,
      lastUpdatedAt: ISO8601DateFormatter().string(from: now),
      lastUpdatedUnix: Int(now.timeIntervalSince1970),
      lastError: lastError,
      recoveryCount: recoveryCount,
      lastRecoveredAt: lastRecoveredAt.map { ISO8601DateFormatter().string(from: $0) }
    )

    do {
      try FileManager.default.createDirectory(
        at: supportDirectory, withIntermediateDirectories: true)
      let data = try encoder.encode(payload)
      try data.write(to: statusURL, options: .atomic)
    } catch {
      fputs("DockClickToggle: failed to write status: \(error)\n", stderr)
    }
  }
}
