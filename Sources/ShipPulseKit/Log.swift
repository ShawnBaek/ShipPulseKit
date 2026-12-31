import os

/// The SDK's unified-logging channels, under the `ShipPulseKit` subsystem.
///
/// Upload problems never reach the host app as errors, so these logs are the only way to
/// see why records stay queued. Filter Console by subsystem `ShipPulseKit`. Messages carry
/// counts, record types and CloudKit error codes, never record contents or names, which
/// hold the install ID.
enum Log {
    /// Queueing, migration and uploads.
    static let upload = Logger(subsystem: "ShipPulseKit", category: "Upload")

    /// Intervals around the SDK's own work, to see its cost in Instruments.
    ///
    /// They use the SDK's subsystem, not `MetricManager.logHandle(category:)`, so they never
    /// reach the host app's MetricKit reports.
    static let signposter = OSSignposter(subsystem: "ShipPulseKit", category: "Cost")
}
