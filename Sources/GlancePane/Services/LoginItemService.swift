import Foundation
import OSLog
import ServiceManagement

enum LoginItemStatus: Equatable {
    case disabled
    case enabled
    case requiresApproval
    case unavailable

    var isEnabled: Bool { self == .enabled }

    var title: String {
        switch self {
        case .disabled: return "Off"
        case .enabled: return "On"
        case .requiresApproval: return "Approval Required"
        case .unavailable: return "Unavailable"
        }
    }
}

enum AppServiceStatus: Equatable {
    case notRegistered
    case enabled
    case requiresApproval
    case notFound
}

enum LoginItemServiceError: LocalizedError, Equatable {
    case watchdogRegistrationUnavailable
    case fallbackRequiresApproval
    case fallbackRegistrationUnavailable
    case fallbackRegistrationFailed(String)

    var errorDescription: String? {
        switch self {
        case .watchdogRegistrationUnavailable:
            return "The watchdog login item registration is unavailable."
        case .fallbackRequiresApproval:
            return "Automatic launch could not be preserved because the fallback login item requires approval in System Settings."
        case .fallbackRegistrationUnavailable:
            return "Automatic launch could not be preserved because the fallback login item registration is unavailable."
        case .fallbackRegistrationFailed(let reason):
            return "Automatic launch could not be preserved before quitting: \(reason)"
        }
    }
}

enum AutomaticLaunchPreservationOutcome: Equatable {
    case notNeeded
    case preserved
    case requiresApproval
    case failed(String)

    var isEligibleForAutomaticLaunch: Bool {
        self == .preserved
    }
}

@MainActor
protocol AppServiceControlling: AnyObject {
    var appServiceStatus: AppServiceStatus { get }
    func registerService() throws
    func unregisterService() throws
    func unregisterServiceAndWait() async throws
}

extension SMAppService: AppServiceControlling {
    var appServiceStatus: AppServiceStatus {
        switch status {
        case .notRegistered: return .notRegistered
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        case .notFound: return .notFound
        @unknown default: return .notFound
        }
    }

    func registerService() throws { try register() }
    func unregisterService() throws { try unregister() }
    func unregisterServiceAndWait() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            unregister { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }
}

@MainActor
protocol LoginItemManaging: AnyObject {
    var status: LoginItemStatus { get }
    var requiresWatchdogApproval: Bool { get }
    func prepareForLaunch() async throws
    func setEnabled(_ enabled: Bool) throws
    func openSystemSettings()
    @discardableResult
    func preserveAutomaticLaunchBeforeTermination() -> AutomaticLaunchPreservationOutcome
}

extension LoginItemManaging {
    var requiresWatchdogApproval: Bool {
        status == .requiresApproval
    }

    @discardableResult
    func preserveAutomaticLaunchBeforeTermination() -> AutomaticLaunchPreservationOutcome {
        .notNeeded
    }
}

@MainActor
final class LoginItemService: LoginItemManaging {
    private static let logger = Logger(subsystem: "dev.danbao.glancepane", category: "LoginItemService")

    nonisolated static let watchdogPlistName = "dev.danbao.glancepane.watchdog.plist"
    nonisolated static let registrationVersionFileName = "watchdog-registration-version"
    nonisolated static let refreshPendingFileName = "watchdog-registration-refresh-pending"

    private let watchdogService: AppServiceControlling
    private let legacyMainAppService: AppServiceControlling
    private let registrationVersionURL: URL
    private let refreshPendingURL: URL
    private let currentBuildIdentifier: String
    private let registrationRetryDelaysNanoseconds: [UInt64]
    private let retrySleep: @MainActor (UInt64) async throws -> Void
    private var operationGeneration = 0
    private var latestExplicitEnabled: Bool?
    private var inFlightWatchdogUnregisterCount = 0

