import CloudKit
import Foundation
import os
import ShipPulseKitCore
import ShipPulseKitObjC

/// Sampling rates the ShipPulse app publishes for an app in its `SPConfig` record.
struct RemoteSamplingConfig: Sendable, Equatable {
    var sampleRate: Double
    var diagnosticSampleRate: Double
}

/// Successful saves from a request interrupted by a transport failure.
struct InterruptedUpload: Error {
    let accepted: [String]
    let retryAfter: TimeInterval?
    /// What stopped the request, for the log: a CloudKit error code, never record contents.
    var reason = "transport failure"
}

/// The transport that delivers queued records.
///
/// ``Engine`` talks only to this protocol, so tests and future transports don't need
/// CloudKit. ``CloudKitUploader`` is the production implementation.
protocol RecordUploading: Sendable {
    /// Whether uploads can be attempted right now.
    ///
    /// - Returns: `true` when the transport is reachable.
    func isAvailable() async -> Bool
    /// Uploads records.
    ///
    /// - Parameter records: The records to save.
    /// - Returns: Names of the records that were accepted. Only these leave the queue.
    /// - Throws: A transport error when the whole batch failed.
    func upload(_ records: [PendingRecord]) async throws -> [String]
    /// Reads the app's `SPConfig` record.
    ///
    /// - Parameter bundleID: The app's bundle identifier.
    /// - Returns: The published rates, or `nil` if the ShipPulse app hasn't written any.
    func fetchSamplingConfig(bundleID: String) async -> RemoteSamplingConfig?
}

/// Saves records to the public database of the app's CloudKit container.
struct CloudKitUploader: RecordUploading {
    private let container: CKContainer
    private let database: CKDatabase

    /// Opens the configured container.
    ///
    /// Without an entitlement, `CKContainer` raises an exception on macOS and traps on iOS,
    /// and nothing can catch a trap. So the entitlements are checked first and CloudKit isn't
    /// touched unless they allow the container. `SPKCatchException` remains for exceptions
    /// CloudKit raises for any other reason.
    ///
    /// - Parameters:
    ///   - configuration: Supplies the container identifier.
    ///   - entitlements: The app's entitlements, or `nil` when it has none. Tests pass their own.
    /// - Throws: ``ShipPulseKitError`` with code ``ShipPulseKitError/Code/iCloudContainerUnavailable``.
    init(
        configuration: Configuration,
        entitlements: CloudKitEntitlements? = CloudKitEntitlements.ofRunningApp()
    ) throws(ShipPulseKitError) {
        guard let entitlements else {
            throw .iCloudContainerUnavailable(
                containerIdentifier: configuration.containerIdentifier,
                reason: "the app's executable has no entitlements"
            )
        }
        if let problem = entitlements.problem(opening: configuration.containerIdentifier) {
            throw .iCloudContainerUnavailable(containerIdentifier: configuration.containerIdentifier, reason: problem)
        }
        var resolved: CKContainer?
        let exception = SPKCatchException {
            resolved = configuration.containerIdentifier.map(CKContainer.init(identifier:)) ?? CKContainer.default()
        }
        guard exception == nil, let container = resolved else {
            throw .iCloudContainerUnavailable(
                containerIdentifier: configuration.containerIdentifier,
                reason: exception?.reason ?? "no iCloud container entitlement"
            )
        }
        self.container = container
        self.database = container.publicCloudDatabase
    }

    /// Whether the device is signed in to iCloud.
    ///
    /// Writing to a public database still requires an iCloud account, so records stay
    /// queued until there is one.
    func isAvailable() async -> Bool {
        do {
            let status = try await container.accountStatus()
            if status != .available { Log.upload.notice("Uploads wait for an iCloud account (status \(status.rawValue, privacy: .public)).") }
            return status == .available
        } catch {
            Log.upload.error("Couldn't read the iCloud account status: \(Self.describe(error), privacy: .public)")
            return false
        }
    }

    /// A log-safe description of an upload error: the CloudKit code, not the message, which
    /// can quote record names.
    static func describe(_ error: any Error) -> String {
        guard let error = error as? CKError else {
            let error = error as NSError
            return "\(error.domain) \(error.code)"
        }
        var text = "CKError \(error.code.rawValue)"
        if let retry = error.retryAfterSeconds { text += ", retry after \(Int(retry))s" }
        return text
    }

