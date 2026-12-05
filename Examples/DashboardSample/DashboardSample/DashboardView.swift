import Charts
import OSLog
import ShipPulseKitCore
import SwiftUI
import UniformTypeIdentifiers

struct DashboardView: View {
    private static let logger = Logger(subsystem: "com.example.shippulse.dashboard", category: "Reports")

    private struct Request {
        let source: ReportSource
        let id = UUID()
    }

    @State private var dataset = ReportDataset.demo
    @State private var app = ReportDataset.demo.applications.first ?? ""
    @State private var range = ReportRange.all
    @State private var request: Request?
    @State private var importing = false
    @State private var connecting = false
    @State private var errorMessage: String?

    var body: some View {
        let metrics = DashboardMetrics(dataset: dataset, app: app, range: range)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Performance overview").font(.largeTitle.bold())
                        Text([app, dataset.source].filter { !$0.isEmpty }.joined(separator: "  ·  "))
                            .foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Spacer()
                    Picker("Reporting period", selection: $range) {
                        ForEach(ReportRange.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }

                if metrics.days.isEmpty {
                    ContentUnavailableView("No metric reports", systemImage: "chart.xyaxis.line",
                                           description: Text("Open an export with SPMetricSummary records or select a different app."))
                        .frame(minHeight: 340)
                } else {
                    HStack(spacing: 14) {
                        MetricCard(title: "Median launch", symbol: "timer", tint: .blue,
                                   value: formatted(TrendMetric.launch.value(metrics.total), precision: 1), unit: "ms")
                        MetricCard(title: "Recorded hangs", symbol: "pause.circle", tint: .orange,
                                   value: metrics.total.histograms[.hangTime]?.totalCount.formatted() ?? "—", unit: "")
                        MetricCard(title: "Animation hitch rate", symbol: "waveform.path", tint: .teal,
                                   value: formatted(TrendMetric.hitches.value(metrics.total), precision: 1), unit: "ms/s")
                    }
                    TrendPanel(days: metrics.days)
                    ScreenPanel(groups: metrics.screens)
                    Text("\(metrics.total.deviceCount) metric reports · Grouped by UTC report start date")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(28).frame(maxWidth: 1280)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 760, minHeight: 560)
        .toolbar {
            if dataset.applications.count > 1 {
                Picker("Application", selection: $app) {
                    ForEach(dataset.applications, id: \.self) { Text($0) }
                }
            }
            if request != nil {
                ProgressView().controlSize(.small).accessibilityLabel("Loading reports")
            }
            Button("Open Export…", systemImage: "folder") { importing = true }
                .keyboardShortcut("o").help("Open a decoded ShipPulse JSON export")
            Menu("Data source", systemImage: "externaldrive") {
                Button("Sample data") { request = Request(source: .demo) }
                Button("CloudKit…") { connecting = true }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url): request = Request(source: .file(url))
            case .failure(let error): errorMessage = error.localizedDescription
            }
        }
        .onOpenURL { if $0.isFileURL { request = Request(source: .file($0)) } }
        .sheet(isPresented: $connecting) {
            CloudConnection { source in request = Request(source: source) }
        }
        .task(id: request?.id) {
            guard let request else { return }
            do {
                let loaded = try await request.source.load()
                try Task.checkCancellation()
                dataset = loaded
                app = loaded.applications.first ?? ""
                range = .all
                Self.logger.info("Loaded \(loaded.rows.count, privacy: .public) metric reports")
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
            }
            if self.request?.id == request.id { self.request = nil }
        }
        .alert("Couldn’t load reports", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }
}

private func formatted(_ value: Double?, precision: Int = 0) -> String {
    value?.formatted(.number.precision(.fractionLength(precision))) ?? "—"
}

private struct MetricCard: View {
    let title: String
    let symbol: String
    let tint: Color
    let value: String
    let unit: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label { Text(title).font(.headline) } icon: { Image(systemName: symbol).foregroundStyle(tint) }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value).font(.system(.largeTitle, design: .rounded).weight(.semibold)).monospacedDigit()
                Text(unit).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).dashboardPanel()
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    func dashboardPanel() -> some View {
        padding(18)
            .background(.background, in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary) }
    }
}

private struct TrendPanel: View {
    let days: [DashboardMetrics.Day]
    @State private var metric = TrendMetric.launch
    @State private var selection: Date?

    // Start a new line after any missing UTC day. A standalone point still shows a measurement.
    private struct Point: Identifiable {
        let id: Date
        let value: Double
        let segment: Int
    }

    private var points: [Point] {
        var result: [Point] = []
        var segment = 0
        let calendar = DashboardMetrics.calendar
        for day in days {
            guard let value = metric.value(day.metrics) else { continue }
            if let last = result.last, calendar.dateComponents([.day], from: last.id, to: day.id).day != 1 { segment += 1 }
            result.append(Point(id: day.id, value: value, segment: segment))
        }
        return result
    }

