import CoreGraphics
import Foundation

enum BurnInProtectionTransition: Equatable {
    case none
    case enteredRest
    case exitedRest
}

enum BurnInResumeAdjustment: Equatable {
    case none
    case resetTo(Date)
    case shiftBy(TimeInterval)
    case exitedRest
}

struct BurnInProtectionState: Equatable {
    private(set) var isResting = false
    private(set) var dimOpacity = 0.0
    private(set) var contentOffset: CGSize = .zero
    private(set) var lastActivityDate: Date
    private(set) var displayCycleStartDate: Date
    private(set) var lastPixelShiftDate: Date = .distantPast
    private(set) var restStartedAt: Date?
    private(set) var pixelShiftStep = 0

    init(now: Date) {
        self.lastActivityDate = now
        self.displayCycleStartDate = now
    }

    mutating func reset(at now: Date) {
        lastActivityDate = now
        displayCycleStartDate = now
        lastPixelShiftDate = .distantPast
        restStartedAt = nil
        pixelShiftStep = 0
        isResting = false
        dimOpacity = 0
        contentOffset = .zero
    }

    mutating func recordActivity(at now: Date) {
        lastActivityDate = now
        displayCycleStartDate = now
        restStartedAt = nil
        isResting = false
        dimOpacity = 0
    }

    mutating func reconcileAfterResume(
        hiddenDuration: TimeInterval,
        at now: Date,
        protection: ProtectionConfig
    ) -> BurnInResumeAdjustment {
        guard hiddenDuration > 0 else { return .none }

        if isResting {
            if let restStartedAt, now.timeIntervalSince(restStartedAt) >= protection.rest.durationSeconds {
                finishRest(at: now)
                return .exitedRest
            }
            return .none
        }

        if hiddenDuration >= protection.rest.durationSeconds {
            displayCycleStartDate = now
            lastActivityDate = now
            restStartedAt = nil
            isResting = false
            dimOpacity = 0
            return .resetTo(now)
        }

        displayCycleStartDate = displayCycleStartDate.addingTimeInterval(hiddenDuration)
        lastActivityDate = lastActivityDate.addingTimeInterval(hiddenDuration)
        return .shiftBy(hiddenDuration)
    }

    mutating func tick(at now: Date, protection: ProtectionConfig) -> BurnInProtectionTransition {
        guard protection.mode != .off else {
            isResting = false
            restStartedAt = nil
            dimOpacity = 0
            contentOffset = .zero
            return .none
        }

        var transition: BurnInProtectionTransition = .none
        if isResting {
            guard let restStartedAt else {
                finishRest(at: now)
                return .exitedRest
            }

            if now.timeIntervalSince(restStartedAt) >= protection.rest.durationSeconds {
                finishRest(at: now)
                transition = .exitedRest
            } else {
                dimOpacity = 1
                return .none
            }
        }

        if protection.mode == .strong,
           now.timeIntervalSince(displayCycleStartDate) >= protection.rest.afterSeconds {
            enterRest(at: now)
            return .enteredRest
        }

        updatePixelShiftIfNeeded(now: now, protection: protection)

        if now.timeIntervalSince(lastActivityDate) >= protection.dim.afterSeconds {
            dimOpacity = Self.targetDimOpacity(for: protection)
        } else {
            dimOpacity = 0
        }
        return transition
    }

    private mutating func enterRest(at now: Date) {
        isResting = true
        restStartedAt = now
        dimOpacity = 1
    }

    private mutating func finishRest(at now: Date) {
        lastActivityDate = now
        displayCycleStartDate = now
        restStartedAt = nil
        isResting = false
        dimOpacity = 0
        lastPixelShiftDate = .distantPast
    }

    private mutating func updatePixelShiftIfNeeded(now: Date, protection: ProtectionConfig) {
        let radius = Self.pixelShiftRadius(for: protection)
        guard radius > 0 else {
            contentOffset = .zero
            return
        }

        guard now.timeIntervalSince(lastPixelShiftDate) >= protection.pixelShift.intervalSeconds else {
            return
        }

        pixelShiftStep += 1
        lastPixelShiftDate = now
        contentOffset = Self.pixelShiftOffset(step: pixelShiftStep, radius: radius)
    }

    private static func pixelShiftRadius(for protection: ProtectionConfig) -> Double {
        switch protection.mode {
        case .off:
            return 0
        case .subtle:
            return min(protection.pixelShift.pixels, 6)
        case .strong:
            return protection.pixelShift.pixels
        }
    }

    private static func targetDimOpacity(for protection: ProtectionConfig) -> Double {
        switch protection.mode {
        case .off:
            return 0
        case .subtle:
            return min(protection.dim.opacity, 0.25)
        case .strong:
            return protection.dim.opacity
        }
    }

    private static func pixelShiftOffset(step: Int, radius: Double) -> CGSize {
        let sequence: [(Double, Double)] = [
            (-1.0, -0.6),
            (0.5, -1.0),
            (1.0, 0.4),
            (-0.3, 1.0),
            (-0.8, 0.2),
            (0.9, -0.3),
            (0.2, 0.8),
            (0.0, 0.0)
        ]
        let point = sequence[step % sequence.count]
        return CGSize(
            width: CGFloat(point.0 * radius),
            height: CGFloat(point.1 * radius)
        )
    }
}
