import CloudKit
import Foundation
import Testing
import ShipPulseKitCore
@testable import ShipPulseKit
#if canImport(UIKit) && !os(watchOS)
import SwiftUI
import UIKit
#endif

private let context = RecordContext(bundleIdentifier: "com.example.app", appVersion: "2.4", buildVersion: "120", osVersion: "26.1.0", deviceModel: "iPhone18,1")

private func freshSuite() -> String {
    "ShipPulseKitTests-\(UUID().uuidString)"
}

private func day(_ iso: String) -> Date {
    ISO8601DateFormatter().date(from: iso)!
}

@Suite struct RetentionTrackerTests {
    private let fresh = RetentionTracker.State(installID: "abc")

    @Test func firstLaunchEmitsInstallAndActiveDay() {
        let (records, state) = RetentionTracker.records(for: fresh, at: day("2026-11-01T09:00:00Z"), context: context)
        #expect(records.map(\.kind) == [.install, .activeDay])
        #expect(records[1].fields[.daysSinceInstall] == .int(0))
        #expect(state == RetentionTracker.State(installID: "abc", firstLaunch: day("2026-11-01T09:00:00Z"), lastActiveDay: "2026-11-01"))
    }

    @Test func sameDayEmitsNothingOnceTheInstallIsUploaded() {
        var (_, state) = RetentionTracker.records(for: fresh, at: day("2026-11-01T09:00:00Z"), context: context)
        state.installUploaded = true
        let (records, unchanged) = RetentionTracker.records(for: state, at: day("2026-11-01T22:00:00Z"), context: context)
        #expect(records.isEmpty)
        #expect(unchanged == state)
    }

    @Test func laterDayEmitsActiveDayWithDayIndex() {
        var (first, state) = RetentionTracker.records(for: fresh, at: day("2026-11-01T09:00:00Z"), context: context)
        state.installUploaded = true
        let (later, _) = RetentionTracker.records(for: state, at: day("2026-11-08T09:00:00Z"), context: context)
        #expect(later.map(\.kind) == [.activeDay])
        #expect(later[0].fields[.daysSinceInstall] == .int(7))
        #expect(later[0].fields[.installID] == first[0].fields[.installID])
        #expect(later[0].recordName == "active-abc-2026-11-08")
    }

    @Test func requeuesTheInstallUntilCloudKitAcceptsIt() {
        // A queued install can expire before upload, as the ones 0.1.0 through 0.2.2 queued
        // but never sent did, so it's queued again with the original first launch.
        let (_, state) = RetentionTracker.records(for: fresh, at: day("2026-11-01T09:00:00Z"), context: context)
        let (records, next) = RetentionTracker.records(for: state, at: day("2026-12-07T09:00:00Z"), context: context)
        #expect(records.map(\.kind) == [.install, .activeDay])
        #expect(records[0].recordName == "install-abc")
        #expect(records[0].fields[.firstLaunch] == .date(day("2026-11-01T09:00:00Z")))
        #expect(records[0].createdAt == day("2026-12-07T09:00:00Z"))
        #expect(next.firstLaunch == day("2026-11-01T09:00:00Z"))
    }

    @Test func daysAreUTC() {
        #expect(RetentionTracker.dayString(day("2026-11-01T23:59:59Z")) == "2026-11-01")
        #expect(RetentionTracker.daysBetween(day("2026-11-01T23:00:00Z"), day("2026-11-02T01:00:00Z")) == 1)
    }
}

private struct Scroller<Content> {}
private struct SettingsView<Model> {}
private struct SettingsModel {}

@Suite struct ScreenNameTests {
    @available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
    @Test(arguments: [
        ("App.FeedViewController", "FeedViewController"),
        ("App.Scroller<SwiftUI.ModifiedContent<SwiftUI.VStack<App.SettingsView<App.SettingsModel>>, SwiftUI._PaddingLayout>>", "Scroller<SettingsView>"),
        ("App.Scroller<SwiftUI.Text>", "Scroller"),
        ("App.(Scroller in $10a2b3c4)<Design.(Form in $10a2b3d8)>", "Scroller<Form>"),
        ("App.Profile.Pager<App.Profile.Tab>", "Pager<Tab>"),
        ("App.Box<Swift.Int>.Pager<App.Settings>", "Pager<Settings>"),
        ("App.Scroller<App.Box<Swift.Int>.Row>", "Scroller<Row>"),
        ("App.Box<(Swift.Int) -> App.Detail>.Row", "Row<Detail>"),
        ("(extension in App):DesignKit.Screens.Sheet<App.Item>", "Sheet<Item>"),
        ("App.Scroller<(extension in App):SwiftUI.Text.Card>", "Scroller<Card>"),
        ("_Weather.Scroller<_Weather.SettingsView>", "Scroller<SettingsView>"),
        ("App.Scroller<SwiftUI.TupleView<(_MapKit_SwiftUI.Map<SwiftUI.Text>, Charts.Chart<SwiftUI.Text>, App.Stats)>>", "Scroller<Stats>"),
        ("App.Scroller<SwiftUI.ModifiedContent<SwiftUI.Text, ShipPulseKit.(ShipPulseScreenModifier in $1a)>>", "Scroller"),
    ])
    func shortensGenericTypes(type: String, name: String) {
        #expect(ScreenReporter.screenName(fromType: type) == name)
    }

    /// Checks the spelling the Swift runtime really uses.
    @available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
    @Test func shortensARealType() {
        let type = Scroller<[Optional<SettingsView<SettingsModel>>]>.self
        #expect(ScreenReporter.screenName(fromType: String(reflecting: type)) == "Scroller<SettingsView>")
    }

    #if canImport(UIKit) && !os(watchOS)
    @available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
    @MainActor @Test func namesViewControllers() {
        #expect(AutomaticScreenTracking.screenName(for: PlainViewController()) == "PlainViewController")
        #expect(AutomaticScreenTracking.screenName(for: GenericViewController<SettingsView<SettingsModel>>()) == "GenericViewController<SettingsView>")
        #expect(AutomaticScreenTracking.screenName(for: UIHostingController(rootView: PlainView())) == "PlainView")
        #expect(AutomaticScreenTracking.screenName(for: UIHostingController(rootView: WrapperView(content: PlainView().padding()))) == "WrapperView<PlainView>")
        #expect(AutomaticScreenTracking.screenName(for: UIHostingController(rootView: PlainView().padding())) == nil)
        #expect(AutomaticScreenTracking.screenName(for: UIHostingController(rootView: AnyView(PlainView()))) == nil)
        #expect(AutomaticScreenTracking.screenName(for: UINavigationController()) == nil)
    }
    #endif
}

#if canImport(UIKit) && !os(watchOS)
private final class PlainViewController: UIViewController {}
private final class GenericViewController<Content>: UIViewController {}
private struct PlainView: View {
    var body: some View { Text(verbatim: "") }
}
private struct WrapperView<Content: View>: View {
    let content: Content
    var body: some View { content }
}
#endif

@Suite struct PendingRecordFormatTests {
    @Test func fieldsStayAJSONObjectKeyedByName() throws {
        let record = PendingRecord(kind: .activeDay, recordName: "a", fields: [.day: .string("2026-11-01")], createdAt: Date())
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
        let fields = try #require(json["fields"] as? [String: Any])
        #expect(Array(fields.keys) == ["day"])
        #expect(try JSONDecoder().decode(PendingRecord.self, from: JSONEncoder().encode(record)) == record)
    }

