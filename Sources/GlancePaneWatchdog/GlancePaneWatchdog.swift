import AppKit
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

private func containingAppURL() -> URL? {
    var url = Bundle.main.bundleURL
    while url.pathExtension != "app" && url.pathComponents.count > 1 {
        url.deleteLastPathComponent()
    }
    return url.pathExtension == "app" ? url : nil
}

private func makeRelaunchController() -> WatchdogRelaunchController {
    WatchdogRelaunchController(
        relaunchPolicy: RelaunchPolicy(
            configDirectoryURL: FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".glancepane", isDirectory: true)
        ),
        isAppRunning: {
            !NSRunningApplication.runningApplications(
                withBundleIdentifier: appBundleIdentifier
            ).isEmpty
        },
        applicationURL: containingAppURL,
        openApplication: { appURL in
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            NSWorkspace.shared.openApplication(
                at: appURL,
                configuration: configuration
            ) { _, _ in }
        }
    )
}

func runWatchdog() {
    let relaunchController = makeRelaunchController()
    relaunchController.ensureAppIsRunning()

    let observer = NSWorkspace.shared.notificationCenter.addObserver(
        forName: NSWorkspace.didTerminateApplicationNotification,
        object: nil,
        queue: .main
    ) { notification in
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier == appBundleIdentifier else {
            return
        }
        relaunchController.ensureAppIsRunning()
    }

    let fallbackTimer = Timer(timeInterval: 60, repeats: true) { _ in
        relaunchController.ensureAppIsRunning()
    }
    fallbackTimer.tolerance = 5
    RunLoop.main.add(fallbackTimer, forMode: .common)

    withExtendedLifetime((observer, fallbackTimer)) {
        RunLoop.main.run()
    }
}
