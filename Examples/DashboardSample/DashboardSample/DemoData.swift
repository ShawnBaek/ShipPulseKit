import Foundation
import ShipPulseKitCore

extension ReportDataset {
    static let demo: ReportDataset = {
        let calendar = DashboardMetrics.calendar
        let end = calendar.startOfDay(for: Date())
        var rows: [MetricReportRow] = []
        let launch = [368, 354, 359, 342, 338, 354, 381, 366, 349, 335, 329, 338, 321, 314]
        for (index, time) in launch.enumerated() {
            guard let day = calendar.date(byAdding: .day, value: index - launch.count + 1, to: end) else { continue }
            let states = ["Timeline", "Photo detail", "Map", "Settings"].enumerated().map { offset, name in
                let animation = Double(240 - 55 * offset + index * 3)
                let hitch = animation * Double(10 - 3 * offset + index % 4) / 1_000
                let count = (index + offset) % (offset + 2) == 0 ? 4 - offset : 0
                let hangs = Histogram(buckets: [.init(start: 300, end: 350, count: count)])
                return StateSummary(domain: Schema.screenDomain, label: name, durationSeconds: animation,
                                    metrics: MetricSummary(histograms: [.hangTime: hangs],
                                                           values: [.animationSeconds: animation, .hitchSeconds: hitch]))
            }
            let launchTimes = Histogram(buckets: [.init(start: Double(time - 10), end: Double(time + 10), count: 16)])
            let hangTimes = states.compactMap { $0.metrics.histograms[.hangTime] }.reduce(Histogram()) { $0.merged(with: $1) }
            let overall = MetricSummary(histograms: [.timeToFirstDraw: launchTimes, .hangTime: hangTimes],
                                        values: [.animationSeconds: states.compactMap { $0.metrics.values[.animationSeconds] }.reduce(0, +),
                                                 .hitchSeconds: states.compactMap { $0.metrics.values[.hitchSeconds] }.reduce(0, +),
                                                 .peakMemoryMB: Double(240 + (index * 7) % 53)])
            rows.append(MetricReportRow(recordName: "demo-\(index)", bundleID: "com.example.fieldnotes",
                                        start: day, report: DailyReport(overall: overall, states: states)))
        }
        return ReportDataset(source: "Sample data", rows: rows)
    }()
}
