import CoreGraphics
import Foundation

func burnInProtectionStateTestCases() -> [TestCase] {
    [
        TestCase("burn-in protection state handles dim, rest cycle, pixel shift, and activity reset") {
            try testBurnInProtectionStateLifecycle()
        },
        TestCase("burn-in protection state reconciles short and long hidden durations on resume") {
            try testBurnInProtectionStateResumeReconciliation()
        }
    ]
}

private func testBurnInProtectionStateLifecycle() throws {
    let start = Date(timeIntervalSince1970: 1_700_000_000)
    var state = BurnInProtectionState(now: start)
    var protection = ProtectionConfig.default
    protection.mode = .strong
    protection.pixelShift.intervalSeconds = 60
    protection.pixelShift.pixels = 10
    protection.dim.afterSeconds = 30
    protection.dim.opacity = 0.5
    protection.rest.afterSeconds = 120
    protection.rest.durationSeconds = 20

    // Initial tick applies first pixel shift and stays bright.
    let initialTransition = state.tick(at: start, protection: protection)
    guard initialTransition == .none, !state.isResting, state.dimOpacity == 0, state.contentOffset != .zero else {
        throw TestFailure(message: "initial tick should shift pixels without dimming or resting", file: #fileID, line: #line)
    }

    // After dim threshold, dimOpacity increases.
    let dimTransition = state.tick(at: start.addingTimeInterval(35), protection: protection)
    guard dimTransition == .none, !state.isResting, state.dimOpacity == 0.5 else {
        throw TestFailure(message: "expected dim opacity 0.5 after idle threshold", file: #fileID, line: #line)
    }

    // User activity restores brightness without resetting pixel shift offset.
    let previousOffset = state.contentOffset
    state.recordActivity(at: start.addingTimeInterval(40))
    guard !state.isResting, state.dimOpacity == 0, state.contentOffset == previousOffset else {
        throw TestFailure(message: "activity should restore brightness while keeping pixel shift offset", file: #fileID, line: #line)
    }

    // After rest threshold from last activity, enters rest.
    let restStart = start.addingTimeInterval(165)
    let enterRest = state.tick(at: restStart, protection: protection)
    guard enterRest == .enteredRest, state.isResting, state.dimOpacity == 1 else {
        throw TestFailure(message: "expected strong mode to enter rest after display cycle", file: #fileID, line: #line)
    }

    // During rest, stays resting with full dim.
    let midRest = state.tick(at: restStart.addingTimeInterval(10), protection: protection)
    guard midRest == .none, state.isResting, state.dimOpacity == 1 else {
        throw TestFailure(message: "expected state to remain resting before duration elapses", file: #fileID, line: #line)
    }

    // After rest duration, exits rest and clears dim.
    let exitRest = state.tick(at: restStart.addingTimeInterval(25), protection: protection)
    guard exitRest == .exitedRest, !state.isResting, state.dimOpacity == 0 else {
        throw TestFailure(message: "expected rest to end after duration elapses", file: #fileID, line: #line)
    }

    // Mode .off clears all protection overlays and offset.
    var disabled = protection
    disabled.mode = .off
    let offTransition = state.tick(at: restStart.addingTimeInterval(30), protection: disabled)
    guard offTransition == .none, !state.isResting, state.dimOpacity == 0, state.contentOffset == .zero else {
        throw TestFailure(message: "mode .off must clear resting, dim, and contentOffset", file: #fileID, line: #line)
    }
}

private func testBurnInProtectionStateResumeReconciliation() throws {
    let start = Date(timeIntervalSince1970: 1_700_000_000)
    var protection = ProtectionConfig.default
    protection.mode = .strong
    protection.rest.afterSeconds = 10
    protection.rest.durationSeconds = 5

    // Short hide (< rest duration) shifts cycle dates forward by hiddenDuration.
    var shortHide = BurnInProtectionState(now: start)
    let shortResult = shortHide.reconcileAfterResume(
        hiddenDuration: 3,
        at: start.addingTimeInterval(8),
        protection: protection
    )
    guard shortResult == .shiftBy(3),
          shortHide.displayCycleStartDate == start.addingTimeInterval(3),
          shortHide.lastActivityDate == start.addingTimeInterval(3) else {
        throw TestFailure(message: "short hide should shift cycle start and activity forward", file: #fileID, line: #line)
    }

    // Long hide (>= rest duration) resets cycle dates to resume time.
    var longHide = BurnInProtectionState(now: start)
    let resumeTime = start.addingTimeInterval(20)
    let longResult = longHide.reconcileAfterResume(
        hiddenDuration: 10,
        at: resumeTime,
        protection: protection
    )
    guard longResult == .resetTo(resumeTime),
          longHide.displayCycleStartDate == resumeTime,
          longHide.lastActivityDate == resumeTime,
          !longHide.isResting,
          longHide.dimOpacity == 0 else {
        throw TestFailure(message: "long hide should reset cycle dates to resume time", file: #fileID, line: #line)
    }

    // Hiding while already resting exits rest if rest duration elapsed during hide.
    var restingState = BurnInProtectionState(now: start)
    _ = restingState.tick(at: start.addingTimeInterval(10), protection: protection)
    guard restingState.isResting else {
        throw TestFailure(message: "precondition failed: state should be resting", file: #fileID, line: #line)
    }
    let restExitResult = restingState.reconcileAfterResume(
        hiddenDuration: 6,
        at: start.addingTimeInterval(16),
        protection: protection
    )
    guard restExitResult == .exitedRest, !restingState.isResting, restingState.dimOpacity == 0 else {
        throw TestFailure(message: "resuming after rest duration elapsed should exit rest", file: #fileID, line: #line)
    }
}
