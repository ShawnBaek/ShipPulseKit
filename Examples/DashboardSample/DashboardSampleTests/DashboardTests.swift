import CloudKit
import Foundation
import ShipPulseKitCore
import Testing

struct DashboardTests {
    private let day = Date(timeIntervalSince1970: 1_735_689_600)

    @Test func chartSelectionSnapsToTheNearestUTCMidnight() {
        #expect(DashboardMetrics.nearestChartDay(to: day.addingTimeInterval(-1)) == day)
        #expect(DashboardMetrics.nearestChartDay(to: day.addingTimeInterval(43_199)) == day)
        #expect(DashboardMetrics.nearestChartDay(to: day.addingTimeInterval(43_200)) == day.addingTimeInterval(86_400))
    }

    @Test func validatesCountTotalsPerApplicationAndScreen() throws {
        func row(_ id: String, app: String, screen: String, count: Int) -> MetricReportRow {
            let buckets = [Histogram.Bucket(start: 0, end: 10, count: count)]
            let metrics = MetricSummary(histograms: [.hangTime: Histogram(buckets: buckets)])
            let state = StateSummary(domain: Schema.screenDomain, label: screen, durationSeconds: 1, metrics: metrics)
            return MetricReportRow(recordName: id, bundleID: app, start: day,
                                   report: DailyReport(overall: MetricSummary(), states: [state]))
        }
        let full = row("1", app: "a", screen: "Feed", count: .max)
        let other = row("2", app: "b", screen: "Feed", count: 1)
        let detail = row("3", app: "a", screen: "Detail", count: 1)
        let valid = try ReportDataset(source: "", rows: [full, full, other, detail]).validatingCounts()
        #expect(valid.rows.count == 3)
        let extra = row("4", app: "a", screen: "Feed", count: 1)
        #expect(throws: DecodingError.self) { try ReportDataset(source: "", rows: [full, extra]).validatingCounts() }
        let invalid = row("5", app: "a", screen: "Feed", count: -1)
        #expect(throws: DecodingError.self) { try ReportDataset(source: "", rows: [invalid]).validatingCounts() }
    }

    @Test func mergesLaunchSamplesAndWeightsHitchTimeAcrossReports() throws {
        func row(_ id: String, _ start: Double, _ count: Int, _ animation: Double, _ hitch: Double) -> MetricReportRow {
            let histogram = Histogram(buckets: [.init(start: start, end: start + 10, count: count)])
            let metrics = MetricSummary(histograms: [.timeToFirstDraw: histogram], values: [.animationSeconds: animation, .hitchSeconds: hitch])
            return MetricReportRow(recordName: id, bundleID: "app", start: day, report: DailyReport(overall: metrics))
        }
        let slow = row("slow", 400, 1, 10, 1)
        let fast = row("fast", 100, 9, 90, 1)
        let dataset = ReportDataset(source: "Test", rows: [slow, fast, fast])
        let metrics = DashboardMetrics(dataset: dataset, app: "app", range: .week)
        #expect(metrics.total.deviceCount == 2)
        #expect(metrics.days.count == 1)
        #expect(abs((try #require(TrendMetric.launch.value(metrics.total))) - 105.5556) < 0.001)
        #expect(TrendMetric.hitches.value(metrics.total) == 20)
        #expect(TrendMetric.memory.value(metrics.total) == nil)
    }

    @Test func rangeUsesTheSelectedAppsLastReportAndOnlyScreenStates() {
        func row(_ id: String, _ app: String, _ offset: Double) -> MetricReportRow {
            let states = [StateSummary(domain: Schema.screenDomain, label: "Timeline", durationSeconds: 3, metrics: MetricSummary()),
                          StateSummary(domain: "experiment", label: "Control", durationSeconds: 3, metrics: MetricSummary())]
            return MetricReportRow(recordName: id, bundleID: app, start: day.addingTimeInterval(offset * 86_400),
                                   report: DailyReport(overall: MetricSummary(), states: states))
        }
        let dataset = ReportDataset(source: "Test", rows: [row("old", "a", -7), row("first", "a", -6), row("last", "a", 0), row("other", "b", 31)])
        let metrics = DashboardMetrics(dataset: dataset, app: "a", range: .week)
        #expect(metrics.total.deviceCount == 2)
        #expect(metrics.screens.map(\.key) == ["Timeline"])
    }

    @Test func importsDecodedMixedRecordExports() async throws {
        let report = DailyReport(overall: MetricSummary(values: [.peakMemoryMB: 123]))
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(report))
        let fields: [String: Any] = ["bundleID": "app", "timeBegin": "2025-01-01T00:00:00.123456Z", "summary": object]
        let records: [[String: Any]] = [["recordType": "SPActiveDay"], ["recordType": "SPMetricSummary", "recordName": "summary-1", "fields": fields]]
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        try JSONSerialization.data(withJSONObject: ["records": records]).write(to: file)
        let dataset = try await ReportSource.file(file).load()
        #expect(dataset.rows.count == 1)
        #expect(dataset.rows.first?.report == report)
    }

    @Test func readsCompressedInlineAndAssetSummaries() throws {
        let report = DailyReport(overall: MetricSummary(values: [.peakMemoryMB: 42]))
        let json = try JSONEncoder().encode(report)
        let data = try (json as NSData).compressed(using: .zlib) as Data
        let record = CKRecord(recordType: Schema.RecordType.metricSummary.rawValue)
        record["bundleID"] = "app" as CKRecordValue
        record["timeBegin"] = day as CKRecordValue
        record["summary"] = data as CKRecordValue
        #expect(try ReportSource.row(from: record).report == report)
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try data.write(to: file)
        record["summary"] = nil
        record["summaryAsset"] = CKAsset(fileURL: file)
        #expect(try ReportSource.row(from: record).report == report)
    }
}
