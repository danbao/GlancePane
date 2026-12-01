import Darwin
import Foundation

private func exitAfterRelaunchPolicyChildCheckIfRequested() {
    let arguments = CommandLine.arguments
    guard arguments.count == 3, arguments[1] == relaunchPolicyChildMode else {
        return
    }

    let directory = URL(fileURLWithPath: arguments[2], isDirectory: true)
    let policy = RelaunchPolicy(configDirectoryURL: directory)
    exit(policy.isSuppressed ? 0 : 1)
}

@main
struct GlancePaneTestRunner {
    static func main() async {
        exitAfterRelaunchPolicyChildCheckIfRequested()

        var tests: [TestCase] = []
        tests.append(contentsOf: configAndDisplayTestCases())
        tests.append(contentsOf: dashboardAndInteractionTestCases())
        tests.append(contentsOf: dashboardSnapshotTestCases())
        tests.append(contentsOf: dashboardCompositionTestCases())
        tests.append(contentsOf: burnInProtectionStateTestCases())
        tests.append(contentsOf: systemMetricsTestCases())
        tests.append(contentsOf: networkTestCases())
        tests.append(contentsOf: networkRoutingMessageTestCases())
        tests.append(contentsOf: networkCounterSourceTestCases())
        tests.append(contentsOf: loginItemAndWatchdogTestCases())
        tests.append(contentsOf: weatherAndMarketTestCases())
        tests.append(contentsOf: codexTestCases())

        let filter = ProcessInfo.processInfo.environment["GLANCEPANE_TEST_FILTER"] ?? ""
        let selectedTests = tests.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) }
        guard !selectedTests.isEmpty else {
            print("No tests match the requested filter")
            exit(1)
        }
        var failures = 0
        for test in selectedTests {
            do {
                try await test.run()
                print("PASS \(test.name)")
            } catch {
                failures += 1
                print("FAIL \(test.name): \(error)")
            }
        }

        if failures > 0 {
            print("\n\(failures) GlancePane test(s) failed")
            exit(1)
        }

        print("\nAll \(selectedTests.count) GlancePane tests passed")
    }
}
