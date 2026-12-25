import os

/// Stands in for the one in `Synchronization`, which needs iOS 18, so that the tests also run on iOS 17.
struct Mutex<Value>: Sendable {
    private let lock: OSAllocatedUnfairLock<Value>

    init(_ value: Value) { lock = OSAllocatedUnfairLock(uncheckedState: value) }

    func withLock<Result>(_ body: (inout Value) throws -> Result) rethrows -> Result { try lock.withLockUnchecked(body) }
}