    @Test func decodesARecordQueuedBy010() throws {
        let json = #"{"kind":"activeDay","recordName":"active-x-2026-11-01","fields":{"day":{"string":{"_0":"2026-11-01"}},"daysSinceInstall":{"int":{"_0":3}}},"createdAt":800000000}"#
        let record = try JSONDecoder().decode(PendingRecord.self, from: Data(json.utf8))
        #expect(record.fields[.day] == .string("2026-11-01"))
        #expect(record.fields[.daysSinceInstall] == .int(3))
    }
}

@Suite struct PayloadMapperTests {
    @Test func summaryRecordCarriesDecodableReport() throws {
        let report = DailyReport(
            overall: MetricSummary(histograms: [MetricKey.timeToFirstDraw: Histogram(buckets: [.init(start: 0, end: 100, count: 3)])], values: [MetricKey.peakMemoryMB: 182]),
            states: [StateSummary(domain: Schema.screenDomain, label: "Feed", durationSeconds: 120, metrics: MetricSummary(values: [MetricKey.hitchRatio: 0.02]))],
            isTestFlight: true
        )
        let begin = day("2026-10-31T00:00:00Z")
        let record = PayloadMapper.summaryRecord(report: report, rawJSON: Data("{}".utf8), begin: begin, end: day("2026-11-01T00:00:00Z"), installID: "abc", context: context, now: Date())
        #expect(record.kind.recordType == "SPMetricSummary")
        #expect(record.recordName == "summary-abc-\(Int64(begin.timeIntervalSince1970))")
        #expect(record.fields[.isTestFlight] == .int(1))
        guard case .bytes(let body) = record.fields[.summary] else { Issue.record("missing summary"); return }
        let decoded = try JSONDecoder().decode(DailyReport.self, from: try (body as NSData).decompressed(using: .zlib) as Data)
        #expect(decoded == report)
    }

    @Test func diagnosticRecordNameIsStableAndQueryable() {
        let json = Data(#"{"result":"hang"}"#.utf8)
        let a = PayloadMapper.diagnosticRecord(json: json, kind: "hang", durationMs: 2400, extraFields: [:], isTestFlight: false, begin: Date(), end: Date(), context: context, now: Date())
        let b = PayloadMapper.diagnosticRecord(json: json, kind: "hang", durationMs: 2400, extraFields: [:], isTestFlight: false, begin: Date(), end: Date(), context: context, now: Date())
        #expect(a.recordName == b.recordName)
        #expect(a.fields[.kind] == .string("hang"))
        #expect(a.fields[.durationMs] == .double(2400))
    }

    @Test func compressedPayloadRoundTrips() throws {
        let json = Data(String(repeating: #"{"histogram":[1,2,3]},"#, count: 200).utf8)
        let record = PayloadMapper.diagnosticRecord(json: json, kind: "crash", durationMs: nil, extraFields: [:], isTestFlight: false, begin: Date(), end: Date(), context: context, now: Date())
        guard case .bytes(let body) = record.fields[.payload] else { Issue.record("missing payload"); return }
        #expect(try (body as NSData).decompressed(using: .zlib) as Data == json)
    }
}

/// A fresh queue directory with a space in its path, like the real `Application Support`.
private func temporaryDirectory() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "ShipPulseKit Tests \(UUID().uuidString)/Queue")
}

@Suite struct DataContainerTests {
    private func makeContainer(
        directory: URL = temporaryDirectory(),
        suite: String = freshSuite(),
        maxCount: Int = 500,
        maxAge: TimeInterval = 3600,
        bundleIdentifier: String? = "com.example.app"
    ) -> DataContainer {
        DataContainer(directory: directory, maxAge: maxAge, maxCount: maxCount, bundleIdentifier: bundleIdentifier, defaultsSuite: suite)
    }

    private func record(_ name: String, at date: Date = Date(), bundleID: String? = nil) -> PendingRecord {
        var fields: [Schema.Field: FieldValue] = [.day: .string("2026-11-01")]
        if let bundleID { fields[.bundleID] = .string(bundleID) }
        return PendingRecord(kind: .activeDay, recordName: name, fields: fields, createdAt: date)
    }

    @Test func persistsUntilRemoved() async throws {
        let container = makeContainer()
        try await container.enqueue([record("a"), record("b")])
        #expect(try await container.pendingCount() == 2)
        await container.remove(["a"])
        #expect(try await container.pending(limit: 10).map(\.recordName) == ["b"])
    }

    @Test func pendingRecordsSurviveANewContainer() async throws {
        let directory = temporaryDirectory()
        let written = record("a")
        try await makeContainer(directory: directory).enqueue([written])
        #expect(try await makeContainer(directory: directory).pending(limit: 10) == [written])
    }

    @Test func readsAQueueUnderANonASCIIFolder() async throws {
        // A localized folder name is percent-encoded the same way a space is.
        let directory = FileManager.default.temporaryDirectory.appending(path: "Données 한국 \(UUID().uuidString)/Queue")
        let container = makeContainer(directory: directory)
        try await container.enqueue([record("a")])
        #expect(try await container.pending(limit: 10).map(\.recordName) == ["a"])
    }

    @Test func leavesAnotherAppsRecordsAlone() async throws {
        // Unsandboxed macOS apps share one Application Support folder.
        let directory = temporaryDirectory()
        let mine = makeContainer(directory: directory, maxCount: 1, bundleIdentifier: "com.example.mine")
        let theirs = makeContainer(directory: directory, bundleIdentifier: "com.example.theirs")
        try await theirs.enqueue([record("theirs", at: Date() - 60, bundleID: "com.example.theirs")])
        try await mine.enqueue([record("mine", bundleID: "com.example.mine")])

        #expect(try await mine.pending(limit: 10).map(\.recordName) == ["mine"])
        #expect(try await theirs.pending(limit: 10).map(\.recordName) == ["theirs"])
    }

    @Test func pendingNeverReturnsExpiredRecords() async throws {
        // Records can sit on disk from before an update; uploads respect maxAge anyway.
        let directory = temporaryDirectory()
        try await makeContainer(directory: directory, maxAge: 7200).enqueue([record("old", at: Date() - 3600)])
        #expect(try await makeContainer(directory: directory, maxAge: 60).pending(limit: 10).isEmpty)
    }

    @Test func acknowledgementPreservesANewerVersionWithTheSameName() async throws {
        let container = makeContainer()
        let original = record("same")
        try await container.enqueue([original])
        let uploaded = try await container.pending(limit: 1)
        var newer = original
        newer.fields[.build] = .string("121")
        try await container.enqueue([newer])
        await container.removeUploaded(uploaded)
        #expect(try await container.pending(limit: 1) == [newer])
    }

    @Test func reenqueueOverwrites() async throws {
        let container = makeContainer()
        try await container.enqueue([record("a")])
        try await container.enqueue([record("a")])
        #expect(try await container.pendingCount() == 1)
    }

    @Test func dropsOverflowOldestFirst() async throws {
        let container = makeContainer(maxCount: 2)
        let now = Date()
        try await container.enqueue([record("old", at: now - 30), record("mid", at: now - 20), record("new", at: now - 10)])
        #expect(try await container.pending(limit: 10).map(\.recordName) == ["mid", "new"])
    }

