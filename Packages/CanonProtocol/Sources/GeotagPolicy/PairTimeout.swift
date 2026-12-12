import Foundation
import CanonProtocol

/// The pairing indication stream ended before a result or the time limit:
/// the connection was lost.
public struct PairingStreamEnded: Error, Equatable {
    public init() {}
}

/// The camera's pairing result, or `nil` if it sends none within `limit`.
/// Indications that aren't a pairing result are ignored. Throws
/// `PairingStreamEnded` if the stream ends first.
public func firstPairResult(in stream: AsyncStream<Data>, within limit: Duration) async throws -> PairResult? {
    try await withThrowingTaskGroup(of: PairResult?.self) { group in
        group.addTask {
            for await data in stream {
                if let result = PairResult(indication: data) { return result }
            }
            try Task.checkCancellation()
            throw PairingStreamEnded()
        }
        group.addTask {
            // Throws when cancelled, so a cancelled wait never reads as "no result".
            try await Task.sleep(for: limit)
            return nil
        }
        defer { group.cancelAll() }
        return try await group.next() ?? nil
    }
}
