import AppKit
import Foundation

@MainActor
final class PageGestureController {
    private var localMouseMonitor: Any?
    private var globalMouseMonitor: Any?
    private var clickShield: MouseClickShield?
    private var clickShieldUsesWindowFallback = false
    private var monitorsInstalled = false
    private var observesMouseMoved = false
    private var dragStartLocation: CGPoint?
    private var leftClickStartLocation: CGPoint?
    private var rightClickStartLocation: CGPoint?
    private var dragDidSwitchPage = false
    private var pointerWasInsideStatusWindow = false
    private var lastPointerActivityDate = Date.distantPast

    private let pageDragThreshold: CGFloat = 120
    private let pageClickMovementThreshold: CGFloat = 8
    private let pointerActivityThrottle: TimeInterval = 5

    private let windowProvider: () -> NSWindow?
    private let acceptsPointerInput: () -> Bool
    private let clickNavigationEnabled: () -> Bool
    private let wakeOnPointerEnabled: () -> Bool
    private let isResting: () -> Bool
    private let onRecordActivity: (Date) -> Void
    private let onPreviousPage: () -> Void
    private let onNextPage: () -> Void

    init(
        windowProvider: @escaping () -> NSWindow?,
        acceptsPointerInput: @escaping () -> Bool,
        clickNavigationEnabled: @escaping () -> Bool,
        wakeOnPointerEnabled: @escaping () -> Bool,
        isResting: @escaping () -> Bool,
        onRecordActivity: @escaping (Date) -> Void,
        onPreviousPage: @escaping () -> Void,
        onNextPage: @escaping () -> Void
    ) {
        self.windowProvider = windowProvider
        self.acceptsPointerInput = acceptsPointerInput
        self.clickNavigationEnabled = clickNavigationEnabled
        self.wakeOnPointerEnabled = wakeOnPointerEnabled
        self.isResting = isResting
        self.onRecordActivity = onRecordActivity
        self.onPreviousPage = onPreviousPage
        self.onNextPage = onNextPage
    }

    func install() {
        installClickShield()
        reconcileMonitors()
    }

    func stop() {
        clickShield?.stop()
        removeMonitors()
        resetGestureState()
    }

    func suspend() {
        resetGestureState()
        clickShield?.stop()
        clickShieldUsesWindowFallback = false
        windowProvider()?.ignoresMouseEvents = true
        reconcileMonitors()
    }

    func resume() {
        guard let clickShield else { return }
        updateClickShieldFrame()
        clickShieldUsesWindowFallback = !clickShield.start()
        applyWindowInteraction()
        reconcileMonitors()
    }

    func updateInteraction() {
        applyWindowInteraction()
        updateClickShieldFrame()
        reconcileMonitors()
    }

    func updateClickShieldFrame() {
        clickShield?.update(
            windowFrame: windowProvider()?.frame ?? .zero,
            screenMappings: Self.screenMappings(),
            enabled: clickNavigationEnabled()
        )
    }

    func resetGestureState() {
        dragStartLocation = nil
        leftClickStartLocation = nil
        rightClickStartLocation = nil
        dragDidSwitchPage = false
        pointerWasInsideStatusWindow = false
    }

    private func installClickShield() {
        let shield = MouseClickShield { [weak self] type, location in
            self?.handleEvent(type: type, location: location)
        }
        clickShield = shield
        updateClickShieldFrame()
        windowProvider()?.ignoresMouseEvents = true
    }

    private func applyWindowInteraction() {
        guard acceptsPointerInput() else {
            windowProvider()?.ignoresMouseEvents = true
            return
        }
        windowProvider()?.ignoresMouseEvents = !(clickShieldUsesWindowFallback && clickNavigationEnabled())
    }

    private func reconcileMonitors() {
        let shouldMonitor = acceptsPointerInput()
        guard shouldMonitor else {
            removeMonitors()
            return
        }

        let shouldObserveMouseMoved = wakeOnPointerEnabled()
        if monitorsInstalled, observesMouseMoved == shouldObserveMouseMoved {
            return
        }

        installMonitors(includeMouseMoved: shouldObserveMouseMoved)
    }