    init(
        watchdogService: AppServiceControlling = SMAppService.agent(plistName: watchdogPlistName),
        legacyMainAppService: AppServiceControlling = SMAppService.mainApp,
        configDirectoryURL: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent(".glancepane", isDirectory: true),
        registrationVersionURL: URL? = nil,
        refreshPendingURL: URL? = nil,
        currentBuildIdentifier: String = LoginItemService.bundleBuildIdentifier(),
        registrationRetryDelaysNanoseconds: [UInt64] = [250_000_000, 1_000_000_000, 2_000_000_000],
        retrySleep: @escaping @MainActor (UInt64) async throws -> Void = { nanoseconds in
            try await Task.sleep(nanoseconds: nanoseconds)
        }
    ) {
        self.watchdogService = watchdogService
        self.legacyMainAppService = legacyMainAppService
        let resolvedVersionURL = registrationVersionURL
            ?? configDirectoryURL.appendingPathComponent(LoginItemService.registrationVersionFileName)
        self.registrationVersionURL = resolvedVersionURL
        self.refreshPendingURL = refreshPendingURL
            ?? resolvedVersionURL.deletingLastPathComponent()
                .appendingPathComponent(LoginItemService.refreshPendingFileName)
        self.currentBuildIdentifier = currentBuildIdentifier
        self.registrationRetryDelaysNanoseconds = registrationRetryDelaysNanoseconds
        self.retrySleep = retrySleep
    }

    var status: LoginItemStatus {
        let watchdogStatus = watchdogService.appServiceStatus
        if watchdogStatus != .enabled, legacyMainAppService.appServiceStatus == .enabled {
            return .enabled
        }
        switch watchdogStatus {
        case .notRegistered: return .disabled
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        case .notFound: return .unavailable
        }
    }

    var requiresWatchdogApproval: Bool {
        watchdogService.appServiceStatus == .requiresApproval
    }

    func prepareForLaunch() async throws {
        let legacyEnabled = legacyMainAppService.appServiceStatus == .enabled
        var registeredCurrentBuild = false

        if legacyEnabled && !watchdogIsRegistered {
            try await ensureCurrentBuildRegisteredWithRetry()
            registeredCurrentBuild = true
        }
        if !registeredCurrentBuild {
            try await prepareCurrentRegistration()
        }
        guard !Task.isCancelled, latestExplicitEnabled != false else { return }
        if watchdogService.appServiceStatus == .enabled,
           legacyMainAppIsRegistered {
            try legacyMainAppService.unregisterService()
        }
    }

    @discardableResult
    func preserveAutomaticLaunchBeforeTermination() -> AutomaticLaunchPreservationOutcome {
        guard latestExplicitEnabled != false else { return .notNeeded }
        let needsFallback = inFlightWatchdogUnregisterCount > 0
            || (refreshPendingBuild != nil && !watchdogIsRegistered)
        guard needsFallback else { return .notNeeded }
        switch legacyMainAppService.appServiceStatus {
        case .enabled:
            return .preserved
        case .requiresApproval:
            Self.logger.warning(
                "Fallback login item requires user approval in System Settings; automatic launch is not yet enabled"
            )
            return .requiresApproval
        case .notRegistered, .notFound:
            break
        }
        do {
            try legacyMainAppService.registerService()
        } catch {
            Self.logger.error(
                "Could not preserve automatic launch before termination: \(error.localizedDescription, privacy: .private)"
            )
            return .failed(error.localizedDescription)
        }
        switch legacyMainAppService.appServiceStatus {
        case .enabled:
            return .preserved
        case .requiresApproval:
            Self.logger.warning(
                "Fallback login item requires user approval in System Settings; automatic launch is not yet enabled"
            )
            return .requiresApproval
        case .notRegistered, .notFound:
            let reason = LoginItemServiceError.fallbackRegistrationUnavailable.localizedDescription
            Self.logger.error(
                "Could not preserve automatic launch before termination: \(reason, privacy: .public)"
            )
            return .failed(reason)
        }
    }

    func setEnabled(_ enabled: Bool) throws {
        operationGeneration &+= 1
        latestExplicitEnabled = enabled
        if enabled {
            if !watchdogIsRegistered {
                try registerCurrentBuild()
            }
            if watchdogService.appServiceStatus == .enabled,
               legacyMainAppIsRegistered {
                try legacyMainAppService.unregisterService()
            }
        } else {
            var firstError: Error?
            if watchdogIsRegistered {
                do {
                    try watchdogService.unregisterService()
                } catch {
                    firstError = firstError ?? error
                }
            }
            if legacyMainAppIsRegistered {
                do {
                    try legacyMainAppService.unregisterService()
                } catch {
                    firstError = firstError ?? error
                }
            }
            do {
                if watchdogIsRegistered {
                    try clearRefreshPending()
                } else {
                    try clearRegistrationFiles()
                }
            } catch {
                firstError = firstError ?? error
            }
            if let firstError {
                throw firstError
            }
        }
    }

