import Darwin
import Foundation

enum SecureFileStore {
    static let directoryPermissions = 0o700
    static let filePermissions = 0o600

    static func ensurePrivateDirectory(
        at url: URL,
        fileManager: FileManager = .default
    ) throws {
        try fileManager.createDirectory(
            at: url,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: directoryPermissions]
        )
        try fileManager.setAttributes(
            [.posixPermissions: directoryPermissions],
            ofItemAtPath: url.path
        )
    }

    static func write(
        _ data: Data,
        to url: URL,
        secureParent: Bool = true,
        fileManager: FileManager = .default
    ) throws {
        let parentURL = url.deletingLastPathComponent()
        if secureParent {
            try ensurePrivateDirectory(at: parentURL, fileManager: fileManager)
        } else {
            try fileManager.createDirectory(at: parentURL, withIntermediateDirectories: true)
        }

        let tempURL = parentURL.appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
        let fd = Darwin.open(
            tempURL.path,
            O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW,
            mode_t(filePermissions)
        )
        guard fd >= 0 else {
            throw posixError(errno, path: tempURL.path)
        }

        var tempMoved = false
        defer {
            if !tempMoved {
                _ = Darwin.unlink(tempURL.path)
            }
        }

        do {
            if Darwin.fchmod(fd, mode_t(filePermissions)) != 0 {
                let code = errno
                _ = Darwin.close(fd)
                throw posixError(code, path: tempURL.path)
            }

            if !data.isEmpty {
                try data.withUnsafeBytes { rawBuffer in
                    guard let baseAddress = rawBuffer.baseAddress else { return }
                    var written = 0
                    while written < rawBuffer.count {
                        let result = Darwin.write(
                            fd,
                            baseAddress.advanced(by: written),
                            rawBuffer.count - written
                        )
                        if result > 0 {
                            written += result
                        } else if result == -1 && errno == EINTR {
                            continue
                        } else {
                            let code = errno
                            _ = Darwin.close(fd)
                            throw posixError(code, path: tempURL.path)
                        }
                    }
                }
            }

            if Darwin.close(fd) != 0 {
                throw posixError(errno, path: tempURL.path)
            }

            if Darwin.rename(tempURL.path, url.path) != 0 {
                throw posixError(errno, path: url.path)
            }
            tempMoved = true
        } catch {
            throw error
        }
    }

    static func copy(
        from source: URL,
        to destination: URL,
        fileManager: FileManager = .default
    ) throws {
        let data = try Data(contentsOf: source)
        try write(data, to: destination, secureParent: true, fileManager: fileManager)
    }

    static func secureFile(
        at url: URL,
        fileManager: FileManager = .default
    ) throws {
        try fileManager.setAttributes(
            [.posixPermissions: filePermissions],
            ofItemAtPath: url.path
        )
    }

    private static func posixError(_ code: Int32, path: String) -> NSError {
        NSError(
            domain: NSPOSIXErrorDomain,
            code: Int(code),
            userInfo: [NSFilePathErrorKey: path]
        )
    }
}
