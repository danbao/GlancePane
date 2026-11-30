import AppKit
import Foundation
import OSLog

struct DashboardConfigEffects: Equatable {
    var repositionWindow = false
    var updateInteraction = false
}

@MainActor
final class DashboardModel: ObservableObject {
    private static let logger = Logger(subsystem: "dev.danbao.glancepane", category: "DashboardModel")

    @Published private(set) var config: AppConfig
    @Published private(set) var page: DashboardPage = .clock
    @Published private(set) var snapshot: SystemSnapshot = .empty
    @Published private(set) var history: SystemHistory = .empty
    @Published private(set) var quotes: [StockQuote]
    @Published private(set) var weatherSnapshot: WeatherSnapshot
    @Published private(set) var codexUsage: CodexUsageSnapshot = .empty
    @Published private(set) var currentDate = Date()
    @Published private(set) var displaySummary = "Display pending"
    @Published private(set) var stockStatus: FeedStatus = .loading
    @Published private(set) var weatherStatus: FeedStatus = .setup
    @Published private(set) var contentOffset: CGSize = .zero
    @Published private(set) var dimOpacity = 0.0
    @Published private(set) var isResting = false

    private let configStore: ConfigStore
    private let displayManager: DisplayManager
    private let metricsService: any SystemMetricsSampling
    private let stockService: StockService
    private let weatherService: WeatherService
    private let networkProbeService: NetworkProbing
    private let makeCodexUsageService: () -> CodexUsageService
    private let historyStore = MetricHistoryStore()
    private let healthEvaluator = HealthEvaluator()
    private var timer: Timer?
    private var metricsTask: Task<Void, Never>?
    private var stockTask: Task<Void, Never>?
    private var weatherTask: Task<Void, Never>?
    private var networkProbeTask: Task<Void, Never>?
    private var codexTask: Task<Void, Never>?
    private var codexUsageService: CodexUsageService?
    private var stockRequestGeneration = 0
    private var metricsRequestGeneration = 0
    private var weatherRequestGeneration = 0
    private var networkProbeGeneration = 0
    private var codexRequestGeneration = 0
    private var lastStockRefresh: Date?
    private var lastWeatherRefresh: Date?
    private var lastNetworkProbe: Date?
    private var isFetchingStocks = false
    private var isProbingNetwork = false
    private var latestNetworkLatency: Double?
    private var isStarted = false
    private var isPresentationActive = true
    private var presentationPausedAt: Date?
    private var lastPublishedClockMinute: Int?
    private let now: @MainActor () -> Date
    private var lastActivityDate = Date()
    private var displayCycleStartDate = Date()
    private var lastPixelShiftDate = Date.distantPast
    private var lastAutoPageRotationDate = Date()
    private var restStartedAt: Date?
    private var pixelShiftStep = 0

    init(
        config: AppConfig,
        configStore: ConfigStore,
        displayManager: DisplayManager,
        metricsService: any SystemMetricsSampling = SystemMetricsService(),
        stockService: StockService? = nil,
        weatherService: WeatherService? = nil,
        networkProbeService: NetworkProbing = NetworkProbeService(),
        codexUsageServiceFactory: (() -> CodexUsageService)? = nil,
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.config = config
        self.configStore = configStore
        self.displayManager = displayManager
        self.metricsService = metricsService
        self.stockService = stockService ?? StockService(cacheURL: configStore.stockCacheURL)
        self.weatherService = weatherService ?? WeatherService(cacheURL: configStore.weatherCacheURL)
        self.networkProbeService = networkProbeService
        makeCodexUsageService = codexUsageServiceFactory
            ?? { CodexUsageService(cacheURL: configStore.codexUsageCacheURL) }
        self.now = now
        let initialTime = now()
        currentDate = initialTime
        lastActivityDate = initialTime
        displayCycleStartDate = initialTime
        lastAutoPageRotationDate = initialTime
        quotes = self.stockService.loadCached(symbols: config.market.symbols)
        weatherSnapshot = self.weatherService.loadCached(config: config.weather) ?? .empty
        if !config.market.enabled {
            stockStatus = .disabled
        } else if !config.pages.enabled.contains(.market) {
            stockStatus = .hidden
        } else if !quotes.isEmpty {
            stockStatus = .cached
        }
        if weatherSnapshot.hasWeatherData {
            weatherStatus = weatherSnapshot.isCached ? .cached : .live
        }
        page = visiblePages.first ?? .clock
    }

