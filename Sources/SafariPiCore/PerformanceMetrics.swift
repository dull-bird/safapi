import Darwin
import Foundation

public struct ProcessResourceSample: Sendable {
    public let cpuNanoseconds: UInt64
    public let residentBytes: UInt64
    public static func read(pid: Int32) -> Self? {
        guard pid > 0 else { return nil }
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { return nil }
        return Self(cpuNanoseconds: info.pti_total_user + info.pti_total_system, residentBytes: info.pti_resident_size)
    }
}

/// 100% means one fully occupied CPU core, not all cores. Nil is unavailable, never zero.
public enum PerformanceMath {
    public static func cpuPercent(previous: UInt64?, current: UInt64?, seconds: TimeInterval) -> Double? {
        guard let previous, let current, current >= previous, seconds > 0 else { return nil }
        return Double(current - previous) / 1_000_000_000 / seconds * 100
    }
}

public struct ResourceProtection: Sendable {
    private var cpuStrikes = 0
    private var memoryStrikes = 0
    public init() {}
    /// Three consecutive 10-second intervals; do not kill apps or retry automatically.
    public mutating func evaluate(cpuPercent: Double?, appFootprintMB: Double?, backendResidentMB: Double?) -> String? {
        cpuStrikes = (cpuPercent ?? 0) >= 50 ? cpuStrikes + 1 : 0
        memoryStrikes = ((appFootprintMB ?? 0) >= 512 || (backendResidentMB ?? 0) >= 1024) ? memoryStrikes + 1 : 0
        if memoryStrikes >= 3 { return "memory_budget" }
        if cpuStrikes >= 3 { return "sustained_cpu" }
        return nil
    }
}

/// Strictly typed telemetry: no URLs, titles, prompts, credentials or arbitrary log messages.
public struct PerformanceRecord: Codable, Sendable {
    public var time: Date
    public var appCPU: Double?
    public var backendCPU: Double?
    public var appFootprintMB: Double?
    public var backendResidentMB: Double?
    public var activeReads: Int
    public var workspaceReads: Int
    public var pagePreparations: Int
    public var lastReadMs: Int
    public var revisionChecks: Int
    public var lastPreparationMs: Int
    public var protection: String?
    public init(time: Date = Date(), appCPU: Double?, backendCPU: Double?, appFootprintMB: Double?, backendResidentMB: Double?, activeReads: Int, workspaceReads: Int, pagePreparations: Int, lastReadMs: Int, protection: String?, revisionChecks: Int = 0, lastPreparationMs: Int = 0) {
        self.time = time; self.appCPU = appCPU; self.backendCPU = backendCPU
        self.appFootprintMB = appFootprintMB; self.backendResidentMB = backendResidentMB
        self.activeReads = activeReads; self.workspaceReads = workspaceReads; self.pagePreparations = pagePreparations
        self.lastReadMs = lastReadMs; self.protection = protection
        self.revisionChecks = revisionChecks; self.lastPreparationMs = lastPreparationMs
    }
}

public struct PerformanceLog {
    public let file: URL
    public let byteLimit: Int
    public init(file: URL, byteLimit: Int = 512 * 1024) { self.file = file; self.byteLimit = byteLimit }
    public func append(_ record: PerformanceRecord) throws {
        let fm = FileManager.default
        let directory = file.deletingLastPathComponent()
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var data = try JSONEncoder().encode(record); data.append(10)
        let size = (try? fm.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue ?? 0
        if size + data.count > byteLimit {
            let previous = file.appendingPathExtension("previous")
            if fm.fileExists(atPath: previous.path) { try fm.removeItem(at: previous) }
            if fm.fileExists(atPath: file.path) { try fm.moveItem(at: file, to: previous) }
        }
        if !fm.fileExists(atPath: file.path) { fm.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd(); try handle.write(contentsOf: data)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
    public func delete() throws {
        for url in [file, file.appendingPathExtension("previous")] where FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
}
