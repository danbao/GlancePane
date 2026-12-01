import Foundation
import SwiftUI

@MainActor
final class SettingsViewModel: ObservableObject {
    @Published private(set) var config: AppConfig
    @Published private(set) var displays: [DisplayDescriptor]
    @Published private(set) var loginStatus: LoginItemStatus
    @Published private(set) var requiresWatchdogApproval: Bool
    @Published private(set) var detectedCodexExecutablePath: String?
    @Published var loginError: String?

    @Published var draftNetworkHost: String
    @Published var draftCodexExecutablePath: String
    @Published var draftCodexHomePath: String
    @Published var draftMarketSymbols: String
    @Published var draftWeatherLocationName: String
    @Published var draftQWeatherApiHost: String
    @Published var draftQWeatherKeyID: String
    @Published var draftQWeatherProjectID: String
    @Published var draftQWeatherPrivateKeyPath: String

    private let onConfigChange: (AppConfig) -> Void
    private let onLoginChange: (Bool) throws -> Void
    private let onOpenLoginSettings: () -> Void
    private let onOpenConfigFolder: () -> Void
    private let onImportConfig: () -> Void
    private let onExportConfig: () -> Void
    private let onResetConfig: () -> Void
    private let onReconnectCodex: () -> Void
    private let onOpenCodexFolder: () -> Void

    init(
        config: AppConfig,
        displays: [DisplayDescriptor],
        loginStatus: LoginItemStatus,
        requiresWatchdogApproval: Bool? = nil,
        onConfigChange: @escaping (AppConfig) -> Void,
        onLoginChange: @escaping (Bool) throws -> Void,
        onOpenLoginSettings: @escaping () -> Void,
        onOpenConfigFolder: @escaping () -> Void,
        onImportConfig: @escaping () -> Void,
        onExportConfig: @escaping () -> Void,
        onResetConfig: @escaping () -> Void,
        onReconnectCodex: @escaping () -> Void = {},
        onOpenCodexFolder: @escaping () -> Void = {}
    ) {
        self.config = config
        self.displays = displays
        self.loginStatus = loginStatus
        self.requiresWatchdogApproval = requiresWatchdogApproval ?? (loginStatus == .requiresApproval)
        self.detectedCodexExecutablePath = CodexExecutableResolver.executableURL(
            configuredPath: config.agents.codex.executablePath
        )?.path
        self.draftNetworkHost = config.system.networkQuality.host
        self.draftCodexExecutablePath = config.agents.codex.executablePath ?? ""
        self.draftCodexHomePath = config.agents.codex.codexHomePath ?? ""
        self.draftMarketSymbols = config.market.symbols.joined(separator: ", ")
        self.draftWeatherLocationName = config.weather.location.name
        self.draftQWeatherApiHost = config.weather.qweather.apiHost
        self.draftQWeatherKeyID = config.weather.qweather.keyID
        self.draftQWeatherProjectID = config.weather.qweather.projectID
        self.draftQWeatherPrivateKeyPath = config.weather.qweather.privateKeyPath
        self.onConfigChange = onConfigChange
        self.onLoginChange = onLoginChange
        self.onOpenLoginSettings = onOpenLoginSettings
        self.onOpenConfigFolder = onOpenConfigFolder
        self.onImportConfig = onImportConfig
        self.onExportConfig = onExportConfig
        self.onResetConfig = onResetConfig
        self.onReconnectCodex = onReconnectCodex
        self.onOpenCodexFolder = onOpenCodexFolder
    }

    func refresh(
        config: AppConfig,
        displays: [DisplayDescriptor],
        loginStatus: LoginItemStatus,
        requiresWatchdogApproval: Bool? = nil,
        preservePendingDrafts: Bool = true
    ) {
        let previousConfig = self.config
        let previousExecutable = previousConfig.agents.codex.executablePath
        self.config = config
        self.displays = displays
        self.loginStatus = loginStatus
        self.requiresWatchdogApproval = requiresWatchdogApproval ?? (loginStatus == .requiresApproval)
        loginError = nil
        syncDrafts(from: config, previous: previousConfig, preservePending: preservePendingDrafts)
        if previousExecutable != config.agents.codex.executablePath || detectedCodexExecutablePath == nil {
            refreshDetectedCodexExecutable()
        }
    }

