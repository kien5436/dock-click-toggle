import AppKit
import Darwin
import Foundation

if LoginItemCommand.runIfRequested() {
  Darwin.exit(0)
}

if !InstanceLock.acquire() {
  fputs("DockClickToggle: another instance is already running; exiting.\n", stderr)
  Darwin.exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
DockClickToggle().start()