    @Test func pruneReturnsWhatItKeptOldestFirst() async throws {
        let container = makeContainer(maxCount: 2)
        #expect(await !container.hasPendingFiles())
        let now = Date()
        try await container.enqueue([record("new", at: now), record("expired", at: now - 7200), record("mid", at: now - 10), record("old", at: now - 20)])
        #expect(await container.hasPendingFiles())
        #expect(try await container.prune(now: now).map(\.recordName) == ["mid", "new"])
        #expect(try await container.pending(limit: 10).map(\.recordName) == ["mid", "new"])
        #expect(try await container.pending(limit: 10, excluding: ["mid"]).map(\.recordName) == ["new"])
    }

    @Test func dropsExpired() async throws {
        let container = makeContainer(maxAge: 60)
        try await container.enqueue([record("stale", at: Date() - 3600), record("fresh")])
        #expect(try await container.pending(limit: 10).map(\.recordName) == ["fresh"])
    }

    @Test func installIDIsStableAcrossContainers() async throws {
        let suite = freshSuite()
        let defaults = try #require(UserDefaults(suiteName: suite))
        let id = await makeContainer(suite: suite).installID()
        #expect(await makeContainer(suite: suite).installID() == id)
        #expect(defaults.string(forKey: "ShipPulseKit.public.installID") == id)
    }

    @Test func retentionStatePersistsUnderTheShippedKeys() async throws {
        let suite = freshSuite()
        let defaults = try #require(UserDefaults(suiteName: suite))
        let launch = day("2026-11-01T09:00:00Z")
        let first = await makeContainer(suite: suite).updateRetention { RetentionTracker.records(for: $0, at: launch, context: context) }
        #expect(first.count == 2)
        #expect(defaults.object(forKey: "ShipPulseKit.public.firstLaunch") as? Date == launch)
        #expect(defaults.string(forKey: "ShipPulseKit.public.lastActiveDay") == "2026-11-01")
        // Until CloudKit accepts the install, a same-day launch queues only the install again.
        let again = await makeContainer(suite: suite).updateRetention { RetentionTracker.records(for: $0, at: launch + 3600, context: context) }
        #expect(again.map(\.kind) == [.install])
        #expect(again.first?.recordName == first.first?.recordName)
        await makeContainer(suite: suite).removeUploaded(again)
        #expect(defaults.bool(forKey: "ShipPulseKit.public.installUploaded"))
        let later = await makeContainer(suite: suite).updateRetention { RetentionTracker.records(for: $0, at: launch + 7200, context: context) }
        #expect(later.isEmpty)
    }

    @Test func publicStateContinuesTheLegacyInstall() async throws {
        // Every tagged release before 0.2.4 defaulted to the public database, so a fresh
        // identity would count each updated device as a second install.
        let suite = freshSuite()
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set("legacy-id", forKey: "ShipPulseKit.installID")
        defaults.set(day("2026-10-01T00:00:00Z"), forKey: "ShipPulseKit.firstLaunch")
        defaults.set("2026-10-31", forKey: "ShipPulseKit.lastActiveDay")
        defaults.set(0.25, forKey: "ShipPulseKit.sampleRate")
        let container = makeContainer(suite: suite)
        let records = await container.updateRetention { RetentionTracker.records(for: $0, at: day("2026-11-01T09:00:00Z"), context: context) }
        // The legacy install record may have expired in the queue, so it's queued again.
        #expect(records.map(\.kind) == [.install, .activeDay])
        #expect(records.allSatisfy { $0.fields[.installID] == .string("legacy-id") })
        #expect(records[0].fields[.firstLaunch] == .date(day("2026-10-01T00:00:00Z")))
        #expect(records[1].fields[.daysSinceInstall] == .int(31))
        #expect(await container.sampling().sampleRate == nil)
    }

    @Test func stopsRequeueingTheInstallOnceCloudKitAcceptsIt() async throws {
        let container = makeContainer()
        let first = await container.updateRetention { RetentionTracker.records(for: $0, at: day("2026-11-01T09:00:00Z"), context: context) }
        let install = try #require(first.first { $0.kind == .install })
        try await container.enqueue(first)
        // Another record's acknowledgement doesn't count.
        await container.removeUploaded(first.filter { $0.kind != .install })
        let retry = await container.updateRetention { RetentionTracker.records(for: $0, at: day("2026-11-02T09:00:00Z"), context: context) }
        #expect(retry.map(\.kind) == [.install, .activeDay])
        await container.removeUploaded([install])
        let later = await container.updateRetention { RetentionTracker.records(for: $0, at: day("2026-11-03T09:00:00Z"), context: context) }
        #expect(later.map(\.kind) == [.activeDay])
    }

    @Test func keepsThePublicInstallOverTheLegacyOne() async throws {
        let suite = freshSuite()
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set("legacy-id", forKey: "ShipPulseKit.installID")
        defaults.set("public-id", forKey: "ShipPulseKit.public.installID")
        #expect(await makeContainer(suite: suite).installID() == "public-id")
    }

    @Test func movesLegacyQueuedRecordsIntoTheCurrentQueue() async throws {
        let legacy = temporaryDirectory()
        try await makeContainer(directory: legacy).enqueue([record("old", at: Date() - 60), record("both", at: Date() - 50)])
        let directory = temporaryDirectory()
        let current = record("both", at: Date() - 10, bundleID: "com.example.app")
        try await makeContainer(directory: directory).enqueue([current])
        let container = DataContainer(directory: directory, legacyDirectory: legacy, maxAge: 3600, maxCount: 500,
                                      bundleIdentifier: "com.example.app", defaultsSuite: freshSuite())
        #expect(await container.migrateLegacyStorageIfNeeded() == 1)
        #expect(try await container.pending(limit: 10).map(\.recordName) == ["old", "both"])
        #expect(try await container.pending(limit: 10).last == current)
        #expect(!FileManager.default.fileExists(atPath: legacy.path(percentEncoded: false)))
    }

    @Test func dropsLegacyRetentionRecordsOfAReplacedInstall() async throws {
        // A device that ran 0.2.4 already uploaded a new install; the old ID's retention
        // records would count it twice. Its metrics still belong to the device.
        let legacy = temporaryDirectory()
        let old = PendingRecord(kind: .activeDay, recordName: "active-old", fields: [.installID: .string("legacy-id")], createdAt: Date())
        let install = PendingRecord(kind: .install, recordName: "install-old", fields: [.installID: .string("legacy-id")], createdAt: Date())
        let summary = PendingRecord(kind: .metricSummary, recordName: "summary-old", fields: [.installID: .string("legacy-id")], createdAt: Date())
        try await makeContainer(directory: legacy).enqueue([old, install, summary])
        let unreadable = legacy.appending(path: "corrupt.json")
        try Data("not json".utf8).write(to: unreadable)
        try FileManager.default.setAttributes([.modificationDate: Date() - 7200], ofItemAtPath: unreadable.path(percentEncoded: false))
        let suite = freshSuite()
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set("legacy-id", forKey: "ShipPulseKit.installID")
        defaults.set("public-id", forKey: "ShipPulseKit.public.installID")
        let container = DataContainer(directory: temporaryDirectory(), legacyDirectory: legacy, maxAge: 3600, maxCount: 500,
                                      bundleIdentifier: "com.example.app", defaultsSuite: suite)
        #expect(try await container.pending(limit: 10).map(\.recordName) == ["summary-old"])
        #expect(!FileManager.default.fileExists(atPath: legacy.path(percentEncoded: false)))
    }

