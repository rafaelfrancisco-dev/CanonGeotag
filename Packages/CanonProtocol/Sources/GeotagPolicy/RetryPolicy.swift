/// When to retry a camera that failed to connect or to complete the handshake.
///
/// The app retries as soon as the camera advertises that it's on, a few times.
/// After that it waits for the camera to be switched off and on again, so a
/// camera that keeps refusing the phone can't cause a tight connect loop.
public enum RetryPolicy {
    /// Failures in a row that are retried straight away.
    public static let immediateRetries = 2

    public static func waitsForPowerCycle(afterFailures failures: Int) -> Bool {
        failures > immediateRetries
    }
}
