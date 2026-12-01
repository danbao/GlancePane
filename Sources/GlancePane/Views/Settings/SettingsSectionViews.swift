import Foundation
import SwiftUI

struct DashboardSettingsView: View {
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

struct MonitoringSettingsView: View {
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

struct AgentsSettingsView: View {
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

struct AppearanceSettingsView: View {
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

struct BehaviorSettingsView: View {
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

struct DataSettingsView: View {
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