    func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private var watchdogIsRegistered: Bool {
        switch watchdogService.appServiceStatus {
        case .enabled, .requiresApproval:
            return true
        case .notRegistered, .notFound:
            return false
        }
    }

    private var legacyMainAppIsRegistered: Bool {
        switch legacyMainAppService.appServiceStatus {
        case .enabled, .requiresApproval:
            return true
        case .notRegistered, .notFound:
            return false
        }
    }

    private func prepareCurrentRegistration() async throws {
        switch watchdogService.appServiceStatus {
        case .enabled:
            try await refreshRegistrationIfNeeded()
        case .requiresApproval:
            return
        case .notRegistered, .notFound:
            if refreshPendingBuild != nil {
                try await ensureCurrentBuildRegisteredWithRetry()
            }
        }
    }

    private func refreshRegistrationIfNeeded() async throws {
        guard storedRegistrationVersion != currentBuildIdentifier else {
            try clearRefreshPending()
            return
        }
        let refreshGeneration = operationGeneration
        try SecureFileStore.write(Data(currentBuildIdentifier.utf8), to: refreshPendingURL)
        inFlightWatchdogUnregisterCount += 1
        do {
            defer { inFlightWatchdogUnregisterCount -= 1 }
            try await watchdogService.unregisterServiceAndWait()
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            if refreshGeneration != operationGeneration {
                if latestExplicitEnabled == true {
                    try await ensureCurrentBuildRegisteredWithRetry()
                } else {
                    try? clearRefreshPending()
                }
                return
            }
            if watchdogIsRegistered {
                try? clearRefreshPending()
            }
            throw error
        }
        guard !Task.isCancelled else { return }
        guard refreshGeneration == operationGeneration else {
            if latestExplicitEnabled == true {
                try await ensureCurrentBuildRegisteredWithRetry()
            }
            return
        }
        guard refreshPendingBuild == currentBuildIdentifier else {
            return
        }
        try await ensureCurrentBuildRegisteredWithRetry()
    }

    private func ensureCurrentBuildRegisteredWithRetry() async throws {
        var remainingDelays = registrationRetryDelaysNanoseconds.makeIterator()
        while true {
            guard !Task.isCancelled, latestExplicitEnabled != false else { return }
            if watchdogIsRegistered {
                try recordCurrentBuild()
                return
            }
            do {
                try registerCurrentBuild()
                return
            } catch {
                guard let delay = remainingDelays.next() else { throw error }
                do {
                    try await retrySleep(delay)
                } catch is CancellationError {
                    return
                }
                guard !Task.isCancelled, latestExplicitEnabled != false else { return }
            }
        }
    }

    private func registerCurrentBuild() throws {
        try watchdogService.registerService()
        guard watchdogIsRegistered else {
            throw LoginItemServiceError.watchdogRegistrationUnavailable
        }
        try recordCurrentBuild()
    }

    private func recordCurrentBuild() throws {
        try SecureFileStore.write(Data(currentBuildIdentifier.utf8), to: registrationVersionURL)
        try clearRefreshPending()
    }

    private var storedRegistrationVersion: String? {
        readMarker(at: registrationVersionURL)
    }

    private var refreshPendingBuild: String? {
        readMarker(at: refreshPendingURL)
    }

