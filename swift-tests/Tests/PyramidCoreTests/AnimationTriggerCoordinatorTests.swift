import XCTest
@testable import PyramidCore

final class AnimationTriggerCoordinatorTests: XCTestCase {
    func testEveryDistinctPathSnapshotAdvancesItsToken() {
        let coordinator = AnimationTriggerCoordinator()
        let animation = AnimationIR(
            property: .opacity,
            from: 0,
            to: 1,
            durationMs: 240,
            trigger: .onPathChange(path: "/score")
        )
        coordinator.watch([animation], initialTree: .object(["score": .int(0)]))

        coordinator.storeDidChange(tree: .object(["score": .int(1)]))
        coordinator.storeDidChange(tree: .object(["score": .int(2)]))

        XCTAssertEqual(coordinator.pathTokens["/score"], 2)
    }

    func testUnwatchedPathDoesNotAdvanceAnimationToken() {
        let coordinator = AnimationTriggerCoordinator()
        let animation = AnimationIR(
            property: .opacity,
            from: 0,
            to: 1,
            durationMs: 240,
            trigger: .onPathChange(path: "/score")
        )
        coordinator.watch([animation], initialTree: .object(["score": .int(0)]))

        coordinator.storeDidChange(tree: .object(["score": .int(0), "other": .int(1)]))

        XCTAssertEqual(coordinator.pathTokens["/score"], 0)
    }

    func testWatchResetsSnapshotWithoutResettingExistingToken() {
        let coordinator = AnimationTriggerCoordinator()
        let animation = AnimationIR(
            property: .opacity,
            from: 0,
            to: 1,
            durationMs: 240,
            trigger: .onPathChange(path: "/score")
        )
        coordinator.watch([animation], initialTree: .object(["score": .int(0)]))
        coordinator.storeDidChange(tree: .object(["score": .int(1)]))

        coordinator.watch([animation], initialTree: .object(["score": .int(7)]))
        coordinator.storeDidChange(tree: .object(["score": .int(7)]))

        XCTAssertEqual(coordinator.pathTokens["/score"], 1)
    }
}
