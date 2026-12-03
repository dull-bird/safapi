import Foundation

/// Explicit retry must reacquire current metadata; retained registry state is not a successful refresh.
@MainActor
enum CurrentPageRetry {
    static func run(reacquire: () async -> Bool, retry: () -> Void) async {
        guard await reacquire(), !Task.isCancelled else { return }
        retry()
    }
}
