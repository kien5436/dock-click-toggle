import Testing

@testable import DockClickToggleCore

@Test func recoveryDelaySchedule() {
  #expect(recoveryDelay(forAttempt: 0) == 1)
  #expect(recoveryDelay(forAttempt: 1) == 3)
  #expect(recoveryDelay(forAttempt: 2) == 8)
  #expect(recoveryDelay(forAttempt: 3) == nil)
}

@Test func shouldRequestRecoveryThrottle() {
  #expect(!shouldRequestRecovery(isRecovering: false, secondsSinceLastRecovery: 1.0))
  #expect(shouldRequestRecovery(isRecovering: false, secondsSinceLastRecovery: 2.1))
  #expect(!shouldRequestRecovery(isRecovering: true, secondsSinceLastRecovery: 100))
}
