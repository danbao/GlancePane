import Foundation
func codexTestCases() -> [TestCase] {
    [
        TestCase("codex usage formats and fills daily history") {
            try testCodexUsageFormattingAndHistory()
        },
        TestCase("codex sessions parse incrementally without content") {
            try testCodexSessionCollectorIncrementalParsing()
        },
        TestCase("codex app server handles out of order responses") {
            try await testCodexAppServerOutOfOrderResponses()
        },
        TestCase("codex app server gives initialization a stable timeout") {
            try await testCodexAppServerInitializationTimeoutIsIndependent()
        },
        TestCase("codex app server maps unlimited and auth failure") {
            try await testCodexAppServerUnlimitedAndAuthFailure()
        },
        TestCase("codex usage service caches and stops") {
            try await testCodexUsageServiceCachesAndStops()
        },
        TestCase("hiding agents page stops Codex service") {
            try await testHidingAgentsPageStopsCodexService()
        },
        TestCase("codex app server reports timeout and exit") {
            try await testCodexAppServerTimeoutAndExit()
        },
        TestCase("codex app server closes readers safely") {
            try await testCodexAppServerReaderShutdown()
        },
        TestCase("codex daily usage aggregates duplicate date buckets without crashing") {
            try testCodexDailyUsageDuplicateBuckets()
        },
        TestCase("issue 33: canceled Codex refresh cannot overwrite newer cache") {
            try await testCanceledCodexRefreshCannotOverwriteNewerCache()
        },
        TestCase("issue 33: Codex todayTokens agrees with chart on duplicate date buckets") {
            try testCodexTodayTokensMatchesChartOnDuplicateBuckets()
        },
        TestCase("issue 33: Codex streaming framer is O(N) and session collector bounds reads") {
            try testCodexStreamingFramerAndSessionCollectorBounds()
        },
        TestCase("issue 33 follow-up: canceled Codex startup cannot block newer run from persisting cache") {
            try await testCanceledCodexStartupCannotBlockNewerCacheWrite()
        }
    ]
}

private func testCodexUsageFormattingAndHistory() throws {
    try expectEqual(Int64(842).formattedTokenCount(), "842")
    try expectEqual(Int64(84_200).formattedTokenCount(), "84.2K")
    try expectEqual(Int64(91_600_000).formattedTokenCount(), "91.6M")
    try expectEqual(Int64(25_300_000_000).formattedTokenCount(), "25.3B")
    try expectEqual(codexUsageSeverity(for: 0.69), .normal)
    try expectEqual(codexUsageSeverity(for: 0.70), .warning)
    try expectEqual(codexUsageSeverity(for: 0.85), .critical)

    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let now = calendar.date(from: DateComponents(year: 2026, month: 7, day: 13, hour: 10))!
    let account = CodexAccountUsage(
        lifetimeTokens: 1_000,
        peakDailyTokens: 500,
        longestRunningTurnSeconds: 60,
        currentStreakDays: 2,
        longestStreakDays: 3,
        dailyUsage: [
            CodexDailyUsage(date: "2026-07-11", tokens: 100),
            CodexDailyUsage(date: "2026-07-13", tokens: 300)
        ]
    )
    let recent = account.recentDailyUsage(days: 14, now: now, calendar: calendar)
    try expectEqual(recent.count, 14)
    try expectEqual(recent.first?.date, "2026-06-30")
    try expectEqual(recent.last?.date, "2026-07-13")
    try expectEqual(recent.first(where: { $0.date == "2026-07-12" })?.tokens, 0)
    try expectEqual(account.todayTokens(now: now, calendar: calendar), 300)
}