    func binding<Value>(_ keyPath: WritableKeyPath<AppConfig, Value>) -> Binding<Value> {
        Binding(
            get: { self.config[keyPath: keyPath] },
            set: { value in
                self.update { $0[keyPath: keyPath] = value }
            }
        )
    }

    var displaySelectionBinding: Binding<String> {
        Binding(
            get: {
                if let targetID = self.config.display.targetID {
                    return targetID
                }
                return self.config.display.targetName.isEmpty
                    ? ""
                    : "legacy:\(self.config.display.targetName)"
            },
            set: { selection in
                self.update { config in
                    guard !selection.isEmpty else {
                        config.display = .default
                        return
                    }
                    guard let display = self.displays.first(where: { $0.persistentID == selection }) else {
                        return
                    }
                    config.display.targetID = display.persistentID
                    config.display.targetName = display.name
                }
            }
        )
    }

    var unresolvedDisplayLabel: String? {
        guard config.display.targetID == nil, !config.display.targetName.isEmpty else { return nil }
        return "Unavailable: \(config.display.targetName)"
    }

    var disconnectedConfiguredDisplay: (id: String, label: String)? {
        guard let targetID = config.display.targetID,
              !displays.contains(where: { $0.persistentID == targetID }) else {
            return nil
        }
        let name = config.display.targetName.isEmpty ? targetID : config.display.targetName
        return (targetID, "Unavailable: \(name)")
    }

    func pageBinding(_ page: DashboardPage) -> Binding<Bool> {
        Binding(
            get: { self.config.pages.enabled.contains(page) },
            set: { enabled in
                self.update { config in
                    if enabled {
                        config.pages.enabled.insert(page)
                    } else {
                        config.pages.enabled.remove(page)
                    }
                }
            }
        )
    }

    func groupBinding(_ group: SystemMetricGroup) -> Binding<Bool> {
        Binding(
            get: { self.config.system.enabledGroups.contains(group) },
            set: { enabled in
                self.update { config in
                    if enabled {
                        config.system.enabledGroups.insert(group)
                    } else {
                        config.system.enabledGroups.remove(group)
                    }
                }
            }
        )
    }

    func movePage(_ page: DashboardPage, offset: Int) {
        update { config in
            guard let index = config.pages.order.firstIndex(of: page) else { return }
            let destination = min(config.pages.order.count - 1, max(0, index + offset))
            guard destination != index else { return }
            config.pages.order.remove(at: index)
            config.pages.order.insert(page, at: destination)
        }
    }

    var marketSymbols: String {
        get { draftMarketSymbols }
        set {
            draftMarketSymbols = newValue
            commitMarketSettings()
        }
    }

    var codexExecutablePath: String {
        get { draftCodexExecutablePath }
        set {
            draftCodexExecutablePath = newValue
            commitCodexSettings()
        }
    }

    var codexHomePath: String {
        get { draftCodexHomePath }
        set {
            draftCodexHomePath = newValue
            commitCodexSettings()
        }
    }

    var effectiveCodexHomePath: String {
        let candidate = draftCodexHomePath.trimmingCharacters(in: .whitespacesAndNewlines)
        return CodexExecutableResolver.codexHomeURL(configuredPath: candidate.isEmpty ? nil : candidate).path
    }

    var hasPendingNetworkChanges: Bool {
        draftNetworkHost.trimmingCharacters(in: .whitespacesAndNewlines) != config.system.networkQuality.host
    }

    var hasPendingCodexChanges: Bool {
        let executable = normalizedOptionalPath(draftCodexExecutablePath)
        let home = normalizedOptionalPath(draftCodexHomePath)
        return executable != config.agents.codex.executablePath
            || home != config.agents.codex.codexHomePath
    }

    var hasPendingMarketChanges: Bool {
        let parsed = draftMarketSymbols.split(separator: ",").map(String.init)
        var candidate = config.market
        candidate.symbols = parsed
        return candidate.normalized().symbols != config.market.symbols
    }

