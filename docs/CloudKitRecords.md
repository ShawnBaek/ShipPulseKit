# CloudKit record examples

These synthetic examples show the fields ShipPulseKit stores in the public database.
Timestamps in the record fields are shown in UTC for readability. The three `BYTES`
fields use placeholders in the record examples, with their decoded JSON below.
The record types and indexes are defined in [CloudKitSchema.md](CloudKitSchema.md).

## SPInstall

The SDK creates one record per install. It queues the record on the first launch and again
on each launch until CloudKit accepts it, because a queued copy can expire before upload.
Every attempt uses the same record name and `firstLaunch`, and a record that already exists
counts as uploaded and is left unchanged, so the device fields describe the launch that
first uploaded it.

```json
{
  "recordType": "SPInstall",
  "recordName": "install-00000000-0000-4000-8000-000000000001",
  "fields": {
    "bundleID": "com.example.app",
    "appVersion": "2.4.0",
    "build": "120",
    "osVersion": "27.2",
    "device": "iPhone18,1",
    "sampleRate": 1.0,
    "installID": "00000000-0000-4000-8000-000000000001",
    "firstLaunch": "2026-12-01T09:00:00Z"
  }
}
```

## SPActiveDay

The SDK creates one record per install per active UTC day. The day of first launch
has `daysSinceInstall` equal to `0`.

```json
{
  "recordType": "SPActiveDay",
  "recordName": "active-00000000-0000-4000-8000-000000000001-2026-12-04",
  "fields": {
    "bundleID": "com.example.app",
    "appVersion": "2.4.0",
    "build": "120",
    "osVersion": "27.2",
    "device": "iPhone18,1",
    "sampleRate": 1.0,
    "installID": "00000000-0000-4000-8000-000000000001",
    "day": "2026-12-04",
    "daysSinceInstall": 3
  }
}
```

## SPMetricSummary

One record per install and MetricKit report window. The record ID uses the window
start as Unix seconds. `summary` holds the SDK's full-day and per-state values.
`report` carries Apple's own encoding of the report when encoding succeeds.

```json
{
  "recordType": "SPMetricSummary",
  "recordName": "summary-00000000-0000-4000-8000-000000000001-1796256000",
  "fields": {
    "bundleID": "com.example.app",
    "appVersion": "2.4.0",
    "build": "120",
    "osVersion": "27.2",
    "device": "iPhone18,1",
    "sampleRate": 1.0,
    "installID": "00000000-0000-4000-8000-000000000001",
    "timeBegin": "2026-12-03T00:00:00Z",
    "timeEnd": "2026-12-04T00:00:00Z",
    "schemaVersion": 1,
    "isTestFlight": 0,
    "lowPowerMode": 0,
    "summary": "<compressed JSON bytes>",
    "report": "<compressed JSON bytes>"
  }
}
```

### Decoded summary

The SDK normalizes duration histograms to milliseconds, time totals to seconds,
and storage measurements to megabytes.

```json
{
  "schemaVersion": 1,
  "overall": {
    "histograms": {},
    "values": { "cpuTime.seconds": 12.5 },
    "counts": {},
    "signposts": []
  },
  "states": [],
  "lowPowerMode": false,
  "isTestFlight": false,
  "includesMultipleAppVersions": false,
  "exceededStateLimit": false,
  "deliveryDelaySeconds": 48600
}
```

### Decoded Apple report

This is the default `JSONEncoder` format for the example `MetricReport`.
Apple's `timeRange` values here are seconds since 2001-01-01 UTC.

```json
{
  "version": "2.0.0",
  "timeRange": { "begin": 817948800, "end": 818035200 },
  "intervalEntries": [
    {
      "duration": { "unit": "s", "value": 86400 },
      "states": [],
      "values": [
        { "cpuTimeMetric": { "value": { "unit": "s", "value": 12.5 } } }
      ]
    }
  ],
  "stateEntries": []
}
```

## SPDiagnosticPayload

One record per MetricKit diagnostic. The record ID ends in the hexadecimal FNV-1a
hash of the sorted, redacted JSON. Optional fields depend on the diagnostic type.

```json
{
  "recordType": "SPDiagnosticPayload",
  "recordName": "diagnostic-com.example.app-120-crash-23cb276215c754cf",
  "fields": {
    "bundleID": "com.example.app",
    "appVersion": "2.4.0",
    "build": "120",
    "osVersion": "27.2",
    "device": "iPhone18,1",
    "sampleRate": 1.0,
    "kind": "crash",
    "isTestFlight": 0,
    "timeBegin": "2026-12-04T08:00:00Z",
    "timeEnd": "2026-12-04T08:00:00Z",
    "signal": 5,
    "exceptionType": 6,
    "payloadEncoding": "json+zlib",
    "payload": "<compressed JSON bytes>"
  }
}
```

| `kind` | Additional fields copied to the record |
| --- | --- |
| `crash` | `signal`, `exceptionType`, `terminationCategory` when available |
| `hang` | `durationMs` from hang duration |
| `appLaunch` | `durationMs` from launch duration |
| `cpuException` | `durationMs` from total CPU time |
| `diskWriteException` | `writesMB` from total bytes written |
| `memoryException` | Details in `payload` |

### Decoded diagnostic payload

The SDK removes Objective-C exception messages and arguments before storing the
encoded `DiagnosticReport`. Details such as `exceptionCode` and call stacks remain
in the payload.

```json
{
  "version": "2.0.0",
  "timeRange": { "begin": 818064000, "end": 818064000 },
  "environment": {
    "applicationBuildVersion": "120",
    "applicationVersion": "2.4.0",
    "bundleIdentifier": "com.example.app",
    "deviceType": "iPhone18,1",
    "isTestFlightApp": false,
    "lowPowerModeEnabled": false,
    "osVersion": { "number": "27.2", "buildNumber": "ExampleBuild", "platform": "iOS" },
    "pid": 123,
    "platformArchitecture": "arm64",
    "regionFormat": "en_US",
    "signpostData": [],
    "states": []
  },
  "crashDiagnostic": {
    "exceptionCode": 1,
    "exceptionType": 6,
    "signal": 5,
    "callStackTree": {
      "binaryInfo": [{ "name": "ExampleApp", "uuid": "00000000-0000-4000-8000-000000000002" }],
      "callStackPerThread": true,
      "callStackThreads": [{
        "threadAttributed": true,
        "rootFrames": [{
          "address": 4294971392,
          "binaryUUID": "00000000-0000-4000-8000-000000000002",
          "offsetIntoBinaryTextSegment": 4096,
          "sampleCount": 1,
          "subFrames": []
        }]
      }]
    }
  }
}
```

## SPConfig

The SDK reads this optional per-app sampling configuration from the configured
database. A rate of `1.0` includes every install. `sampleRate` applies to metrics and
retention. `diagnosticSampleRate` applies to diagnostics and falls back to `sampleRate`
when omitted.

```json
{
  "recordType": "SPConfig",
  "recordName": "config-com.example.app",
  "fields": {
    "bundleID": "com.example.app",
    "sampleRate": 1.0,
    "diagnosticSampleRate": 1.0
  }
}
```

## Reading a bytes field

The SDK uses `NSData.CompressionAlgorithm.zlib` for `summary`, `report`, and `payload`.
It keeps plain JSON bytes if compression fails.

```swift
import Foundation

func jsonBytes(from data: Data) -> Data {
    (try? (data as NSData).decompressed(using: .zlib) as Data) ?? data
}
```
