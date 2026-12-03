import CryptoKit
import Darwin
import Foundation

/// Descriptor-relative filesystem boundary for retention only. No automatic cleanup is enabled by this helper.
final class PrivateChatDirectory {
    enum Failure: Error { case invalidRoot, invalidName, unsafeFile, changedFile, tooLarge, io(Int32) }
    struct Identity: Codable, Equatable, Sendable {
        let device: Int32
        let inode: UInt64
        let size: Int64
        let modifiedSeconds: Int64
        let modifiedNanos: Int64
    }
    struct Snapshot: Equatable, Sendable {
        let data: Data
        let identity: Identity
        let sha256: String
    }
    let descriptor: Int32
    private let mutationAllowed: () throws -> Void

    init(root: URL, create: Bool = false) throws {
        let root = root.standardizedFileURL
        func validateAncestors() throws {
            var path = ""
            for component in root.pathComponents.dropFirst() {
                path += "/" + component
                var info = stat()
                guard lstat(path, &info) == 0 else {
                    if errno == ENOENT && create { continue }
                    throw Failure.io(errno)
                }
                if info.st_mode & S_IFMT == S_IFLNK {
                    // macOS system aliases, not application/user-controlled symlink ancestors.
                    let destination = try FileManager.default.destinationOfSymbolicLink(atPath: path)
                    guard info.st_uid == 0, let expected = ["/var": "/private/var", "/tmp": "/private/tmp"][path],
                          destination == expected || destination == String(expected.dropFirst()) else { throw Failure.invalidRoot }
                } else if info.st_mode & S_IFMT != S_IFDIR { throw Failure.invalidRoot }
            }
        }
        try validateAncestors()
        if create { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
        try validateAncestors()
        let fd = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw Failure.io(errno) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == getuid(), info.st_mode & 0o077 == 0 else { close(fd); throw Failure.invalidRoot }
        descriptor = fd
        mutationAllowed = {
            try validateAncestors()
            var current = stat(), opened = stat()
            guard lstat(root.path, &current) == 0, fstat(fd, &opened) == 0,
                  current.st_mode & S_IFMT == S_IFDIR, current.st_uid == getuid(), current.st_mode & 0o077 == 0,
                  current.st_dev == opened.st_dev, current.st_ino == opened.st_ino else { throw Failure.invalidRoot }
        }
    }
    private init(adopting fd: Int32, mutationAllowed: @escaping () throws -> Void) throws {
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == getuid(), info.st_mode & 0o077 == 0 else { close(fd); throw Failure.invalidRoot }
        descriptor = fd
        self.mutationAllowed = mutationAllowed
    }
    deinit { close(descriptor) }

    func withExclusiveLock<T>(_ operation: () throws -> T) throws -> T {
        try mutationAllowed()
        let fd = openat(descriptor, ".retention.lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Failure.io(errno) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw Failure.io(errno) }
        try Self.verifyRegular(info)
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw Failure.io(errno) }
        defer { _ = flock(fd, LOCK_UN) }
        return try operation()
    }
    func contains(_ name: String) throws -> Bool {
        try Self.validateName(name)
        var info = stat()
        if fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 { return true }
        guard errno == ENOENT else { throw Failure.io(errno) }
        return false
    }
    func childDirectory(_ name: String, create: Bool = false) throws -> PrivateChatDirectory {
        try Self.validateName(name)
        if create { try mutationAllowed() }
        if create, mkdirat(descriptor, name, 0o700) != 0, errno != EEXIST { throw Failure.io(errno) }
        let fd = openat(descriptor, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw Failure.io(errno) }
        return try PrivateChatDirectory(adopting: fd) { [self] in
            try mutationAllowed()
            var current = stat(), opened = stat()
            guard fstatat(descriptor, name, &current, AT_SYMLINK_NOFOLLOW) == 0, fstat(fd, &opened) == 0,
                  current.st_mode & S_IFMT == S_IFDIR, current.st_mode & 0o077 == 0,
                  current.st_dev == opened.st_dev, current.st_ino == opened.st_ino else { throw Failure.invalidRoot }
        }
    }
    func synchronize() throws { guard fsync(descriptor) == 0 else { throw Failure.io(errno) } }
    func move(_ name: String, to destination: PrivateChatDirectory, expected: Snapshot) throws {
        try Self.validateName(name)
        try mutationAllowed(); try destination.mutationAllowed()
        guard try read(name) == expected else { throw Failure.changedFile }
        guard renameatx_np(descriptor, name, destination.descriptor, name, UInt32(RENAME_EXCL)) == 0 else { throw Failure.io(errno) }
        try synchronize(); try destination.synchronize()
        guard try destination.read(name) == expected else { throw Failure.changedFile }
    }
    func remove(_ name: String, expected: Snapshot) throws {
        try mutationAllowed()
        guard try read(name) == expected else { throw Failure.changedFile }
        guard unlinkat(descriptor, name, 0) == 0 else { throw Failure.io(errno) }
        try synchronize()
    }
    func removeEmptyDirectory(_ name: String) throws {
        try mutationAllowed()
        try Self.validateName(name)
        guard unlinkat(descriptor, name, AT_REMOVEDIR) == 0 else { throw Failure.io(errno) }
        try synchronize()
    }

    static func validateName(_ name: String) throws {
        guard !name.isEmpty, name != ".", name != "..", name.utf8.count <= 200,
              !name.contains("/"), !name.utf8.contains(0) else { throw Failure.invalidName }
    }
    private static func identity(_ info: stat) -> Identity {
        Identity(device: info.st_dev, inode: UInt64(info.st_ino), size: Int64(info.st_size),
            modifiedSeconds: Int64(info.st_mtimespec.tv_sec), modifiedNanos: Int64(info.st_mtimespec.tv_nsec))
    }
    private static func verifyRegular(_ info: stat) throws {
        guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_uid == getuid() else { throw Failure.unsafeFile }
    }
    func read(_ name: String, maximumBytes: Int = 8_000_000) throws -> Snapshot {
        try Self.validateName(name)
        let fd = openat(descriptor, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw Failure.io(errno) }
        defer { close(fd) }
        var before = stat()
        guard fstat(fd, &before) == 0 else { throw Failure.io(errno) }
        try Self.verifyRegular(before)
        guard before.st_size >= 0, before.st_size <= maximumBytes else { throw Failure.tooLarge }
        var data = Data(count: Int(before.st_size))
        try data.withUnsafeMutableBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.read(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw Failure.changedFile }
                offset += count
            }
        }
        var after = stat(), entry = stat()
        guard fstat(fd, &after) == 0, fstatat(descriptor, name, &entry, AT_SYMLINK_NOFOLLOW) == 0 else { throw Failure.changedFile }
        try Self.verifyRegular(after); try Self.verifyRegular(entry)
        guard Self.identity(before) == Self.identity(after), Self.identity(after) == Self.identity(entry) else { throw Failure.changedFile }
        return Snapshot(data: data, identity: Self.identity(after), sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
    }

    /// Caller must hold the retention store's exclusive transaction lease. Existing destinations require an exact snapshot.
    func writeAtomic(_ name: String, data: Data, replacing expected: Snapshot? = nil) throws {
        try mutationAllowed()
        try Self.validateName(name)
        guard data.count <= 8_000_000 else { throw Failure.tooLarge }
        let temporary = ".retention-write-" + UUID().uuidString
        let fd = openat(descriptor, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Failure.io(errno) }
        defer { close(fd); _ = unlinkat(descriptor, temporary, 0) }
        try data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.write(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw Failure.io(errno) }
                offset += count
            }
        }
        guard fsync(fd) == 0 else { throw Failure.io(errno) }
        if let expected {
            guard try read(name) == expected else { throw Failure.changedFile }
        } else {
            var info = stat()
            if fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 { throw Failure.changedFile }
            guard errno == ENOENT else { throw Failure.io(errno) }
        }
        try mutationAllowed()
        guard renameat(descriptor, temporary, descriptor, name) == 0 else { throw Failure.io(errno) }
        guard fsync(descriptor) == 0 else { throw Failure.io(errno) }
    }
}
