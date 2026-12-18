import Foundation
import os

/// Process-wide work that a shared in-app update must not replace. The document writer runs off the
/// main actor, so leases live behind a lock; the Updates controller reads the same lock.
final class StudioActivity: Sendable {
    enum Kind: String, Sendable, CaseIterable {
        case recovering, rendering, saving
    }

    static let shared = StudioActivity()

    private let leases = OSAllocatedUnfairLock(initialState: [UUID: Kind]())

    private let observer = OSAllocatedUnfairLock<(@Sendable () -> Void)?>(initialState: nil)

    init() {}

    /// Called after every lease start or end, on the calling thread. One observer; a new one replaces the old.
    func observe(_ changed: (@Sendable () -> Void)?) { observer.withLock { $0 = changed } }

    func begin(_ kind: Kind) -> UUID {
        let id = UUID()
        leases.withLock { $0[id] = kind }
        observer.withLock { $0 }?()
        return id
    }

    func end(_ kind: Kind, _ id: UUID) {
        leases.withLock { active in
            if active[id] == kind { active.removeValue(forKey: id) }
        }
        observer.withLock { $0 }?()
    }

    func isActive(_ kind: Kind) -> Bool {
        leases.withLock { active in active.values.contains(kind) }
    }

    func activeKinds() -> Set<Kind> {
        leases.withLock { active in Set(active.values) }
    }

    /// The most consequential unfinished work, or nil when nothing is in flight.
    var blockingReason: String? {
        let active = activeKinds()
        if active.contains(.recovering) { return "recoveringProject" }
        if active.contains(.rendering) { return "renderingDocument" }
        if active.contains(.saving) { return "savingDocument" }
        return nil
    }

    func withLease<T>(_ kind: Kind, _ work: () throws -> T) rethrows -> T {
        let id = begin(kind)
        defer { end(kind, id) }
        return try work()
    }
}