    var hasPendingWeatherChanges: Bool {
        var candidate = config.weather
        candidate.location.name = draftWeatherLocationName
        candidate.qweather.apiHost = draftQWeatherApiHost
        candidate.qweather.keyID = draftQWeatherKeyID
        candidate.qweather.projectID = draftQWeatherProjectID
        candidate.qweather.privateKeyPath = draftQWeatherPrivateKeyPath
        let normalized = candidate.normalized()
        return normalized.location.name != config.weather.location.name
            || normalized.qweather != config.weather.qweather
    }

    func commitNetworkSettings() {
        update { config in
            config.system.networkQuality.host = draftNetworkHost
        }
        draftNetworkHost = config.system.networkQuality.host
    }

    func commitCodexSettings() {
        update { config in
            config.agents.codex.executablePath = normalizedOptionalPath(draftCodexExecutablePath)
            config.agents.codex.codexHomePath = normalizedOptionalPath(draftCodexHomePath)
        }
        draftCodexExecutablePath = config.agents.codex.executablePath ?? ""
        draftCodexHomePath = config.agents.codex.codexHomePath ?? ""
        refreshDetectedCodexExecutable()
    }

    func commitMarketSettings() {
        update { config in
            config.market.symbols = draftMarketSymbols.split(separator: ",").map(String.init)
        }
        draftMarketSymbols = config.market.symbols.joined(separator: ", ")
    }

    func commitWeatherSettings() {
        update { config in
            config.weather.location.name = draftWeatherLocationName
            config.weather.qweather.apiHost = draftQWeatherApiHost
            config.weather.qweather.keyID = draftQWeatherKeyID
            config.weather.qweather.projectID = draftQWeatherProjectID
            config.weather.qweather.privateKeyPath = draftQWeatherPrivateKeyPath
        }
        draftWeatherLocationName = config.weather.location.name
        draftQWeatherApiHost = config.weather.qweather.apiHost
        draftQWeatherKeyID = config.weather.qweather.keyID
        draftQWeatherProjectID = config.weather.qweather.projectID
        draftQWeatherPrivateKeyPath = config.weather.qweather.privateKeyPath
    }

