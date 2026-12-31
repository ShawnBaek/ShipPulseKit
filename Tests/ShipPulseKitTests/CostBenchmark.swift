#if canImport(MetricKit) && !os(watchOS) && !os(tvOS) && !os(visionOS)
import Foundation
@_weakLinked import MetricKit
import ShipPulseKitCore
import Testing
@testable import ShipPulseKit

/// Prints what the SDK's own work costs, without CloudKit's part.
///
/// Off by default. Point `SHIPPULSE_BENCHMARK` at a folder of `MetricReport` JSON files, the
/// decompressed `report` field of `SPMetricSummary` records, and use a release build:
///
/// ```sh
/// SHIPPULSE_BENCHMARK=/path/to/reports swift test -c release -Xswiftc -enable-testing --filter CostBenchmark
/// ```
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SHIPPULSE_BENCHMARK"] != nil))
struct CostBenchmark {
    private let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHIPPULSE_BENCHMARK"] ?? "/")
    private let context = RecordContext(bundleIdentifier: "com.example.app", appVersion: "1", buildVersion: "1", osVersion: "27", deviceModel: "Mac")

    /// Reads the calling thread's CPU time, so other work on a busy Mac isn't counted.
    private func threadCPU() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6 }

    /// Prints the median and slowest thread CPU time of `body`.
    private func measure(_ name: String, runs: Int = 200, _ body: () throws -> Void) rethrows {
        var times: [Double] = []
        for _ in 0..<runs {
            let start = threadCPU()
            try body()
            times.append(threadCPU() - start)
        }
        times.sort()
        print("COST \(name): median \(times[runs / 2]) ms, max \(times[runs - 1]) ms")
    }

    /// The process's memory footprint now and at its highest, in kilobytes.
    private func footprint() -> (now: Int64, peak: Int64) {
        var info = task_vm_info_data_t()
        var size = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &size) }
        }
        return (Int64(info.phys_footprint) / 1024, info.ledger_phys_footprint_peak / 1024)
    }

    @available(iOS 27.0, macOS 27.0, *)
    @Test func reportMappingAndQueue() async throws {
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where file.pathExtension == "json" {
            let name = file.deletingPathExtension().lastPathComponent
            let report = try decodeMetricReport(Data(contentsOf: file))
            func record() -> PendingRecord {
                PayloadMapper.summaryRecord(
                    report: ReportMapper.dailyReport(from: report, receivedAt: Date()), rawJSON: try? JSONEncoder().encode(report),
                    begin: report.timeRange.start, end: report.timeRange.end, installID: "bench", context: context, now: Date()
                )
            }
            let before = footprint()
            _ = record()
            print("COST footprint \(name): \(before.now) KB before one mapping, \(footprint().now) KB after, peak \(footprint().peak) KB")
            measure("map \(name)") { _ = record() }
            let bytes = try JSONEncoder().encode(record())
            print("COST queue file \(name): \(bytes.count) bytes")
            measure("encode queue file \(name)") { _ = try? JSONEncoder().encode(record()) }
            measure("decode queue file \(name)") { _ = try? JSONDecoder().decode(PendingRecord.self, from: bytes) }

            for count in [0, 5, 60] {
                let directory = FileManager.default.temporaryDirectory.appending(path: "ShipPulseCost-\(UUID().uuidString)")
                defer { try? FileManager.default.removeItem(at: directory) }
                let suite = "ShipPulseCost-\(UUID().uuidString)"
                defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
                let container = DataContainer(directory: directory, maxAge: 3600, maxCount: 500, bundleIdentifier: nil, defaultsSuite: suite)
                try await container.enqueue(
                    (0..<count).map {
                        var copy = record()
                        copy.recordName += "-\($0)"
                        return copy
                    })
                let clock = ContinuousClock()
                var pending: [Duration] = []
                var check: [Duration] = []
                for _ in 0..<50 {
                    pending.append(try await clock.measure { _ = try await container.pending(limit: 100) })
                    check.append(await clock.measure { _ = await container.hasPendingFiles() })
                }
                print("COST queue of \(count) \(name): read \(pending.sorted()[25]), empty check \(check.sorted()[25]) (wall)")
            }
        }
        measure("signpost interval x1000") {
            for _ in 0..<1000 { Log.signposter.withIntervalSignpost("Benchmark") {} }
        }
        print("COST signposter enabled: \(Log.signposter.isEnabled)")
    }

    /// What ``Engine/start()`` runs on the main actor before it returns, plus reading the
    /// entitlements of this executable.
    @available(iOS 27.0, macOS 27.0, *)
    @MainActor @Test func start() throws {
        measure("create MetricManager and listeners", runs: 1) {
            let collector = MetricKitCollector(stateReportingDomains: [Schema.screenDomain])
            collector.startMetrics { _ in }
            collector.startDiagnostics { _ in }
        }
        measure("read entitlements") { _ = CloudKitEntitlements.ofRunningApp() }
        measure("check MetricKit symbols", runs: 1) { _ = MetricKitSupport.isAvailable }
    }
}
#endif
