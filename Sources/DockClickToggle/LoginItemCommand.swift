import ApplicationServices
import CoreGraphics
import Darwin
import Foundation
import ServiceManagement

enum LoginItemCommand {
  static func runIfRequested(arguments: [String] = CommandLine.arguments) -> Bool {
    guard let command = arguments.dropFirst().first else {
      return false
    }

    switch command {
    case "--register-login-item":
      register()
      return true
    case "--unregister-login-item":
      unregister()
      return true
    case "--login-item-status":
      printStatus()
      return true
    case "--open-login-items-settings":
      openSystemSettings()
      return true
    case "--request-permissions":
      requestPermissions()
      return true
    case "--permission-status":
      printPermissionStatus()
      return true
    default:
      return false
    }
  }

  private static func register() {
    guard #available(macOS 13.0, *) else {
      fputs("DockClickToggle: SMAppService requires macOS 13 or later.\n", stderr)
      Darwin.exit(2)
    }

    mutateLoginItem(verb: "register") {
      if SMAppService.mainApp.status == .enabled {
        return
      }

      try SMAppService.mainApp.register()
    }
  }

  private static func unregister() {
    guard #available(macOS 13.0, *) else {
      fputs("DockClickToggle: SMAppService requires macOS 13 or later.\n", stderr)
      Darwin.exit(2)
    }

    mutateLoginItem(verb: "unregister") {
      let status = SMAppService.mainApp.status
      if status == .notRegistered || status == .notFound {
        return
      }

      try SMAppService.mainApp.unregister()
    }
  }

  @available(macOS 13.0, *)
  private static func mutateLoginItem(verb: String, _ mutation: () throws -> Void) {
    do {
      try mutation()
      print("loginItemStatus=\(statusString(SMAppService.mainApp.status))")
    } catch {
      fputs("DockClickToggle: failed to \(verb) login item: \(error)\n", stderr)
      print("loginItemStatus=\(statusString(SMAppService.mainApp.status))")
      Darwin.exit(1)
    }
  }

  private static func printStatus() {
    guard #available(macOS 13.0, *) else {
      print("loginItemStatus=unavailable")
      return
    }

    print("loginItemStatus=\(statusString(SMAppService.mainApp.status))")
  }

  private static func openSystemSettings() {
    guard #available(macOS 13.0, *) else {
      fputs("DockClickToggle: SMAppService requires macOS 13 or later.\n", stderr)
      Darwin.exit(2)
    }

    SMAppService.openSystemSettingsLoginItems()
  }

  private static func requestPermissions() {
    let options =
      [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    let accessibilityTrusted = AXIsProcessTrustedWithOptions(options)
    let inputMonitoringGranted = CGPreflightListenEventAccess() || CGRequestListenEventAccess()

    print("accessibilityTrusted=\(accessibilityTrusted)")
    print("inputMonitoringGranted=\(inputMonitoringGranted)")

    if !accessibilityTrusted || !inputMonitoringGranted {
      fputs(
        "DockClickToggle: permissions are still incomplete. Enable Accessibility and Input Monitoring in System Settings, then restart DockClickToggle.\n",
        stderr)
      Darwin.exit(1)
    }
  }

  private static func printPermissionStatus() {
    print("accessibilityTrusted=\(AXIsProcessTrusted())")
    print("inputMonitoringGranted=\(CGPreflightListenEventAccess())")
  }

  @available(macOS 13.0, *)
  private static func statusString(_ status: SMAppService.Status) -> String {
    switch status {
    case .notRegistered:
      return "notRegistered"
    case .enabled:
      return "enabled"
    case .requiresApproval:
      return "requiresApproval"
    case .notFound:
      return "notFound"
    @unknown default:
      return "unknown"
    }
  }
}
