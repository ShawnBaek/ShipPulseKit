# ShipPulse Dashboard

Open `DashboardSample.xcodeproj` and run the **DashboardSample** scheme on **My Mac** with
Xcode 27 and macOS 27 or later. The sample links the local `ShipPulseKitCore` package.
Synthetic reports are available at launch.

## Open a local export

Choose **Open Export** (⌘O) and select a decoded JSON file such as `decoded-records.json`.
The importer reads `SPMetricSummary` records in the following envelope. Other record types
are skipped. Each `summary` contains the decoded SDK `DailyReport`.

```json
{
  "records": [{
    "recordType": "SPMetricSummary",
    "recordName": "summary-example-1735689600",
    "fields": {
      "bundleID": "com.example.app",
      "timeBegin": "2025-01-01T00:00:00Z",
      "summary": {
        "schemaVersion": 1,
        "overall": {
          "histograms": { "timeToFirstDraw": { "buckets": [{"start": 300, "end": 310, "count": 3}] } },
          "values": { "peakMemory.mb": 240 }, "counts": {}, "signposts": []
        },
        "states": [], "lowPowerMode": false, "isTestFlight": false,
        "includesMultipleAppVersions": false, "exceededStateLimit": false
      }
    }
  }]
}
```

## Read a CloudKit container

In the app target’s **Signing & Capabilities**, choose the team that owns the data, set a
bundle identifier you control, add **iCloud → CloudKit**, and select the reporting app’s
container. Run the sample with a profile for the environment that holds the records.
Choose **Data source → CloudKit**, select the container, and enter the reporting app’s
bundle ID. The public database needs the ShipPulseKit schema and queryable `bundleID`
and `timeBegin` fields on `SPMetricSummary`.

The sample pages through records from the last 30 UTC calendar days, reads inline summaries, and
fetches `summaryAsset` for oversized summaries. Loading is read-only. Raw Apple reports
and diagnostic stacks are outside the metrics displayed here.

## Reading the charts

Date filters are relative to the latest report for the selected app, so they also work
with historical exports. Launch p50 uses merged time-to-first-draw histogram buckets.
Hitch rate is total hitch milliseconds divided by total animation seconds. Screen rankings
use only `shippulse.screen` states. The overview counts overall hangs once, including
those without an attributed screen. A dash indicates a missing measurement.