    @Test func legacyMoveRunsBeforeTheFirstRead() async throws {
        let legacy = temporaryDirectory()
        try await makeContainer(directory: legacy).enqueue([record("old")])
        let container = DataContainer(directory: temporaryDirectory(), legacyDirectory: legacy, maxAge: 3600, maxCount: 500,
                                      bundleIdentifier: "com.example.app", defaultsSuite: freshSuite())
        #expect(try await container.pending(limit: 10).map(\.recordName) == ["old"])
        #expect(await container.migrateLegacyStorageIfNeeded() == 0)
    }

    @Test func legacyMoveLeavesOtherAppsRecordsAndExpiresOldOnes() async throws {
        let legacy = temporaryDirectory()
        try await makeContainer(directory: legacy, maxAge: 86400, bundleIdentifier: nil).enqueue([
            record("other", bundleID: "com.example.other"),
            record("stale", at: Date() - 7200, bundleID: "com.example.app"),
        ])
        let container = DataContainer(directory: temporaryDirectory(), legacyDirectory: legacy, maxAge: 3600, maxCount: 500,
                                      bundleIdentifier: "com.example.app", defaultsSuite: freshSuite())
        #expect(try await container.pending(limit: 10).isEmpty)
        let left = try FileManager.default.contentsOfDirectory(atPath: legacy.path(percentEncoded: false))
        #expect(left == ["other.json"])
    }

    @Test func samplingRoundTrips() async {
        let suite = freshSuite()
        let fetchedAt = day("2026-11-01T09:00:00Z")
        await makeContainer(suite: suite).saveSampling(RemoteSamplingConfig(sampleRate: 0.5, diagnosticSampleRate: 0.1), fetchedAt: fetchedAt)
        let stored = await makeContainer(suite: suite).sampling()
        #expect(stored == DataContainer.StoredSampling(sampleRate: 0.5, diagnosticSampleRate: 0.1, fetchedAt: fetchedAt))
    }

    @Test func undecodableFilesExpireByModificationDate() async throws {
        let directory = temporaryDirectory()
        let container = makeContainer(directory: directory, maxAge: 60)
        try await container.enqueue([record("fresh")])
        let stale = directory.appending(path: "from-newer-sdk.json")
        try Data(#"{"kind":"someFutureKind"}"#.utf8).write(to: stale)
        try FileManager.default.setAttributes([.modificationDate: Date() - 3600], ofItemAtPath: stale.path(percentEncoded: false))
        let recent = directory.appending(path: "recent-unknown.json")
        try Data("not json".utf8).write(to: recent)
        try await container.prune(now: Date())
        #expect(!FileManager.default.fileExists(atPath: stale.path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: recent.path(percentEncoded: false)))
        #expect(try await container.pending(limit: 10).map(\.recordName) == ["fresh"])
    }

    @Test func defaultDirectoryUsesThePublicQueue() {
        #expect(DataContainer.defaultDirectory().path(percentEncoded: false).hasSuffix("Application Support/ShipPulseKit/PublicQueue/"))
    }
}

@Suite struct DiagnosticRedactionTests {
    @Test func removesExceptionStringsAtAnyDepth() throws {
        let json = Data(#"{"result":{"crash":{"exceptionReason":{"composedMessage":"user@example.com","arguments":["secret"],"className":"NSInvalidArgumentException"}}}}"#.utf8)
        let redacted = try #require(PayloadMapper.redactedDiagnosticJSON(json))
        let text = String(decoding: redacted, as: UTF8.self)
        #expect(!text.contains("user@example.com"))
        #expect(!text.contains("secret"))
        #expect(text.contains("NSInvalidArgumentException"))
    }

    @Test func keyOrderDoesNotChangeTheRecordName() throws {
        let a = try #require(PayloadMapper.redactedDiagnosticJSON(Data(#"{"b":1,"a":{"y":2,"x":3}}"#.utf8)))
        let b = try #require(PayloadMapper.redactedDiagnosticJSON(Data(#"{"a":{"x":3,"y":2},"b":1}"#.utf8)))
        #expect(a == b)
    }

    @Test func rejectsNonJSON() {
        #expect(PayloadMapper.redactedDiagnosticJSON(Data()) == nil)
    }
}

@Suite struct UploadSplittingTests {
    private func records(_ count: Int) -> [PendingRecord] {
        (0..<count).map { PendingRecord(kind: .activeDay, recordName: "r\($0)", fields: [:], createdAt: Date()) }
    }

    @Test func splitsBatchesOverTheLimit() async throws {
        var requests: [Int] = []
        let accepted = try await CloudKitUploader.uploadSplitting(records(10)) { batch in
            requests.append(batch.count)
            if batch.count > 3 { throw CKError(.limitExceeded) }
            return Dictionary(uniqueKeysWithValues: batch.map { ($0.recordID, .success($0)) })
        }
        #expect(Set(accepted) == Set(records(10).map(\.recordName)))
        #expect(requests.first == 10)
    }

    @Test func unsupportedOversizedRecordStaysPending() async throws {
        let accepted = try await CloudKitUploader.uploadSplitting(records(1)) { _ in throw CKError(.limitExceeded) }
        #expect(accepted.isEmpty)
    }

    @Test func retriesOnlyTheRejectedDiagnosticWithItsOriginalBytes() async throws {
        let payload = Data(repeating: 0xA5, count: 1_100_000)
        let diagnostic = PendingRecord(kind: .diagnosticPayload, recordName: "diagnostic",
                                       fields: [.payload: .bytes(payload), .kind: .string("hang")], createdAt: Date())
        var staged: URL?
        var requests: [[String]] = []
        let saved = try await CloudKitUploader.uploadSplitting(records(1) + [diagnostic]) { batch in
            requests.append(batch.map { $0.recordID.recordName })
            let record = try #require(batch.last)
            if batch.count == 2 {
                return [batch[0].recordID: .success(batch[0]), record.recordID: .failure(CKError(.limitExceeded))]
            }
            let url = try #require((record["payloadAsset"] as? CKAsset)?.fileURL)
            staged = url
            #expect(try Data(contentsOf: url) == payload)
            #expect(record["payload"] == nil)
            #expect(record["kind"] as? String == "hang")
            return [record.recordID: .success(record)]
        }
        #expect(saved == ["r0", "diagnostic"])
        #expect(requests == [["r0", "diagnostic"], ["diagnostic"]])
        let url = try #require(staged)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test(arguments: [false, true])
    func promotesTheSummaryOnlyIfTheRawReportAssetIsInsufficient(largeSummary: Bool) async throws {
        let raw = Data("raw report".utf8), summary = Data("daily summary".utf8)
        let pending = PendingRecord(kind: .metricSummary, recordName: "same-id",
                                    fields: [.report: .bytes(raw), .summary: .bytes(summary)], createdAt: Date())
        var requests = 0
        let saved = try await CloudKitUploader.uploadSplitting([pending]) { batch in
            let record = try #require(batch.first)
            #expect(record.recordID.recordName == "same-id")
            requests += 1
            guard let rawAsset = record["reportAsset"] as? CKAsset else {
                throw CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: [record.recordID: CKError(.limitExceeded)]])
            }
            let rawURL = try #require(rawAsset.fileURL)
            #expect(try Data(contentsOf: rawURL) == raw)
            #expect(record["report"] == nil)
            if let url = (record["summaryAsset"] as? CKAsset)?.fileURL {
                #expect(try Data(contentsOf: url) == summary)
                #expect(record["summary"] == nil)
            } else {
                #expect(record["summary"] as? Data == summary)
                if largeSummary { return [record.recordID: .failure(CKError(.limitExceeded))] }
            }
            return [record.recordID: .success(record)]
        }
        #expect(saved == ["same-id"])
        #expect(requests == (largeSummary ? 3 : 2))
    }

