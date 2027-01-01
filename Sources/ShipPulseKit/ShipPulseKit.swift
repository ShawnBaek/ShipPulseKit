import Foundation
#if os(iOS) || os(macOS)
import ShipPulseAcquisition
#endif
import os
import ShipPulseKitCore
#if canImport(MetricKit) && !os(watchOS) && !os(tvOS)
@_weakLinked import MetricKit
#endif

/// The entry point to ShipPulseKit.
///
/// Call ``start(_:)`` once, early in app launch. ShipPulseKit then records every MetricKit
/// metric and diagnostic plus an anonymous first-launch and daily-open signal, queues them
/// on disk, and uploads them to a CloudKit container you own.
///
/// There is no ShipPulse server. The ShipPulse app reads the same container to show vitals
/// and retention, even for apps too small for App Store Connect analytics.
public enum ShipPulseKit {
    #if os(iOS) || os(macOS)
    /// Reports Apple Ads installs and verified subscriptions for participating apps.
    public static var acquisition: ShipPulseAcquisition { .shared }
    #endif
}

@available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension ShipPulseKit {
    @MainActor private static var engine: Engine?

    /// Starts collecting metrics, diagnostics and retention signals.
    ///
    /// Call it once from `application(_:didFinishLaunchingWithOptions:)` or your SwiftUI
    /// `App` initializer. If it throws, the app keeps running without metrics. A signed debug
    /// build whose entitlements don't list the container stops with an assertion instead, so
    /// the mistake can't reach a release unnoticed:
    ///
    /// ```swift
    /// do {
    ///     try ShipPulseKit.start(Configuration(container: .default))
    /// } catch {
    ///     print(error.localizedDescription)
    /// }
    /// ```
    ///
    /// On an OS seed that lacks part of the Swift MetricKit API, this returns without
    /// starting anything, and every other ShipPulseKit API does nothing or just runs your
    /// code. The app needs no check of its own.
    ///
    /// - Parameter configuration: Where records go and what is collected.
    /// - Throws: ``ShipPulseKitError`` with code ``ShipPulseKitError/Code/iCloudContainerUnavailable``
    ///   when the app has no usable iCloud container, or
    ///   ``ShipPulseKitError/Code/alreadyStarted`` on a second call.
    @MainActor
    public static func start(_ configuration: Configuration) throws(ShipPulseKitError) {
        do {
            try start(configuration, isMetricKitAvailable: MetricKitSupport.isAvailable)
        } catch {
            // Unsigned builds, such as CI test hosts, have no entitlements to check, so they only throw.
            if error.code == .iCloudContainerUnavailable,
               CloudKitEntitlements.ofRunningApp()?.problem(opening: configuration.container) != nil {
                assertionFailure(error.localizedDescription)
            }
            throw error
        }
    }

    /// ``start(_:)`` with the MetricKit check passed in, so tests can reach the missing case.
    @MainActor
    static func start(_ configuration: Configuration, isMetricKitAvailable: Bool) throws(ShipPulseKitError) {
        guard isMetricKitAvailable else {
            Logger(subsystem: "ShipPulseKit", category: "Engine").notice("ShipPulseKit is off: this OS build lacks part of the Swift MetricKit API.")
            return
        }
        guard engine == nil else { throw .alreadyStarted }
        let engine = try Engine(configuration: configuration)
        self.engine = engine
        engine.start()
    }

    /// Uploads every record still queued on disk.
    ///
    /// ShipPulseKit already uploads on launch, on each new report and on returning to the
    /// foreground. Call this only for extra delivery points, such as a background task.
    @MainActor
    public static func flush() async {
        await engine?.flush()
    }

    /// Marks the screen the user is on.
    ///
    /// MetricKit then breaks hitches, hangs, memory and every other metric down by screen,
    /// so ShipPulse can show which screen hitches. In SwiftUI, prefer
    /// `shipPulseScreen(_:fileID:)`. In UIKit,
    /// ``Configuration/tracksScreensAutomatically`` reports view controllers for you.
    ///
    /// Main-actor isolated because screens change on the main thread, so transitions are
    /// reported in the order the user saw them.
    ///
    /// - Parameter name: The screen's name, or `nil` when no screen is showing.
    @MainActor
    public static func reportScreen(_ name: String?) {
        ScreenReporter.shared.report(name)
    }

    #if canImport(MetricKit) && !os(watchOS) && !os(tvOS) && !os(visionOS)
    /// Runs work that is part of launch so MetricKit counts it in extended launch time.
    ///
    /// Available on iOS and macOS, not on watchOS or visionOS, where MetricKit has no
    /// launch tasks.
    ///
    /// Use it for work the user waits on before the app is usable, such as loading the
    /// first feed:
    ///
    /// ```swift
    /// let feed = await ShipPulseKit.trackLaunchTask("LoadFeed") {
    ///     await store.loadFeed()
    /// }
    /// ```
    ///
    /// Before ``start(_:)`` succeeds, or when it did nothing because the OS lacks part of the
    /// Swift MetricKit API, the operation simply runs untracked.
    ///
    /// - Parameters:
    ///   - name: A stable name for the task, shown in ShipPulse.
    ///   - operation: The launch work.
    /// - Returns: The operation's result.
    /// - Throws: Whatever `operation` throws.
    @MainActor
    public static func trackLaunchTask<Result, Failure: Error>(
        _ name: String,
        _ operation: () async throws(Failure) -> Result
    ) async throws(Failure) -> Result {
        guard let manager = engine?.metricManager else { return try await operation() }
        return try await manager.trackLaunchTask(id: LaunchTaskID(rawValue: name), operation)
    }
    #endif
}
