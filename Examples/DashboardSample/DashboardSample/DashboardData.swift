import Foundation
import ShipPulseKitCore

struct MetricReportRow: Sendable {
    let recordName: String
    let bundleID: String
    let start: Date
    let report: DailyReport
}

struct ReportDataset: Sendable {
    let source: String
    let rows: [MetricReportRow]
    let applications: [String]

    init(source: String, rows: [MetricReportRow]) {
        self.source = source
        // CloudKit retries and repeated export entries carry the same record name.
        self.rows = Dictionary(rows.map { ($0.recordName, $0) }, uniquingKeysWith: { _, last in last })
            .values.sorted { $0.start < $1.start }
        applications = Set(self.rows.map(\.bundleID)).sorted()
    }

    func validatingCounts() throws -> Self {
        struct Group: Hashable {
            let app: String
            let screen: String?
        }

        // A valid all-dates total also bounds every daily or filtered total for the group.
        var groups: [Group: CountTotals] = [:]
        for row in rows {
            try groups[Group(app: row.bundleID, screen: nil), default: CountTotals()].add(row.report.overall)
            for state in row.report.states where state.domain == Schema.screenDomain {
                try groups[Group(app: row.bundleID, screen: state.label), default: CountTotals()].add(state.metrics)
            }
        }
        return self
    }
}

private struct CountTotals {
    var histogramCounts: [MetricKey: Int] = [:]
    var counters: [MetricKey: Int] = [:]

    mutating func add(_ summary: MetricSummary) throws {
        for (key, histogram) in summary.histograms {
            for bucket in histogram.buckets {
                try Self.add(bucket.count, to: &histogramCounts[key, default: 0])
            }
        }
        for (key, count) in summary.counts {
            try Self.add(count, to: &counters[key, default: 0])
        }
    }

    private static func add(_ count: Int, to total: inout Int) throws {
        let (sum, overflow) = total.addingReportingOverflow(count)
        guard count >= 0, !overflow else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Metric counts must be nonnegative and their sum must fit in an integer."))
        }
        total = sum
    }
}

enum ReportRange: String, CaseIterable {
    case week = "7 days", month = "30 days", all = "All dates"

    var days: Int? {
        switch self {
        case .week: 7
        case .month: 30
        case .all: nil
        }
    }
}

struct DashboardMetrics {
    struct Day: Identifiable {
        let id: Date
        let metrics: GroupAggregate
    }

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .gmt
        return calendar
    }()

    let total: GroupAggregate
    let days: [Day]
    let screens: [GroupAggregate]

    static func nearestChartDay(to date: Date) -> Date {
        calendar.startOfDay(for: date.addingTimeInterval(43_200))
    }

    init(dataset: ReportDataset, app: String, range: ReportRange) {
        let rows = dataset.rows.filter { $0.bundleID == app }
        var start = Date.distantPast
        if let last = rows.last, let count = range.days {
            let end = Self.calendar.startOfDay(for: last.start)
            start = Self.calendar.date(byAdding: .day, value: 1 - count, to: end) ?? end
        }
        let selected = rows.filter { $0.start >= start }
        var total = GroupAggregate(key: "overall")
        var daily: [Date: GroupAggregate] = [:]
        for row in selected {
            total.add(row.report.overall)
            let day = Self.calendar.startOfDay(for: row.start)
            daily[day, default: GroupAggregate(key: "day")].add(row.report.overall)
        }
        self.total = total
        days = daily.map { Day(id: $0.key, metrics: $0.value) }.sorted { $0.id < $1.id }
        screens = Aggregation.byState(selected.map(\.report), domain: Schema.screenDomain)
    }
}

enum TrendMetric: String, CaseIterable {
    case launch = "Launch p50", hitches = "Hitch rate", memory = "Peak memory"

    var unit: String {
        switch self {
        case .launch: "ms"
        case .hitches: "ms/s"
        case .memory: "MB"
        }
    }

    func value(_ group: GroupAggregate) -> Double? {
        switch self {
        case .launch: group.percentile(0.5, of: .timeToFirstDraw)
        case .hitches: group.hitchRatio.map { $0 * 1_000 }
        case .memory: group.samples[.peakMemoryMB]?.max()
        }
    }
}
