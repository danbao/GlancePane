import Foundation
import OSLog

enum CodexExecutableResolver {
    static func executableURL(configuredPath: String?, fileManager: FileManager = .default) -> URL? {
        var candidates: [String] = []
        if let configuredPath, !configuredPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            candidates.append(configuredPath)
        }
        candidates += [
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
            "~/.local/bin/codex"
        ]
        if let path = ProcessInfo.processInfo.environment["PATH"] {
            candidates += path.split(separator: ":").map { "\($0)/codex" }
        }

        var seen = Set<String>()
        for path in candidates {
            let expanded = NSString(string: path).expandingTildeInPath
            guard seen.insert(expanded).inserted,
                  fileManager.isExecutableFile(atPath: expanded) else { continue }
            return URL(fileURLWithPath: expanded)
        }
        return nil
    }

    static func codexHomeURL(configuredPath: String?) -> URL {
        let configured = configuredPath?.trimmingCharacters(in: .whitespacesAndNewlines)
        let environment = ProcessInfo.processInfo.environment["CODEX_HOME"]
        let path = [configured, environment]
            .compactMap { $0 }
            .first(where: { !$0.isEmpty }) ?? "~/.codex"
        return URL(fileURLWithPath: NSString(string: path).expandingTildeInPath, isDirectory: true)
    }
}

actor CodexUsageService {
    private static let logger = Logger(subsystem: "dev.danbao.glancepane", category: "CodexUsageService")

    typealias ClientFactory = (URL) -> CodexAccountFetching
    typealias ExecutableResolver = (String?, FileManager) -> URL?
    typealias CacheDataLoader = @Sendable (URL) async -> Data?

    private struct AccountCache: Codable {
        let account: CodexAccountUsage?
        let rateLimits: CodexRateLimits?
        let updatedAt: Date
    }

    private let cacheURL: URL
    private let fileManager: FileManager
    private let makeClient: ClientFactory
    private let resolveExecutable: ExecutableResolver
    private let loadCacheData: CacheDataLoader
    private var activeClient: CodexAccountFetching?
    private var activeCacheEpoch: Int?
    private var activeRunGeneration = 0
    private var stopRequested = false

    init(
        cacheURL: URL,
        fileManager: FileManager = .default,
        makeClient: @escaping ClientFactory = { CodexAppServerClient(executableURL: $0) },
        resolveExecutable: @escaping ExecutableResolver = CodexExecutableResolver.executableURL,
        loadCacheData: @escaping CacheDataLoader = { try? Data(contentsOf: $0) }
    ) {
        self.cacheURL = cacheURL
        self.fileManager = fileManager
        self.makeClient = makeClient
        self.resolveExecutable = resolveExecutable
        self.loadCacheData = loadCacheData
    }

    func run(
        config: CodexAgentConfig,
        onUpdate: @escaping @MainActor (CodexUsageSnapshot) -> Void
    ) async {
        guard !Task.isCancelled else { return }

        guard config.enabled else {
            var snapshot = await loadCachedSnapshot() ?? .empty
            snapshot.status = .disabled
            snapshot.message = nil
            guard !Task.isCancelled else { return }
            await onUpdate(snapshot)
            return
        }

        stopRequested = false
        activeRunGeneration &+= 1
        let runGeneration = activeRunGeneration

        guard let cacheEpoch = CodexCacheCoordinator.shared.claimEpochIfActive(for: cacheURL) else {
            return
        }
        activeCacheEpoch = cacheEpoch
        defer {
            if activeCacheEpoch == cacheEpoch {
                activeCacheEpoch = nil
            }
        }

        let cacheURL = self.cacheURL
        await withTaskCancellationHandler {
            await self.runActiveLoop(
                config: config,
                cacheEpoch: cacheEpoch,
                runGeneration: runGeneration,
                onUpdate: onUpdate
            )
        } onCancel: {
            CodexCacheCoordinator.shared.invalidate(epoch: cacheEpoch, for: cacheURL)
        }
    }

    private func runActiveLoop(
        config: CodexAgentConfig,
        cacheEpoch: Int,
        runGeneration: Int,
        onUpdate: @escaping @MainActor (CodexUsageSnapshot) -> Void
    ) async {
        guard isRunActive(runGeneration) else { return }
        var snapshot = await loadCachedSnapshot() ?? .empty
        guard isRunActive(runGeneration) else { return }

        let codexHomeURL = CodexExecutableResolver.codexHomeURL(configuredPath: config.codexHomePath)
        let collector = CodexSessionCollector(codexHomeURL: codexHomeURL, fileManager: fileManager)
        guard let executableURL = resolveExecutable(config.executablePath, fileManager) else {
            while isRunActive(runGeneration) {
                snapshot.sessions = collector.collect(
                    limit: config.recentSessionCount,
                    showProjectNames: config.showProjectNames
                )
                snapshot.status = snapshot.account == nil ? .setup : .cached
                snapshot.message = "Codex CLI not found"
                guard isRunActive(runGeneration) else { break }
                await onUpdate(snapshot)
                do {
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                } catch {
                    break
                }
            }
            return
        }

        var client: CodexAccountFetching?
        var lastUsageRefresh = Date.distantPast
        var lastLimitsRefresh = Date.distantPast
        var nextConnectionAttempt = Date.distantPast
        var failureCount = 0

        while isRunActive(runGeneration) {
            let now = Date()
            snapshot.sessions = collector.collect(
                limit: config.recentSessionCount,
                showProjectNames: config.showProjectNames,
                now: now
            )

            let usageDue = now.timeIntervalSince(lastUsageRefresh) >= 300
            let limitsDue = now.timeIntervalSince(lastLimitsRefresh) >= 60
            if (usageDue || limitsDue), now >= nextConnectionAttempt {
                do {
                    if client == nil {
                        let created = makeClient(executableURL)
                        client = created
                        activeClient = created
                        try await created.start()
                        guard isRunActive(runGeneration) else { break }
                    }

                    var successfulRequests = 0
                    var errors: [Error] = []
                    var usageFailed = false
                    var limitsFailed = false
                    if usageDue, let client {
                        do {
                            snapshot.account = try await client.fetchUsage()
                            guard isRunActive(runGeneration) else { break }
                            lastUsageRefresh = now
                            successfulRequests += 1
                        } catch is CancellationError {
                            break
                        } catch {
                            guard isRunActive(runGeneration) else { break }
                            errors.append(error)
                            usageFailed = true
                        }
                    }
                    guard isRunActive(runGeneration) else { break }
                    if limitsDue, let client {
                        do {
                            snapshot.rateLimits = try await client.fetchRateLimits()
                            guard isRunActive(runGeneration) else { break }
                            lastLimitsRefresh = now
                            successfulRequests += 1
                        } catch is CancellationError {
                            break
                        } catch {
                            guard isRunActive(runGeneration) else { break }
                            errors.append(error)
                            limitsFailed = true
                        }
                    }

                    guard isRunActive(runGeneration) else { break }
                    if successfulRequests > 0 {
                        if usageFailed { lastUsageRefresh = now }
                        if limitsFailed { lastLimitsRefresh = now }
                        snapshot.status = .live
                        snapshot.message = errors.first.map { "Partial: \($0.localizedDescription)" }
                        snapshot.updatedAt = now
                        failureCount = 0
                        nextConnectionAttempt = .distantPast
                        await saveCache(snapshot, epoch: cacheEpoch, runGeneration: runGeneration)
                    } else if let error = errors.first {
                        throw error
                    }
                } catch is CancellationError {
                    break
                } catch {
                    if let client { await client.stop() }
                    client = nil
                    activeClient = nil
                    guard isRunActive(runGeneration) else { break }
                    failureCount += 1
                    let delays: [TimeInterval] = [5, 15, 60]
                    let delay = delays[min(failureCount - 1, delays.count - 1)]
                    nextConnectionAttempt = now.addingTimeInterval(delay)
                    snapshot.status = snapshot.account == nil && snapshot.rateLimits == nil ? .error : .cached
                    snapshot.message = error.localizedDescription
                }
            }

            guard isRunActive(runGeneration) else { break }
            await onUpdate(snapshot)
            do {
                try await Task.sleep(nanoseconds: 2_000_000_000)
            } catch {
                break
            }
        }

        if let client { await client.stop() }
        activeClient = nil
    }

    func stop() async {
        stopRequested = true
        activeRunGeneration &+= 1
        if let epoch = activeCacheEpoch {
            CodexCacheCoordinator.shared.invalidate(epoch: epoch, for: cacheURL)
        }
        if let activeClient { await activeClient.stop() }
        activeClient = nil
    }

    private func isRunActive(_ generation: Int) -> Bool {
        !Task.isCancelled && !stopRequested && generation == activeRunGeneration
    }

    private func loadCachedSnapshot() async -> CodexUsageSnapshot? {
        guard let data = await loadCacheData(cacheURL),
              let cache = try? JSONDecoder().decode(AccountCache.self, from: data) else { return nil }
        return CodexUsageSnapshot(
            account: cache.account,
            rateLimits: cache.rateLimits,
            sessions: [],
            status: .cached,
            message: nil,
            updatedAt: cache.updatedAt
        )
    }

    private func saveCache(_ snapshot: CodexUsageSnapshot, epoch: Int, runGeneration: Int) async {
        guard isRunActive(runGeneration) else { return }
        let cache = AccountCache(
            account: snapshot.account,
            rateLimits: snapshot.rateLimits,
            updatedAt: snapshot.updatedAt ?? Date()
        )
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(cache)
            try await CodexCacheCoordinator.shared.write(
                data,
                to: cacheURL,
                epoch: epoch
            )
        } catch {
            Self.logger.error("Failed to cache Codex usage: \(error.localizedDescription, privacy: .private)")
        }
    }
}