    @Test func failedAssetSaveKeepsItsRecordAndAcknowledgesTheSuccessfulSibling() async throws {
        let diagnostic = PendingRecord(kind: .diagnosticPayload, recordName: "large",
                                       fields: [.payload: .bytes(Data([4, 2]))], createdAt: Date())
        var staged: URL?
        let saved = try await CloudKitUploader.uploadSplitting([diagnostic] + records(1)) { batch in
            let record = try #require(batch.first)
            if batch.count > 1 { throw CKError(.limitExceeded) }
            if record.recordID.recordName == "r0" { return [record.recordID: .success(record)] }
            guard let asset = record["payloadAsset"] as? CKAsset else { throw CKError(.limitExceeded) }
            staged = asset.fileURL
            return [record.recordID: .failure(CKError(.serverRecordChanged))]
        }
        #expect(saved == ["r0"])
        let url = try #require(staged)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func anInstallAlreadyInCloudKitCountsAsSavedAndIsLeftAlone() async throws {
        // The install is queued again until acknowledged, so overwriting would rewrite the
        // device fields of installs already uploaded, or fail forever under another iCloud account.
        let pending = PendingRecord(kind: .install, recordName: "install-abc",
                                    fields: [.installID: .string("abc"), .appVersion: .string("3.0")], createdAt: Date())
        let server = CKRecord(recordType: "SPInstall", recordID: CKRecord.ID(recordName: "install-abc"))
        server["appVersion"] = "1.0" as CKRecordValue
        var calls = 0
        let saved = try await CloudKitUploader.uploadSplitting([pending]) { records in
            let record = try #require(records.first)
            calls += 1
            let conflict = CKError(.serverRecordChanged, userInfo: [CKRecordChangedErrorServerRecordKey: server])
            return [record.recordID: .failure(conflict)]
        }
        #expect(calls == 1)
        #expect(saved == ["install-abc"])
        #expect(server["appVersion"] as? String == "1.0")
    }

    @Test func redeliveryClearsOldPayloadFieldsAndPreservesUnknownServerFields() async throws {
        let pending = PendingRecord(kind: .metricSummary, recordName: "same",
                                    fields: [.summary: .bytes(Data([9]))], createdAt: Date())
        let server = CKRecord(recordType: "SPMetricSummary", recordID: CKRecord.ID(recordName: "same"))
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data([1]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let old = CKAsset(fileURL: url)
        server["summaryAsset"] = old
        server["reportAsset"] = old
        server["extra"] = "from a newer reader" as CKRecordValue
        var calls = 0
        let saved = try await CloudKitUploader.uploadSplitting([pending]) { records in
            let record = try #require(records.first)
            calls += 1
            if calls == 1 {
                #expect(!record.changedKeys().contains("summaryAsset"))
                let conflict = CKError(.serverRecordChanged, userInfo: [CKRecordChangedErrorServerRecordKey: server])
                return [record.recordID: .failure(conflict)]
            }
            #expect(record === server)
            #expect(record["extra"] as? String == "from a newer reader")
            #expect(record["summary"] as? Data == Data([9]))
            #expect(record["summaryAsset"] == nil)
            #expect(record["reportAsset"] == nil)
            #expect(record.changedKeys().contains("summaryAsset"))
            return [record.recordID: .success(record)]
        }
        #expect(calls == 2)
        #expect(saved == ["same"])
    }

    @Test func throttledAssetRecoveryStopsSplitSiblingsAndRetainsEarlierAcknowledgements() async throws {
        let diagnostic = PendingRecord(kind: .diagnosticPayload, recordName: "large",
                                       fields: [.payload: .bytes(Data([1]))], createdAt: Date())
        let inputs = [records(1)[0], diagnostic, records(3)[2]]
        var requests: [[String]] = []
        do {
            _ = try await CloudKitUploader.uploadSplitting(inputs) { batch in
                requests.append(batch.map { $0.recordID.recordName })
                if batch.count > 1 { throw CKError(.limitExceeded) }
                let record = try #require(batch.first)
                if record.recordID.recordName == "r0" { return [record.recordID: .success(record)] }
                if record["payloadAsset"] == nil { throw CKError(.limitExceeded) }
                let throttle = CKError(.requestRateLimited, userInfo: [CKErrorRetryAfterKey: 60.0])
                throw CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: [record.recordID: throttle]])
            }
            Issue.record("Expected a throttled upload")
        } catch let failure as InterruptedUpload {
            #expect(failure.accepted == ["r0"])
            #expect(failure.retryAfter == 60)
        }
        #expect(requests == [["r0", "large", "r2"], ["r0"], ["large", "r2"], ["large"], ["large"]])
    }

    @Test func aThrottleInAPartialFailureTakesPrecedenceOverSplitting() async throws {
        var requests = 0
        do {
            _ = try await CloudKitUploader.uploadSplitting(records(2)) { _ in
                requests += 1
                let failures = [CKRecord.ID(recordName: "r0"): CKError(.limitExceeded),
                                CKRecord.ID(recordName: "r1"): CKError(.serviceUnavailable, userInfo: [CKErrorRetryAfterKey: 45.0])]
                throw CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: failures])
            }
            Issue.record("Expected the server retry interval")
        } catch let failure as InterruptedUpload {
            #expect(failure.retryAfter == 45)
            #expect(failure.accepted.isEmpty)
        }
        #expect(requests == 1)
    }

    @Test func rethrowsOtherErrors() async {
        await #expect(throws: InterruptedUpload.self) {
            _ = try await CloudKitUploader.uploadSplitting(records(4)) { _ in throw CKError(.networkUnavailable) }
        }
    }
}

private actor RecordingUploader: RecordUploading {
    private(set) var batches: [[String]] = []
    private let rejecting: Set<String>
    private let config: RemoteSamplingConfig?
    private let interruption: InterruptedUpload?

    init(rejecting: Set<String> = [], config: RemoteSamplingConfig? = nil, interruption: InterruptedUpload? = nil) {
        self.interruption = interruption
        self.rejecting = rejecting
        self.config = config
    }

    private(set) var availabilityChecks = 0

    func isAvailable() async -> Bool {
        availabilityChecks += 1
        return true
    }

    func upload(_ records: [PendingRecord]) async throws -> [String] {
        let names = records.map(\.recordName)
        batches.append(names)
        if let interruption { throw interruption }
        return names.filter { !rejecting.contains($0) }
    }

    func fetchSamplingConfig(bundleID: String) async -> RemoteSamplingConfig? { config }
}

