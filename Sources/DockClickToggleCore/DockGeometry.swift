import CoreGraphics

public func distance(_ lhs: CGPoint, _ rhs: CGPoint) -> CGFloat {
  let dx = lhs.x - rhs.x
  let dy = lhs.y - rhs.y
  return sqrt(dx * dx + dy * dy)
}
