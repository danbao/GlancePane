import AppKit
import Foundation
import SwiftUI
func dashboardSnapshotTestCases() -> [TestCase] {
    [
        TestCase("dashboard page components render at 1280x720") {
            try await testDashboardPageSnapshots()
        }
    ]
}

@MainActor
private func testDashboardPageSnapshots() async throws {
    _ = NSApplication.shared
    let theme = ScreenTheme(themeName: .midnight)
    let fixedDate = Date(timeIntervalSince1970: 1_783_635_600)

    try await renderSnapshot(
        ClockPageView(date: fixedDate, theme: theme, scale: 1),
        named: "clock",
        pagePadding: 0
    )

    var system = SystemSnapshot.empty
    system.cpu = CPUStats(
        totalUsage: 0.42,
        userUsage: 0.25,
        systemUsage: 0.17,
        idleUsage: 0.58,
        perCoreUsage: [0.72, 0.66, 0.54, 0.81, 0.25, 0.32, 0.18, 0.42, 0.36, 0.29],
        performanceCoreUsage: [0.72, 0.66, 0.54, 0.81],
        efficiencyCoreUsage: [0.25, 0.32, 0.18, 0.42, 0.36, 0.29],
        unknownCoreUsage: []
    )
    system.gpu = GPUStats(
        isAvailable: true,
        model: "Apple M4",
        usage: 0.51,
        memoryBytes: 1_637_564_416,
        temperatureCelsius: nil,
        frequencyMHz: nil
    )
    system.memory = MemoryStats(
        totalBytes: 24_000_000_000,
        usedBytes: 16_000_000_000,
        freeBytes: 8_000_000_000,
        activeBytes: 8_000_000_000,
        inactiveBytes: 2_000_000_000,
        wiredBytes: 4_000_000_000,
        compressedBytes: 2_000_000_000,
        swapUsedBytes: 500_000_000,
        swapTotalBytes: 2_000_000_000,
        pressure: .normal
    )
    system.network = NetworkStats(
        primaryInterface: "en0",
        privateIPAddress: "2001:0db8:85a3:0000:0000:8a2e:0370:7334",
        ssid: "GlancePane Studio Network With A Long Name",
        isConnected: true,
        downBytesPerSecond: 4_000_000,
        upBytesPerSecond: 700_000,
        interfaceKind: "WI-FI",
        wifiRSSI: -48,
        transmitRateMbps: 866,
        latencyMilliseconds: 18
    )
    system.storage = StorageStats(usedBytes: 300_000_000_000, totalBytes: 500_000_000_000, readBytesPerSecond: 8_000_000, writeBytesPerSecond: 2_000_000)
    system.host = HostStats(loadAverage1Minute: 1.2, loadAverage5Minutes: 1.0, loadAverage15Minutes: 0.8, uptimeSeconds: 90_000)
    system.power = PowerStats(
        isAvailable: true,
        source: "AC Power",
        batteryLevel: nil,
        isCharging: false,
        isCharged: false,
        timeRemainingMinutes: nil,
        cycleCount: nil,
        healthPercent: nil,
        adapterWatts: nil,
        hasBattery: false,
        lowPowerModeEnabled: false
    )
    system.thermal = ThermalStats(
        isEnabled: true,
        cpuTemperatureCelsius: 54,
        gpuTemperatureCelsius: 49,
        socTemperatureCelsius: 51,
        gpuUsage: nil,
        gpuFrequencyMHz: nil,
        fanSpeedRPM: 1_720,
        powerWatts: 12.4
    )
    let sampledAt = Date()
    system.metricStates[.vitals] = .active(at: sampledAt)
    system.metricStates[.network] = .active(at: sampledAt)
    system.metricStates[.storage] = .active(at: sampledAt)
    system.metricStates[.gpu] = .active(at: sampledAt)
    system.metricStates[.power] = .active(at: sampledAt)
    system.metricStates[.thermals] = .active(at: sampledAt)
    system.processes = [
        ProcessStats(pid: 10, name: "com.apple.WebKit.GPU-and-Networking-Process-With-A-Long-Name", cpuPercent: 31, memoryBytes: 780_000_000),
        ProcessStats(pid: 11, name: "Safari Networking", cpuPercent: 18, memoryBytes: 1_240_000_000),
        ProcessStats(pid: 12, name: "GlancePane", cpuPercent: 5, memoryBytes: 110_000_000),
        ProcessStats(pid: 13, name: "kernel_task", cpuPercent: 4, memoryBytes: 420_000_000),
        ProcessStats(pid: 14, name: "Finder", cpuPercent: 2, memoryBytes: 180_000_000)
    ]
    system.health = HealthEvaluator().evaluate(snapshot: system, thresholds: .default, at: sampledAt)
    let systemHistory = makeSystemHistory(endingAt: fixedDate)
    try await renderSnapshot(
        SystemPageView(snapshot: system, history: systemHistory, units: .default, theme: theme, scale: 1),
        named: "system-no-battery"
    )

    var unavailableSensors = system
    unavailableSensors.thermal = .unavailable
    unavailableSensors.metricStates[.thermals] = .unavailable
    unavailableSensors.health = HealthEvaluator().evaluate(snapshot: unavailableSensors, thresholds: .default, at: sampledAt)
    try await renderSnapshot(
        SystemPageView(snapshot: unavailableSensors, history: systemHistory, units: .default, theme: theme, scale: 1),
        named: "system-sensors-unavailable"
    )

    var batterySystem = system
    batterySystem.power = PowerStats(
        isAvailable: true,
        source: "AC Power",
        batteryLevel: 0.82,
        isCharging: true,
        isCharged: false,
        timeRemainingMinutes: 45,
        cycleCount: 120,
        healthPercent: 94,
        adapterWatts: 67,
        hasBattery: true,
        lowPowerModeEnabled: false
    )
    batterySystem.metricStates[.power] = .active(at: sampledAt)
    batterySystem.health = HealthEvaluator().evaluate(snapshot: batterySystem, thresholds: .default, at: sampledAt)
    try await renderSnapshot(
        SystemPageView(snapshot: batterySystem, history: systemHistory, units: .default, theme: theme, scale: 1),
        named: "system-battery"
    )

    var warningSystem = system
    warningSystem.memory.pressure = .critical
    warningSystem.storage.usedBytes = 485_000_000_000
    warningSystem.host.thermalState = .serious
    warningSystem.health = HealthEvaluator().evaluate(snapshot: warningSystem, thresholds: .default, at: sampledAt)
    try await renderSnapshot(
        SystemPageView(snapshot: warningSystem, history: systemHistory, units: .default, theme: theme, scale: 1),
        named: "system-health-warning"
    )

    try await renderSnapshot(
        PerformancePageView(snapshot: system, history: systemHistory, units: .default, theme: theme, scale: 1),
        named: "performance-m4"
    )

    var unavailableGPU = system
    unavailableGPU.gpu = .unavailable
    unavailableGPU.metricStates[.gpu] = .unavailable
    try await renderSnapshot(
        PerformancePageView(snapshot: unavailableGPU, history: systemHistory, units: .default, theme: theme, scale: 1),
        named: "performance-gpu-unavailable"
    )

    let codexAccount = makeCodexAccountUsage(endingAt: sampledAt)
    let codexSessions = [
        makeCodexSession(id: "current", project: "Session 1", model: "gpt-5.6-codex-extra-long-model-name", contextPercent: 62, updatedAt: sampledAt, isActive: true),
        makeCodexSession(id: "recent-1", project: "Session 2", model: "gpt-5.5-codex", contextPercent: 78, updatedAt: sampledAt.addingTimeInterval(-1_800), isActive: false),
        makeCodexSession(id: "recent-2", project: "Session 3", model: "gpt-5.4", contextPercent: 31, updatedAt: sampledAt.addingTimeInterval(-7_200), isActive: false)
    ]
    let unlimitedCodex = CodexUsageSnapshot(
        account: codexAccount,
        rateLimits: CodexRateLimits(planType: "pro", isUnlimited: true, hasCredits: true, creditBalance: nil, primary: nil, secondary: nil),
        sessions: codexSessions,
        status: .live,
        message: nil,
        updatedAt: sampledAt
    )
    try await renderSnapshot(
        AgentsPageView(snapshot: unlimitedCodex, theme: theme, scale: 1),
        named: "agents-unlimited"
    )

    var limitedCodex = unlimitedCodex
    limitedCodex.rateLimits = CodexRateLimits(
        planType: "plus",
        isUnlimited: false,
        hasCredits: false,
        creditBalance: nil,
        primary: CodexRateLimitWindow(usedPercent: 72, durationMinutes: 300, resetsAt: sampledAt.addingTimeInterval(5_400)),
        secondary: CodexRateLimitWindow(usedPercent: 88, durationMinutes: 10_080, resetsAt: sampledAt.addingTimeInterval(172_800))
    )
    limitedCodex.sessions[0] = makeCodexSession(id: "current", project: "Session 1", model: "gpt-5.6", contextPercent: 91, updatedAt: sampledAt, isActive: true)
    try await renderSnapshot(
        AgentsPageView(snapshot: limitedCodex, theme: theme, scale: 1),
        named: "agents-limited"
    )

    var noSessionCodex = unlimitedCodex
    noSessionCodex.sessions = []
    try await renderSnapshot(
        AgentsPageView(snapshot: noSessionCodex, theme: theme, scale: 1),
        named: "agents-no-session"
    )

    var cachedCodex = unlimitedCodex
    cachedCodex.status = .cached
    cachedCodex.message = "Codex app-server is reconnecting"
    cachedCodex.sessions = Array(codexSessions.prefix(1))
    try await renderSnapshot(
        AgentsPageView(snapshot: cachedCodex, theme: theme, scale: 1),
        named: "agents-cached"
    )

    try await renderSnapshot(
        AgentsPageView(
            snapshot: CodexUsageSnapshot(account: nil, rateLimits: nil, sessions: [], status: .setup, message: "Codex CLI not found", updatedAt: nil),
            theme: theme,
            scale: 1
        ),
        named: "agents-cli-missing"
    )

    var quotes: [StockQuote] = []
    for index in 0..<12 {
        let symbol = index == 0 ? "BRK-B" : "SYM\(index)"
        let name = index == 0
            ? "International Business Machines and Holdings Incorporated"
            : "Example Company \(index)"
        let price = index == 0 ? 1_234_567.0 : 10_000.0 + Double(index)
        let isUp = index.isMultiple(of: 2)
        quotes.append(
            StockQuote(
                symbol: symbol,
                name: name,
                price: price,
                change: isUp ? 12 : -8,
                changePercent: isUp ? 1.2 : -0.8,
                currency: "USD",
                marketState: "REGULAR",
                updatedAt: fixedDate,
                isCached: index == 7
            )
        )
    }
    try await renderSnapshot(
        MarketPageView(quotes: quotes, configuredSymbolCount: 12, status: .partial, theme: theme, scale: 1),
        named: "market-12-symbols"
    )
    try await renderSnapshot(
        MarketPageView(quotes: Array(quotes.prefix(8)), configuredSymbolCount: 8, status: .live, theme: theme, scale: 1),
        named: "market-8-symbols"
    )

    try await renderSnapshot(
        WeatherPageView(snapshot: makeDryWeatherSnapshot(), status: .live, config: .default, theme: theme, scale: 1),
        named: "weather-dry"
    )
    try await renderSnapshot(
        WeatherPageView(snapshot: makeWeatherSnapshot(), status: .partial, config: .default, theme: theme, scale: 1),
        named: "weather-rain"
    )
    try await renderSnapshot(
        WeatherPageView(snapshot: .empty, status: .setup, config: .default, theme: theme, scale: 1),
        named: "weather-setup"
    )

    for themeName in [ThemeName.graphite, .terminal] {
        let variant = ScreenTheme(themeName: themeName)
        let suffix = themeName.rawValue
        try await renderSnapshot(
            SystemPageView(snapshot: system, history: systemHistory, units: .default, theme: variant, scale: 1),
            named: "system-\(suffix)"
        )
        try await renderSnapshot(
            PerformancePageView(snapshot: system, history: systemHistory, units: .default, theme: variant, scale: 1),
            named: "performance-\(suffix)"
        )
        try await renderSnapshot(
            AgentsPageView(snapshot: unlimitedCodex, theme: variant, scale: 1),
            named: "agents-\(suffix)"
        )
        try await renderSnapshot(
            MarketPageView(quotes: quotes, configuredSymbolCount: 12, status: .partial, theme: variant, scale: 1),
            named: "market-\(suffix)"
        )
        try await renderSnapshot(
            WeatherPageView(snapshot: makeWeatherSnapshot(), status: .partial, config: .default, theme: variant, scale: 1),
            named: "weather-\(suffix)"
        )
    }

    try await renderSnapshot(
        SystemPageView(snapshot: system, history: systemHistory, units: .default, theme: theme, scale: 1)
            .offset(x: 10, y: -10),
        named: "system-pixel-shift"
    )
}