    var visiblePages: [DashboardPage] {
        let pages = config.pages.order.filter { config.pages.enabled.contains($0) }
        return pages.isEmpty ? [.clock] : pages
    }

    var pageDisplayTitle: String {
        let pages = visiblePages
        let index = pages.firstIndex(of: page) ?? 0
        return "\(page.title.uppercased()) \(index + 1)/\(pages.count)"
    }

    var canMoveCurrentPageEarlier: Bool {
        guard let index = visiblePages.firstIndex(of: page) else { return false }
        return index > 0
    }

    var canMoveCurrentPageLater: Bool {
        let pages = visiblePages
        guard let index = pages.firstIndex(of: page) else { return false }
        return index < pages.count - 1
    }

    func start() {
        stop()
        isStarted = true
        resetBurnInProtectionDates()
        guard isPresentationActive else {
            presentationPausedAt = now()
            return
        }
        presentationPausedAt = nil
        resumeActiveScheduling(forceInitialFeeds: true)
    }

    func stop() {
        isStarted = false
        presentationPausedAt = nil
        pauseActiveScheduling()
    }

    func setPresentationActive(_ active: Bool) {
        guard isPresentationActive != active else { return }
        isPresentationActive = active
        let currentTime = now()
        if !active {
            presentationPausedAt = currentTime
        }
        guard isStarted else { return }
        if active {
            reconcileBurnInProtectionAfterResume(at: currentTime)
            resumeActiveScheduling(forceInitialFeeds: false)
        } else {
            pauseActiveScheduling()
        }
    }

    private func resumeActiveScheduling(forceInitialFeeds: Bool) {
        installTickTimer()
        tick(forceSystemMetrics: true)
        refreshStocks(force: forceInitialFeeds)
        refreshWeather(force: forceInitialFeeds)
        refreshNetworkQuality(force: forceInitialFeeds)
        startCodexUsageIfNeeded()
    }

    private func pauseActiveScheduling() {
        timer?.invalidate()
        timer = nil
        cancelSystemMetricsRefresh()
        cancelStockRefresh()
        cancelWeatherRefresh()
        cancelNetworkProbe()
        stopCodexUsage()
    }

