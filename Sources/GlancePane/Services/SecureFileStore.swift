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
        replaceExisting: Bool = true,
        fileManager: FileManager = .default
    ) throws {
        let parentURL = url.deletingLastPathComponent()
        if secureParent {
            try ensurePrivateDirectory(at: parentURL, fileManager: fileManager)
        } else {
            try fileManager.createDirectory(at: parentURL, withIntermediateDirectories: true)
        }

        let tempURL = parentURL.appendingPathComponent(".glancepane-tmp-\(UUID().uuidString)")
        try createAndWriteExclusiveFile(data, at: tempURL)

        var tempMoved = false
        defer {
            if !tempMoved {
                _ = Darwin.unlink(tempURL.path)
            }
        }

        if replaceExisting {
            if Darwin.rename(tempURL.path, url.path) != 0 {
                throw posixError(errno, path: url.path)
            }
            tempMoved = true
            return
        }

        if Darwin.link(tempURL.path, url.path) == 0 {
            return
        }

        let linkError = errno
        if linkError == ENOTSUP || linkError == EOPNOTSUPP || linkError == EPERM {
            try createAndWriteExclusiveFile(data, at: url)
            return
        }
        throw posixError(linkError, path: url.path)
    }

    static func copy(
        from source: URL,
        to destination: URL,
        replaceExisting: Bool = false,
        fileManager: FileManager = .default
    ) throws {
        let data = try Data(contentsOf: source)
        try write(
            data,
            to: destination,
            secureParent: true,
            replaceExisting: replaceExisting,
            fileManager: fileManager
        )
    }

    private static func createAndWriteExclusiveFile(_ data: Data, at url: URL) throws {
        let fd = Darwin.open(
            url.path,
            O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW,
            mode_t(filePermissions)
        )
        guard fd >= 0 else {
            throw posixError(errno, path: url.path)
        }

        var completed = false
        defer {
            if !completed {
                _ = Darwin.unlink(url.path)
            }
        }

        if Darwin.fchmod(fd, mode_t(filePermissions)) != 0 {
            let code = errno
            _ = Darwin.close(fd)
            throw posixError(code, path: url.path)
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
                        throw posixError(code, path: url.path)
                    }
                }
            }
        }

        if Darwin.close(fd) != 0 {
            throw posixError(errno, path: url.path)
        }
        completed = true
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