    typealias SaveResults = [CKRecord.ID: Result<CKRecord, any Error>]

    func upload(_ records: [PendingRecord]) async throws -> [String] {
        try await Self.uploadSplitting(records) { records in
            let (results, _) = try await database.modifyRecords(
                saving: records, deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: false
            )
            return results
        }
    }

    /// A batch size error can come from the combined request or a single payload.
    /// Only a successful per-record save acknowledges the queued bytes.
    static func uploadSplitting(
        _ records: [PendingRecord],
        send: ([CKRecord]) async throws -> SaveResults
    ) async throws -> [String] {
        var accepted: [String] = []
        do {
            try await uploadBatch(records, accepted: &accepted, send: send)
        } catch {
            throw InterruptedUpload(accepted: accepted, retryAfter: (error as? CKError)?.retryAfterSeconds, reason: describe(error))
        }
        return accepted
    }

    private static func uploadBatch(
        _ records: [PendingRecord], accepted: inout [String],
        send: ([CKRecord]) async throws -> SaveResults
    ) async throws {
        guard let first = records.first else { return }
        let results: SaveResults
        do {
            results = try await saveResolvingConflicts(records.map(makeRecord), send: send)
        } catch let error as CKError {
            if let interruption = transportFailure(error) { throw interruption }
            guard isSizeLimit(error, records: records) else { throw error }
            if records.count == 1 {
                if try await saveWithAssets(first, send: send) { accepted.append(first.recordName) }
                return
            }
            let middle = records.count / 2
            try await uploadBatch(Array(records[..<middle]), accepted: &accepted, send: send)
            try await uploadBatch(Array(records[middle...]), accepted: &accepted, send: send)
            return
        }

        var oversized: [PendingRecord] = []
        for record in records {
            switch results[CKRecord.ID(recordName: record.recordName)] {
            case .success?: accepted.append(record.recordName)
            case .failure(let error as CKError)? where isSizeLimit(error, records: [record]): oversized.append(record)
            case .failure(let error)?:
                Log.upload.error("CloudKit rejected a \(record.kind.recordType, privacy: .public) record: \(describe(error), privacy: .public)")
            case nil:
                Log.upload.error("CloudKit returned no result for a \(record.kind.recordType, privacy: .public) record.")
            }
        }
        if let error = transportFailure(in: results) { throw error }
        for record in oversized {
            if try await saveWithAssets(record, send: send) { accepted.append(record.recordName) }
        }
    }

    /// Deterministic IDs may already exist after redelivery or a lost acknowledgement.
    /// Apply the new representation to the server version so obsolete assets and bytes
    /// are cleared without introducing undeployed keys into a legacy container.
    ///
    /// An install record that already exists counts as saved and is left as it is. The SDK
    /// queues it again until one is acknowledged, so overwriting would rewrite the device
    /// fields of every install already uploaded, and fail for good when another iCloud
    /// account created it.
    private static func saveResolvingConflicts(
        _ records: [CKRecord], send: ([CKRecord]) async throws -> SaveResults
    ) async throws -> SaveResults {
        var results = try await send(records)
        guard transportFailure(in: results) == nil else { return results }
        for record in records {
            guard case .failure(let error as CKError)? = results[record.recordID],
                  error.code == .serverRecordChanged, let server = error.serverRecord,
                  server.recordID == record.recordID, server.recordType == record.recordType else { continue }
            if record.recordType == Schema.RecordType.install.rawValue {
                results[record.recordID] = .success(server)
                continue
            }
            for key in server.allKeys() where Schema.Field(rawValue: key) != nil && record[key] == nil {
                server[key] = nil
            }
            for key in record.allKeys() { server[key] = record[key] }
            do {
                let updated = try await send([server])
                results[server.recordID] = updated[server.recordID]
                if transportFailure(in: updated) != nil { break }
            } catch {
                results[server.recordID] = .failure(error)
                if transportFailure(error) != nil { break }
            }
        }
        return results
    }