private func testCodexSessionCollectorIncrementalParsing() throws {
    let home = try makeTestDirectory("codex-session-home")
    let directory = home.appendingPathComponent("sessions/2026/07/13", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let logURL = directory.appendingPathComponent("rollout-test.jsonl")
    let now = Date()
    let firstTimestamp = iso8601Timestamp(now)
    let ignoredTimestamp = iso8601Timestamp(now.addingTimeInterval(3_600))
    let initial = """
    {"timestamp":"\(firstTimestamp)","type":"session_meta","payload":{"id":"session-1","cwd":"/tmp/SecretProject","source":"vscode"}}
    {"timestamp":"\(firstTimestamp)","type":"turn_context","payload":{"model":"gpt-5.6","cwd":"/tmp/SecretProject"}}
    {"timestamp":"\(firstTimestamp)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":900000},"last_token_usage":{"input_tokens":50000,"cached_input_tokens":40000,"output_tokens":1000,"reasoning_output_tokens":300,"total_tokens":51000},"model_context_window":200000}}}
    {"timestamp":"\(ignoredTimestamp)","type":"response_item","payload":{"text":"private prompt content token_count"}}

    """
    try writeString(initial, to: logURL)

    let collector = CodexSessionCollector(
        codexHomeURL: home,
        discoveryIntervalSeconds: 0,
        initialTailByteLimit: 16_384
    )
    var sessions = collector.collect(limit: 3, showProjectNames: true, now: now.addingTimeInterval(1))
    try expectEqual(sessions.count, 1)
    try expectEqual(sessions[0].id, "session-1")
    try expectEqual(sessions[0].projectName, "SecretProject")
    try expectEqual(sessions[0].model, "gpt-5.6")
    try expectEqual(sessions[0].contextTokens, 51_000)
    try expectEqual(sessions[0].contextWindow, 200_000)
    try expectEqual(sessions[0].contextPercent, 26)
    try expectEqual(sessions[0].sessionTotalTokens, 900_000)
    try expectEqual(sessions[0].isActive, true)
    try expect(abs(sessions[0].updatedAt.timeIntervalSince(now)) < 1, "ignored response content must not advance session activity")

    let secondTimestamp = iso8601Timestamp(now.addingTimeInterval(20))
    let update = """
    {"timestamp":"\(secondTimestamp)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":950000},"last_token_usage":{"input_tokens":100000,"cached_input_tokens":80000,"output_tokens":2000,"reasoning_output_tokens":500,"total_tokens":102000},"model_context_window":200000}}}
    """
    try appendString(update, to: logURL)
    sessions = collector.collect(limit: 3, showProjectNames: true, now: now.addingTimeInterval(21))
    try expectEqual(sessions[0].contextTokens, 51_000)

    try appendString("\n", to: logURL)
    sessions = collector.collect(limit: 3, showProjectNames: false, now: now.addingTimeInterval(22))
    try expectEqual(sessions[0].contextTokens, 102_000)
    try expectEqual(sessions[0].contextPercent, 51)
    try expectEqual(sessions[0].projectName, "SESSION 1")

    let secondLogURL = directory.appendingPathComponent("rollout-second.jsonl")
    let secondSessionTimestamp = iso8601Timestamp(now.addingTimeInterval(-60))
    try writeString(
        """
        {"timestamp":"\(secondSessionTimestamp)","type":"session_meta","payload":{"id":"session-2","cwd":"/tmp/SecondProject"}}
        {"timestamp":"\(secondSessionTimestamp)","type":"turn_context","payload":{"model":"gpt-5.5-codex","cwd":"/tmp/SecondProject"}}
        {"timestamp":"\(secondSessionTimestamp)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":300000},"last_token_usage":{"input_tokens":20000,"cached_input_tokens":10000,"output_tokens":1000,"reasoning_output_tokens":100,"total_tokens":21000},"model_context_window":200000}}}

        """,
        to: secondLogURL
    )
    let staleLogURL = directory.appendingPathComponent("rollout-stale.jsonl")
    let staleTimestamp = iso8601Timestamp(now.addingTimeInterval(-90_000))
    try writeString(
        """
        {"timestamp":"\(staleTimestamp)","type":"session_meta","payload":{"id":"session-stale","cwd":"/tmp/StaleProject"}}
        {"timestamp":"\(staleTimestamp)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":1000},"last_token_usage":{"total_tokens":1000},"model_context_window":200000}}}

        """,
        to: staleLogURL
    )

    sessions = collector.collect(limit: 3, showProjectNames: true, now: now.addingTimeInterval(23))
    try expectEqual(sessions.map(\.id), ["session-1", "session-2"])
    try expect(!sessions.contains(where: { $0.id == "session-stale" }), "sessions older than 24 hours must be hidden")

    let rotatedTimestamp = iso8601Timestamp(now.addingTimeInterval(30))
    try writeString(
        """
        {"timestamp":"\(rotatedTimestamp)","type":"session_meta","payload":{"id":"session-rotated","cwd":"/tmp/Rotated"}}
        {"timestamp":"\(rotatedTimestamp)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":4000},"last_token_usage":{"total_tokens":2000},"model_context_window":100000}}}

        """,
        to: logURL
    )
    sessions = collector.collect(limit: 3, showProjectNames: true, now: now.addingTimeInterval(31))
    try expectEqual(sessions.first?.id, "session-rotated")
    try expectEqual(sessions.first?.contextPercent, 2)
}

private func testCodexAppServerOutOfOrderResponses() async throws {
    let script = try makeExecutableScript(
        "codex-app-server-out-of-order",
        body: """
        while IFS= read -r line; do
          id=$(printf '%s' "$line" | sed -E 's/.*"id"[[:space:]]*:[[:space:]]*([0-9]+).*/\\1/')
          method=$(printf '%s' "$line" | sed -E 's/.*"method"[[:space:]]*:[[:space:]]*"([^"]+)".*/\\1/')
          case "$method" in
            initialize)
              printf '{"id":%s,"result":{"userAgent":"mock","codexHome":"/tmp","platformFamily":"unix","platformOs":"macos"}}\\n' "$id"
              ;;
            account/usage/read)
              (sleep 0.15; printf '{"id":%s,"result":{"summary":{"lifetimeTokens":1234,"peakDailyTokens":500,"longestRunningTurnSec":60,"currentStreakDays":2,"longestStreakDays":4},"dailyUsageBuckets":[{"startDate":"2026-07-13","tokens":300}]}}\\n' "$id") &
              ;;
            account/rateLimits/read)
              printf '{"id":%s,"result":{"rateLimits":{"primary":{"usedPercent":25,"windowDurationMins":300,"resetsAt":1783900000},"secondary":{"usedPercent":40,"windowDurationMins":10080,"resetsAt":1784000000},"credits":{"hasCredits":true,"unlimited":false,"balance":"10"},"planType":"plus"}}}\\n' "$id"
              ;;
          esac
        done
        wait
        """
    )
    let client = CodexAppServerClient(executableURL: script, requestTimeoutSeconds: 2)
    try await client.start()
    async let accountRequest = client.fetchUsage()
    async let limitsRequest = client.fetchRateLimits()
    let (account, limits) = try await (accountRequest, limitsRequest)
    await client.stop()

    try expectEqual(account.lifetimeTokens, 1_234)
    try expectEqual(account.dailyUsage.first?.tokens, 300)
    try expectEqual(limits.planType, "plus")
    try expectEqual(limits.primary?.usedPercent, 25)
    try expectEqual(limits.secondary?.durationMinutes, 10_080)
}

private func testCodexAppServerInitializationTimeoutIsIndependent() async throws {
    let script = try makeExecutableScript(
        "codex-app-server-slow-initialize",
        body: """
        while IFS= read -r line; do
          id=$(printf '%s' "$line" | sed -E 's/.*"id"[[:space:]]*:[[:space:]]*([0-9]+).*/\\1/')
          method=$(printf '%s' "$line" | sed -E 's/.*"method"[[:space:]]*:[[:space:]]*"([^"]+)".*/\\1/')
          case "$method" in
            initialize)
              sleep 0.25
              printf '{"id":%s,"result":{"userAgent":"mock","codexHome":"/tmp","platformFamily":"unix","platformOs":"macos"}}\n' "$id"
              ;;
            account/usage/read)
              printf '{"id":%s,"result":{"summary":{"lifetimeTokens":1,"peakDailyTokens":1,"longestRunningTurnSec":1,"currentStreakDays":1,"longestStreakDays":1},"dailyUsageBuckets":[]}}\n' "$id"
              ;;
          esac
        done
        """
    )
    let client = CodexAppServerClient(
        executableURL: script,
        requestTimeoutSeconds: 0.1,
        initializationTimeoutSeconds: 5
    )

    try await client.start()
    let usage = try await client.fetchUsage()
    try expectEqual(usage.lifetimeTokens, 1)
    await client.stop()
}

private func testCodexAppServerUnlimitedAndAuthFailure() async throws {
    let script = try makeExecutableScript(
        "codex-app-server-auth",
        body: """
        while IFS= read -r line; do
          id=$(printf '%s' "$line" | sed -E 's/.*"id"[[:space:]]*:[[:space:]]*([0-9]+).*/\\1/')
          method=$(printf '%s' "$line" | sed -E 's/.*"method"[[:space:]]*:[[:space:]]*"([^"]+)".*/\\1/')
          case "$method" in
            initialize)
              printf '{"id":%s,"result":{"userAgent":"mock","codexHome":"/tmp","platformFamily":"unix","platformOs":"macos"}}\\n' "$id"
              ;;
            account/rateLimits/read)
              printf '{"id":%s,"result":{"rateLimits":{"credits":{"hasCredits":true,"unlimited":true,"balance":null},"planType":"pro"}}}\\n' "$id"
              ;;
            account/usage/read)
              printf '{"id":%s,"error":{"code":-32000,"message":"Not logged in"}}\\n' "$id"
              ;;
          esac
        done
        """
    )
    let client = CodexAppServerClient(executableURL: script, requestTimeoutSeconds: 2)
    try await client.start()
    let limits = try await client.fetchRateLimits()
    try expectEqual(limits.isUnlimited, true)
    try expectEqual(limits.planType, "pro")

    do {
        _ = try await client.fetchUsage()
        try expect(false, "authentication failure should be surfaced")
    } catch let error as CodexAppServerError {
        try expectEqual(error.errorDescription, "Not logged in")
    }
    await client.stop()
}

@MainActor
private func testCodexUsageServiceCachesAndStops() async throws {
    let directory = try makeTestDirectory("codex-usage-service")
    let cacheURL = directory.appendingPathComponent("codex-usage-cache.json")
    let client = MockCodexAccountClient(
        account: makeCodexAccountUsage(endingAt: Date()),
        rateLimits: CodexRateLimits(
            planType: "pro",
            isUnlimited: true,
            hasCredits: true,
            creditBalance: nil,
            primary: nil,
            secondary: nil
        )
    )
    let service = CodexUsageService(
        cacheURL: cacheURL,
        makeClient: { _ in client },
        resolveExecutable: { _, _ in URL(fileURLWithPath: "/tmp/mock-codex") }
    )
    var config = CodexAgentConfig.default
    config.codexHomePath = directory.path
    let runConfig = config
    var updates: [CodexUsageSnapshot] = []
    let runTask = Task {
        await service.run(config: runConfig) { snapshot in
            updates.append(snapshot)
        }
    }

    for _ in 0..<50 where !updates.contains(where: { $0.status == .live }) {
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    try expect(updates.contains(where: { $0.status == .live }), "service should publish live account usage")
    await service.stop()
    runTask.cancel()
    await runTask.value

    let counts = await client.callCounts()
    try expectEqual(counts.starts, 1)
    try expectEqual(counts.usage, 1)
    try expectEqual(counts.rateLimits, 1)
    try expect(counts.stops >= 1, "stopping the service must stop its app-server client")

    let cachedObject = try jsonObject(at: cacheURL)
    try expectEqual(cachedObject.keys.sorted(), ["account", "rateLimits", "updatedAt"])
    try expect(cachedObject["sessions"] == nil, "session metadata must never be cached")

    let fallbackService = CodexUsageService(
        cacheURL: cacheURL,
        resolveExecutable: { _, _ in nil }
    )
    var fallbackSnapshot: CodexUsageSnapshot?
    let fallbackTask = Task {
        await fallbackService.run(config: config) { snapshot in
            fallbackSnapshot = snapshot
        }
    }
    for _ in 0..<50 where fallbackSnapshot == nil {
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    try expectEqual(fallbackSnapshot?.status, .cached)
    try expectEqual(fallbackSnapshot?.message, "Codex CLI not found")
    try expectEqual(fallbackSnapshot?.sessions, [])
    await fallbackService.stop()
    fallbackTask.cancel()
    await fallbackTask.value

    var disabledConfig = config
    disabledConfig.enabled = false
    var disabledSnapshot: CodexUsageSnapshot?
    await fallbackService.run(config: disabledConfig) { snapshot in
        disabledSnapshot = snapshot
    }
    try expectEqual(disabledSnapshot?.status, .disabled)

    let slowClient = MockCodexAccountClient(
        account: makeCodexAccountUsage(endingAt: Date()),
        rateLimits: CodexRateLimits(planType: nil, isUnlimited: false, hasCredits: false, creditBalance: nil, primary: nil, secondary: nil),
        startDelayNanoseconds: 5_000_000_000
    )
    let slowService = CodexUsageService(
        cacheURL: directory.appendingPathComponent("slow-cache.json"),
        makeClient: { _ in slowClient },
        resolveExecutable: { _, _ in URL(fileURLWithPath: "/tmp/mock-codex") }
    )
    let slowTask = Task {
        await slowService.run(config: runConfig) { _ in }
    }
    for _ in 0..<50 {
        let counts = await slowClient.callCounts()
        if counts.starts > 0 { break }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    await slowService.stop()
    slowTask.cancel()
    await slowTask.value
    let slowCounts = await slowClient.callCounts()
    try expect(slowCounts.stops >= 1, "stopping during handshake must terminate the client")
}

@MainActor
private func testHidingAgentsPageStopsCodexService() async throws {
    let directory = try makeTestDirectory("codex-dashboard-stop")
    let store = ConfigStore(configDirectoryURL: directory)
    let client = MockCodexAccountClient(
        account: makeCodexAccountUsage(endingAt: Date()),
        rateLimits: CodexRateLimits(planType: nil, isUnlimited: false, hasCredits: false, creditBalance: nil, primary: nil, secondary: nil),
        startDelayNanoseconds: 5_000_000_000
    )
    let service = CodexUsageService(
        cacheURL: store.codexUsageCacheURL,
        makeClient: { _ in client },
        resolveExecutable: { _, _ in URL(fileURLWithPath: "/tmp/mock-codex") }
    )
    var config = AppConfig.default
    config.pages.enabled = [.clock, .agents]
    config.market.enabled = false
    config.agents.codex.codexHomePath = directory.path
    let model = DashboardModel(
        config: config,
        configStore: store,
        displayManager: DisplayManager(),
        codexUsageServiceFactory: { service }
    )
    model.start()

    for _ in 0..<50 {
        let counts = await client.callCounts()
        if counts.starts > 0 { break }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    model.setPage(.agents, enabled: false)
    for _ in 0..<50 {
        let counts = await client.callCounts()
        if counts.stops > 0 { break }
        try await Task.sleep(nanoseconds: 10_000_000)
    }

    let counts = await client.callCounts()
    try expect(counts.stops >= 1, "hiding Agents must stop the active Codex client")
    try expectEqual(model.codexUsage.status, .disabled)
    model.stop()
}

private func testCodexAppServerTimeoutAndExit() async throws {
    let timeoutScript = try makeExecutableScript(
        "codex-app-server-timeout",
        body: """
        while IFS= read -r line; do
          id=$(printf '%s' "$line" | sed -E 's/.*"id"[[:space:]]*:[[:space:]]*([0-9]+).*/\\1/')
          method=$(printf '%s' "$line" | sed -E 's/.*"method"[[:space:]]*:[[:space:]]*"([^"]+)".*/\\1/')
          case "$method" in
            initialize)
              printf '{"id":%s,"result":{"userAgent":"mock","codexHome":"/tmp","platformFamily":"unix","platformOs":"macos"}}\\n' "$id"
              ;;
          esac
        done
        """
    )
    let timeoutClient = CodexAppServerClient(executableURL: timeoutScript, requestTimeoutSeconds: 2)
    try await timeoutClient.start()
    do {
        _ = try await timeoutClient.fetchUsage()
        try expect(false, "ignored request should time out")
    } catch let error as CodexAppServerError {
        try expectEqual(error.errorDescription, CodexAppServerError.timedOut("account/usage/read").errorDescription)
    }
    await timeoutClient.stop()

    let exitScript = try makeExecutableScript(
        "codex-app-server-exit",
        body: """
        while IFS= read -r line; do
          id=$(printf '%s' "$line" | sed -E 's/.*"id"[[:space:]]*:[[:space:]]*([0-9]+).*/\\1/')
          method=$(printf '%s' "$line" | sed -E 's/.*"method"[[:space:]]*:[[:space:]]*"([^"]+)".*/\\1/')
          case "$method" in
            initialize)
              printf '{"id":%s,"result":{"userAgent":"mock","codexHome":"/tmp","platformFamily":"unix","platformOs":"macos"}}\\n' "$id"
              ;;
            account/usage/read) exit 7 ;;
          esac
        done
        """
    )
    let exitClient = CodexAppServerClient(executableURL: exitScript, requestTimeoutSeconds: 1)
    try await exitClient.start()
    do {
        _ = try await exitClient.fetchUsage()
        try expect(false, "exited process should fail pending request")
    } catch {
        try expect(error.localizedDescription.contains("status 7"), "process exit status should be reported")
    }
    await exitClient.stop()
}

private func testCodexAppServerReaderShutdown() async throws {
    let script = try makeExecutableScript(
        "mock-codex-reader-shutdown",
        body: """
        while IFS= read -r line; do
          id=$(printf '%s' "$line" | sed -E 's/.*"id"[[:space:]]*:[[:space:]]*([0-9]+).*/\\1/')
          method=$(printf '%s' "$line" | sed -E 's/.*"method"[[:space:]]*:[[:space:]]*"([^"]+)".*/\\1/')
          if [ "$method" = "initialize" ]; then
            printf '{"id":%s,"result":{"userAgent":"mock","codexHome":"/tmp","platformFamily":"unix","platformOs":"macos"}}\\n' "$id"
          fi
        done
        """
    )

    for _ in 0..<8 {
        let client = CodexAppServerClient(executableURL: script, requestTimeoutSeconds: 3)
        try await client.start()
        await client.stop()
    }
}

private func testCodexDailyUsageDuplicateBuckets() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let now = calendar.date(from: DateComponents(year: 2026, month: 7, day: 13, hour: 10))!
    let account = CodexAccountUsage(
        lifetimeTokens: 1_000,
        peakDailyTokens: 500,
        longestRunningTurnSeconds: 60,
        currentStreakDays: 2,
        longestStreakDays: 3,
        dailyUsage: [
            CodexDailyUsage(date: "2026-07-13", tokens: 200),
            CodexDailyUsage(date: "2026-07-13", tokens: 150)
        ]
    )
    let recent = account.recentDailyUsage(days: 3, now: now, calendar: calendar)
    try expectEqual(recent.last?.tokens, 350)
}

private func testCanceledCodexRefreshCannotOverwriteNewerCache() async throws {
    let dir = try makeTestDirectory("codex-cache-race")
    let cacheURL = dir.appendingPathComponent("codex-usage-cache.json")
    let fakeCLI = dir.appendingPathComponent("codex")
    try Data("#!/bin/sh\n".utf8).write(to: fakeCLI)

    let staleLimitsGate = TestAsyncGate()
    let staleLimitsStarted = TestAsyncFlag()
    let staleClient = MockCodexAccountClient(
        usage: CodexAccountUsage(
            lifetimeTokens: 111,
            peakDailyTokens: 111,
            longestRunningTurnSeconds: 10,
            currentStreakDays: 1,
            longestStreakDays: 1,
            dailyUsage: []
        ),
        limitsHandler: {
            await staleLimitsStarted.mark()
            await staleLimitsGate.wait()
            throw CodexAppServerError.notRunning
        }
    )

    let freshClient = MockCodexAccountClient(
        usage: CodexAccountUsage(
            lifetimeTokens: 999,
            peakDailyTokens: 999,
            longestRunningTurnSeconds: 20,
            currentStreakDays: 5,
            longestStreakDays: 5,
            dailyUsage: []
        ),
        limitsHandler: {
            CodexRateLimits(
                planType: "pro",
                isUnlimited: false,
                hasCredits: true,
                creditBalance: nil,
                primary: nil,
                secondary: nil
            )
        }
    )

    let staleService = CodexUsageService(
        cacheURL: cacheURL,
        makeClient: { _ in staleClient },
        resolveExecutable: { _, _ in fakeCLI }
    )
    let freshService = CodexUsageService(
        cacheURL: cacheURL,
        makeClient: { _ in freshClient },
        resolveExecutable: { _, _ in fakeCLI }
    )

    var config = CodexAgentConfig.default
    config.enabled = true
    config.codexHomePath = dir.path

    let staleTask = Task {
        await staleService.run(config: config) { _ in }
    }
    try await eventually { await staleLimitsStarted.value }

    // Hide/lock cancels and stops the stale Codex service.
    staleTask.cancel()
    await staleService.stop()

    // Resume starts a new service instance that writes fresh data to the same cacheURL.
    let freshUpdated = TestAsyncFlag()
    let freshTask = Task {
        await freshService.run(config: config) { snapshot in
            if snapshot.account?.lifetimeTokens == 999 {
                Task { await freshUpdated.mark() }
            }
        }
    }
    try await eventually { await freshUpdated.value }
    freshTask.cancel()
    await freshService.stop()
    await freshTask.value

    // Now let the canceled stale request finish its suspended rate-limit call.
    await staleLimitsGate.open()
    await staleTask.value

    let cachedData = try Data(contentsOf: cacheURL)
    let json = try JSONSerialization.jsonObject(with: cachedData) as? [String: Any]
    let account = json?["account"] as? [String: Any]
    let rateLimits = json?["rateLimits"] as? [String: Any]
    try expectEqual((account?["lifetimeTokens"] as? NSNumber)?.int64Value, 999)
    try expectEqual(rateLimits?["planType"] as? String, "pro")
}

private func testCodexTodayTokensMatchesChartOnDuplicateBuckets() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 12))!
    let todayKey = CodexDailyUsage.dateKey(for: now, calendar: calendar)

    let account = CodexAccountUsage(
        lifetimeTokens: 1_000,
        peakDailyTokens: 500,
        longestRunningTurnSeconds: 60,
        currentStreakDays: 2,
        longestStreakDays: 3,
        dailyUsage: [
            CodexDailyUsage(date: todayKey, tokens: 200),
            CodexDailyUsage(date: todayKey, tokens: 150)
        ]
    )

    let todayTotal = account.todayTokens(now: now, calendar: calendar)
    let chartToday = account.recentDailyUsage(days: 3, now: now, calendar: calendar).last?.tokens
    try expectEqual(todayTotal, 350)
    try expectEqual(chartToday, 350)
}

private func testCodexStreamingFramerAndSessionCollectorBounds() throws {
    // Part A: CodexLineFramer scans a 512 KiB chunked line in strictly O(N) (no rescanning).
    var framer = CodexLineFramer(maxBufferBytes: 1_024 * 1_024)
    let chunkSize = 4_096
    let chunkCount = 128 // 512 KiB
    let chunk = Data(repeating: 0x61, count: chunkSize)
    for _ in 0..<chunkCount {
        let emitted = try framer.append(chunk)
        try expect(emitted.isEmpty, "unfinished line chunks should not emit lines early")
    }
    let finalLines = try framer.append(Data([0x0A]))
    try expectEqual(finalLines.count, 1)
    try expectEqual(finalLines[0].count, chunkSize * chunkCount)
    try expectEqual(framer.totalBytesScanned, chunkSize * chunkCount + 1)

    var smallFramer = CodexLineFramer(maxBufferBytes: 128)
    var threwOverflow = false
    do {
        _ = try smallFramer.append(Data(repeating: 0x62, count: 129))
    } catch {
        threwOverflow = true
    }
    try expect(threwOverflow, "framer must reject lines exceeding maxBufferBytes")

    // Part B: CodexSessionCollector streams with explicit per-read and per-line bounds.
    let dir = try makeTestDirectory("codex-session-bounds")
    let sessionsDir = dir.appendingPathComponent("sessions/2026/11/30", isDirectory: true)
    try FileManager.default.createDirectory(at: sessionsDir, withIntermediateDirectories: true)
    let sessionFile = sessionsDir.appendingPathComponent("rollout-large.jsonl")

    let now = Date()
    let timestamp = ISO8601DateFormatter().string(from: now)
    let metaLine = "{\"timestamp\":\"\(timestamp)\",\"type\":\"session_meta\",\"payload\":{\"id\":\"sess-large\",\"cwd\":\"/tmp/demo\"}}\n"
    let oversizedLine = "{\"timestamp\":\"\(timestamp)\",\"type\":\"response_item\",\"payload\":\"" + String(repeating: "x", count: 1_500_000) + "\"}\n"
    let tokenLine1 = "{\"timestamp\":\"\(timestamp)\",\"type\":\"event_msg\",\"payload\":{\"type\":\"token_count\",\"info\":{\"model_context_window\":200000,\"last_token_usage\":{\"total_tokens\":4000,\"input_tokens\":3000,\"cached_input_tokens\":1000,\"output_tokens\":1000,\"reasoning_output_tokens\":200},\"total_token_usage\":{\"total_tokens\":12000}}}}\n"

    var initialData = Data(metaLine.utf8)
    initialData.append(Data(oversizedLine.utf8))
    initialData.append(Data(tokenLine1.utf8))
    try initialData.write(to: sessionFile)

    let readChunkLimit = 16_384
    let lineBufferLimit = 65_536
    let collector = CodexSessionCollector(
        codexHomeURL: dir,
        discoveryIntervalSeconds: 0,
        initialTailByteLimit: 4_000_000,
        readChunkByteLimit: readChunkLimit,
        maxBufferedLineBytes: lineBufferLimit
    )

    let firstSessions = collector.collect(limit: 3, showProjectNames: true, now: now)
    try expectEqual(firstSessions.count, 1)
    try expectEqual(firstSessions[0].id, "sess-large")
    try expectEqual(firstSessions[0].sessionTotalTokens, 12_000)
    try expect(collector.maxObservedReadBytes <= readChunkLimit, "per-read allocation \(collector.maxObservedReadBytes) exceeded \(readChunkLimit)")
    try expect(collector.maxObservedBufferBytes <= lineBufferLimit + 1, "line buffer \(collector.maxObservedBufferBytes) exceeded \(lineBufferLimit + 1)")

    // Append another large oversized line + updated token_count to test incremental update() streaming bound.
    let tokenLine2 = "{\"timestamp\":\"\(timestamp)\",\"type\":\"event_msg\",\"payload\":{\"type\":\"token_count\",\"info\":{\"model_context_window\":200000,\"last_token_usage\":{\"total_tokens\":6000,\"input_tokens\":4500,\"cached_input_tokens\":1500,\"output_tokens\":1500,\"reasoning_output_tokens\":300},\"total_token_usage\":{\"total_tokens\":25000}}}}\n"
    let handle = try FileHandle(forWritingTo: sessionFile)
    defer { try? handle.close() }
    _ = try handle.seekToEnd()
    try handle.write(contentsOf: Data(oversizedLine.utf8))
    try handle.write(contentsOf: Data(tokenLine2.utf8))

    let secondSessions = collector.collect(limit: 3, showProjectNames: true, now: now)
    try expectEqual(secondSessions.count, 1)
    try expectEqual(secondSessions[0].sessionTotalTokens, 25_000)
    try expect(collector.maxObservedReadBytes <= readChunkLimit, "incremental read allocation exceeded \(readChunkLimit)")
    try expect(collector.maxObservedBufferBytes <= lineBufferLimit + 1, "incremental line buffer exceeded \(lineBufferLimit + 1)")
}

private func testCanceledCodexStartupCannotBlockNewerCacheWrite() async throws {
    func verifySchedule(label: String, releaseOldBeforeNewCompletes: Bool) async throws {
        let dir = try makeTestDirectory("followup-codex-startup-\(label)")
        let cacheURL = dir.appendingPathComponent("codex-usage-cache.json")
        let fakeCLI = dir.appendingPathComponent("codex")
        try Data("#!/bin/sh\n".utf8).write(to: fakeCLI)

        let oldLoadStarted = TestAsyncFlag()
        let oldLoadGate = TestAsyncGate()
        let newLimitsStarted = TestAsyncFlag()
        let newLimitsGate = TestAsyncGate()

        let oldClient = MockCodexAccountClient(
            usage: CodexAccountUsage(
                lifetimeTokens: 50,
                peakDailyTokens: 50,
                longestRunningTurnSeconds: 5,
                currentStreakDays: 1,
                longestStreakDays: 1,
                dailyUsage: []
            ),
            limitsHandler: {
                CodexRateLimits(
                    planType: "old-plan",
                    isUnlimited: false,
                    hasCredits: false,
                    creditBalance: nil,
                    primary: nil,
                    secondary: nil
                )
            }
        )

        let newClient = MockCodexAccountClient(
            usage: CodexAccountUsage(
                lifetimeTokens: 200,
                peakDailyTokens: 200,
                longestRunningTurnSeconds: 15,
                currentStreakDays: 3,
                longestStreakDays: 3,
                dailyUsage: []
            ),
            limitsHandler: {
                await newLimitsStarted.mark()
                await newLimitsGate.wait()
                return CodexRateLimits(
                    planType: "pro",
                    isUnlimited: false,
                    hasCredits: true,
                    creditBalance: nil,
                    primary: nil,
                    secondary: nil
                )
            }
        )

        let oldService = CodexUsageService(
            cacheURL: cacheURL,
            makeClient: { _ in oldClient },
            resolveExecutable: { _, _ in fakeCLI },
            loadCacheData: { url in
                await oldLoadStarted.mark()
                await oldLoadGate.wait()
                return try? Data(contentsOf: url)
            }
        )
        let newService = CodexUsageService(
            cacheURL: cacheURL,
            makeClient: { _ in newClient },
            resolveExecutable: { _, _ in fakeCLI }
        )

        var config = CodexAgentConfig.default
        config.enabled = true
        config.codexHomePath = dir.path
        let runConfig = config

        // 1. Start old run and hold it right after it begins loading its local cache.
        let oldTask = Task {
            await oldService.run(config: runConfig) { _ in }
        }
        try await eventually { await oldLoadStarted.value }

        // 2. Cancel the old run and start a new one, holding the new run's final response.
        oldTask.cancel()

        let newUpdates = TestSnapshotBox<CodexUsageSnapshot>()
        let newTask = Task {
            await newService.run(config: runConfig) { snapshot in
                Task { await newUpdates.store(snapshot) }
            }
        }
        try await eventually { await newLimitsStarted.value }

        if releaseOldBeforeNewCompletes {
            // 3. Stop/release the canceled old run BEFORE the new run completes.
            await oldService.stop()
            await oldLoadGate.open()
            await oldTask.value

            // 4. Complete the new run.
            await newLimitsGate.open()
        } else {
            // Control schedule: complete the new run before releasing the canceled old run.
            await newLimitsGate.open()
            try await eventually {
                let latest = await newUpdates.latest
                return latest?.status == .live && latest?.account?.lifetimeTokens == 200
            }
            await oldService.stop()
            await oldLoadGate.open()
            await oldTask.value
        }

        try await eventually {
            let latest = await newUpdates.latest
            return latest?.status == .live
                && latest?.account?.lifetimeTokens == 200
                && latest?.rateLimits?.planType == "pro"
        }

        newTask.cancel()
        await newService.stop()
        await newTask.value

        try expect(
            FileManager.default.fileExists(atPath: cacheURL.path),
            "cache file must be persisted for schedule \(label)"
        )
        let cachedData = try Data(contentsOf: cacheURL)
        let json = try JSONSerialization.jsonObject(with: cachedData) as? [String: Any]
        let account = json?["account"] as? [String: Any]
        let rateLimits = json?["rateLimits"] as? [String: Any]
        try expectEqual((account?["lifetimeTokens"] as? NSNumber)?.int64Value, 200)
        try expectEqual(rateLimits?["planType"] as? String, "pro")

        // Verify a later run with network/app-server unavailable reads the persisted cache.
        let offlineClient = MockCodexAccountClient(
            usage: CodexAccountUsage(
                lifetimeTokens: 0,
                peakDailyTokens: 0,
                longestRunningTurnSeconds: 0,
                currentStreakDays: 0,
                longestStreakDays: 0,
                dailyUsage: []
            ),
            startHandler: { throw CodexAppServerError.notRunning },
            limitsHandler: { throw CodexAppServerError.notRunning }
        )
        let offlineService = CodexUsageService(
            cacheURL: cacheURL,
            makeClient: { _ in offlineClient },
            resolveExecutable: { _, _ in fakeCLI }
        )
        let offlineUpdates = TestSnapshotBox<CodexUsageSnapshot>()
        let offlineTask = Task {
            await offlineService.run(config: runConfig) { snapshot in
                Task { await offlineUpdates.store(snapshot) }
            }
        }
        try await eventually {
            let latest = await offlineUpdates.latest
            return latest?.status == .cached
                && latest?.account?.lifetimeTokens == 200
                && latest?.rateLimits?.planType == "pro"
        }
        offlineTask.cancel()
        await offlineService.stop()
        await offlineTask.value
    }

    try await verifySchedule(label: "old-released-first", releaseOldBeforeNewCompletes: true)
    try await verifySchedule(label: "new-completed-first", releaseOldBeforeNewCompletes: false)
}
