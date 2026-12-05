import Foundation

/// One-shot recovery backoff: 1s, 3s, 8s. Nil when attempts are exhausted.
public func recoveryDelay(forAttempt attempt: Int) -> TimeInterval? {
  let delays: [TimeInterval] = [1, 3, 8]
  guard attempt < delays.count else { return nil }
  return delays[attempt]
}

/// Guards `requestRecovery`: never re-enter while recovering, and throttle to one request per 2s.
public func shouldRequestRecovery(isRecovering: Bool, secondsSinceLastRecovery: TimeInterval)
  -> Bool
{
  !isRecovering && secondsSinceLastRecovery >= 2
}