    private static func transportFailure(in results: SaveResults) -> CKError? {
        results.values.compactMap { result in
            guard case .failure(let error) = result else { return nil as CKError? }
            return transportFailure(error)
        }.max { ($0.retryAfterSeconds ?? 0) < ($1.retryAfterSeconds ?? 0) }
    }

    private static func transportFailure(_ failure: any Error) -> CKError? {
        guard let error = failure as? CKError else { return nil }
        if error.code == .partialFailure {
            let failures = error.partialErrorsByItemID?.values.compactMap(transportFailure)
            if let child = failures?.max(by: { ($0.retryAfterSeconds ?? 0) < ($1.retryAfterSeconds ?? 0) }) { return child }
        }
        if error.retryAfterSeconds != nil { return error }
        switch error.code {
        case .requestRateLimited, .serviceUnavailable, .zoneBusy, .networkUnavailable, .networkFailure,
             .notAuthenticated, .accountTemporarilyUnavailable, .operationCancelled: return error
        default: return nil
        }
    }

    private static func isSizeLimit(_ error: CKError, records: [PendingRecord]) -> Bool {
        if error.code == .limitExceeded { return true }
        guard error.code == .partialFailure, let errors = error.partialErrorsByItemID else { return false }
        return records.contains { (errors[CKRecord.ID(recordName: $0.recordName)] as? CKError)?.code == .limitExceeded }
    }

    /// Stage the original queued bytes for one save. The daily summary can stay inline
    /// when moving just the raw Apple report is sufficient.
    private static func saveWithAssets(
        _ pending: PendingRecord,
        send: ([CKRecord]) async throws -> SaveResults
    ) async throws -> Bool {
        let fields: [(Schema.Field, Schema.Field)]
        switch pending.kind {
        case .metricSummary: fields = [(.report, .reportAsset), (.summary, .summaryAsset)]
        case .diagnosticPayload: fields = [(.payload, .payloadAsset)]
        case .activeDay, .install: return false
        }

        let record = makeRecord(pending)
        let directory = FileManager.default.temporaryDirectory.appending(path: "ShipPulseKit-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            for (inline, asset) in fields {
                guard case .bytes(let bytes) = pending.fields[inline] else { continue }
                let url = directory.appending(path: asset.rawValue)
                try bytes.write(to: url)
                record[inline.rawValue] = nil
                record[asset.rawValue] = CKAsset(fileURL: url)
                do {
                    let results = try await saveResolvingConflicts([record], send: send)
                    guard let result = results[record.recordID] else { return false }
                    _ = try result.get()
                    return true
                } catch let error as CKError {
                    if let interruption = transportFailure(error) { throw interruption }
                    guard isSizeLimit(error, records: [pending]) else { return false }
                }
            }
        } catch {
            if let interruption = transportFailure(error) { throw interruption }
            // A local staging failure leaves the original in the outbox.
        }
        return false
    }

    func fetchSamplingConfig(bundleID: String) async -> RemoteSamplingConfig? {
        let id = CKRecord.ID(recordName: Schema.configRecordName(bundleID: bundleID))
        guard let record = try? await database.record(for: id) else { return nil }
        let rate = record[Schema.Field.sampleRate.rawValue] as? Double ?? 1
        let diagnosticRate = record[Schema.Field.diagnosticSampleRate.rawValue] as? Double ?? rate
        return RemoteSamplingConfig(sampleRate: rate, diagnosticSampleRate: diagnosticRate)
    }

    /// Converts a queued record to a `CKRecord`.
    ///
    /// - Parameter pending: The queued record.
    /// - Returns: A record with the same type, name and fields.
    static func makeRecord(_ pending: PendingRecord) -> CKRecord {
        let record = CKRecord(recordType: pending.kind.recordType, recordID: CKRecord.ID(recordName: pending.recordName))
        for (field, value) in pending.fields {
            let key = field.rawValue
            switch value {
            case .string(let v): record[key] = v as CKRecordValue
            case .int(let v): record[key] = v as CKRecordValue
            case .double(let v): record[key] = v as CKRecordValue
            case .date(let v): record[key] = v as CKRecordValue
            case .bytes(let v): record[key] = v as CKRecordValue
            }
        }
        return record
    }
}