    private func installTickTimer() {
        timer?.invalidate()
        let nextTimer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPresentationActive else { return }
                self.tick()
                self.refreshStocks(force: false)
                self.refreshWeather(force: false)
                self.refreshNetworkQuality(force: false)
            }
        }
        nextTimer.tolerance = 0.1
        RunLoop.main.add(nextTimer, forMode: .common)
        timer = nextTimer
    }

    @discardableResult
    func apply(config newConfig: AppConfig) -> DashboardConfigEffects {
        let previous = config
        let next = newConfig.normalized()
        guard previous != next else { return DashboardConfigEffects() }
        let effects = DashboardConfigEffects(
            repositionWindow: previous.display != next.display,
            updateInteraction: previous.interaction != next.interaction
        )
        config = next
        ensureCurrentPageIsVisible()
        guard isStarted else {
            quotes = stockService.loadCached(symbols: config.market.symbols)
            weatherSnapshot = weatherService.loadCached(config: config.weather) ?? .empty
            start()
            return effects
        }

        if previous.market != config.market
            || previous.pages.enabled.contains(.market) != config.pages.enabled.contains(.market) {
            cancelStockRefresh()
            lastStockRefresh = nil
            quotes = stockService.loadCached(symbols: config.market.symbols)
            refreshStocks(force: true)
        }
        if previous.weather != config.weather
            || previous.pages.enabled.contains(.weather) != config.pages.enabled.contains(.weather) {
            cancelWeatherRefresh()
            lastWeatherRefresh = nil
            weatherSnapshot = weatherService.loadCached(config: config.weather) ?? .empty
            refreshWeather(force: true)
        }
        if previous.agents.codex != config.agents.codex
            || previous.pages.enabled.contains(.agents) != config.pages.enabled.contains(.agents) {
            restartCodexUsage()
        }
        if previous.system.networkQuality != config.system.networkQuality
            || previous.system.enabledGroups.contains(.network) != config.system.enabledGroups.contains(.network) {
            cancelNetworkProbe()
            lastNetworkProbe = nil
            latestNetworkLatency = nil
            snapshot.network.latencyMilliseconds = nil
            refreshNetworkQuality(force: true)
        }
        if previous.system.thresholds != config.system.thresholds {
            healthEvaluator.reset()
        }
        if previous.protection != config.protection {
            resetBurnInProtectionDates()
        }
        if previous.pages.rotation != config.pages.rotation {
            lastAutoPageRotationDate = Date()
        }
        if previous.system != config.system, isPresentationActive {
            tick(forceSystemMetrics: true)
        }
        return effects
    }

    func updateDisplay(_ descriptor: DisplayDescriptor) {
        displaySummary = "Display: \(descriptor.summary)"
    }

    func updateDisplayWaiting(_ reason: DisplayWaitReason) {
        displaySummary = reason.statusText
    }

    func persistResolvedDisplay(_ descriptor: DisplayDescriptor) {
        guard config.display.targetID != descriptor.persistentID
                || config.display.targetName != descriptor.name else {
            return
        }
        config.display.targetID = descriptor.persistentID
        config.display.targetName = descriptor.name
        configStore.save(config)
    }

    func handleSystemWake() {
        let currentTime = now()
        updateClockDateIfNeeded(now: currentTime, force: page == .clock)
        if isPresentationActive {
            updateBurnInProtection(now: currentTime)
            updateAutoPageRotation(now: currentTime)
        }
        cancelSystemMetricsRefresh()
        metricsRequestGeneration &+= 1
        let generation = metricsRequestGeneration
        let requestConfig = config
        let shouldSample = isPresentationActive
        let sampledAt = currentTime
        metricsTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if generation == self.metricsRequestGeneration {
                    self.metricsTask = nil
                }
            }
            await metricsService.handleSystemWake()
            guard shouldSample else { return }
            let nextSnapshot = await metricsService.sample(config: requestConfig, force: true, at: sampledAt)
            publishSystemSnapshot(
                nextSnapshot,
                config: requestConfig,
                sampledAt: sampledAt,
                generation: generation
            )
        }
    }

    func showNextPage() {
        showAdjacentPage(offset: 1, recordsActivity: true)
    }

    func showPreviousPage() {
        showAdjacentPage(offset: -1, recordsActivity: true)
    }

    func showPage(_ newPage: DashboardPage) {
        showPage(newPage, recordsActivity: true)
    }

    private func showPage(_ newPage: DashboardPage, recordsActivity: Bool) {
        if recordsActivity {
            recordActivity()
        }

        if visiblePages.contains(newPage) {
            if page != newPage {
                page = newPage
            }
            if newPage == .clock {
                updateClockDateIfNeeded(now: Date(), force: true)
            } else if newPage == .weather {
                refreshWeather(force: false)
            } else if newPage == .market {
                refreshStocks(force: false)
            }
        } else {
            ensureCurrentPageIsVisible()
        }
    }

    func setPage(_ targetPage: DashboardPage, enabled: Bool) {
        recordActivity()
        if enabled {
            config.pages.enabled.insert(targetPage)
        } else {
            config.pages.enabled.remove(targetPage)
        }
        normalizePageSettings()
        ensureCurrentPageIsVisible()
        configStore.save(config)
        if targetPage == .market {
            refreshStocks(force: enabled)
        }
        if targetPage == .weather {
            refreshWeather(force: enabled)
        }
        if targetPage == .agents {
            restartCodexUsage()
        }
    }

    func reconnectCodexUsage() {
        restartCodexUsage()
    }

    func moveCurrentPageEarlier() {
        guard canMoveCurrentPageEarlier else { return }
        guard let previousVisiblePage = previousVisiblePage else { return }

        recordActivity()
        config.pages.order.removeAll { $0 == page }
        if let targetIndex = config.pages.order.firstIndex(of: previousVisiblePage) {
            config.pages.order.insert(page, at: targetIndex)
        } else {
            config.pages.order.insert(page, at: 0)
        }
        normalizePageSettings()
        configStore.save(config)
    }

    func moveCurrentPageLater() {
        guard canMoveCurrentPageLater else { return }
        guard let nextVisiblePage = nextVisiblePage else { return }

        recordActivity()
        config.pages.order.removeAll { $0 == page }
        if let targetIndex = config.pages.order.firstIndex(of: nextVisiblePage) {
            config.pages.order.insert(page, at: min(config.pages.order.count, targetIndex + 1))
        } else {
            config.pages.order.append(page)
        }
        normalizePageSettings()
        configStore.save(config)
    }

    func resetPageOrder() {
        recordActivity()
        config.pages.order = DashboardPage.defaultOrder
        normalizePageSettings()
        ensureCurrentPageIsVisible()
        configStore.save(config)
    }

    func recordActivity(at now: Date = Date()) {
        lastActivityDate = now
        displayCycleStartDate = now
        restStartedAt = nil
        setResting(false)
        setDimOpacity(0)
    }

    private func tick(forceSystemMetrics: Bool = false) {
        let currentTime = now()
        updateClockDateIfNeeded(now: currentTime)
        updateBurnInProtection(now: currentTime)
        updateAutoPageRotation(now: currentTime)
        refreshSystemMetrics(force: forceSystemMetrics, at: currentTime)
    }

    private func updateClockDateIfNeeded(now: Date, force: Bool = false) {
        let minute = Int(floor(now.timeIntervalSince1970 / 60))
        guard force || (page == .clock && minute != lastPublishedClockMinute) else { return }
        lastPublishedClockMinute = minute
        currentDate = now
    }

    private func refreshSystemMetrics(force: Bool, at sampledAt: Date) {
        guard isPresentationActive else { return }
        if metricsTask != nil {
            guard force else { return }
            cancelSystemMetricsRefresh()
        }

        metricsRequestGeneration &+= 1
        let generation = metricsRequestGeneration
        let requestConfig = config
        metricsTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if generation == self.metricsRequestGeneration {
                    self.metricsTask = nil
                }
            }
            let nextSnapshot = await metricsService.sample(
                config: requestConfig,
                force: force,
                at: sampledAt
            )
            publishSystemSnapshot(
                nextSnapshot,
                config: requestConfig,
                sampledAt: sampledAt,
                generation: generation
            )
        }
    }

    private func publishSystemSnapshot(
        _ sampledSnapshot: SystemSnapshot,
        config requestConfig: AppConfig,
        sampledAt: Date,
        generation: Int
    ) {
        guard !Task.isCancelled,
              generation == metricsRequestGeneration,
              config.system == requestConfig.system else { return }

        var nextSnapshot = sampledSnapshot
        nextSnapshot.network.latencyMilliseconds = requestConfig.system.networkQuality.enabled ? latestNetworkLatency : nil
        nextSnapshot.health = healthEvaluator.evaluate(
            snapshot: nextSnapshot,
            thresholds: requestConfig.system.thresholds,
            at: sampledAt
        )
        if snapshot != nextSnapshot {
            snapshot = nextSnapshot
        }
        let nextHistory = historyStore.record(snapshot: nextSnapshot, config: requestConfig.system.history, at: sampledAt)
        if history != nextHistory {
            history = nextHistory
        }
    }

    private func cancelSystemMetricsRefresh() {
        metricsRequestGeneration &+= 1
        metricsTask?.cancel()
        metricsTask = nil
    }

    private func refreshNetworkQuality(force: Bool) {
        let request = config.system.networkQuality
        guard request.enabled,
              config.system.enabledGroups.contains(.network) else {
            cancelNetworkProbe()
            latestNetworkLatency = nil
            return
        }
        guard isPresentationActive else { return }

        guard !isProbingNetwork else { return }
        if !force,
           let lastNetworkProbe,
           Date().timeIntervalSince(lastNetworkProbe) < request.intervalSeconds {
            return
        }

        isProbingNetwork = true
        networkProbeGeneration &+= 1
        let generation = networkProbeGeneration
        networkProbeTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if generation == self.networkProbeGeneration {
                    self.isProbingNetwork = false
                    self.networkProbeTask = nil
                }
            }
            let latency = await networkProbeService.measureLatency(
                host: request.host,
                port: request.port,
                timeoutSeconds: request.timeoutSeconds
            )
            guard !Task.isCancelled,
                  generation == networkProbeGeneration,
                  config.system.networkQuality == request else { return }

            latestNetworkLatency = latency
            lastNetworkProbe = Date()
            if snapshot.network.latencyMilliseconds != latency {
                snapshot.network.latencyMilliseconds = latency
            }
        }
    }

    private func refreshStocks(force: Bool) {
        guard config.market.enabled else {
            cancelStockRefresh()
            stockStatus = .disabled
            if !quotes.isEmpty { quotes = [] }
            return
        }

        guard visiblePages.contains(.market) else {
            cancelStockRefresh()
            stockStatus = .hidden
            return
        }

        guard isPresentationActive else { return }

        if isFetchingStocks {
            return
        }

        if !force,
           let lastStockRefresh,
           Date().timeIntervalSince(lastStockRefresh) < stockRefreshInterval {
            return
        }

        isFetchingStocks = true
        stockStatus = quotes.isEmpty ? .loading : .refreshing

        let symbols = config.market.symbols
        stockRequestGeneration &+= 1
        let requestGeneration = stockRequestGeneration
        stockTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if requestGeneration == self.stockRequestGeneration {
                    self.isFetchingStocks = false
                    self.stockTask = nil
                }
            }
            let result = await stockService.fetch(symbols: symbols)
            guard !Task.isCancelled,
                  requestGeneration == stockRequestGeneration,
                  config.market.enabled,
                  visiblePages.contains(.market),
                  config.market.symbols == symbols else { return }

            lastStockRefresh = Date()

            switch result {
            case .success(let quotes):
                if self.quotes != quotes {
                    self.quotes = quotes
                }
                stockStatus = quotes.contains(where: \.isCached) || quotes.count < symbols.count ? .partial : .live
            case .failure(.usingCache(let quotes, _)):
                if self.quotes != quotes {
                    self.quotes = quotes
                }
                stockStatus = .cached
            case .failure(.network):
                stockStatus = .offline
            }
        }
    }

    private var stockRefreshInterval: TimeInterval {
        config.market.refreshIntervalSeconds
    }

    private func cancelStockRefresh() {
        stockRequestGeneration &+= 1
        stockTask?.cancel()
        stockService.cancelRequests()
        stockTask = nil
        isFetchingStocks = false
    }

    private func cancelNetworkProbe() {
        networkProbeGeneration &+= 1
        networkProbeTask?.cancel()
        networkProbeTask = nil
        isProbingNetwork = false
    }

    private func refreshWeather(force: Bool) {
        guard visiblePages.contains(.weather) else {
            cancelWeatherRefresh()
            weatherStatus = .hidden
            return
        }

        guard isPresentationActive else { return }
        guard weatherTask == nil else { return }

        if !force,
           let lastWeatherRefresh,
           Date().timeIntervalSince(lastWeatherRefresh) < config.weather.refreshIntervalSeconds {
            return
        }

        weatherStatus = weatherSnapshot.hasWeatherData ? .refreshing : .loading

        let requestConfig = config
        weatherRequestGeneration &+= 1
        let requestGeneration = weatherRequestGeneration
        weatherTask = Task { [weak self] in
            guard let self else { return }
            defer {
                // An obsolete request must not clear the replacement task.
                if requestGeneration == weatherRequestGeneration {
                    weatherTask = nil
                }
            }
            let result = await weatherService.fetch(config: requestConfig)
            guard !Task.isCancelled,
                  requestGeneration == weatherRequestGeneration,
                  config.weather == requestConfig.weather,
                  visiblePages.contains(.weather) else { return }

            lastWeatherRefresh = Date()

            switch result {
            case .success(let snapshot):
                weatherSnapshot = snapshot
                weatherStatus = snapshot.errorMessage == nil ? .live : .partial
            case .failure(.setupRequired(let message)):
                var snapshot = weatherSnapshot
                snapshot.errorMessage = message
                weatherSnapshot = snapshot
                weatherStatus = .setup
            case .failure(.usingCache(let snapshot, _)):
                weatherSnapshot = snapshot
                weatherStatus = .cached
            case .failure(.network(let message)):
                var snapshot = weatherSnapshot
                snapshot.errorMessage = message
                weatherSnapshot = snapshot
                weatherStatus = .offline
            }
        }
    }

    private func cancelWeatherRefresh() {
        weatherRequestGeneration &+= 1
        weatherTask?.cancel()
        weatherService.cancelRequests()
        weatherTask = nil
    }

    private func startCodexUsageIfNeeded() {
        guard config.agents.codex.enabled, visiblePages.contains(.agents) else {
            let disabled = CodexUsageSnapshot(
                account: nil,
                rateLimits: nil,
                sessions: [],
                status: .disabled,
                message: nil,
                updatedAt: nil
            )
            if codexUsage != disabled {
                codexUsage = disabled
            }
            return
        }

        guard isPresentationActive else { return }
        guard codexUsageService == nil else { return }

        codexRequestGeneration &+= 1
        let generation = codexRequestGeneration
        let request = config.agents.codex
        let service = makeCodexUsageService()
        codexUsageService = service
        let nextStatus: CodexUsageStatus = codexUsage.account == nil ? .loading : .cached
        if codexUsage.status != nextStatus {
            codexUsage.status = nextStatus
        }

        codexTask = Task { [weak self] in
            await service.run(config: request) { [weak self] snapshot in
                guard let self,
                      generation == self.codexRequestGeneration,
                      self.config.agents.codex == request,
                      self.visiblePages.contains(.agents) else { return }
                if self.codexUsage != snapshot {
                    self.codexUsage = snapshot
                }
            }
        }
    }

    private func stopCodexUsage() {
        codexTask?.cancel()
        codexTask = nil
        codexRequestGeneration &+= 1
        if let codexUsageService {
            Task { await codexUsageService.stop() }
        }
        codexUsageService = nil
    }

    private func restartCodexUsage() {
        stopCodexUsage()
        startCodexUsageIfNeeded()
    }

    private func showAdjacentPage(offset: Int, recordsActivity: Bool) {
        let pages = visiblePages
        guard !pages.isEmpty else {
            showPage(.clock, recordsActivity: recordsActivity)
            return
        }

        guard pages.count > 1 else {
            showPage(pages[0], recordsActivity: recordsActivity)
            return
        }

        let currentIndex = pages.firstIndex(of: page) ?? 0
        let nextIndex = (currentIndex + offset + pages.count) % pages.count
        showPage(pages[nextIndex], recordsActivity: recordsActivity)
    }

    private func updateAutoPageRotation(now: Date) {
        guard config.pages.rotation.enabled else {
            lastAutoPageRotationDate = now
            return
        }

        guard visiblePages.count > 1, !isResting else {
            lastAutoPageRotationDate = now
            return
        }

        let interval = max(5, config.pages.rotation.intervalSeconds)
        let latestHoldDate = max(lastAutoPageRotationDate, lastActivityDate)
        guard now.timeIntervalSince(latestHoldDate) >= interval else {
            return
        }

        lastAutoPageRotationDate = now
        showAdjacentPage(offset: 1, recordsActivity: false)
    }

    private func ensureCurrentPageIsVisible() {
        if !visiblePages.contains(page) {
            page = visiblePages.first ?? .clock
        }
    }

    private func normalizePageSettings() {
        config.pages.order = DashboardPage.normalizedOrder(config.pages.order)
        let enabledPagesInOrder = config.pages.order.filter { config.pages.enabled.contains($0) }
        config.pages.enabled = Set(enabledPagesInOrder.isEmpty ? [.clock] : enabledPagesInOrder)
    }

    private var previousVisiblePage: DashboardPage? {
        let pages = visiblePages
        guard let index = pages.firstIndex(of: page), index > 0 else { return nil }
        return pages[index - 1]
    }

    private var nextVisiblePage: DashboardPage? {
        let pages = visiblePages
        guard let index = pages.firstIndex(of: page), index < pages.count - 1 else { return nil }
        return pages[index + 1]
    }

    private func resetBurnInProtectionDates() {
        let currentTime = now()
        lastActivityDate = currentTime
        displayCycleStartDate = currentTime
        lastPixelShiftDate = .distantPast
        lastAutoPageRotationDate = currentTime
        restStartedAt = nil
        pixelShiftStep = 0
        setResting(false)
        setDimOpacity(0)
        setContentOffset(.zero)
    }

    private func reconcileBurnInProtectionAfterResume(at currentTime: Date) {
        guard let pausedAt = presentationPausedAt else { return }
        presentationPausedAt = nil
        let hiddenDuration = max(0, currentTime.timeIntervalSince(pausedAt))
        guard hiddenDuration > 0 else { return }

        let protection = config.protection
        if isResting {
            if let restStartedAt, currentTime.timeIntervalSince(restStartedAt) >= protection.rest.durationSeconds {
                finishRest(at: currentTime)
            }
            return
        }

        if hiddenDuration >= protection.rest.durationSeconds {
            displayCycleStartDate = currentTime
            lastActivityDate = currentTime
            lastAutoPageRotationDate = currentTime
            restStartedAt = nil
            setResting(false)
            setDimOpacity(0)
        } else {
            displayCycleStartDate = displayCycleStartDate.addingTimeInterval(hiddenDuration)
            lastActivityDate = lastActivityDate.addingTimeInterval(hiddenDuration)
            lastAutoPageRotationDate = lastAutoPageRotationDate.addingTimeInterval(hiddenDuration)
        }
    }

    private func updateBurnInProtection(now: Date) {
        let protection = config.protection
        guard protection.mode != .off else {
            setResting(false)
            restStartedAt = nil
            setDimOpacity(0)
            setContentOffset(.zero)
            return
        }

        if isResting {
            guard let restStartedAt else {
                finishRest(at: now)
                return
            }

            if now.timeIntervalSince(restStartedAt) >= protection.rest.durationSeconds {
                finishRest(at: now)
            } else {
                setDimOpacity(1)
                return
            }
        }

        if protection.mode == .strong,
           now.timeIntervalSince(displayCycleStartDate) >= protection.rest.afterSeconds {
            enterRest(at: now)
            return
        }

        updatePixelShiftIfNeeded(now: now, protection: protection)

        if now.timeIntervalSince(lastActivityDate) >= protection.dim.afterSeconds {
            setDimOpacity(targetDimOpacity(for: protection))
        } else {
            setDimOpacity(0)
        }
    }

    private func enterRest(at now: Date) {
        setResting(true)
        restStartedAt = now
        setDimOpacity(1)
        Self.logger.notice("Burn-in protection entered rest")
    }

    private func finishRest(at now: Date) {
        lastActivityDate = now
        displayCycleStartDate = now
        restStartedAt = nil
        setResting(false)
        setDimOpacity(0)
        lastPixelShiftDate = .distantPast
        Self.logger.notice("Burn-in protection exited rest")
    }

    private func updatePixelShiftIfNeeded(now: Date, protection: ProtectionConfig) {
        let radius = pixelShiftRadius(for: protection)
        guard radius > 0 else {
            setContentOffset(.zero)
            return
        }

        guard now.timeIntervalSince(lastPixelShiftDate) >= protection.pixelShift.intervalSeconds else {
            return
        }

        pixelShiftStep += 1
        lastPixelShiftDate = now
        setContentOffset(Self.pixelShiftOffset(step: pixelShiftStep, radius: radius))
    }

    private func setResting(_ value: Bool) {
        if isResting != value {
            isResting = value
        }
    }

    private func setDimOpacity(_ value: Double) {
        if dimOpacity != value {
            dimOpacity = value
        }
    }

    private func setContentOffset(_ value: CGSize) {
        if contentOffset != value {
            contentOffset = value
        }
    }

    private func pixelShiftRadius(for protection: ProtectionConfig) -> Double {
        switch protection.mode {
        case .off:
            return 0
        case .subtle:
            return min(protection.pixelShift.pixels, 6)
        case .strong:
            return protection.pixelShift.pixels
        }
    }

    private func targetDimOpacity(for protection: ProtectionConfig) -> Double {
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
