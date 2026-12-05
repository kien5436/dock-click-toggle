import Foundation
import Testing

@testable import DockClickToggleCore

@Test func sameFileURLSymlink() throws {
  let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: tmp) }
  let real = tmp.appendingPathComponent("real-dir")
  try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
  let link = tmp.appendingPathComponent("link-dir")
  try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
  #expect(sameFileURL(link, real))
}

@Test func sameFileURLDifferent() throws {
  let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: tmp) }
  let real = tmp.appendingPathComponent("real-dir")
  try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
  #expect(!sameFileURL(real, tmp))
}
