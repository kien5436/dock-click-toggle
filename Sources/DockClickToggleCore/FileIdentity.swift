import Foundation

public func sameFileURL(_ lhs: URL, _ rhs: URL) -> Bool {
  lhs.standardizedFileURL.resolvingSymlinksInPath().path
    == rhs.standardizedFileURL.resolvingSymlinksInPath().path
}
