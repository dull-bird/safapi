import Darwin
import Foundation
import Testing
@testable import SafariPiCore

struct PerformanceMetricsTests {
    @Test func cpuDeltaAndUnavailableSamplesAreHonest() {
        #expect(PerformanceMath.cpuPercent(previous: 1_000_000_000, current: 2_000_000_000, seconds: 10) == 10)
        #expect(PerformanceMath.cpuPercent(previous: nil, current: 1, seconds: 10) == nil)
        #expect(PerformanceMath.cpuPercent(previous: 2, current: 1, seconds: 10) == nil)
        #expect(PerformanceMath.cpuPercent(previous: 1, current: 2, seconds: 0) == nil)
        #expect(ProcessResourceSample.read(pid: getpid()) != nil)
        #expect(ProcessResourceSample.read(pid: -1) == nil)
    }
    @Test func protectionRequiresSustainedLoadAndResetsOnRecovery() {
        var gate = ResourceProtection()
        for _ in 0..<2 { #expect(gate.evaluate(cpuPercent: 60, appFootprintMB: 50, backendResidentMB: 100) == nil) }
        #expect(gate.evaluate(cpuPercent: 60, appFootprintMB: 50, backendResidentMB: 100) == "sustained_cpu")
        #expect(gate.evaluate(cpuPercent: 0, appFootprintMB: 50, backendResidentMB: 100) == nil)
        for _ in 0..<2 { #expect(gate.evaluate(cpuPercent: nil, appFootprintMB: 600, backendResidentMB: nil) == nil) }
        #expect(gate.evaluate(cpuPercent: nil, appFootprintMB: 600, backendResidentMB: nil) == "memory_budget")
    }
    @Test func telemetryRotatesHasPrivatePermissionsAndContainsOnlyMetrics() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let log = PerformanceLog(file: root.appendingPathComponent("performance.jsonl"), byteLimit: 700)
        let row = PerformanceRecord(appCPU: 1, backendCPU: nil, appFootprintMB: 50, backendResidentMB: 100, activeReads: 1, workspaceReads: 2, pagePreparations: 1, lastReadMs: 50, protection: nil)
        for _ in 0..<30 { try log.append(row) }
        for file in [log.file, log.file.appendingPathExtension("previous")] {
            let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
            #expect((attrs[.size] as? NSNumber)?.intValue ?? 701 <= 700)
            #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
            let line = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").first!
            _ = try JSONDecoder().decode(PerformanceRecord.self, from: Data(line.utf8))
        }
        try log.delete()
        #expect(!FileManager.default.fileExists(atPath: log.file.path))
    }
}