@Suite struct EngineTests {
    @available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
    @MainActor private func makeEngine(_ uploader: RecordingUploader, configuration: Configuration = Configuration(container: .default, sampling: .fixed(rate: 1), diagnosticSampling: .fixed(rate: 1)), isInForeground: Bool = true) throws -> (Engine, DataContainer) {
        let container = DataContainer(directory: temporaryDirectory(), maxAge: 3600, maxCount: 500, bundleIdentifier: context.bundleIdentifier, defaultsSuite: freshSuite())
        let engine = try Engine(configuration: configuration, container: container, uploader: uploader, context: context, isInForeground: { isInForeground })
        return (engine, container)
    }

    @available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
    @MainActor @Test func aBackgroundLaunchIsNotAnOpen() async throws {
        let uploader = RecordingUploader()
        let (engine, container) = try makeEngine(uploader, isInForeground: false)
        await engine.finishLaunch()
        #expect(await uploader.batches.isEmpty)
        #expect(await container.updateRetention { ($0.lastActiveDay, $0) } == nil)

        await engine.recordActivity()
        #expect(await uploader.batches.flatMap { $0 }.count == 2)
    }

    @available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
    @MainActor @Test func startingInTheForegroundIsAnOpen() async throws {
        let uploader = RecordingUploader()
        let (engine, _) = try makeEngine(uploader, isInForeground: true)
        await engine.finishLaunch()
        let names = await uploader.batches.flatMap { $0 }
        #expect(names.contains { $0.hasPrefix("install-") })
        #expect(names.contains { $0.hasPrefix("active-") })
    }

    #if canImport(UIKit) && !os(watchOS)
    @available(iOS 27.0, visionOS 27.0, *)
    @MainActor @Test func enteringTheForegroundIsAnOpen() async throws {
        let uploader = RecordingUploader()
        let (engine, _) = try makeEngine(uploader, isInForeground: false)
        engine.observeForeground()
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        for _ in 0..<200 where await uploader.batches.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await uploader.batches.flatMap { $0 }.contains { $0.hasPrefix("active-") })
    }
    #endif

    @available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
    @MainActor @Test func anEmptyQueueNeverAsksForTheAccount() async throws {
        let uploader = RecordingUploader()
        let (engine, _) = try makeEngine(uploader)
        await engine.flush()
        #expect(await uploader.availabilityChecks == 0)
        await engine.enqueue([PendingRecord(kind: .activeDay, recordName: "a", fields: [:], createdAt: Date())])
        #expect(await uploader.availabilityChecks == 1)
    }

    @available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
    @MainActor @Test func uploadsTheWholeQueueInBatches() async throws {
        let uploader = RecordingUploader()
        let (engine, container) = try makeEngine(uploader)
        let now = Date()
        let records = (0..<150).map {
            PendingRecord(kind: .activeDay, recordName: "r\($0)", fields: [:], createdAt: now + Double($0))
        }
        await engine.enqueue(records)
        #expect(await uploader.batches.map(\.count) == [100, 50])
        #expect(try await container.pendingCount() == 0)
    }

    @available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
    @MainActor @Test func uploadsRecordsLeftInTheLegacyQueue() async throws {
        // 0.1.0 through 0.2.2 never read the folder they wrote to, and 0.2.4 moved away
        // from it, so updated devices held weeks of records that never uploaded.
        let legacy = temporaryDirectory()
        let stranded = (0..<3).map { PendingRecord(kind: .activeDay, recordName: "legacy\($0)", fields: [:], createdAt: Date() - 60) }
        try await DataContainer(directory: legacy, maxAge: 3600, maxCount: 500, bundleIdentifier: context.bundleIdentifier,
                                defaultsSuite: freshSuite()).enqueue(stranded)
        let container = DataContainer(directory: temporaryDirectory(), legacyDirectory: legacy, maxAge: 3600, maxCount: 500,
                                      bundleIdentifier: context.bundleIdentifier, defaultsSuite: freshSuite())
        let uploader = RecordingUploader()
        let engine = try Engine(configuration: Configuration(container: .default, sampling: .fixed(rate: 1)), container: container, uploader: uploader, context: context)
        await engine.flush()
        #expect(await uploader.batches.count == 1)
        #expect(Set(await uploader.batches.flatMap { $0 }) == Set(stranded.map(\.recordName)))
        #expect(try await container.pendingCount() == 0)
    }

    @available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
    @MainActor @Test func keepsRecordsCloudKitDidNotAccept() async throws {
        let uploader = RecordingUploader(rejecting: ["b"])
        let (engine, container) = try makeEngine(uploader)
        await engine.enqueue(["a", "b", "c"].map { PendingRecord(kind: .activeDay, recordName: $0, fields: [:], createdAt: Date()) })
        #expect(try await container.pending(limit: 10).map(\.recordName) == ["b"])
    }

    @available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
    @MainActor @Test func aFullBatchOfRejectedRecordsDoesNotStarveLaterRecords() async throws {
        let now = Date()
        let records = (0...100).map {
            PendingRecord(kind: .activeDay, recordName: "r\($0)", fields: [:], createdAt: now + Double($0))
        }
        let uploader = RecordingUploader(rejecting: Set(records.prefix(100).map(\.recordName)))
        let (engine, container) = try makeEngine(uploader)
        await engine.enqueue(records)
        #expect(await uploader.batches.map(\.count) == [100, 1])
        #expect(try await container.pendingCount() == 100)
    }

    @available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
    @MainActor @Test func throttlingCommitsSuccessfulSavesAndDelaysAnotherFlush() async throws {
        let uploader = RecordingUploader(interruption: InterruptedUpload(accepted: ["r0"], retryAfter: 60))
        let (engine, container) = try makeEngine(uploader)
        let records = ["r0", "r1"].map { PendingRecord(kind: .activeDay, recordName: $0, fields: [:], createdAt: Date()) }
        await engine.enqueue(records)
        await engine.flush()
        #expect(await uploader.batches.count == 1)
        #expect(try await container.pending(limit: 2).map(\.recordName) == ["r1"])
    }

    @available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
    @MainActor @Test func stampsTheSampleRate() async throws {
        let uploader = RecordingUploader(rejecting: ["a"])
        let (engine, container) = try makeEngine(uploader)
        await engine.enqueue([PendingRecord(kind: .activeDay, recordName: "a", fields: [:], createdAt: Date())])
        #expect(try await container.pending(limit: 1).first?.fields[.sampleRate] == .double(1))
    }

    @available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
    @MainActor @Test func zeroRateQueuesNothing() async throws {
        let uploader = RecordingUploader()
        let (engine, container) = try makeEngine(uploader, configuration: Configuration(container: .default, sampling: .fixed(rate: 0)))
        await engine.enqueue([PendingRecord(kind: .activeDay, recordName: "a", fields: [:], createdAt: Date())])
        #expect(try await container.pendingCount() == 0)
        #expect(await uploader.batches.isEmpty)
    }

    @available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
    @MainActor @Test func storesPublishedRatesOncePerDay() async throws {
        let uploader = RecordingUploader(config: RemoteSamplingConfig(sampleRate: 0.5, diagnosticSampleRate: 0.2))
        let (engine, container) = try makeEngine(uploader, configuration: Configuration(container: .default))
        let now = day("2026-11-01T09:00:00Z")
        await engine.refreshSamplingConfig(now: now)
        #expect(await container.sampling() == DataContainer.StoredSampling(sampleRate: 0.5, diagnosticSampleRate: 0.2, fetchedAt: now))
        #expect(await engine.sampleRates() == (metric: 0.5, diagnostic: 0.2))
        await engine.refreshSamplingConfig(now: now + 3600)
        #expect(await container.sampling().fetchedAt == now)
    }
}

