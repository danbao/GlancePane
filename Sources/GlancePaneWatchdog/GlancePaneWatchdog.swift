import AppKit
import Darwin
import Dispatch
import Foundation

private let appBundleIdentifier = "dev.danbao.glancepane"

struct WatchdogRelaunchController {
    let relaunchPolicy: RelaunchPolicy
    let isAppRunning: () -> Bool
    let applicationURL: () -> URL?
    let openApplication: (URL) -> Void

    func ensureAppIsRunning() {
        guard !relaunchPolicy.isSuppressed else { return }
        guard !isAppRunning() else { return }
        guard let appURL = applicationURL() else { return }
        openApplication(appURL)
    }
}

private final class ProcessExitObserver {
    private let source: DispatchSourceProcess
    private var isCancelled = false

    init(pid: pid_t, queue: DispatchQueue = .main, onExit: @escaping () -> Void) {
        let source = DispatchSource.makeProcessSource(
            identifier: pid,
            eventMask: .exit,
            queue: queue
        )
        self.source = source
        var didNotify = false
        source.setEventHandler { [weak self] in
            guard !didNotify else { return }
            didNotify = true
            self?.cancel()
            onExit()
        }
        source.resume()
        if kill(pid, 0) != 0 && errno == ESRCH {
            cancel()
            queue.async {
                guard !didNotify else { return }
                didNotify = true
                onExit()
            }
        }
    }

    func cancel() {
        guard !isCancelled else { return }
        isCancelled = true
        source.cancel()
    }

    deinit {
        cancel()
    }
}

final class WatchdogMonitor {
    static let pollInterval: TimeInterval = 5
    static let pollTolerance: TimeInterval = 0.5
    static let defaultMinimumRelaunchInterval: TimeInterval = 5

    private let relaunchPolicy: RelaunchPolicy
    private let runningProcessIDs: () -> [pid_t]
    private let applicationURL: () -> URL?
    private let openApplication: (URL, @escaping (pid_t?) -> Void) -> Void
    private let observeProcessExit: (pid_t, @escaping () -> Void) -> AnyObject?
    private let minimumRelaunchInterval: TimeInterval
    private let now: () -> TimeInterval

    private var watchedProcess: (pid: pid_t, observer: AnyObject)?
    private var lastRelaunchUptime: TimeInterval?

    init(
        relaunchPolicy: RelaunchPolicy,
        runningProcessIDs: @escaping () -> [pid_t],
        applicationURL: @escaping () -> URL?,
        openApplication: @escaping (URL, @escaping (pid_t?) -> Void) -> Void,
        observeProcessExit: @escaping (pid_t, @escaping () -> Void) -> AnyObject? = { pid, onExit in
            ProcessExitObserver(pid: pid, queue: .main, onExit: onExit)
        },
        minimumRelaunchInterval: TimeInterval = WatchdogMonitor.defaultMinimumRelaunchInterval,
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.relaunchPolicy = relaunchPolicy
        self.runningProcessIDs = runningProcessIDs
        self.applicationURL = applicationURL
        self.openApplication = openApplication
        self.observeProcessExit = observeProcessExit
        self.minimumRelaunchInterval = minimumRelaunchInterval
        self.now = now
    }

    var watchedProcessID: pid_t? { watchedProcess?.pid }

    func check() {
        let activePIDs = runningProcessIDs().filter { $0 > 0 }
        if let runningPID = activePIDs.first {
            attachWatchIfNeeded(to: runningPID)
            return
        }
        watchedProcess = nil
        relaunchIfNeeded()
    }

    func stop() {
        watchedProcess = nil
    }

    private func attachWatchIfNeeded(to pid: pid_t) {
        guard pid > 0, watchedProcess?.pid != pid else { return }
        watchedProcess = nil
        guard let observer = observeProcessExit(pid, { [weak self] in
            self?.handleProcessExit(for: pid)
        }) else {
            return
        }
        watchedProcess = (pid: pid, observer: observer)
    }

    private func handleProcessExit(for exitedPID: pid_t) {
        guard watchedProcess?.pid == exitedPID else { return }
        watchedProcess = nil
        let remainingPIDs = runningProcessIDs().filter { $0 > 0 && $0 != exitedPID }
        if let nextPID = remainingPIDs.first {
            attachWatchIfNeeded(to: nextPID)
            return
        }
        relaunchIfNeeded()
    }

    private func relaunchIfNeeded() {
        guard !relaunchPolicy.isSuppressed else { return }
        let currentTime = now()
        if let lastRelaunchUptime,
           currentTime - lastRelaunchUptime < minimumRelaunchInterval {
            return
        }
        guard let appURL = applicationURL() else { return }
        lastRelaunchUptime = currentTime
        openApplication(appURL) { [weak self] launchedPID in
            guard let self, let launchedPID, launchedPID > 0 else { return }
            self.attachWatchIfNeeded(to: launchedPID)
        }
    }
}

private func containingAppURL() -> URL? {
    var url = Bundle.main.bundleURL
    while url.pathExtension != "app" && url.pathComponents.count > 1 {
        url.deleteLastPathComponent()
    }
    return url.pathExtension == "app" ? url : nil
}

private func runningGlancePaneProcessIDs() -> [pid_t] {
    NSRunningApplication.runningApplications(
        withBundleIdentifier: appBundleIdentifier
    )
    .filter { !$0.isTerminated && $0.processIdentifier > 0 }
    .map(\.processIdentifier)
}

private func makeWatchdogMonitor() -> WatchdogMonitor {
    WatchdogMonitor(
        relaunchPolicy: RelaunchPolicy(
            configDirectoryURL: FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".glancepane", isDirectory: true)
        ),
        runningProcessIDs: runningGlancePaneProcessIDs,
        applicationURL: containingAppURL,
        openApplication: { appURL, completion in
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            NSWorkspace.shared.openApplication(
                at: appURL,
                configuration: configuration
            ) { app, _ in
                let launchedPID = app?.processIdentifier
                DispatchQueue.main.async {
                    completion(launchedPID)
                }
            }
        }
    )
}

func runWatchdog() {
    let monitor = makeWatchdogMonitor()
    monitor.check()

    let timer = Timer(
        timeInterval: WatchdogMonitor.pollInterval,
        repeats: true
    ) { _ in
        monitor.check()
    }
    timer.tolerance = WatchdogMonitor.pollTolerance
    RunLoop.main.add(timer, forMode: .common)

    withExtendedLifetime((monitor, timer)) {
        RunLoop.main.run()
    }
}