@MainActor
private func renderSnapshot<V: View>(
    _ view: V,
    named name: String,
    pagePadding: CGFloat = DashboardLayout.pagePadding
) async throws {
    let size = NSSize(width: 1280, height: 720)
    let renderer = ImageRenderer(
        content: ZStack {
            Color.black
            view.padding(pagePadding)
        }
        .frame(width: size.width, height: size.height)
    )
    renderer.proposedSize = ProposedViewSize(width: size.width, height: size.height)
    renderer.scale = 1

    guard let image = renderer.nsImage,
          let tiffData = image.tiffRepresentation,
          let representation = NSBitmapImageRep(data: tiffData)
    else {
        throw TestFailure(message: "could not render \(name) snapshot", file: #fileID, line: #line)
    }
    representation.size = size

    guard let png = representation.representation(using: .png, properties: [:]) else {
        throw TestFailure(message: "could not encode \(name) snapshot", file: #fileID, line: #line)
    }

    let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        .appendingPathComponent(".build/tests/snapshots", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try png.write(to: directory.appendingPathComponent("\(name).png"), options: [.atomic])

    try expectEqual(representation.pixelsWide, 1280)
    try expectEqual(representation.pixelsHigh, 720)
    try expect(png.count > 5_000, "\(name) snapshot appears blank")
}
