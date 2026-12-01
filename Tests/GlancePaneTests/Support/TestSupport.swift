import Foundation

struct TestFailure: Error, CustomStringConvertible {
    let message: String
    let file: String
    let line: Int

    var description: String {
        "\(file):\(line): \(message)"
    }
}

struct TestCase {
    let name: String
    let run: () async throws -> Void

    init(_ name: String, run: @escaping () async throws -> Void) {
        self.name = name
        self.run = run
    }
}

let relaunchPolicyChildMode = "--check-relaunch-suppression"

func expect(
    _ condition: @autoclosure () -> Bool,
    _ message: String,
    file: String = #fileID,
    line: Int = #line
) throws {
    if !condition() {
        throw TestFailure(message: message, file: file, line: line)
    }
}

func expectEqual<T: Equatable>(
    _ actual: T,
    _ expected: T,
    file: String = #fileID,
    line: Int = #line
) throws {
    if actual != expected {
        throw TestFailure(message: "expected \(expected), got \(actual)", file: file, line: line)
    }
}

@MainActor
func eventually(
    timeoutSeconds: TimeInterval = 2.0,
    file: String = #fileID,
    line: Int = #line,
    _ condition: @MainActor () async -> Bool
) async throws {
    let deadline = Date().addingTimeInterval(timeoutSeconds)
    while !(await condition()) {
        try expect(Date() < deadline, "timed out waiting for expected behavior", file: file, line: line)
        try await Task.sleep(nanoseconds: 5_000_000)
    }
}

actor TestAsyncGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func open() {
        isOpen = true
        let pending = waiters
        waiters.removeAll()
        for continuation in pending {
            continuation.resume()
        }
    }
}

actor TestAsyncFlag {
    private(set) var value = false
    func mark() { value = true }
}

actor TestSnapshotBox<Value> {
    private(set) var latest: Value?
    func store(_ value: Value) {
        latest = value
    }
}

actor TestRequestCounter {
    private(set) var value = 0
    private var counts: [String: Int] = [:]

    func increment() {
        value += 1
    }

    func increment(for key: String) -> Int {
        let next = (counts[key] ?? 0) + 1
        counts[key] = next
        return next
    }
}

func makeTestDirectory(_ name: String) throws -> URL {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        .appendingPathComponent(".build/tests/tmp", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let directory = root.appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

func writeString(_ value: String, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(value.utf8).write(to: url, options: [.atomic])
}

func appendString(_ value: String, to url: URL) throws {
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    try handle.seekToEnd()
    try handle.write(contentsOf: Data(value.utf8))
}

func iso8601Timestamp(_ date: Date) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.string(from: date)
}

func makeExecutableScript(_ name: String, body: String) throws -> URL {
    let directory = try makeTestDirectory(name)
    let url = directory.appendingPathComponent("mock-codex")
    try writeString("#!/bin/sh\nset -eu\n\(body)\n", to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return url
}

func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(value).write(to: url, options: [.atomic])
}

func jsonObject(at url: URL) throws -> [String: Any] {
    let data = try Data(contentsOf: url)
    guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw TestFailure(message: "expected JSON object at \(url.path)", file: #fileID, line: #line)
    }
    return object
}

func files(in directory: URL, prefix: String) -> [String] {
    (try? FileManager.default.contentsOfDirectory(atPath: directory.path))?
        .filter { $0.hasPrefix(prefix) }
        .sorted() ?? []
}

func posixPermissions(at url: URL) throws -> Int {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    guard let permissions = attributes[.posixPermissions] as? NSNumber else {
        throw TestFailure(
            message: "missing POSIX permissions for \(url.path)",
            file: #fileID,
            line: #line
        )
    }
    return permissions.intValue & 0o777
}