    private func installMonitors(includeMouseMoved: Bool) {
        removeMonitors()
        monitorsInstalled = true
        observesMouseMoved = includeMouseMoved

        var mask: NSEvent.EventTypeMask = [
            .leftMouseDown,
            .leftMouseDragged,
            .leftMouseUp,
            .rightMouseDown,
            .rightMouseUp
        ]
        if includeMouseMoved {
            mask.insert(.mouseMoved)
        }

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            let type = event.type
            let location = NSEvent.mouseLocation
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.handleEvent(type: type, location: location)
                }
            } else {
                Task { @MainActor [weak self] in
                    self?.handleEvent(type: type, location: location)
                }
            }
            return event
        }

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            let type = event.type
            let location = NSEvent.mouseLocation
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.handleEvent(type: type, location: location)
                }
            } else {
                Task { @MainActor [weak self] in
                    self?.handleEvent(type: type, location: location)
                }
            }
        }
    }

    private func removeMonitors() {
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }

        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        monitorsInstalled = false
        observesMouseMoved = false
    }

    private func handleEvent(type: NSEvent.EventType, location: CGPoint) {
        guard acceptsPointerInput() else {
            resetGestureState()
            return
        }

        if type == .mouseMoved {
            handlePointerActivity(location: location)
            return
        }

        guard clickNavigationEnabled() else {
            dragStartLocation = nil
            leftClickStartLocation = nil
            rightClickStartLocation = nil
            dragDidSwitchPage = false
            return
        }

        switch type {
        case .leftMouseDown:
            guard isPointInsideStatusWindow(location) else {
                dragStartLocation = nil
                leftClickStartLocation = nil
                dragDidSwitchPage = false
                return
            }

            onRecordActivity(Date())
            dragStartLocation = location
            leftClickStartLocation = location
            dragDidSwitchPage = false

        case .leftMouseDragged:
            guard let start = dragStartLocation,
                  isPointInsideStatusWindow(start),
                  !dragDidSwitchPage else { return }

            let deltaX = location.x - start.x
            let deltaY = location.y - start.y
            guard abs(deltaX) >= pageDragThreshold, abs(deltaX) > abs(deltaY) * 1.3 else {
                return
            }

            if deltaX < 0 {
                onNextPage()
            } else {
                onPreviousPage()
            }

            dragDidSwitchPage = true
            leftClickStartLocation = nil

        case .leftMouseUp:
            if let start = leftClickStartLocation,
               !dragDidSwitchPage,
               isClick(start: start, end: location),
               isPointInsideStatusWindow(start),
               isPointInsideStatusWindow(location) {
                onPreviousPage()
            }

            dragStartLocation = nil
            leftClickStartLocation = nil
            dragDidSwitchPage = false

        case .rightMouseDown:
            guard isPointInsideStatusWindow(location) else {
                rightClickStartLocation = nil
                return
            }

            onRecordActivity(Date())
            rightClickStartLocation = location

        case .rightMouseUp:
            if let start = rightClickStartLocation,
               isClick(start: start, end: location),
               isPointInsideStatusWindow(start),
               isPointInsideStatusWindow(location) {
                onNextPage()
            }

            rightClickStartLocation = nil

        default:
            break
        }
    }

    private func isClick(start: CGPoint, end: CGPoint) -> Bool {
        hypot(end.x - start.x, end.y - start.y) <= pageClickMovementThreshold
    }

    private func handlePointerActivity(location: CGPoint) {
        guard wakeOnPointerEnabled() else { return }

        let isInside = isPointInsideStatusWindow(location)
        guard isInside else {
            pointerWasInsideStatusWindow = false
            return
        }

        let now = Date()
        let shouldRecord = !pointerWasInsideStatusWindow
            || isResting()
            || now.timeIntervalSince(lastPointerActivityDate) >= pointerActivityThrottle

        pointerWasInsideStatusWindow = true

        guard shouldRecord else { return }
        lastPointerActivityDate = now
        onRecordActivity(now)
    }

    private func isPointInsideStatusWindow(_ point: CGPoint) -> Bool {
        guard let window = windowProvider() else {
            return false
        }

        return window.frame.contains(point)
    }

    private static func screenMappings() -> [MouseClickShield.ScreenMapping] {
        NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {
                return nil
            }

            return MouseClickShield.ScreenMapping(
                quartzBounds: CGDisplayBounds(number),
                appKitFrame: screen.frame
            )
        }
    }
}
