# CloudKit schema

ShipPulseKit writes to the **public database of a container you own**. The ShipPulse app
reads data across users from that database. There is no ShipPulse server.

We recommend one container for all apps of your team, so you install this schema once. Records carry
`bundleID`, and `SPConfig` has one record per app. A container per app works too; then install the
schema in each.

The schema source is [`CloudKit/ShipPulseKit.ckdb`](../CloudKit/ShipPulseKit.ckdb).

## Record types

All types carry the same context fields: `bundleID`, `appVersion`, `build`, `osVersion` and
`device` (model identifier, for example `iPhone17,1`). Every uploaded record also carries
`sampleRate`.

| Type | One record per | Written by | Purpose |
| --- | --- | --- | --- |
| `SPMetricSummary` | install × MetricKit report (about a day) | SDK | **Every** MetricKit metric: `summary` holds a `DailyReport` (all 30 iOS 27 metric types flattened into histograms, values, counts and signposts, plus a per-screen breakdown); `report` holds the raw MetricKit JSON (zlib). Both are compressed; together they are a few KB |
| `SPDiagnosticPayload` | diagnostic | SDK | One crash, hang, app-launch, CPU, disk-write or memory diagnostic with call stacks (`payload`, zlib JSON). `kind`, `durationMs`, `terminationCategory`, `signal` and `exceptionType` are queryable |
| `SPInstall` | install | SDK | `installID`, `firstLaunch`; denominator for retention cohorts |
| `SPActiveDay` | install × UTC day opened in the foreground | SDK | `day`, `daysSinceInstall`; numerator for Dn retention |
| `SPConfig` | app (`config-<bundleID>`) | ShipPulse app | `sampleRate`, `diagnosticSampleRate` the SDK reads once a day |

### Oversized payloads

Most records carry their bytes inline. If CloudKit rejects an individual record for size,
the SDK retries with the same record ID and these optional asset fields.

| Record type | Inline bytes | Asset containing the same bytes |
| --- | --- | --- |
| `SPMetricSummary` | `report` | `reportAsset` |
| `SPMetricSummary` | `summary` | `summaryAsset` |
| `SPDiagnosticPayload` | `payload` | `payloadAsset` |

Read the inline field first. When it is absent, fetch the corresponding asset and use the
same decoder. The SDK moves the raw report first so most dashboard summaries can still
be read inline. Diagnostics use the same redacted bytes in both representations.
An unsuccessful save leaves the original in the local queue under its configured age
and count limits. Other records can continue uploading.

For existing containers, **deploy the schema to Production before shipping this version**.
Add the fields to the existing record types and update readers to support both forms.

### Record names are deterministic

Retries and redelivered payloads overwrite the existing record instead of duplicating it.

- `summary-<installID>-<windowStart>`
- `diagnostic-<bundleID>-<build>-<kind>-<hash>`, where `<hash>` is the FNV-1a hash of the
  redacted, key-sorted diagnostic JSON
- `install-<installID>`
- `active-<installID>-<yyyy-MM-dd>`

## How ShipPulse reads public records

| Question | Query |
| --- | --- |
| Vitals by device model for a build | `SPMetricSummary` where `bundleID == X AND build == B AND timeBegin >= D`, then merge histograms per `device` (`Aggregation.byDeviceModel` in ShipPulseKitCore) |
| New records since last sync | any type where `bundleID == X AND ___modTime > lastSync`, sorted by `___modTime` |
| Dn retention | cohort = `SPInstall.firstLaunch` day; retained = `SPActiveDay` with `daysSinceInstall == n`; each count scaled by `1 / sampleRate` |
| Crash and hang trends | `SPDiagnosticPayload` where `bundleID == X AND kind == "crash" AND timeBegin >= D`; decode `payload` only for stacks |
| Hitches, hangs and memory by screen | decode `summary.states` where `domain == "shippulse.screen"`, then `Aggregation.byState` |
| Exclude TestFlight devices | for `SPDiagnosticPayload`, add `isTestFlight == 0`; not reliable for `SPMetricSummary` (see below) |
| Exclude storage snapshots | decode `summary` and skip it when `overall.isStorageSnapshot` |

Fields used in filters are `QUERYABLE`, and fields used for ordering are `SORTABLE`.
`___recordID` is `QUERYABLE` because CloudKit refuses queries on a type without that index.

`SPMetricSummary.isTestFlight` repeats what MetricKit reports, and on iOS 27.2 and 27.3
MetricKit reported `false` in daily reports from TestFlight builds. Its diagnostic reports from
TestFlight builds said `true`. Filtering by `build` helps only while a build isn't on both
TestFlight and the App Store. StoreKit's `AppTransaction.environment` can't fill the gap: it
says `sandbox` for development builds too, and it describes the running app, not the build the
report covers.

`createdTimestamp - timeEnd` is not upload delay alone. MetricKit delivers a report at most once
a day and only while the app runs, so a report waits until the next launch.
`DailyReport.deliveryDelaySeconds` (0.2.9 and later) holds that part; the rest is upload delay.