private final class CodexCacheCoordinator: @unchecked Sendable {
    static let shared = CodexCacheCoordinator()

    private let stateLock = NSLock()
    private let ioQueue = DispatchQueue(label: "dev.danbao.glancepane.codex-cache", qos: .utility)
    private var epochsByPath: [String: Int] = [:]

    func claimEpochIfActive(for url: URL) -> Int? {
        let key = url.standardizedFileURL.path
        stateLock.lock()
        defer { stateLock.unlock() }
        guard !Task.isCancelled else { return nil }
        let next = (epochsByPath[key] ?? 0) &+ 1
        epochsByPath[key] = next
        return next
    }

    func invalidate(epoch: Int, for url: URL) {
        let key = url.standardizedFileURL.path
        stateLock.lock()
        if epochsByPath[key] == epoch {
            epochsByPath[key] = epoch &+ 1
        }
        stateLock.unlock()
    }

    func write(
        _ data: Data,
        to url: URL,
        epoch: Int
    ) async throws {
        let key = url.standardizedFileURL.path
        guard !Task.isCancelled, isCurrent(epoch: epoch, forKey: key) else { return }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            ioQueue.async {
                guard self.isCurrent(epoch: epoch, forKey: key) else {
                    continuation.resume()
                    return
                }
                do {
                    try SecureFileStore.write(data, to: url)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func isCurrent(epoch: Int, forKey key: String) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return epochsByPath[key] == epoch
    }
}
