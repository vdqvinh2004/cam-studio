import Foundation
@testable import CamStudio

actor HeldSceneDraft {
    let draft: SceneShotModel.Draft
    private var entered = false
    private var entryWaiters: [CheckedContinuation<Void, Never>] = []
    private var released: SceneShotModel.Draft?
    private var result: CheckedContinuation<SceneShotModel.Draft, Never>?

    init(_ draft: SceneShotModel.Draft) { self.draft = draft }

    func waitForEntry() async {
        if entered { return }
        await withCheckedContinuation { entryWaiters.append($0) }
    }

    func fetch() async -> SceneShotModel.Draft {
        entered = true
        for waiter in entryWaiters { waiter.resume() }
        entryWaiters.removeAll()
        if let released { return released }
        return await withCheckedContinuation { result = $0 }
    }

    func release() {
        released = draft
        if let result {
            self.result = nil
            result.resume(returning: draft)
        }
    }
}
