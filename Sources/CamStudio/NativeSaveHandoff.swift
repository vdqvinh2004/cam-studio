import Foundation
import os

/// AppKit creates the linked replacement after relinquishing the live package and before taking
/// the SwiftUI snapshot. A witness is valid only during that coordination and can be claimed once.
final class NativeSaveHandoff: NSObject, NSFilePresenter, Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue: OperationQueue

    private struct Access: Sendable {
        let id: UUID
        var source: ProjectPackageIO.HandoffBaseline?
    }

    private let access = OSAllocatedUnfairLock(initialState: Access?.none)

    struct Ticket: Sendable {
        fileprivate let presenter: NativeSaveHandoff
        fileprivate let id: UUID

        func claim() -> ProjectPackageIO.HandoffBaseline? {
            presenter.access.withLock { current in
                guard current?.id == id else { return nil }
                let source = current?.source
                current?.source = nil
                return source
            }
        }
    }

    init(url: URL) {
        presentedItemURL = url
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        presentedItemOperationQueue = queue
    }

    func relinquishPresentedItem(toWriter writer: @escaping @Sendable ((@Sendable () -> Void)?) -> Void) {
        let id = UUID()
        let source = presentedItemURL.flatMap { try? ProjectPackageIO.handoffBaseline(at: $0) }
        access.withLock { $0 = Access(id: id, source: source) }
        writer {
            self.access.withLock { current in
                if current?.id == id { current = nil }
            }
        }
    }

    func ticket() -> Ticket? {
        access.withLock { $0.map { Ticket(presenter: self, id: $0.id) } }
    }

    final class Registration {
        let presenter: NativeSaveHandoff

        init(url: URL) {
            presenter = NativeSaveHandoff(url: url)
            NSFileCoordinator.addFilePresenter(presenter)
        }

        deinit { NSFileCoordinator.removeFilePresenter(presenter) }
    }
}
