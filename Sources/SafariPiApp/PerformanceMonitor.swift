import AppKit
import Combine
import Foundation
import SafariPiCore
import SwiftUI

/// Two proc_pidinfo reads per 10s. No browser reads, screenshots, network or child processes.
@MainActor final class PerformanceMonitor: ObservableObject {
    @Published private(set) var latest: PerformanceRecord?
    @Published private(set) var logError: String?
    @Published var records: Bool { didSet { defaults.set(records, forKey: "SafaPi.performanceLogs") } }
    private let defaults: UserDefaults
    let log: PerformanceLog
    private var task: Task<Void, Never>?
    private var protection = ResourceProtection()
    init(defaults: UserDefaults = .standard, logFile: URL? = nil) {
        self.defaults = defaults
        self.log = PerformanceLog(file: logFile ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/SafariPi/Diagnostics/performance.jsonl"))
        records = defaults.object(forKey: "SafaPi.performanceLogs") as? Bool ?? true
    }
    func start(backend: PiRpcClient, tabs: SafariTabMonitor) {
        stop()
        task = Task { @MainActor [weak self, weak backend, weak tabs] in
            var previousApp: ProcessResourceSample?
            var previousBackend: ProcessResourceSample?
            var previousPID: Int32?
            var previousTime = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                guard let self, let backend, let tabs else { return }
                let now = ProcessInfo.processInfo.systemUptime
                let pid = backend.childPID
                let app = ProcessResourceSample.read(pid: ProcessInfo.processInfo.processIdentifier)
                let worker = pid.flatMap { ProcessResourceSample.read(pid: $0) }
                let appCPU = PerformanceMath.cpuPercent(previous: previousApp?.cpuNanoseconds, current: app?.cpuNanoseconds, seconds: now - previousTime)
                let workerCPU = pid == previousPID ? PerformanceMath.cpuPercent(previous: previousBackend?.cpuNanoseconds, current: worker?.cpuNanoseconds, seconds: now - previousTime) : nil
                let footprint = MemoryMetrics.currentProcess()?.physicalFootprintMB
                let workerRSS = worker.map { Double($0.residentBytes) / 1_048_576 }
                let totalCPU = appCPU.map { $0 + (workerCPU ?? 0) }
                let reason = previousApp == nil ? nil : self.protection.evaluate(cpuPercent: totalCPU, appFootprintMB: footprint, backendResidentMB: workerRSS)
                if let reason, tabs.companion.safetyPauseReason == nil { tabs.companion.suspendForPerformance(reason) }
                let row = PerformanceRecord(appCPU: appCPU, backendCPU: workerCPU, appFootprintMB: footprint, backendResidentMB: workerRSS,
                    activeReads: tabs.automaticActiveReads, workspaceReads: tabs.automaticWorkspaceReads,
                    pagePreparations: tabs.companion.sampleCount, lastReadMs: tabs.lastAutomaticReadMs, protection: tabs.companion.safetyPauseReason == nil ? nil : reason ?? "paused",
                    revisionChecks: tabs.companion.revisionChecks, lastPreparationMs: tabs.companion.lastPreparationMs)
                self.latest = row
                if self.records {
                    do { try self.log.append(row); self.logError = nil }
                    catch { self.logError = L10n.t("性能日志写入失败；已停止记录", "Failed to write performance log; logging paused", L10n.resolved(defaults: self.defaults)); self.records = false }
                }
                previousApp = app; previousBackend = worker; previousPID = pid; previousTime = now
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }
    func stop() { task?.cancel(); task = nil }
    func resetProtection() { protection = ResourceProtection() }
    func deleteLogs() {
        records = false
        do { try log.delete(); logError = nil } catch { logError = L10n.t("性能日志删除失败", "Failed to delete performance log", L10n.resolved(defaults: defaults)) }
    }
}

struct PerformanceSettingsView: View {
    @ObservedObject var monitor: PerformanceMonitor
    @ObservedObject var companion: ReadingCompanion
    @AppStorage(AppLanguage.defaultsKey) private var appLanguageRaw = AppLanguage.zhHans.rawValue
    private var lang: ResolvedAppLanguage { AppLanguage.from(raw: appLanguageRaw).resolved() }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let row = monitor.latest {
                Text(L10n.t("CPU：SafaPi \(percent(row.appCPU))，后端 \(percent(row.backendCPU))", "CPU: SafaPi \(percent(row.appCPU)), Backend \(percent(row.backendCPU))", lang))
                Text(L10n.t("整页准备请求 \(row.pagePreparations) 次，变更检查 \(row.revisionChecks) 次，最近准备 \(row.lastPreparationMs) ms（含缓存/失败请求）", "Preparations \(row.pagePreparations), revision checks \(row.revisionChecks), last \(row.lastPreparationMs) ms", lang))
                Text(L10n.t("内存：SafaPi \(mb(row.appFootprintMB))（物理占用）后端 \(mb(row.backendResidentMB))（RSS，含共享页）", "Memory: SafaPi \(mb(row.appFootprintMB)) physical, Backend \(mb(row.backendResidentMB)) RSS", lang))
            }
            Text(L10n.t("10 秒采样；CPU 100% = 一个核心。仅采样 SafaPi 与直接子进程，不含 Safari 或全机负载。", "10s sampling for SafaPi and direct backend process only (100% CPU = 1 core).", lang))
                .foregroundStyle(.secondary)
            Toggle(L10n.t("记录本地性能日志（不含内容）", "Write local performance log (no page content)", lang), isOn: $monitor.records)
            Text(L10n.t("最多两份 × 512 KiB；路径：~/Library/Application Support/SafariPi/Diagnostics/performance.jsonl。无上传。", "Max 2 x 512 KiB at ~/Library/Application Support/SafariPi/Diagnostics/performance.jsonl. Never uploaded.", lang))
                .foregroundStyle(.secondary).textSelection(.enabled)
            Text(L10n.t("连续约 30 秒 CPU ≥50% 或内存超预算（SafaPi 512 MiB / 后端 1 GiB），暂停自动读取。不会杀进程或中断显式聊天。", "Pauses automatic background reads if CPU >=50% for ~30s or memory budget is exceeded; never interrupts active chat.", lang))
                .foregroundStyle(.secondary)
            if let reason = companion.safetyPauseReason {
                Text(L10n.t("自动感知已保护性暂停：\(reason)", "Automatic reads paused for resource protection: \(reason)", lang)).foregroundStyle(.orange)
                Button(L10n.t("人工恢复自动读取", "Resume Automatic Reading", lang)) { monitor.resetProtection(); companion.resumeAfterPerformancePause() }
            }
            if let error = monitor.logError { Text(error).foregroundStyle(.orange) }
            Button(L10n.t("停止并删除性能日志", "Stop & Delete Performance Logs", lang)) { monitor.deleteLogs() }
        }.font(.caption2).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
    }
    private func percent(_ v: Double?) -> String { v.map { String(format: "%.1f%%", $0) } ?? L10n.t("采样中", "Sampling", lang) }
    private func mb(_ v: Double?) -> String { v.map { String(format: "%.1f MiB", $0) } ?? L10n.t("不可用", "N/A", lang) }
}
