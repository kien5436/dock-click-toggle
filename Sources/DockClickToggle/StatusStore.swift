import Foundation

// Single source of truth for the reported version is the bundle's
// Info.plist. Outside an app bundle (unit tests) this falls back to "unknown".
func appVersion() -> String {
  Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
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
}

final class StatusStore {
  private let startedAt = ISO8601DateFormatter().string(from: Date())
  private let encoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return encoder
  }()

  private var supportDirectory: URL {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(
        "Library/Application Support/DockClickToggle", isDirectory: true)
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
      lastError: lastError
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
