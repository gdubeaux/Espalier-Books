import Foundation

/// Keeps the Mac from going to sleep by itself during the work, because that can disconnect a Kobo in the middle of a write.
public func stayingAwake<Result>(_ reason: String, isolation: isolated (any Actor)? = #isolation,
                                 _ work: () async throws -> Result) async rethrows -> Result {
    let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: reason)
    defer { ProcessInfo.processInfo.endActivity(activity) }
    return try await work()
}
