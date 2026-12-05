import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

// Compiled with: swiftc -D DOCK_CLICK_TOGGLE_TEST main.swift UnitTests.swift
// main.swift exposes file-scope: distance, sameFileURL, shouldMinimize, needsTapRecovery.

func runUnitTests() {
    var failures = 0
    var passes = 0

    func check(_ name: String, _ condition: @autoclosure () -> Bool) {
        if condition() {
            passes += 1
            print("ok: \(name)")
        } else {
            failures += 1
            print("FAIL: \(name)")
        }
    }

    check("distance.zero", distance(CGPoint(x: 1, y: 2), CGPoint(x: 1, y: 2)) == 0)
    check("distance.3-4-5", abs(distance(CGPoint(x: 0, y: 0), CGPoint(x: 3, y: 4)) - 5) < 0.0001)
    check("distance.negative", abs(distance(CGPoint(x: -1, y: -1), CGPoint(x: 2, y: 3)) - 5) < 0.0001)

    do {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try! FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let real = tmp.appendingPathComponent("real-dir")
        try! FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        let link = tmp.appendingPathComponent("link-dir")
        try! FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        check("sameFileURL.symlink", sameFileURL(link, real))
        check("sameFileURL.different", !sameFileURL(real, tmp))
        try? FileManager.default.removeItem(at: tmp)
    }

    check("shouldMinimize.allTrue", shouldMinimize(hasModifierKeys: false, dockHit: true, isFrontmostMatch: true, hasUnminimizedWindow: true, cooldownElapsed: true) == true)
    check("shouldMinimize.modifiers", shouldMinimize(hasModifierKeys: true, dockHit: true, isFrontmostMatch: true, hasUnminimizedWindow: true, cooldownElapsed: true) == false)
    check("shouldMinimize.nonDockHit", shouldMinimize(hasModifierKeys: false, dockHit: false, isFrontmostMatch: true, hasUnminimizedWindow: true, cooldownElapsed: true) == false)
    check("shouldMinimize.nonFrontmost", shouldMinimize(hasModifierKeys: false, dockHit: true, isFrontmostMatch: false, hasUnminimizedWindow: true, cooldownElapsed: true) == false)
    check("shouldMinimize.urlMismatch", shouldMinimize(hasModifierKeys: false, dockHit: true, isFrontmostMatch: false, hasUnminimizedWindow: true, cooldownElapsed: true) == false)
    check("shouldMinimize.noUnminimizedWindow", shouldMinimize(hasModifierKeys: false, dockHit: true, isFrontmostMatch: true, hasUnminimizedWindow: false, cooldownElapsed: true) == false)
    check("shouldMinimize.tooSoon", shouldMinimize(hasModifierKeys: false, dockHit: true, isFrontmostMatch: true, hasUnminimizedWindow: true, cooldownElapsed: false) == false)

    check("needsTapRecovery.existsEnabled", needsTapRecovery(tapExists: true, tapEnabled: true) == false)
    check("needsTapRecovery.existsDisabled", needsTapRecovery(tapExists: true, tapEnabled: false) == true)
    check("needsTapRecovery.nilEnabled", needsTapRecovery(tapExists: false, tapEnabled: true) == true)
    check("needsTapRecovery.nilDisabled", needsTapRecovery(tapExists: false, tapEnabled: false) == true)

    check("countsAsUnminimizedWindow.window", countsAsUnminimizedWindow(role: kAXWindowRole as String, minimized: false) == true)
    check("countsAsUnminimizedWindow.finderDesktop", countsAsUnminimizedWindow(role: kAXScrollAreaRole as String, minimized: false) == false)
    check("countsAsUnminimizedWindow.minimized", countsAsUnminimizedWindow(role: kAXWindowRole as String, minimized: true) == false)
    check("countsAsUnminimizedWindow.nilRole", countsAsUnminimizedWindow(role: nil, minimized: false) == false)
    check("countsAsUnminimizedWindow.nilMinimized", countsAsUnminimizedWindow(role: kAXWindowRole as String, minimized: nil) == false)

    print("unit: \(passes) passed, \(failures) failed")
    if failures > 0 {
        Darwin.exit(1)
    }
}
