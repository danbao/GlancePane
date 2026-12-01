import AppKit
import OSLog
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let logger = Logger(subsystem: "dev.danbao.glancepane", category: "window-lifecycle")

    private let configStore = ConfigStore()
    private let displayManager = DisplayManager()
    private lazy var loginItemService: LoginItemManaging = LoginItemService(
        configDirectoryURL: configStore.configDirectoryURL
    )
    private lazy var loginItemCoordinator = LoginItemLaunchCoordinator(
        service: loginItemService
    )
    private let screenLockMonitor = ScreenLockMonitor()
    private var dashboardModel: DashboardModel?
    private var window: GlancePaneWindow?
    private var statusBarController: StatusBarController?
    private var gestureController: PageGestureController?
    private var settingsWindowController: SettingsWindowController?
    private var startupDisplayRetryTasks: [Task<Void, Never>] = []
    private var windowLifecycle = DashboardWindowLifecycleState()

    func applicationDidFinishLaunching(_ notification: Notification) {
        FontRegistry.registerBundledFonts()

        RelaunchPolicy(configDirectoryURL: configStore.configDirectoryURL).resume()
        let config = configStore.load()
        loginItemCoordinator.startPreparation(
            onError: { error in
                Self.logger.error("Could not prepare login item: \(error.localizedDescription, privacy: .private)")
            },
            onStatusUpdate: { [weak self] status in
                guard let self else { return }
                self.settingsWindowController?.viewModel.updateLoginStatus(
                    status,
                    requiresWatchdogApproval: self.loginItemService.requiresWatchdogApproval
                )
            }
        )
        let model = DashboardModel(
            config: config,
            configStore: configStore,
            displayManager: displayManager
        )
        dashboardModel = model

        installStatusBar()
        createWindow(with: model)
        installGestureController()
        registerWorkspaceObservers()
        registerScreenLockMonitor()
        requestWindowReposition(reason: "initial launch")
        model.setPresentationActive(windowLifecycle.isWindowPresented)
        model.start()
        scheduleStartupDisplayRetries()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        suppressWatchdogRelaunch()
        let terminateImmediately = loginItemCoordinator.shouldTerminateImmediately { [weak sender] shouldTerminate in
            sender?.reply(toApplicationShouldTerminate: shouldTerminate)
        }
        return terminateImmediately ? .terminateNow : .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        loginItemCoordinator.cancelAll()
        settingsWindowController?.viewModel.commitAllDrafts()
        dashboardModel?.stop()
        screenLockMonitor.stop()
        gestureController?.stop()
        cancelStartupDisplayRetries()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    private func createWindow(with model: DashboardModel) {
        let screen: NSScreen?
        switch displayManager.selectDisplay(config: model.config.display) {
        case .selected(let selected, _, _):
            screen = selected
        case .waiting:
            screen = nil
        }
        let content = DashboardView(model: model)
            .frame(minWidth: 640, minHeight: 360)
            .environment(\.colorScheme, .dark)

        let window = GlancePaneWindow(
            contentRect: screen?.frame ?? NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1280, height: 720),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let hostingView = NSHostingView(rootView: content)
        hostingView.frame = NSRect(origin: .zero, size: window.contentLayoutRect.size)
        hostingView.autoresizingMask = [.width, .height]
        if #available(macOS 13.0, *) {
            hostingView.sizingOptions = []
        }
        window.contentView = hostingView
        window.configureForStatusScreen()
        self.window = window
    }

    private func installStatusBar() {
        let controller = StatusBarController(
            stateProvider: { [weak self] in
                guard let self else {
                    return StatusBarController.MenuState(
                        displayTitle: "Display unknown",
                        pageDisplayTitle: "Unknown",
                        configPath: "",
                        clickNavigationEnabled: true,
                        autoPageRotation: true,
                        pageOrder: DashboardPage.defaultOrder,
                        enabledPages: Set(DashboardPage.defaultOrder),
                        canMoveCurrentPageEarlier: false,
                        canMoveCurrentPageLater: false,
                        loginStatus: .unavailable,
                        requiresWatchdogApproval: false
                    )
                }
                let model = self.dashboardModel
                return StatusBarController.MenuState(
                    displayTitle: model?.displaySummary ?? "Display unknown",
                    pageDisplayTitle: model?.pageDisplayTitle ?? "Unknown",
                    configPath: self.configStore.configURL.path,
                    clickNavigationEnabled: model?.config.interaction.clickNavigationEnabled ?? true,
                    autoPageRotation: model?.config.pages.rotation.enabled ?? true,
                    pageOrder: model?.config.pages.order ?? DashboardPage.defaultOrder,
                    enabledPages: model?.config.pages.enabled ?? Set(DashboardPage.defaultOrder),
                    canMoveCurrentPageEarlier: model?.canMoveCurrentPageEarlier ?? false,
                    canMoveCurrentPageLater: model?.canMoveCurrentPageLater ?? false,
                    loginStatus: self.loginItemService.status,
                    requiresWatchdogApproval: self.loginItemService.requiresWatchdogApproval
                )
            },
            actions: StatusBarController.Actions(
                onPreviousPage: { [weak self] in self?.dashboardModel?.showPreviousPage() },
                onNextPage: { [weak self] in self?.dashboardModel?.showNextPage() },
                onToggleAutoPageRotation: { [weak self] in self?.toggleAutoPageRotation() },
                onTogglePageVisibility: { [weak self] page in self?.togglePageVisibility(page) },
                onMoveCurrentPageEarlier: { [weak self] in self?.moveCurrentPageEarlier() },
                onMoveCurrentPageLater: { [weak self] in self?.moveCurrentPageLater() },
                onResetPageOrder: { [weak self] in self?.resetPageOrder() },
                onToggleClickNavigation: { [weak self] in self?.toggleClickNavigation() },
                onRepositionWindow: { [weak self] in self?.repositionWindow() },
                onShowSettings: { [weak self] in self?.showSettings() },
                onToggleLaunchAtLogin: { [weak self] in self?.toggleLaunchAtLogin() },
                onOpenLoginItemsSettings: { [weak self] in self?.loginItemService.openSystemSettings() },
                onReloadConfig: { [weak self] in self?.reloadConfig() },
                onOpenConfigFolder: { [weak self] in self?.openConfigFolder() },
                onQuit: { [weak self] in self?.quit() },
                onMenuOpened: { [weak self] status, requiresWatchdogApproval in
                    self?.settingsWindowController?.viewModel.updateLoginStatus(
                        status,
                        requiresWatchdogApproval: requiresWatchdogApproval
                    )
                }
            )
        )
        controller.install()
        statusBarController = controller
    }

    private func installGestureController() {
        let controller = PageGestureController(
            windowProvider: { [weak self] in self?.window },
            acceptsPointerInput: { [weak self] in self?.windowLifecycle.acceptsPointerInput ?? false },
            clickNavigationEnabled: { [weak self] in self?.dashboardModel?.config.interaction.clickNavigationEnabled ?? true },
            wakeOnPointerEnabled: { [weak self] in self?.dashboardModel?.config.protection.wakeOnPointer ?? true },
            isResting: { [weak self] in self?.dashboardModel?.isResting ?? false },
            onRecordActivity: { [weak self] date in self?.dashboardModel?.recordActivity(at: date) },
            onPreviousPage: { [weak self] in self?.dashboardModel?.showPreviousPage() },
            onNextPage: { [weak self] in self?.dashboardModel?.showNextPage() }
        )
        controller.install()
        gestureController = controller
    }

    private func positionAndShowWindow() {
        guard let window, let model = dashboardModel else { return }
        switch displayManager.selectDisplay(config: model.config.display) {
        case .selected(let screen, let descriptor, let reason):
            if reason == .legacyName {
                model.persistResolvedDisplay(descriptor)
                refreshSettingsWindow()
            }
            model.updateDisplay(descriptor)
            window.setFrame(screen.frame, display: true)
            window.contentView?.frame = NSRect(origin: .zero, size: window.contentLayoutRect.size)
            window.contentView?.needsLayout = true
            gestureController?.resume()
            window.orderFront(nil)
            cancelStartupDisplayRetries()
            model.setPresentationActive(true)
            Self.logger.notice(
                "Dashboard shown on \(descriptor.name, privacy: .public) \(descriptor.logicalWidth, privacy: .public)x\(descriptor.logicalHeight, privacy: .public) via \(reason.rawValue, privacy: .public)"
            )

        case .waiting(let reason):
            model.updateDisplayWaiting(reason)
            Self.logger.notice("Dashboard waiting for display: \(reason.statusText, privacy: .public)")
            applyWindowLifecycle(event: .targetUnavailable, reason: reason.statusText)
        }
    }

    @objc private func systemDidWake() {
        dashboardModel?.handleSystemWake()
    }

    private func registerWorkspaceObservers() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        let workspaceNotifications = NSWorkspace.shared.notificationCenter
        workspaceNotifications.addObserver(
            self,
            selector: #selector(systemDidWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        workspaceNotifications.addObserver(
            self,
            selector: #selector(sessionDidResignActive),
            name: NSWorkspace.sessionDidResignActiveNotification,
            object: nil
        )
        workspaceNotifications.addObserver(
            self,
            selector: #selector(sessionDidBecomeActive),
            name: NSWorkspace.sessionDidBecomeActiveNotification,
            object: nil
        )
        workspaceNotifications.addObserver(
            self,
            selector: #selector(screensDidSleep),
            name: NSWorkspace.screensDidSleepNotification,
            object: nil
        )
        workspaceNotifications.addObserver(
            self,
            selector: #selector(screensDidWake),
            name: NSWorkspace.screensDidWakeNotification,
            object: nil
        )
    }

    private func registerScreenLockMonitor() {
        do {
            let initialState = try screenLockMonitor.start { [weak self] isLocked in
                Task { @MainActor in
                    self?.screenLockDidChange(isLocked, reason: isLocked ? "screen locked" : "screen unlocked")
                }
            }
            Self.logger.notice("Initial screen lock state: \(initialState ? "locked" : "unlocked", privacy: .public)")
            screenLockDidChange(initialState, reason: "initial screen lock state")
        } catch {
            Self.logger.error("Screen lock monitoring unavailable: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func requestWindowReposition(reason: String) {
        applyWindowLifecycle(
            event: .repositionRequested,
            reason: reason
        )
    }

    private func applyWindowLifecycle(event: DashboardWindowLifecycleEvent, reason: String) {
        let actions = windowLifecycle.handle(event)

        if actions.isEmpty {
            Self.logger.debug("Deferred dashboard window update: \(reason, privacy: .public)")
            return
        }

        for action in actions {
            switch action {
            case .hide:
                suspendDashboardPresentation(reason: reason, cancelStartupRetries: true)
            case .hidePreservingStartupRetries:
                suspendDashboardPresentation(reason: reason, cancelStartupRetries: false)
            case .reposition, .repositionAndShow:
                positionAndShowWindow()
            }
        }
    }

    private func suspendDashboardPresentation(reason: String, cancelStartupRetries: Bool) {
        if cancelStartupRetries {
            cancelStartupDisplayRetries()
        }
        dashboardModel?.setPresentationActive(false)
        gestureController?.suspend()
        window?.orderOut(nil)
        Self.logger.notice("Dashboard window hidden: \(reason, privacy: .public)")
    }

    @objc private func sessionDidResignActive() {
        applyWindowLifecycle(event: .sessionResigned, reason: "session resigned")
    }

    @objc private func sessionDidBecomeActive() {
        applyWindowLifecycle(event: .sessionBecameActive, reason: "session became active")
        if windowLifecycle.canPresentWindow {
            scheduleStartupDisplayRetries()
        }
    }

    @objc private func screensDidSleep() {
        applyWindowLifecycle(event: .screensSlept, reason: "screens slept")
    }

    @objc private func screensDidWake() {
        if windowLifecycle.isScreenLocked {
            Self.logger.notice("Screens woke while screen is locked")
        }
        applyWindowLifecycle(event: .screensWoke, reason: "screens woke")
        if windowLifecycle.canPresentWindow {
            scheduleStartupDisplayRetries()
        }
    }

    private func screenLockDidChange(_ isLocked: Bool, reason: String) {
        let stateChanged = windowLifecycle.isScreenLocked != isLocked
        if stateChanged {
            Self.logger.notice("Screen lock state changed: \(isLocked ? "locked" : "unlocked", privacy: .public)")
        }

        applyWindowLifecycle(event: .screenLockChanged(isLocked), reason: reason)

        if stateChanged, !isLocked, windowLifecycle.canPresentWindow {
            scheduleStartupDisplayRetries()
        }
    }

    private func toggleClickNavigation() {
        guard let model = dashboardModel else { return }
        model.recordActivity()
        var config = model.config
        config.interaction.clickNavigationEnabled.toggle()
        applySettingsConfig(config)
        refreshSettingsWindow()
    }

    private func toggleAutoPageRotation() {
        guard let model = dashboardModel else { return }
        model.recordActivity()
        var config = model.config
        config.pages.rotation.enabled.toggle()
        applySettingsConfig(config)
        refreshSettingsWindow()
    }

    private func reloadConfig() {
        let config = configStore.load()
        applyModelConfig(config)
        refreshSettingsWindow(preservePendingDrafts: false)
    }

    private func showSettings() {
        guard let model = dashboardModel else { return }

        if settingsWindowController == nil {
            let viewModel = SettingsViewModel(
                config: model.config,
                displays: displayManager.displays(),
                loginStatus: loginItemService.status,
                requiresWatchdogApproval: loginItemService.requiresWatchdogApproval,
                onConfigChange: { [weak self] config in self?.applySettingsConfig(config) },
                onLoginChange: { [weak self] enabled in
                    guard let self else { return }
                    defer {
                        self.syncSettingsLoginStatus()
                    }
                    try self.loginItemService.setEnabled(enabled)
                },
                onOpenLoginSettings: { [weak self] in self?.loginItemService.openSystemSettings() },
                onOpenConfigFolder: { [weak self] in self?.openConfigFolder() },
                onImportConfig: { [weak self] in self?.importConfig() },
                onExportConfig: { [weak self] in self?.exportConfig() },
                onResetConfig: { [weak self] in self?.resetConfig() },
                onReconnectCodex: { [weak self] in self?.dashboardModel?.reconnectCodexUsage() },
                onOpenCodexFolder: { [weak self] in self?.openCodexFolder() }
            )
            settingsWindowController = SettingsWindowController(viewModel: viewModel)
        } else {
            refreshSettingsWindow()
        }

        settingsWindowController?.showWindow(nil)
        settingsWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func toggleLaunchAtLogin() {
        if loginItemService.status == .requiresApproval {
            loginItemService.openSystemSettings()
            return
        }
        let shouldEnable = !loginItemService.status.isEnabled
        do {
            try loginItemService.setEnabled(shouldEnable)
        } catch {
            presentError(title: "Could Not Update Login Item", message: error.localizedDescription)
        }
        syncSettingsLoginStatus()
    }

    private func syncSettingsLoginStatus() {
        settingsWindowController?.viewModel.updateLoginStatus(
            loginItemService.status,
            requiresWatchdogApproval: loginItemService.requiresWatchdogApproval
        )
    }

    private func openConfigFolder() {
        NSWorkspace.shared.open(configStore.configDirectoryURL)
    }

    private func openCodexFolder() {
        let configuredPath = dashboardModel?.config.agents.codex.codexHomePath
        NSWorkspace.shared.open(CodexExecutableResolver.codexHomeURL(configuredPath: configuredPath))
    }

    private func applySettingsConfig(_ config: AppConfig) {
        let normalized = config.normalized()
        guard normalized != dashboardModel?.config else { return }
        configStore.save(normalized)
        applyModelConfig(normalized)
    }

    private func applyModelConfig(_ config: AppConfig) {
        let previousWakeOnPointer = dashboardModel?.config.protection.wakeOnPointer
        guard let effects = dashboardModel?.apply(config: config) else { return }
        if effects.updateInteraction || previousWakeOnPointer != dashboardModel?.config.protection.wakeOnPointer {
            gestureController?.updateInteraction()
        }
        if effects.repositionWindow {
            requestWindowReposition(reason: "display settings changed")
        }
    }

    private func refreshSettingsWindow(preservePendingDrafts: Bool = true) {
        guard let model = dashboardModel else { return }
        settingsWindowController?.viewModel.refresh(
            config: model.config,
            displays: displayManager.displays(),
            loginStatus: loginItemService.status,
            requiresWatchdogApproval: loginItemService.requiresWatchdogApproval,
            preservePendingDrafts: preservePendingDrafts
        )
    }

    private func importConfig() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let config = try configStore.importConfig(from: url)
            applySettingsConfig(config)
            refreshSettingsWindow(preservePendingDrafts: false)
        } catch {
            presentError(title: "Could Not Import Config", message: error.localizedDescription)
        }
    }

    private func exportConfig() {
        settingsWindowController?.viewModel.commitAllDrafts()
        guard let config = dashboardModel?.config else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "GlancePane-config.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            try configStore.export(config, to: url)
        } catch {
            presentError(title: "Could Not Export Config", message: error.localizedDescription)
        }
    }

    private func resetConfig() {
        let alert = NSAlert()
        alert.messageText = "Restore GlancePane Defaults?"
        alert.informativeText = "This replaces the current dashboard, monitoring, market, and weather settings."
        alert.addButton(withTitle: "Restore Defaults")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        applySettingsConfig(.default)
        refreshSettingsWindow(preservePendingDrafts: false)
    }

    private func presentError(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }

    private func scheduleStartupDisplayRetries() {
        cancelStartupDisplayRetries()
        guard !windowLifecycle.isWindowPresented else { return }
        startupDisplayRetryTasks = [2, 5, 10].map { delay in
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000)
                guard !Task.isCancelled else { return }
                self?.requestWindowReposition(reason: "startup display retry \(delay)s")
            }
        }
    }

    private func cancelStartupDisplayRetries() {
        startupDisplayRetryTasks.forEach { $0.cancel() }
        startupDisplayRetryTasks.removeAll()
    }

    private func repositionWindow() {
        dashboardModel?.recordActivity()
        requestWindowReposition(reason: "manual reposition")
    }

    private func togglePageVisibility(_ page: DashboardPage) {
        guard let model = dashboardModel else { return }
        model.setPage(page, enabled: !model.config.pages.enabled.contains(page))
        refreshSettingsWindow()
    }

    private func moveCurrentPageEarlier() {
        dashboardModel?.moveCurrentPageEarlier()
        refreshSettingsWindow()
    }

    private func moveCurrentPageLater() {
        dashboardModel?.moveCurrentPageLater()
        refreshSettingsWindow()
    }

    private func resetPageOrder() {
        dashboardModel?.resetPageOrder()
        refreshSettingsWindow()
    }

    @objc private func screenParametersDidChange() {
        requestWindowReposition(reason: "screen parameters changed")
        refreshSettingsWindow()
    }

    private func suppressWatchdogRelaunch() {
        do {
            try RelaunchPolicy(configDirectoryURL: configStore.configDirectoryURL).suppress()
        } catch {
            Self.logger.error("Could not suppress watchdog relaunch: \(error.localizedDescription, privacy: .private)")
        }
    }

    private func quit() {
        suppressWatchdogRelaunch()
        NSApp.terminate(nil)
    }
}
