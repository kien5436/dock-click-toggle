import AppKit
import Darwin
import Foundation

if LoginItemCommand.runIfRequested() {
  Darwin.exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
DockClickToggle().start()
