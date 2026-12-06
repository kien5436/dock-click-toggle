import Darwin
import Foundation

enum InstanceLock {
  private static var lockFD: Int32 = -1

  static func acquire() -> Bool {
    let lockURL = statusSupportDirectory().appendingPathComponent("instance.lock")
    do {
      try FileManager.default.createDirectory(
        at: statusSupportDirectory(), withIntermediateDirectories: true)
    } catch {
      return true
    }
    let fd = lockURL.withUnsafeFileSystemRepresentation { path in
      Darwin.open(path!, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
    }
    guard fd >= 0 else { return true }
    if flock(fd, LOCK_EX | LOCK_NB) != 0 {
      Darwin.close(fd)
      return false
    }
    lockFD = fd
    return true
  }
}