    private func readMarker(at url: URL) -> String? {
        guard let data = try? Data(contentsOf: url),
              let raw = String(data: data, encoding: .utf8) else {
            return nil
        }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private func clearRegistrationFiles() throws {
        try clearFile(at: registrationVersionURL)
        try clearRefreshPending()
    }

    private func clearRefreshPending() throws {
        try clearFile(at: refreshPendingURL)
    }

    private func clearFile(at url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }

    nonisolated private static func bundleBuildIdentifier(bundle: Bundle = .main) -> String {
        let rawVersion = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let rawBuild = (bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let version = (rawVersion?.isEmpty == false) ? rawVersion! : "development"
        let build = (rawBuild?.isEmpty == false) ? rawBuild! : "0"
        return "\(version)+\(build)"
    }
}

@MainActor
final class LoginItemLaunchCoordinator {
    nonisolated static let defaultTerminationTimeoutNanoseconds: UInt64 = 5_000_000_000

    private let service: LoginItemManaging
    private let terminationTimeoutNanoseconds: UInt64
    private let sleep: @MainActor (UInt64) async throws -> Void
    private var preparationTask: Task<Void, Never>?
    private var terminationWaitTask: Task<Void, Never>?
    private var pendingTerminationReply: (@MainActor (Bool) -> Void)?
    private var preparationErrorHandler: (@MainActor (Error) -> Void)?
    private var didCheckAutomaticLaunchForQuit = false
    private(set) var lastTerminationPreservationOutcome: AutomaticLaunchPreservationOutcome = .notNeeded

    init(
        service: LoginItemManaging,
        terminationTimeoutNanoseconds: UInt64 = LoginItemLaunchCoordinator.defaultTerminationTimeoutNanoseconds,
        sleep: @escaping @MainActor (UInt64) async throws -> Void = { nanoseconds in
            try await Task.sleep(nanoseconds: nanoseconds)
        }
    ) {
        self.service = service
        self.terminationTimeoutNanoseconds = terminationTimeoutNanoseconds
        self.sleep = sleep
    }

    var isPreparing: Bool {
        preparationTask != nil
    }

    func startPreparation(
        onError: @escaping @MainActor (Error) -> Void,
        onStatusUpdate: @escaping @MainActor (LoginItemStatus) -> Void
    ) {
        guard preparationTask == nil else { return }
        didCheckAutomaticLaunchForQuit = false
        lastTerminationPreservationOutcome = .notNeeded
        preparationErrorHandler = onError
        preparationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.preparationTask = nil
                self.finishPendingTerminationIfNeeded()
            }
            do {
                try await self.service.prepareForLaunch()
            } catch is CancellationError {
                return
            } catch {
                onError(error)
            }
            guard !Task.isCancelled else { return }
            onStatusUpdate(self.service.status)
        }
    }

    /// Returns `true` when termination can proceed immediately, or `false` when
    /// termination is deferred until login-item preparation finishes (or times out).
    func shouldTerminateImmediately(reply: @escaping @MainActor (Bool) -> Void) -> Bool {
        guard preparationTask != nil else {
            preserveAutomaticLaunchOnce()
            return true
        }
        if pendingTerminationReply == nil {
            pendingTerminationReply = reply
        }
        if terminationWaitTask == nil {
            terminationWaitTask = Task { @MainActor [weak self] in
                guard let self else { return }
                try? await self.sleep(self.terminationTimeoutNanoseconds)
                guard !Task.isCancelled else { return }
                self.preparationTask?.cancel()
                self.finishPendingTerminationIfNeeded()
            }
        }
        return false
    }

    func cancelAll() {
        terminationWaitTask?.cancel()
        terminationWaitTask = nil
        if preparationTask != nil {
            preserveAutomaticLaunchOnce()
        }
        preparationTask?.cancel()
        preparationTask = nil
        finishPendingTerminationIfNeeded()
    }

    private func preserveAutomaticLaunchOnce() {
        guard !didCheckAutomaticLaunchForQuit else { return }
        didCheckAutomaticLaunchForQuit = true
        let outcome = service.preserveAutomaticLaunchBeforeTermination()
        lastTerminationPreservationOutcome = outcome
        switch outcome {
        case .notNeeded, .preserved:
            break
        case .requiresApproval:
            preparationErrorHandler?(LoginItemServiceError.fallbackRequiresApproval)
        case .failed(let reason):
            preparationErrorHandler?(LoginItemServiceError.fallbackRegistrationFailed(reason))
        }
    }

    private func finishPendingTerminationIfNeeded() {
        terminationWaitTask?.cancel()
        terminationWaitTask = nil
        guard let reply = pendingTerminationReply else { return }
        pendingTerminationReply = nil
        preserveAutomaticLaunchOnce()
        reply(true)
    }
}