    var body: some View {
        let points = self.points
        let selected = selection.flatMap { date in
            let day = DashboardMetrics.nearestChartDay(to: date)
            return points.first { $0.id == day }
        }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Daily performance").font(.title3.weight(.semibold))
                Spacer()
                Picker("Trend metric", selection: $metric) {
                    ForEach(TrendMetric.allCases, id: \.self) { Text($0.rawValue) }
                }.labelsHidden().fixedSize()
            }
            if let first = days.first?.id, let last = days.last?.id, !points.isEmpty {
                Chart {
                    ForEach(points) { point in
                        LineMark(x: .value("Day", point.id), y: .value(metric.unit, point.value),
                                 series: .value("Continuous period", point.segment))
                            .foregroundStyle(.blue).lineStyle(StrokeStyle(lineWidth: 2))
                        PointMark(x: .value("Day", point.id), y: .value(metric.unit, point.value))
                            .foregroundStyle(.blue).symbolSize(32)
                    }
                    if let selected {
                        RuleMark(x: .value("Selected day", selected.id))
                            .foregroundStyle(.secondary).lineStyle(StrokeStyle(dash: [3, 3]))
                    }
                }
                .chartXScale(domain: first.addingTimeInterval(-43_200)...last.addingTimeInterval(43_200))
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 6)) { AxisTick(); AxisValueLabel(format: .dateTime.month(.abbreviated).day()) } }
                .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) }
                .chartYAxisLabel(metric.unit)
                .chartXSelection(value: $selection)
                .environment(\.timeZone, .gmt)
                .frame(height: 154)
                if let point = selection == nil ? points.last : selected {
                    HStack(spacing: 5) {
                        Image(systemName: "circle.fill").font(.system(size: 7)).foregroundStyle(.blue)
                        Text(point.id, format: .dateTime.month(.abbreviated).day()).environment(\.timeZone, .gmt)
                        Text("·")
                        Text("\(formatted(point.value, precision: metric == .memory ? 0 : 1)) \(metric.unit)")
                            .monospacedDigit()
                    }.font(.caption).foregroundStyle(.secondary)
                }
            } else {
                ContentUnavailableView("No measurements", systemImage: "chart.xyaxis.line",
                                       description: Text("This period has no samples for \(metric.rawValue.lowercased())."))
                    .frame(height: 172)
            }
        }
        .dashboardPanel()
    }
}

private struct ScreenPanel: View {
    let groups: [GroupAggregate]
    @State private var ranking = Ranking.hangs

    private enum Ranking: String, CaseIterable {
        case hangs = "Hangs", hitches = "Hitch rate"
        func value(_ group: GroupAggregate) -> Double? {
            switch self {
            case .hangs: group.histograms[.hangTime].map { Double($0.totalCount) }
            case .hitches: TrendMetric.hitches.value(group)
            }
        }
    }

    private struct Row: Identifiable {
        let id: String
        let value: Double
    }

    private var rankedRows: [Row] {
        var rows: [Row] = []
        for group in groups {
            if let value = ranking.value(group) {
                rows.append(Row(id: group.key, value: value))
            }
        }
        return rows.sorted { lhs, rhs in
            if lhs.value == rhs.value { return lhs.id < rhs.id }
            return lhs.value > rhs.value
        }
    }

    var body: some View {
        let rows = rankedRows
        let shown = Array(rows.prefix(6))
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Screen responsiveness").font(.title3.weight(.semibold))
                Spacer()
                Picker("Rank screens by", selection: $ranking) {
                    ForEach(Ranking.allCases, id: \.self) { Text($0.rawValue) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if shown.isEmpty {
                ContentUnavailableView("No screen measurements", systemImage: "rectangle.on.rectangle",
                                       description: Text("Screen measurements appear when MetricKit reports a labeled screen state."))
                    .frame(minHeight: 100)
            } else {
                Grid(horizontalSpacing: 16, verticalSpacing: 7) {
                    ForEach(shown) { row in
                        GridRow {
                            Text(row.id).lineLimit(1).truncationMode(.middle).help(row.id)
                                .frame(maxWidth: 220, alignment: .leading).gridColumnAlignment(.leading)
                            Chart {
                                BarMark(x: .value(ranking.rawValue, row.value), y: .value("Screen", row.id), height: .fixed(9))
                                    .cornerRadius(4).foregroundStyle(ranking == .hangs ? Color.orange : Color.teal)
                            }
                            .chartXAxis(.hidden).chartYAxis(.hidden)
                            .chartXScale(domain: 0...max(1, shown.first?.value ?? 1))
                            .frame(height: 20).accessibilityHidden(true)
                            Text(formatted(row.value, precision: ranking == .hangs ? 0 : 1) + (ranking == .hitches ? " ms/s" : ""))
                                .monospacedDigit().gridColumnAlignment(.trailing)
                        }.accessibilityElement(children: .combine)
                    }
                }
                if rows.count > shown.count {
                    Text("Top \(shown.count) of \(rows.count) measured screens").font(.caption).foregroundStyle(.secondary)
                }
            }
        }.dashboardPanel()
    }
}

private struct CloudConnection: View {
    @Environment(\.dismiss) private var dismiss
    @State private var containerID = ReportSource.signedContainers.first ?? ""
    @State private var appID = ""
    let connect: (ReportSource) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Read from CloudKit").font(.title2.bold())
            if containerID.isEmpty {
                Text("In Xcode, add the iCloud capability with CloudKit to the sample target, select your app’s container, and sign the sample with its team.")
            } else {
                Picker("Container", selection: $containerID) {
                    ForEach(ReportSource.signedContainers, id: \.self) { Text($0) }
                }
                TextField("Reporting app bundle ID", text: $appID)
                Text("Reads the last 30 days of metric summaries from this container’s public database.").foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button(containerID.isEmpty ? "Done" : "Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if !containerID.isEmpty {
                    Button("Load reports") {
                        connect(.cloud(container: containerID, bundleID: appID.trimmingCharacters(in: .whitespacesAndNewlines)))
                        dismiss()
                    }.disabled(appID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).keyboardShortcut(.defaultAction)
                }
            }
        }.padding(24).frame(width: 420)
    }
}

#Preview { DashboardView() }
