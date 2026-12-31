#if canImport(MetricKit) && !os(watchOS) && !os(tvOS) && !os(visionOS)
import Foundation
@_weakLinked import MetricKit
import ShipPulseKitCore
import Testing
@testable import ShipPulseKit

/// Decodes a report without a static reference to its `Decodable` conformance, which the SDK
/// never uses, so ``LinkedBinaryTests`` still sees only the SDK's own MetricKit imports.
@available(iOS 27.0, macOS 27.0, *)
func decodeMetricReport(_ json: Data) throws -> MetricReport {
    let type = try #require((MetricReport.self as Any) as? any Decodable.Type)
    return try #require(try JSONDecoder().decode(type, from: json) as? MetricReport)
}

@Suite struct ReportMapperTests {
    /// A day the app ran only in the background, as iOS 27.3 encodes it: MetricKit writes zero
    /// memory and luminance with a sample count of zero.
    private let backgroundOnlyDay = #"{"stateEntries":[],"intervalEntries":[{"states":[],"duration":{"value":86400,"unit":"s"},"values":[{"peakMemoryMetric":{"value":{"value":0,"unit":"MB"}}},{"suspendedMemoryMetric":{"value":{"standardDeviation":0,"average":{"value":0,"unit":"MB"},"count":0}}},{"pixelLuminanceMetric":{"value":{"average":{"unit":"apl","value":0},"count":0}}},{"totalForegroundTimeMetric":{"value":{"unit":"s","value":0}}},{"totalBackgroundLocationTimeMetric":{"value":{"unit":"s","value":0}}}]}],"version":"2.0.0","timeRange":{"begin":819734400,"end":819820800},"environment":{"isTestFlightApp":false,"hasExceededStateLimit":false,"osVersion":{"buildNumber":"24C101","number":"27.3.1","platform":"iPhone OS"},"bundleIdentifier":"com.example.app","regionFormat":"SG","applicationBuildVersion":"120","lowPowerModeEnabled":false,"latestApplicationVersion":"2.4","includesMultipleApplicationVersions":false,"deviceType":"iPhone18,1","platformArchitecture":"arm64e"}}"#

    @available(iOS 27.0, macOS 27.0, *)
    @Test func leavesOutMissingSamplesAndRecordsTheDeliveryDelay() throws {
        let report = try decodeMetricReport(Data(backgroundOnlyDay.utf8))
        let daily = ReportMapper.dailyReport(from: report, receivedAt: report.timeRange.end + 3600)
        #expect(daily.overall.values == [.foregroundSeconds: 0, .backgroundLocationSeconds: 0])
        #expect(daily.deliveryDelaySeconds == 3600)
    }
}
#endif
