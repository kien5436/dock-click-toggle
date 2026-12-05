import CoreGraphics
import Testing

@testable import DockClickToggleCore

@Test func distanceZero() {
  #expect(distance(CGPoint(x: 1, y: 2), CGPoint(x: 1, y: 2)) == 0)
}

@Test func distance345() {
  #expect(abs(distance(CGPoint(x: 0, y: 0), CGPoint(x: 3, y: 4)) - 5) < 0.0001)
}

@Test func distanceNegative() {
  #expect(abs(distance(CGPoint(x: -1, y: -1), CGPoint(x: 2, y: 3)) - 5) < 0.0001)
}