    func commitAllDrafts() {
        update { config in
            config.system.networkQuality.host = draftNetworkHost
            config.agents.codex.executablePath = normalizedOptionalPath(draftCodexExecutablePath)
            config.agents.codex.codexHomePath = normalizedOptionalPath(draftCodexHomePath)
            config.market.symbols = draftMarketSymbols.split(separator: ",").map(String.init)
            config.weather.location.name = draftWeatherLocationName
            config.weather.qweather.apiHost = draftQWeatherApiHost
            config.weather.qweather.keyID = draftQWeatherKeyID
            config.weather.qweather.projectID = draftQWeatherProjectID
            config.weather.qweather.privateKeyPath = draftQWeatherPrivateKeyPath
        }
        syncDrafts(from: config, previous: nil, preservePending: false)
        refreshDetectedCodexExecutable()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try onLoginChange(enabled)
            loginError = nil
        } catch {
            loginError = error.localizedDescription
        }
    }

    var showsLoginApprovalAction: Bool {
        loginStatus == .requiresApproval || requiresWatchdogApproval
    }

    var loginStatusSummary: String {
        if loginStatus == .enabled, requiresWatchdogApproval {
            return "On (Watchdog Approval Required)"
        }
        return loginStatus.title
    }

    var loginApprovalNotice: String? {
        if loginStatus == .enabled, requiresWatchdogApproval {
            return "Launch at Login is active via the fallback item, but crash relaunch requires approving GlancePane in System Settings."
        }
        return nil
    }

    func updateLoginStatus(_ status: LoginItemStatus, requiresWatchdogApproval: Bool? = nil) {
        loginStatus = status
        self.requiresWatchdogApproval = requiresWatchdogApproval ?? (status == .requiresApproval)
    }

    func openLoginSettings() { onOpenLoginSettings() }
    func openConfigFolder() { onOpenConfigFolder() }
    func importConfig() { onImportConfig() }
    func exportConfig() {
        commitAllDrafts()
        onExportConfig()
    }
    func resetConfig() { onResetConfig() }
    func reconnectCodex() {
        commitCodexSettings()
        onReconnectCodex()
    }
    func openCodexFolder() {
        commitCodexSettings()
        onOpenCodexFolder()
    }
    func useAutomaticCodexPaths() {
        update {
            $0.agents.codex.executablePath = nil
            $0.agents.codex.codexHomePath = nil
        }
        draftCodexExecutablePath = ""
        draftCodexHomePath = ""
        refreshDetectedCodexExecutable()
    }

    static func formattedCustomInterval(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "Custom" }
        let rounded = seconds.rounded()
        if let whole = Int(exactly: rounded) {
            return "Custom (\(whole)s)"
        }
        return String(format: "Custom (%.3gs)", rounded)
    }

    private func syncDrafts(from next: AppConfig, previous: AppConfig?, preservePending: Bool) {
        func shouldSync(_ currentDraft: String, previousFormatted: String, nextFormatted: String) -> Bool {
            guard preservePending, let previous else { return true }
            _ = previous
            if currentDraft != previousFormatted {
                return previousFormatted != nextFormatted
            }
            return true
        }

        let prevHost = previous?.system.networkQuality.host ?? ""
        if shouldSync(draftNetworkHost, previousFormatted: prevHost, nextFormatted: next.system.networkQuality.host) {
            draftNetworkHost = next.system.networkQuality.host
        }

        let prevExec = previous?.agents.codex.executablePath ?? ""
        let nextExec = next.agents.codex.executablePath ?? ""
        if shouldSync(draftCodexExecutablePath, previousFormatted: prevExec, nextFormatted: nextExec) {
            draftCodexExecutablePath = nextExec
        }

        let prevHome = previous?.agents.codex.codexHomePath ?? ""
        let nextHome = next.agents.codex.codexHomePath ?? ""
        if shouldSync(draftCodexHomePath, previousFormatted: prevHome, nextFormatted: nextHome) {
            draftCodexHomePath = nextHome
        }

        let prevSymbols = previous?.market.symbols.joined(separator: ", ") ?? ""
        let nextSymbols = next.market.symbols.joined(separator: ", ")
        if shouldSync(draftMarketSymbols, previousFormatted: prevSymbols, nextFormatted: nextSymbols) {
            draftMarketSymbols = nextSymbols
        }

        let prevLocation = previous?.weather.location.name ?? ""
        if shouldSync(draftWeatherLocationName, previousFormatted: prevLocation, nextFormatted: next.weather.location.name) {
            draftWeatherLocationName = next.weather.location.name
        }

        let prevApiHost = previous?.weather.qweather.apiHost ?? ""
        if shouldSync(draftQWeatherApiHost, previousFormatted: prevApiHost, nextFormatted: next.weather.qweather.apiHost) {
            draftQWeatherApiHost = next.weather.qweather.apiHost
        }

        let prevKeyID = previous?.weather.qweather.keyID ?? ""
        if shouldSync(draftQWeatherKeyID, previousFormatted: prevKeyID, nextFormatted: next.weather.qweather.keyID) {
            draftQWeatherKeyID = next.weather.qweather.keyID
        }

        let prevProjectID = previous?.weather.qweather.projectID ?? ""
        if shouldSync(draftQWeatherProjectID, previousFormatted: prevProjectID, nextFormatted: next.weather.qweather.projectID) {
            draftQWeatherProjectID = next.weather.qweather.projectID
        }

        let prevKeyPath = previous?.weather.qweather.privateKeyPath ?? ""
        if shouldSync(draftQWeatherPrivateKeyPath, previousFormatted: prevKeyPath, nextFormatted: next.weather.qweather.privateKeyPath) {
            draftQWeatherPrivateKeyPath = next.weather.qweather.privateKeyPath
        }
    }

    private func refreshDetectedCodexExecutable() {
        detectedCodexExecutablePath = CodexExecutableResolver.executableURL(
            configuredPath: config.agents.codex.executablePath
        )?.path
    }

    private func normalizedOptionalPath(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func update(_ mutate: (inout AppConfig) -> Void) {
        var next = config
        mutate(&next)
        next = next.normalized()
        guard next != config else { return }
        config = next
        onConfigChange(next)
    }
}