@Suite struct ConfigurationTests {
    @available(*, deprecated, message: "Covers the deprecated initializers.")
    @Test func olderInitializersNameTheSameContainer() {
        let current = Configuration(container: .custom("iCloud.x"), sampling: .fixed(rate: 0.5))
        #expect(Configuration(containerIdentifier: "iCloud.x", sampling: .fixed(rate: 0.5)) == current)
        #expect(Configuration(containerIdentifier: "iCloud.x", maxQueuedRecords: 7)
            == Configuration(container: .custom("iCloud.x"), maxPendingRecords: 7))
    }
}

@Suite struct CloudKitEntitlementsTests {
    private let usable = CloudKitEntitlements(
        services: ["CloudKit"], containers: ["iCloud.com.example.a", "iCloud.ABCDE12345.shippulse"], teamIdentifier: "ABCDE12345")

    @Test func allowsTheDefaultAndAnyListedContainer() {
        #expect(usable.problem(opening: .default) == nil)
        #expect(usable.problem(opening: .custom("iCloud.com.example.a")) == nil)
        #expect(CloudKitEntitlements(services: ["*"], containers: ["iCloud.x"]).problem(opening: .custom("iCloud.x")) == nil)
    }

    @Test func defaultIsTheTeamsSharedContainerNotTheFirstOne() {
        #expect(usable.identifier(for: .default) == "iCloud.ABCDE12345.shippulse")
        // Without a Team ID, the shared container is recognized by its name.
        let unsignedTeam = CloudKitEntitlements(services: ["CloudKit"], containers: usable.containers)
        #expect(unsignedTeam.identifier(for: .default) == "iCloud.ABCDE12345.shippulse")
        #expect(CloudKitEntitlements(services: ["CloudKit"], containers: ["iCloud.com.shippulse"]).identifier(for: .default) == nil)
    }

    @Test func rejectsMissingEntitlements() {
        #expect(CloudKitEntitlements(services: [], containers: ["iCloud.x"]).problem(opening: .custom("iCloud.x")) != nil)
        #expect(CloudKitEntitlements(services: ["CloudDocuments"], containers: ["iCloud.x"]).problem(opening: .custom("iCloud.x")) != nil)
        #expect(CloudKitEntitlements(services: ["CloudKit"], containers: []).problem(opening: .default) != nil)
        #expect(usable.problem(opening: .custom("iCloud.com.other")) != nil)
        // The app's own container never stands in for a missing shared one.
        let ownOnly = CloudKitEntitlements(services: ["CloudKit"], containers: ["iCloud.com.example.a"], teamIdentifier: "ABCDE12345")
        #expect(ownOnly.problem(opening: .default) != nil)
    }

    @Test func readsAPropertyList() throws {
        let services = try #require(CloudKitEntitlements(propertyList: MachOFixture.plist(services: ["CloudKit"], containers: ["iCloud.x"])))
        #expect(services == CloudKitEntitlements(services: ["CloudKit"], containers: ["iCloud.x"]))

        let team = try PropertyListSerialization.data(fromPropertyList: ["com.apple.developer.team-identifier": "ABCDE12345"], format: .xml, options: 0)
        #expect(CloudKitEntitlements(propertyList: team)?.teamIdentifier == "ABCDE12345")

        let wildcard = try PropertyListSerialization.data(fromPropertyList: ["com.apple.developer.icloud-services": "*"], format: .xml, options: 0)
        #expect(CloudKitEntitlements(propertyList: wildcard)?.services == ["*"])
        #expect(CloudKitEntitlements(propertyList: Data("not a plist".utf8)) == nil)
    }

    /// Everything reaching `CKContainer` is gated here: with nothing granted it must not be called.
    @Test func uploaderThrowsWithoutTouchingCloudKit() {
        let cases: [(CloudKitEntitlements?, ShipPulseContainer)] = [
            (nil, .default),
            (nil, .custom("iCloud.com.example.a")),
            (CloudKitEntitlements(services: [], containers: []), .default),
            (usable, .custom("iCloud.com.other")),
        ]
        for (entitlements, container) in cases {
            #expect(throws: ShipPulseKitError.self) {
                _ = try CloudKitUploader(configuration: Configuration(container: container), entitlements: entitlements)
            }
        }
    }

    /// This test process has no iCloud entitlement, which used to crash in CloudKit.
    @MainActor
    @available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
    @Test func startThrowsInAProcessWithoutEntitlements() throws {
        do {
            try ShipPulseKit.start(Configuration(container: .default), isMetricKitAvailable: true)
            Issue.record("start() should have thrown")
        } catch {
            #expect(error.code == .iCloudContainerUnavailable)
        }
    }
}

@Suite struct MachOEntitlementsTests {
    private let plist = MachOFixture.plist(services: ["CloudKit"], containers: ["iCloud.x"])
    private let arm64 = MachOEntitlements.cpuARM64
    private let arm64_32: UInt32 = 0x0200_000C

    @Test func readsTheCodeSignatureOfAThinBinary() {
        #expect(MachOEntitlements.propertyList(in: MachOFixture.thin(signature: plist), cpuType: arm64) == plist)
    }

    @Test func readsA32BitBinary() {
        let file = MachOFixture.thin(signature: plist, is64Bit: false)
        #expect(MachOEntitlements.propertyList(in: file, cpuType: arm64_32) == plist)
    }

    @Test func picksTheMatchingSliceOfAUniversalBinary() {
        let other = MachOFixture.plist(services: [], containers: [])
        for is64 in [false, true] {
            let file = MachOFixture.universal(
                [(MachOEntitlements.cpuX86_64, MachOFixture.thin(signature: other)), (arm64, MachOFixture.thin(signature: plist))],
                is64: is64
            )
            #expect(MachOEntitlements.propertyList(in: file, cpuType: arm64) == plist)
            #expect(MachOEntitlements.propertyList(in: file, cpuType: MachOEntitlements.cpuX86_64) == other)
            #expect(MachOEntitlements.propertyList(in: file, cpuType: arm64_32) == nil)
        }
    }

    /// Simulator signatures hold unrelated entitlements, so the section must win.
    @Test func prefersTheSimulatorSectionOverTheSignature() {
        let signed = MachOFixture.plist(services: [], containers: [])
        let file = MachOFixture.thin(signature: signed, section: plist)
        #expect(MachOEntitlements.propertyList(in: file, cpuType: arm64) == plist)
    }

    @Test func aBinaryWithoutEntitlementsHasNone() {
        #expect(MachOEntitlements.propertyList(in: MachOFixture.thin(), cpuType: arm64) == nil)
    }

    /// A malformed file must never trap, wherever it stops.
    @Test func truncatedFilesNeverTrap() {
        let file = MachOFixture.thin(signature: plist, section: plist)
        for length in 0..<file.count {
            _ = MachOEntitlements.propertyList(in: file.prefix(length), cpuType: arm64)
        }
        let universal = MachOFixture.universal([(arm64, file)], is64: true)
        for length in 0..<universal.count {
            _ = MachOEntitlements.propertyList(in: universal.prefix(length), cpuType: arm64)
        }
    }

