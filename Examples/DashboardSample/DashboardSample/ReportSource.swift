import CloudKit
import Foundation
import Security
import ShipPulseKitCore

enum ReportSource {
    case demo
    case file(URL)
    case cloud(container: String, bundleID: String)

    // CKContainer can terminate a process that lacks the iCloud entitlement.
    static var signedContainers: [String] {
        guard let task = SecTaskCreateFromSelf(nil),
              let services = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-services" as CFString, nil) as? [String],
              services.contains("CloudKit"),
              let identifiers = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-container-identifiers" as CFString, nil) as? [String]
        else { return [] }
        return identifiers.filter { $0.hasPrefix("iCloud.") }.sorted()
    }

    @concurrent func load() async throws -> ReportDataset {
        switch self {
        case .demo:
            return .demo
        case .file(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let envelope = try JSONDecoder().decode(Export.self, from: Data(contentsOf: url))
            return try ReportDataset(source: url.lastPathComponent, rows: envelope.records.compactMap(\.row)).validatingCounts()
        case .cloud(let id, let bundleID):
            guard Self.signedContainers.contains(id) else { throw ReadError.containerUnavailable }
            let db = CKContainer(identifier: id).publicCloudDatabase
            let today = DashboardMetrics.calendar.startOfDay(for: .now)
            let start = today.addingTimeInterval(-29 * 86_400)
            let query = CKQuery(recordType: Schema.RecordType.metricSummary.rawValue,
                                predicate: NSPredicate(format: "%K == %@ AND %K >= %@", Schema.Field.bundleID.rawValue,
                                                       bundleID, Schema.Field.timeBegin.rawValue, start as NSDate))
            // Older containers only have inline fields. Fetch assets just for records that need them.
            let keys = [Schema.Field.bundleID, .timeBegin, .summary].map(\.rawValue)
            var page = try await db.records(matching: query, desiredKeys: keys, resultsLimit: 100)
            var rows: [MetricReportRow] = []
            while true {
                try Task.checkCancellation()
                var assetIDs: [CKRecord.ID] = []
                for (id, match) in page.matchResults {
                    let record = try match.get()
                    if record[Schema.Field.summary.rawValue] == nil {
                        assetIDs.append(id)
                    } else {
                        rows.append(try Self.row(from: record))
                    }
                }
                if !assetIDs.isEmpty {
                    let matches = try await db.records(for: assetIDs, desiredKeys: keys + [Schema.Field.summaryAsset.rawValue])
                    for id in assetIDs {
                        guard let match = matches[id] else { throw ReadError.incomplete(id.recordName) }
                        rows.append(try Self.row(from: match.get()))
                    }
                }
                guard let cursor = page.queryCursor else { break }
                page = try await db.records(continuingMatchFrom: cursor, desiredKeys: keys, resultsLimit: 100)
            }
            return try ReportDataset(source: id, rows: rows).validatingCounts()
        }
    }

    static func row(from record: CKRecord) throws -> MetricReportRow {
        let name = record.recordID.recordName
        guard let app = record[Schema.Field.bundleID.rawValue] as? String,
              let start = record[Schema.Field.timeBegin.rawValue] as? Date else { throw ReadError.incomplete(name) }
        let bytes: Data
        if let inline = record[Schema.Field.summary.rawValue] as? Data {
            bytes = inline
        } else if let asset = record[Schema.Field.summaryAsset.rawValue] as? CKAsset, let url = asset.fileURL {
            bytes = try Data(contentsOf: url)
        } else {
            throw ReadError.incomplete(name)
        }
        let json = (try? (bytes as NSData).decompressed(using: .zlib) as Data) ?? bytes
        let report = try JSONDecoder().decode(DailyReport.self, from: json)
        return MetricReportRow(recordName: name, bundleID: app, start: start, report: report)
    }

    private enum ReadError: LocalizedError {
        case containerUnavailable, incomplete(String)

        var errorDescription: String? {
            switch self {
            case .containerUnavailable: "Sign the sample with the CloudKit container you want to read."
            case .incomplete(let name): "Metric report ‘\(name)’ is missing its summary, app ID, or start date."
            }
        }
    }
}

private struct Export: Decodable {
    let records: [Entry]

    struct Entry: Decodable {
        let row: MetricReportRow?

        private enum Keys: String, CodingKey { case recordType, recordName, fields }
        private enum Fields: String, CodingKey { case bundleID, timeBegin, summary }

        init(from decoder: any Decoder) throws {
            let record = try decoder.container(keyedBy: Keys.self)
            guard try record.decode(String.self, forKey: .recordType) == Schema.RecordType.metricSummary.rawValue else {
                row = nil
                return
            }
            let fields = try record.nestedContainer(keyedBy: Fields.self, forKey: .fields)
            let timestamp = try fields.decode(String.self, forKey: .timeBegin)
            let start = (try? Date(timestamp, strategy: .iso8601)) ??
                (try? Date(timestamp, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            guard let start else {
                throw DecodingError.dataCorruptedError(forKey: .timeBegin, in: fields, debugDescription: "Expected an ISO 8601 timestamp.")
            }
            row = try MetricReportRow(recordName: record.decode(String.self, forKey: .recordName),
                                      bundleID: fields.decode(String.self, forKey: .bundleID),
                                      start: start, report: fields.decode(DailyReport.self, forKey: .summary))
        }
    }
}
