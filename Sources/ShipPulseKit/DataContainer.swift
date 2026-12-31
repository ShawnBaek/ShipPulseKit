import Foundation
import os

/// The single owner of everything ShipPulseKit keeps on the device.
///
/// That is the pending records, one JSON file each, and a few UserDefaults keys: the
/// install ID, the retention state and the last sampling rates the ShipPulse app published.
/// No other type touches the file system or UserDefaults, so every read and write is
/// serialized by this actor.
///
/// Pending records work as an outbox. Every record is written here before any upload is
/// attempted, and removed only after CloudKit accepts it, so nothing is lost while the
/// device is offline or signed out of iCloud. Each file is named after
/// ``PendingRecord/recordName``, so a record enqueued twice overwrites itself.
///
/// Plain files and UserDefaults are deliberate: a Core Data or SwiftData store could clash
/// with the host app's own and would need migrations.
actor DataContainer {
    private let directory: URL
    private let legacyDirectory: URL?
    private var migratedLegacyStorage = false
    private let maxAge: TimeInterval
    private let maxCount: Int
    private let bundleIdentifier: String?
    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    /// Public database state. Legacy versions shared one set of keys across database scopes.
    private enum Key {
        static let installID = "ShipPulseKit.public.installID"
        static let firstLaunch = "ShipPulseKit.public.firstLaunch"
        static let lastActiveDay = "ShipPulseKit.public.lastActiveDay"
        static let installUploaded = "ShipPulseKit.public.installUploaded"
        static let sampleRate = "ShipPulseKit.public.sampleRate"
        static let diagnosticSampleRate = "ShipPulseKit.public.diagnosticSampleRate"
        static let configFetchedAt = "ShipPulseKit.public.configFetchedAt"
    }

    /// Keys 0.1.0 through 0.2.3 wrote. Every tagged release of those defaulted to the public
    /// database, so their identity carries over to the public keys.
    private enum LegacyKey {
        static let installID = "ShipPulseKit.installID"
        static let firstLaunch = "ShipPulseKit.firstLaunch"
        static let lastActiveDay = "ShipPulseKit.lastActiveDay"
    }

    /// Creates a container.
    ///
    /// - Parameters:
    ///   - directory: Where pending records are stored. Production uses
    ///     ``defaultDirectory()``; tests pass a temporary one.
    ///   - legacyDirectory: The queue 0.1.0 through 0.2.3 wrote to. Its records move into
    ///     `directory` on first use. Production passes ``legacyQueueDirectory()``; `nil`
    ///     skips the move, so tests never touch the real one.
    ///   - maxAge: Pending records older than this are dropped.
    ///   - maxCount: The most pending records kept; the oldest go first.
    ///   - bundleIdentifier: The app whose records this container reads. Unsandboxed macOS
    ///     apps share one `Application Support` folder, so records another app queued there
    ///     are left alone rather than uploaded to this app's container.
    ///   - defaultsSuite: The UserDefaults suite for the install ID, retention state and
    ///     sampling rates. `nil` is `UserDefaults.standard`; tests pass a unique suite.
    ///     `UserDefaults` isn't `Sendable`, so the container creates its own instance
    ///     rather than sharing one with its caller.
    init(
        directory: URL = DataContainer.defaultDirectory(),
        legacyDirectory: URL? = nil,
        maxAge: TimeInterval,
        maxCount: Int,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier,
        defaultsSuite: String? = nil
    ) {
        self.directory = directory
        self.legacyDirectory = legacyDirectory
        self.maxAge = maxAge
        self.maxCount = maxCount
        self.bundleIdentifier = bundleIdentifier
        self.defaults = defaultsSuite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    /// `Application Support/ShipPulseKit/PublicQueue`, the queue since 0.2.4.
    static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appending(path: "ShipPulseKit/PublicQueue", directoryHint: .isDirectory)
    }

    /// `Application Support/ShipPulseKit/Queue`, the queue of 0.1.0 through 0.2.3.
    ///
    /// Up to 0.2.2 the SDK looked for this folder with a percent-encoded path, never found
    /// it and so never uploaded or pruned what it wrote there; 0.2.4 switched folders. On
    /// an updated device it can hold weeks of records nobody reads, so
    /// ``migrateLegacyStorageIfNeeded()`` moves them into the current queue.
    static func legacyQueueDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appending(path: "ShipPulseKit/Queue", directoryHint: .isDirectory)
    }

    // MARK: Legacy storage

    /// Moves state that 0.1.0 through 0.2.3 left behind into the current keys and queue,
    /// once per container.
    ///
    /// The install ID, first launch and last active day carry over only when the current
    /// keys are empty, so a device that already ran 0.2.4 keeps the identity it uploaded
    /// with. On such a device the legacy install and active-day records name the old ID and
    /// would count it as a second install, so they're dropped; its metrics and diagnostics
    /// still move. Other queued records that belong to this app move into the current
    /// queue; a record already queued there under the same name wins. Expired records then
    /// fall to the usual pruning, and unreadable legacy files expire by modification date.
    ///
    /// - Returns: The number of queued records moved.
    @discardableResult
    func migrateLegacyStorageIfNeeded() -> Int {
        guard !migratedLegacyStorage else { return 0 }
        migratedLegacyStorage = true
        if defaults.string(forKey: Key.installID) == nil, let legacyID = defaults.string(forKey: LegacyKey.installID) {
            defaults.set(legacyID, forKey: Key.installID)
            if let firstLaunch = defaults.object(forKey: LegacyKey.firstLaunch) as? Date {
                defaults.set(firstLaunch, forKey: Key.firstLaunch)
            }
            if let lastActiveDay = defaults.string(forKey: LegacyKey.lastActiveDay) {
                defaults.set(lastActiveDay, forKey: Key.lastActiveDay)
            }
        }
        guard let legacyDirectory, legacyDirectory.standardizedFileURL != directory.standardizedFileURL else { return 0 }
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: legacyDirectory.path(percentEncoded: false)),
              let files = try? fileManager.contentsOfDirectory(at: legacyDirectory, includingPropertiesForKeys: [.contentModificationDateKey]) else { return 0 }
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let currentInstallID = defaults.string(forKey: Key.installID)
        let now = Date()
        var moved = 0
        for url in files where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let record = try? decoder.decode(PendingRecord.self, from: data) else {
                let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                if now.timeIntervalSince(modified) > maxAge { try? fileManager.removeItem(at: url) }
                continue
            }
            guard belongsToThisApp(record) else { continue }
            let destination = fileURL(for: record.recordName)
            if record.kind == .install || record.kind == .activeDay,
               case .string(let installID)? = record.fields[.installID], let currentInstallID, installID != currentInstallID {
                try? fileManager.removeItem(at: url)
            } else if fileManager.fileExists(atPath: destination.path(percentEncoded: false)) {
                try? fileManager.removeItem(at: url)
            } else if (try? fileManager.moveItem(at: url, to: destination)) != nil {
                moved += 1
            }
        }
        // Removes the folder only once nothing else, such as another app's records, is left.
        if (try? fileManager.contentsOfDirectory(atPath: legacyDirectory.path(percentEncoded: false)))?.isEmpty == true {
            try? fileManager.removeItem(at: legacyDirectory)
        }
        if moved > 0 { Log.upload.notice("Moved \(moved) records from the legacy queue.") }
        return moved
    }

    // MARK: Install and retention state

    /// The install's random ID, created on first use.
    ///
    /// It also drives per-install sampling, so it exists even when retention tracking is
    /// off.
    ///
    /// - Returns: A UUID string, stable until the app is deleted.
    func installID() -> String {
        migrateLegacyStorageIfNeeded()
        if let existing = defaults.string(forKey: Key.installID) { return existing }
        let id = UUID().uuidString
        defaults.set(id, forKey: Key.installID)
        return id
    }

    /// Reads the retention state, applies `update` and saves the state it returns, with no
    /// other access in between.
    ///
    /// A launch and a foreground can record activity at the same moment; doing the read and
    /// the write in one actor call keeps them from both seeing the old day.
    ///
    /// - Parameter update: Takes the stored state and returns a result and the new state.
    /// - Returns: The result of `update`.
    func updateRetention<Result: Sendable>(_ update: @Sendable (RetentionTracker.State) -> (Result, RetentionTracker.State)) -> Result {
        let stored = RetentionTracker.State(
            installID: installID(),
            firstLaunch: defaults.object(forKey: Key.firstLaunch) as? Date,
            lastActiveDay: defaults.string(forKey: Key.lastActiveDay),
            installUploaded: defaults.bool(forKey: Key.installUploaded)
        )
        let (result, state) = update(stored)
        if state.firstLaunch != stored.firstLaunch { defaults.set(state.firstLaunch, forKey: Key.firstLaunch) }
        if state.lastActiveDay != stored.lastActiveDay { defaults.set(state.lastActiveDay, forKey: Key.lastActiveDay) }
        return result
    }

    // MARK: Sampling

    /// The rates last read from the app's `SPConfig` record.
    struct StoredSampling: Sendable, Equatable {
        /// The sampling rate, or `nil` before the first fetch.
        var sampleRate: Double?
        /// The diagnostic sampling rate, or `nil` before the first fetch.
        var diagnosticSampleRate: Double?
        /// When `SPConfig` was last read, or `nil` if never.
        var fetchedAt: Date?
    }

    /// The stored sampling rates.
    func sampling() -> StoredSampling {
        StoredSampling(
            sampleRate: defaults.object(forKey: Key.sampleRate) as? Double,
            diagnosticSampleRate: defaults.object(forKey: Key.diagnosticSampleRate) as? Double,
            fetchedAt: defaults.object(forKey: Key.configFetchedAt) as? Date
        )
    }

    /// Saves rates read from `SPConfig`.
    ///
    /// - Parameters:
    ///   - config: The published rates.
    ///   - fetchedAt: When they were read.
    func saveSampling(_ config: RemoteSamplingConfig, fetchedAt: Date) {
        defaults.set(config.sampleRate, forKey: Key.sampleRate)
        defaults.set(config.diagnosticSampleRate, forKey: Key.diagnosticSampleRate)
        defaults.set(fetchedAt, forKey: Key.configFetchedAt)
    }

    // MARK: Pending records

    /// Writes records to disk, then prunes.
    ///
    /// - Parameter records: The records to keep until upload.
    /// - Throws: A file-system error if the directory or a file can't be written.
    func enqueue(_ records: [PendingRecord]) throws {
        guard !records.isEmpty else { return }
        migrateLegacyStorageIfNeeded()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Log.signposter.withIntervalSignpost("Write queue") {
            for record in records {
                let data = try encoder.encode(record)
                try data.write(to: fileURL(for: record.recordName), options: .atomic)
            }
            try prune(now: Date())
        }
    }

    /// The oldest pending records, so a long offline period uploads in the order events
    /// happened.
    ///
    /// Prunes first, so an upload never sends a record past ``maxAge`` or beyond ``maxCount``.
    ///
    /// - Parameters:
    ///   - limit: The most records to return.
    ///   - attempted: Record names already tried in this flush.
    /// - Returns: Up to `limit` records, oldest first.
    /// - Throws: A file-system error if the directory can't be read.
    func pending(limit: Int, excluding attempted: Set<String> = []) throws -> [PendingRecord] {
        migrateLegacyStorageIfNeeded()
        return try Log.signposter.withIntervalSignpost("Read queue") {
            try prune(now: Date()).lazy.filter { !attempted.contains($0.recordName) }.prefix(limit).map { $0 }
        }
    }

    /// Whether any file waits in the queue, without decoding one.
    ///
    /// It can be `true` for files ``pending(limit:excluding:)`` skips, such as another app's, and
    /// it is `true` for a folder that can't be read, so that method reports the error.
    func hasPendingFiles() -> Bool {
        migrateLegacyStorageIfNeeded()
        guard FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)) else { return false }
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return true }
        return files.contains { $0.pathExtension == "json" }
    }

    /// Removes records CloudKit accepted, and remembers when one was this install's
    /// `SPInstall` record so ``RetentionTracker`` stops queueing it.
    ///
    /// A redelivered report can replace a file while its previous contents are uploading,
    /// so only a file that still holds the uploaded record is deleted.
    ///
    /// - Parameter records: The records CloudKit accepted.
    func removeUploaded(_ records: [PendingRecord]) {
        if let installID = defaults.string(forKey: Key.installID),
           records.contains(where: { $0.kind == .install && $0.recordName == RetentionTracker.installRecordName(installID) }) {
            defaults.set(true, forKey: Key.installUploaded)
        }
        for record in records {
            let url = fileURL(for: record.recordName)
            guard let data = try? Data(contentsOf: url),
                  (try? decoder.decode(PendingRecord.self, from: data)) == record else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Deletes records by name, including ones evicted by the retention policy.
    ///
    /// - Parameter recordNames: Names of the records to delete.
    func remove(_ recordNames: [String]) {
        for name in recordNames {
            try? FileManager.default.removeItem(at: fileURL(for: name))
        }
    }

    /// The number of records waiting for upload.
    ///
    /// - Returns: How many pending records are on disk.
    /// - Throws: A file-system error if the directory can't be read.
    func pendingCount() throws -> Int {
        migrateLegacyStorageIfNeeded()
        return try scan().records.count
    }

    /// Drops records older than the maximum age, then the oldest beyond the maximum count.
    ///
    /// Files this version can't decode, such as a record a newer SDK wrote before the app
    /// was downgraded, expire by modification date so they don't stay on disk forever.
    ///
    /// - Parameter now: The current date.
    /// - Returns: The records kept, oldest first.
    @discardableResult
    func prune(now: Date) throws -> [PendingRecord] {
        let (records, undecodable) = try scan()
        let all = records.sorted { $0.createdAt < $1.createdAt }
        let expired = all.filter { now.timeIntervalSince($0.createdAt) > maxAge }
        let fresh = all.filter { now.timeIntervalSince($0.createdAt) <= maxAge }
        let overflow = fresh.count > maxCount ? Array(fresh.prefix(fresh.count - maxCount)) : []
        remove((expired + overflow).map(\.recordName))
        for url in undecodable {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if now.timeIntervalSince(modified) > maxAge { try? FileManager.default.removeItem(at: url) }
        }
        return Array(fresh.dropFirst(overflow.count))
    }

    private func scan() throws -> (records: [PendingRecord], undecodable: [URL]) {
        // `path()` percent-encodes, so "Application Support" would never be found.
        guard FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)) else { return ([], []) }
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
        var records: [PendingRecord] = []
        var undecodable: [URL] = []
        for url in files where url.pathExtension == "json" {
            if let data = try? Data(contentsOf: url), let record = try? decoder.decode(PendingRecord.self, from: data) {
                if belongsToThisApp(record) { records.append(record) }
            } else {
                undecodable.append(url)
            }
        }
        return (records, undecodable)
    }

    /// Records carry the bundle ID they were queued by. One without it predates the field,
    /// so it's treated as this app's.
    private func belongsToThisApp(_ record: PendingRecord) -> Bool {
        guard let bundleIdentifier, case .string(let owner)? = record.fields[.bundleID] else { return true }
        return owner == bundleIdentifier
    }

    private func fileURL(for recordName: String) -> URL {
        let safe = recordName.replacingOccurrences(of: "/", with: "_")
        return directory.appending(path: safe + ".json")
    }
}