    @Test func corruptFilesNeverTrap() {
        let file = MachOFixture.universal([(arm64, MachOFixture.thin(signature: plist, section: plist))], is64: false)
        for offset in stride(from: 0, to: file.count, by: 1) {
            for value: UInt8 in [0x00, 0x7F, 0xFF] {
                var corrupt = file
                corrupt[offset] = value
                _ = MachOEntitlements.propertyList(in: corrupt, cpuType: arm64)
            }
        }
        // Every 4-byte field at once pointing past the end, with no valid sum.
        var huge = MachOFixture.thin(signature: plist)
        for offset in stride(from: 16, to: huge.count - 3, by: 4) {
            huge.replaceSubrange(offset..<(offset + 4), with: [0xFF, 0xFF, 0xFF, 0xFF])
        }
        #expect(MachOEntitlements.propertyList(in: huge, cpuType: arm64) == nil)
    }

    #if os(macOS)
    /// Guards the fixture's format against what `codesign` really writes, and the path from
    /// file to entitlements: if it broke, every host app would silently lose its metrics.
    @Test func readsARealCodeSignature() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let binary = directory.appending(path: "signed"), entitlements = directory.appending(path: "e.plist")
        try FileManager.default.copyItem(at: URL(filePath: "/usr/bin/true"), to: binary)
        try plist.write(to: entitlements)

        let codesign = Process()
        codesign.executableURL = URL(filePath: "/usr/bin/codesign")
        codesign.arguments = ["-f", "-s", "-", "--entitlements", entitlements.path, binary.path]
        codesign.standardError = FileHandle.nullDevice
        try codesign.run()
        codesign.waitUntilExit()
        try #require(codesign.terminationStatus == 0)

        #expect(CloudKitEntitlements.of(executable: binary) == CloudKitEntitlements(services: ["CloudKit"], containers: ["iCloud.x"]))
    }

    @Test func aMissingExecutableHasNoEntitlements() {
        #expect(CloudKitEntitlements.of(executable: URL(filePath: "/no/such/executable")) == nil)
    }

    /// `ofRunningApp()` only supplies the URL; this proves it reaches the executable that runs.
    @Test func runningAppReadsItsOwnExecutable() throws {
        let url = try #require(Bundle.main.executableURL)
        #expect(FileManager.default.isExecutableFile(atPath: url.path))
        let expected = try #require(CloudKitEntitlements.of(executable: url), "This test requires readable entitlements in the test runner.")
        #expect(CloudKitEntitlements.ofRunningApp() == expected)
    }
    #endif
}

/// Builds minimal Mach-O files, so the parser's tests need no signed binaries.
private enum MachOFixture {
    static func plist(services: [String], containers: [String]) -> Data {
        let values: [String: [String]] = [
            "com.apple.developer.icloud-services": services,
            "com.apple.developer.icloud-container-identifiers": containers,
        ]
        return (try? PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)) ?? Data()
    }

    static func thin(signature: Data? = nil, section: Data? = nil, is64Bit: Bool = true) -> Data {
        let headerSize = is64Bit ? 32 : 28
        let segmentSize = 72 + 80
        let commandsSize = (signature == nil ? 0 : 16) + (section == nil ? 0 : segmentSize)
        var payload = Data()
        var commands = Data()
        let dataStart = headerSize + commandsSize

        if let section {
            let offset = dataStart + payload.count
            payload.append(section)
            commands.append(le(UInt32(0x19)))
            commands.append(le(UInt32(segmentSize)))
            commands.append(fixedName("__TEXT"))
            commands.append(Data(count: 40)) // vmaddr ... initprot, before nsects.
            commands.append(le(UInt32(1)))
            commands.append(le(UInt32(0)))
            commands.append(fixedName("__entitlements"))
            commands.append(fixedName("__TEXT"))
            commands.append(Data(count: 8))
            commands.append(le64(UInt64(section.count)))
            commands.append(le(UInt32(offset)))
            commands.append(Data(count: 28))
        }
        if let signature {
            let blob = superblob(entitlements: signature)
            commands.append(le(UInt32(0x1D)))
            commands.append(le(UInt32(16)))
            commands.append(le(UInt32(dataStart + payload.count)))
            commands.append(le(UInt32(blob.count)))
            payload.append(blob)
        }

        var file = Data()
        file.append(le(is64Bit ? 0xFEED_FACF : 0xFEED_FACE))
        file.append(Data(count: 12))
        file.append(le(UInt32((signature == nil ? 0 : 1) + (section == nil ? 0 : 1))))
        file.append(le(UInt32(commandsSize)))
        file.append(Data(count: headerSize - file.count))
        file.append(commands)
        file.append(payload)
        return file
    }

    static func universal(_ slices: [(cpu: UInt32, file: Data)], is64: Bool) -> Data {
        let entrySize = is64 ? 32 : 20
        var offset = 8 + entrySize * slices.count
        var header = be(is64 ? 0xCAFE_BABF : 0xCAFE_BABE) + be(UInt32(slices.count))
        var body = Data()
        for slice in slices {
            header += be(slice.cpu) + be(UInt32(0))
            if is64 {
                header += be(UInt32(0)) + be(UInt32(offset)) + be(UInt32(0)) + be(UInt32(slice.file.count)) + be(UInt32(0)) + be(UInt32(0))
            } else {
                header += be(UInt32(offset)) + be(UInt32(slice.file.count)) + be(UInt32(0))
            }
            body.append(slice.file)
            offset += slice.file.count
        }
        return header + body
    }

    private static func superblob(entitlements: Data) -> Data {
        // A leading slot proves the entitlements slot is found by type, not position.
        let other = be(0xFADE_0C02) + be(UInt32(8))
        let headerSize = 12 + 8 * 2
        let blob = be(0xFADE_7171) + be(UInt32(entitlements.count + 8)) + entitlements
        var data = be(0xFADE_0CC0) + be(UInt32(headerSize + other.count + blob.count)) + be(UInt32(2))
        data += be(UInt32(0)) + be(UInt32(headerSize))
        data += be(UInt32(5)) + be(UInt32(headerSize + other.count))
        return data + other + blob
    }

    private static func fixedName(_ name: String) -> Data {
        var data = Data(name.utf8)
        data.append(Data(count: 16 - data.count))
        return data
    }

    private static func le(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    private static func le64(_ value: UInt64) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    private static func be(_ value: UInt32) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
}

@Suite struct ShipPulseKitErrorTests {
    @Test func containerErrorCarriesDetails() {
        let error = ShipPulseKitError.iCloudContainerUnavailable(containerIdentifier: "iCloud.com.example", reason: "no entitlement")
        #expect(error.code == .iCloudContainerUnavailable)
        #expect(error.containerIdentifier == "iCloud.com.example")
        #expect(error.errorDescription?.contains("iCloud.com.example") == true)
        #expect(error.errorDescription?.contains("no entitlement") == true)
    }

    @Test func codesMatchInASwitchWithDefault() {
        let label: String = switch ShipPulseKitError.alreadyStarted.code {
        case .iCloudContainerUnavailable: "container"
        case .alreadyStarted: "started"
        default: "other"
        }
        #expect(label == "started")
        #expect(ShipPulseKitError.alreadyStarted.errorDescription == "ShipPulseKit is already running.")
    }
}