MetricKit reports zero memory and luminance when it took no sample, for example on a day the app
only ran in the background. The SDK leaves those values out since 0.2.9, and
`GroupAggregate.add(_:)` skips the zeros earlier versions stored. The raw `report` keeps them.

`totalBackgroundLocationTime` was `0` on iOS 27.2 and 27.3 for an app that did track location in
the background. `locationActivityTime` counts time with location updates running at each requested
accuracy, foreground and background, not time with the GPS hardware on.

MetricKit also delivers reports with an empty time range (`timeBegin == timeEnd`) that hold only
file counts, file sizes and disk space. They are stored like any other report, but they aren't a
day of use. Daily reports don't carry these sizes, so the snapshots are their only source.

On iOS, SDK versions before 0.2.9 also wrote an `SPActiveDay` when the system launched the app in
the background, so earlier retention of an app with background modes is too high. Such a day can
be ruled out only when reports other than storage snapshots cover the whole UTC day and all have
zero `foregroundSeconds`. A missing report proves nothing.

## Volume and sampling

Each install sends about one `SPMetricSummary` (a few KB compressed) and one `SPActiveDay`
per day.

ShipPulse writes `SPConfig.sampleRate` so that the largest device-model group keeps about
300 reporting installs (`Sampling.recommendedRate`). Sampling is
deterministic per install, so the same devices keep reporting and cohorts stay intact.
Without a sampling configuration, `sampleRate` defaults to 1, which means every install reports.

## Public database permissions

| Role | Grant | Why |
| --- | --- | --- |
| `_icloud` | CREATE on SDK types | Any device signed in to iCloud can add its own records. Devices without iCloud keep records queued until they sign in |
| `_creator` | WRITE on SDK types | A device can overwrite only its own records (retries) |
| `_world` | READ | Lets ShipPulse read with a CloudKit Web Services API token from your container. Only your apps and holders of your token can read |
| `ShipPulseAdmin` | CREATE and WRITE on `SPConfig`; WRITE on SDK types | Your own iCloud user: publishes sampling rates and deletes old records. Nobody else can change `SPConfig` |

## Requirements

ShipPulseKit targets iOS, macOS, watchOS and visionOS 27 or later. It uses MetricKit's
Swift `MetricManager` (async report streams) and StateReporting for per-screen attribution.
watchOS has no MetricKit, so it sends only retention records.

## Installing the schema

Once the required record types and fields are deployed in Production, signed-in app users
can write records to the public database.

`cktool import-schema` **replaces** the environment's whole schema, so merge first:

```bash
xcrun cktool export-schema --team-id TEAM --container-id iCloud.com.you.app --environment development --output-file current.ckdb
```

For a container already using ShipPulseKit, copy `current.ckdb` to `merged.ckdb` and
add the missing asset fields inside the existing record types. Preserve all other
declarations, indexes and grants. For a fresh installation with no ShipPulseKit types
or role, append the complete fragment.

```bash
{ cat current.ckdb; echo; sed '1d' ShipPulseKit.ckdb; } > merged.ckdb
```

```bash
xcrun cktool validate-schema --team-id TEAM --container-id iCloud.com.you.app --environment development --file merged.ckdb
```

```bash
xcrun cktool import-schema --team-id TEAM --container-id iCloud.com.you.app --environment development --file merged.ckdb
```

Then:

1. Before your first TestFlight or App Store build, deploy the schema to **Production** in
   CloudKit Console (**Deploy Schema Changes**). Release builds write to Production; until
   the schema is there, their records stay queued on the device. Deploy ships every pending
   Development change, so in a container your app already uses, check that the diff lists
   only the ShipPulseKit role and record types (plus the `Users` index from step 2, if you
   added it).
2. Optionally assign `ShipPulseAdmin` to your iCloud user in each environment to change
   `SPConfig` or delete old records. To assign it, open
   **Records**, query `Users` in the public database and add the role to your user record.
   The query needs a queryable `recordName` index on `Users`. Add it in Development and
   deploy it if needed.

## Privacy

- **What the SDK sends:** no IDFV, IDFA or app user data. `installID` is a random UUID per
  app install, stored in UserDefaults. It is never shared across apps and is reset when the
  app is deleted. Diagnostic JSON has Objective-C exception `composedMessage` and
  `arguments` removed, because they can hold runtime strings with user data.
- **What CloudKit adds:** every record carries `___createdBy`, the creator's
  container-scoped user record ID. It is stable across reinstalls, so it links all records
  from one iCloud account, including diagnostics. In a container shared by several apps, it links
  that account's records across those apps. Public-database records are readable by
  any client of the container (`_world` READ).
- **Privacy label:** declare *Diagnostics → Performance Data* and *Crash Data*, not used for
  tracking. Because of `___createdBy`, decide with your own policy whether they count as
  linked to identity.
- **No deletion by default:** CloudKit has no automatic expiry. ShipPulse prunes records
  older than the retention window you choose, which is why the admin role has WRITE.
