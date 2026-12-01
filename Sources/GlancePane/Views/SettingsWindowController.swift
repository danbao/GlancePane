import AppKit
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

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    let viewModel: SettingsViewModel

    init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
        let content = SettingsView(model: viewModel)
            .frame(minWidth: 780, minHeight: 580)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "GlancePane Settings"
        window.contentView = NSHostingView(rootView: content)
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self
    }

    required init?(coder: NSCoder) {
        nil
    }

    func windowWillClose(_ notification: Notification) {
        viewModel.commitAllDrafts()
    }
}

private enum SettingsSection: String, CaseIterable, Identifiable {
    case dashboard = "Dashboard"
    case monitoring = "Monitoring"
    case agents = "Agents"
    case appearance = "Appearance"
    case behavior = "Display & Behavior"
    case data = "Data & Advanced"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .dashboard: return "rectangle.grid.2x2"
        case .monitoring: return "waveform.path.ecg"
        case .agents: return "terminal"
        case .appearance: return "paintpalette"
        case .behavior: return "display"
        case .data: return "externaldrive"
        }
    }
}

private struct SettingsView: View {
    @ObservedObject var model: SettingsViewModel
    @ViewState private var selection: SettingsSection? = .dashboard

    var body: some View {
        NavigationSplitView {
            List(SettingsSection.allCases, selection: $selection) { section in
                Label(section.rawValue, systemImage: section.symbol)
                    .tag(section)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
        } detail: {
            Group {
                switch selection ?? .dashboard {
                case .dashboard: DashboardSettingsView(model: model)
                case .monitoring: MonitoringSettingsView(model: model)
                case .agents: AgentsSettingsView(model: model)
                case .appearance: AppearanceSettingsView(model: model)
                case .behavior: BehaviorSettingsView(model: model)
                case .data: DataSettingsView(model: model)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onChange(of: selection) { _, _ in
            model.commitAllDrafts()
        }
    }
}

private struct DashboardSettingsView: View {
    @ObservedObject var model: SettingsViewModel
    private let presetRotationIntervals: [TimeInterval] = [15, 30, 60, 90, 120]

    var body: some View {
        Form {
            Section("Pages") {
                ForEach(model.config.pages.order, id: \.self) { page in
                    HStack {
                        Toggle(page.title, isOn: model.pageBinding(page))
                        Spacer()
                        Button { model.movePage(page, offset: -1) } label: { Image(systemName: "chevron.up") }
                            .buttonStyle(.borderless)
                            .disabled(page == model.config.pages.order.first)
                            .help("Move earlier")
                        Button { model.movePage(page, offset: 1) } label: { Image(systemName: "chevron.down") }
                            .buttonStyle(.borderless)
                            .disabled(page == model.config.pages.order.last)
                            .help("Move later")
                    }
                }
            }
            Section("Rotation") {
                Toggle("Auto Page Rotation", isOn: model.binding(\.pages.rotation.enabled))
                Picker("Page Duration", selection: model.binding(\.pages.rotation.intervalSeconds)) {
                    Text("15 seconds").tag(TimeInterval(15))
                    Text("30 seconds").tag(TimeInterval(30))
                    Text("60 seconds").tag(TimeInterval(60))
                    Text("90 seconds").tag(TimeInterval(90))
                    Text("2 minutes").tag(TimeInterval(120))
                    if !presetRotationIntervals.contains(model.config.pages.rotation.intervalSeconds) {
                        Text(SettingsViewModel.formattedCustomInterval(model.config.pages.rotation.intervalSeconds))
                            .tag(model.config.pages.rotation.intervalSeconds)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct MonitoringSettingsView: View {
    @ObservedObject var model: SettingsViewModel
    private let presetProcessIntervals: [TimeInterval] = [2, 5, 10]

    var body: some View {
        Form {
            Section("Metric Groups") {
                ForEach(SystemMetricGroup.allCases, id: \.self) { group in
                    Toggle(group.title, isOn: model.groupBinding(group))
                }
            }
            Section("History & Processes") {
                Toggle("Keep Short-Term History", isOn: model.binding(\.system.history.enabled))
                Picker("History Window", selection: model.binding(\.system.history.durationSeconds)) {
                    Text("10 minutes").tag(TimeInterval(600))
                    Text("30 minutes").tag(TimeInterval(1_800))
                    Text("60 minutes").tag(TimeInterval(3_600))
                }
                Toggle("Top Processes", isOn: model.binding(\.system.processes.enabled))
                Picker("Process Refresh", selection: model.binding(\.system.processes.refreshIntervalSeconds)) {
                    Text("2 seconds").tag(TimeInterval(2))
                    Text("5 seconds").tag(TimeInterval(5))
                    Text("10 seconds").tag(TimeInterval(10))
                    if !presetProcessIntervals.contains(model.config.system.processes.refreshIntervalSeconds) {
                        Text(SettingsViewModel.formattedCustomInterval(model.config.system.processes.refreshIntervalSeconds))
                            .tag(model.config.system.processes.refreshIntervalSeconds)
                    }
                }
            }
            Section("Network Quality") {
                Toggle("TCP Latency Probe", isOn: model.binding(\.system.networkQuality.enabled))
                TextField("Host", text: $model.draftNetworkHost)
                    .onSubmit { model.commitNetworkSettings() }
                TextField("Port", value: model.binding(\.system.networkQuality.port), format: .number)
                if model.hasPendingNetworkChanges {
                    HStack {
                        Spacer()
                        Button("Apply Host", action: model.commitNetworkSettings)
                    }
                }
            }
            Section("Health Thresholds") {
                Stepper(value: model.binding(\.system.thresholds.cpuHighPercent), in: 50...100, step: 5) {
                    LabeledContent("High CPU", value: "\(Int(model.config.system.thresholds.cpuHighPercent))%")
                }
                Stepper(value: model.binding(\.system.thresholds.diskFreePercent), in: 2...30, step: 1) {
                    LabeledContent("Low Disk Free", value: "\(Int(model.config.system.thresholds.diskFreePercent))%")
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct AgentsSettingsView: View {
    @ObservedObject var model: SettingsViewModel

    var body: some View {
        Form {
            Section("Codex") {
                Toggle("Codex Usage", isOn: model.binding(\.agents.codex.enabled))
                LabeledContent(
                    "CLI Status",
                    value: model.detectedCodexExecutablePath == nil ? "Not Found" : "Ready"
                )
                if let path = model.detectedCodexExecutablePath {
                    LabeledContent("Detected CLI", value: path)
                        .lineLimit(1)
                }
                TextField("Executable Path (auto when blank)", text: $model.draftCodexExecutablePath)
                    .onSubmit { model.commitCodexSettings() }
                TextField("Codex Home (auto when blank)", text: $model.draftCodexHomePath)
                    .onSubmit { model.commitCodexSettings() }
                LabeledContent("Effective Home", value: model.effectiveCodexHomePath)
                    .lineLimit(1)
                if model.hasPendingCodexChanges {
                    HStack {
                        Spacer()
                        Button("Apply Paths", action: model.commitCodexSettings)
                    }
                }
            }

            Section("Session Display") {
                Toggle("Show Project Names", isOn: model.binding(\.agents.codex.showProjectNames))
                Stepper(value: model.binding(\.agents.codex.recentSessionCount), in: 1...3) {
                    LabeledContent("Recent Sessions", value: "\(model.config.agents.codex.recentSessionCount)")
                }
            }

            Section("Actions") {
                HStack {
                    Button(action: model.reconnectCodex) {
                        Label("Reconnect", systemImage: "arrow.clockwise")
                    }
                    Button(action: model.openCodexFolder) {
                        Label("Open Codex Folder", systemImage: "folder")
                    }
                    Button(action: model.useAutomaticCodexPaths) {
                        Label("Use Automatic Paths", systemImage: "wand.and.stars")
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct AppearanceSettingsView: View {
    @ObservedObject var model: SettingsViewModel

    var body: some View {
        Form {
            Section("Theme") {
                Picker("Theme", selection: model.binding(\.appearance.theme)) {
                    ForEach(ThemeName.allCases, id: \.self) { theme in
                        Text(theme.rawValue.capitalized).tag(theme)
                    }
                }
                .pickerStyle(.segmented)
            }
            Section("Units") {
                Picker("Temperature", selection: model.binding(\.appearance.units.temperature)) {
                    Text("Celsius").tag(TemperatureUnit.celsius)
                    Text("Fahrenheit").tag(TemperatureUnit.fahrenheit)
                }
                Picker("Data Rate", selection: model.binding(\.appearance.units.dataRate)) {
                    Text("Bytes per second").tag(DataRateUnit.bytes)
                    Text("Bits per second").tag(DataRateUnit.bits)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct BehaviorSettingsView: View {
    @ObservedObject var model: SettingsViewModel

    var body: some View {
        Form {
            Section("Display") {
                Picker("Target Display", selection: model.displaySelectionBinding) {
                    Text("Automatic (Smallest Secondary)").tag("")
                    if let disconnected = model.disconnectedConfiguredDisplay {
                        Text(disconnected.label).tag(disconnected.id)
                    }
                    if let unresolved = model.unresolvedDisplayLabel {
                        Text(unresolved).tag("legacy:\(model.config.display.targetName)")
                    }
                    ForEach(model.displays, id: \.id) { display in
                        Text(display.settingsLabel).tag(display.persistentID)
                    }
                }
                Toggle("Click Navigation", isOn: model.binding(\.interaction.clickNavigationEnabled))
            }
            Section("Startup") {
                Toggle(
                    "Launch at Login",
                    isOn: Binding(
                        get: { model.loginStatus.isEnabled },
                        set: { model.setLaunchAtLogin($0) }
                    )
                )
                .disabled(model.loginStatus == .requiresApproval || model.loginStatus == .unavailable)
                LabeledContent("System Status", value: model.loginStatusSummary)
                if let approvalNotice = model.loginApprovalNotice {
                    Text(approvalNotice)
                        .foregroundStyle(.secondary)
                        .font(.callout)
                }
                if model.showsLoginApprovalAction {
                    Button("Open Login Items Settings", action: model.openLoginSettings)
                }
                if let error = model.loginError {
                    Text(error).foregroundStyle(.red).font(.callout)
                }
            }
            Section("Burn-in Protection") {
                Picker("Mode", selection: model.binding(\.protection.mode)) {
                    ForEach(BurnInProtectionMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue.capitalized).tag(mode)
                    }
                }
                Toggle("Wake on Pointer", isOn: model.binding(\.protection.wakeOnPointer))
            }
        }
        .formStyle(.grouped)
    }
}

private struct DataSettingsView: View {
    @ObservedObject var model: SettingsViewModel

    var body: some View {
        Form {
            Section("Market") {
                Toggle("Market Data", isOn: model.binding(\.market.enabled))
                TextField("Symbols", text: $model.draftMarketSymbols)
                    .onSubmit { model.commitMarketSettings() }
                if model.hasPendingMarketChanges {
                    HStack {
                        Spacer()
                        Button("Apply Symbols", action: model.commitMarketSettings)
                    }
                }
            }
            Section("Weather") {
                Picker("Provider", selection: model.binding(\.weather.provider)) {
                    Text("Open-Meteo (no key needed)").tag(WeatherProvider.openMeteo)
                    Text("QWeather").tag(WeatherProvider.qweather)
                }
                TextField("Location", text: $model.draftWeatherLocationName)
                    .onSubmit { model.commitWeatherSettings() }
                TextField("Longitude", value: model.binding(\.weather.location.longitude), format: .number)
                TextField("Latitude", value: model.binding(\.weather.location.latitude), format: .number)

                if model.config.weather.provider == .qweather {
                    TextField("QWeather API Host", text: $model.draftQWeatherApiHost)
                        .onSubmit { model.commitWeatherSettings() }
                    TextField("QWeather Key ID", text: $model.draftQWeatherKeyID)
                        .onSubmit { model.commitWeatherSettings() }
                    TextField("QWeather Project ID", text: $model.draftQWeatherProjectID)
                        .onSubmit { model.commitWeatherSettings() }
                    TextField("Private Key Path", text: $model.draftQWeatherPrivateKeyPath)
                        .onSubmit { model.commitWeatherSettings() }
                }

                if model.hasPendingWeatherChanges {
                    HStack {
                        Spacer()
                        Button("Apply Weather Settings", action: model.commitWeatherSettings)
                    }
                }
            }
            Section("Configuration") {
                HStack {
                    Button("Import…", action: model.importConfig)
                    Button("Export…", action: model.exportConfig)
                    Button("Open Config Folder", action: model.openConfigFolder)
                    Spacer()
                    Button("Restore Defaults", role: .destructive, action: model.resetConfig)
                }
            }
        }
        .formStyle(.grouped)
    }
}
