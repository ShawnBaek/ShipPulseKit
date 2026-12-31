<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/readme-design/cover-dark.png">
  <img src="docs/readme-design/cover.png" width="936" alt="ShipPulseKit">
</picture>

**See how your app performs on real devices.**

ShipPulseKit sends MetricKit reports, diagnostics and retention data to your own CloudKit public database. You don’t need to run a server.

<p><a href="#1-enable-cloudkit">Set up CloudKit</a> · <a href="#2-install">Install</a> · <a href="#3-start">Start</a> · <a href="#samples">Samples</a> · <a href="#privacy">Privacy</a></p>

## Before you start

MetricKit and retention need iOS, iPadOS, macOS, watchOS or visionOS 27 or later. Use a physical device to check delivery. Apple Ads attribution works separately on iOS and iPadOS 17 or later.

> **Using an existing container?** Export the Development schema and merge the ShipPulseKit definitions before importing. A schema import replaces the entire schema. [Check the setup steps](docs/CloudKitSchema.md#installing-the-schema).

Once you’ve set up the schema and added the package, call this when your app launches.

```swift
import ShipPulseKit

do {
    try ShipPulseKit.start()
} catch {
    print(error.localizedDescription)
}
```

Check the public database in Development for records from a debug build. [ShipPulse](https://github.com/ShawnBaek/ShipPulse) can aggregate them across users.

MetricKit is weak-linked, so an OS seed that lacks part of its Swift API can't crash your app
at launch. There, `start()` does nothing and the other APIs have no effect. You don't need a
linker setting or a check of your own, but if your app also imports MetricKit and uses a
missing symbol, your own reference still has to be weak-linked.

**Integrating with an AI coding agent?** Point it at
[`skills/integrate-shippulsekit/SKILL.md`](skills/integrate-shippulsekit/SKILL.md), or copy
that folder into your project's agent skills (for Claude Code, `.claude/skills/`). It walks
the agent through choosing the container, starting the SDK, installing the CloudKit schema
safely, and checking that records arrive.

## 1. Enable CloudKit

1. Pick a container. **The container your app already uses is fine.** ShipPulseKit writes
   `SP`-prefixed record types alongside the app's own records.
   - **Your app already has iCloud with CloudKit:** call `start()` without arguments to use
     the first container in your entitlements.
   - **You want a separate container** (to keep metrics apart, or because the first
     container in your entitlements isn't the one you want): in Xcode, open
     **Signing & Capabilities → + iCloud**, check **CloudKit** and add it, on every
     platform target that runs the SDK. Then pass it to
     `Configuration(containerIdentifier:)`.
2. Check an existing container against the schema shipped with this SDK and add any missing fields. For a new integration, import
   [`CloudKit/ShipPulseKit.ckdb`](CloudKit/ShipPulseKit.ckdb) into the
   **Development** environment with `xcrun cktool import-schema`. Import **replaces** the
   environment's whole schema, so export the current schema and merge the file into it
   first. That keeps your existing record types and the default `Users` type. The commands are in
   [docs/CloudKitSchema.md](docs/CloudKitSchema.md#installing-the-schema).
3. Before your first TestFlight or App Store build, deploy the schema to **Production**
   using **Deploy Schema Changes** in CloudKit Console. Repeat this deployment when an SDK update adds fields. App users can record data by signing in to iCloud.
   Debug builds write to the
   Development environment; TestFlight and App Store builds write to Production. Until the
   schema is in Production, nothing arrives: release builds keep records on the device for up
   to 30 days (at most 500 records), then drop the oldest. In a shared container, Deploy
   ships *every* pending Development change, so check that the diff lists only the
   ShipPulseKit role and record types (plus the `Users` index from step 4, if you added it).
4. Optionally give your own iCloud user the `ShipPulseAdmin`
   role in each environment to manage sampling rates or delete old records. The
   **Security Roles** page defines what the role can do; it doesn't assign it. To assign
   it, open the environment's **Records** page, query `Users` in the public database, and
   add the role to your user record. If that query fails, `Users` has no queryable
   `recordName` index; add one in Development and deploy it. Your user record exists only
   after your iCloud account has used the container in that environment.

If automatic signing fails with "iCloud Container … is not available", the App ID may still
be linked to a container that no longer exists on your team. Remove the iCloud capability
from the App ID in the developer portal and add it back to clear the stale link.

### SwiftPM schema automation

Adding the Swift package installs the SDK. Use the schema setup above for each container and deploy new fields when upgrading.

A SwiftPM command plugin could prepare the schema in one developer-invoked action in Xcode:

1. Export the container's Development schema with `cktool` and a CloudKit management token.
2. Merge the SDK's `.ckdb` fragment while preserving the container's existing definitions.
3. Validate the merged file and show the changes for review.

Apply the reviewed file explicitly to Development, then deploy to Production in CloudKit
Console. The current package provides the schema fragment and
[manual setup steps](docs/CloudKitSchema.md#installing-the-schema).

[SwiftPM command plugins](https://docs.swift.org/main/documentation/packagemanagerdocs/writingcommandplugin/) ·
[Apple cktool guide](https://developer.apple.com/icloud/ck-tool/)

### What the schema adds

The container schema defines one role and five record types.

| Record type | One record per | Key fields |
| --- | --- | --- |
| `SPMetricSummary` | Install and MetricKit report window | Full-day and per-state `summary`, plus the raw `report` when available |
| `SPDiagnosticPayload` | Diagnostic | `kind`, selected queryable fields, and a redacted `payload` with call stacks |
| `SPInstall` | Install | `installID` and `firstLaunch` for retention cohorts |
| `SPActiveDay` | Install and UTC day the app was opened (background launches don't count on iOS) | `day` and `daysSinceInstall` for retention |
| `SPConfig` | App | Optional `sampleRate` and `diagnosticSampleRate` |

The four SDK types also carry `bundleID`, `appVersion`, `build`, `osVersion`, `device` and
`sampleRate`.

#### Public database permissions

- `_icloud` can **create** records of the four SDK types, so any device signed in to iCloud
  adds its own.
- `_creator` can **write** only the records it created, so retried uploads overwrite instead
  of duplicating.
- `_world` can **read**, so the ShipPulse app can read with your container's API token.
- `ShipPulseAdmin` is the role you assign to your own iCloud user. It can write every type,
  to prune old records, and it is the only role that can create or write `SPConfig`, so
  nobody else can change your sampling rates.

When updating an existing integration, **deploy the schema to Production before shipping
this version**. Oversized reports use the optional `reportAsset`, `summaryAsset` and
`payloadAsset` fields. Readers can use the same decoder for inline and asset bytes.

Full field list and queries: [docs/CloudKitSchema.md](docs/CloudKitSchema.md).

Without a usable container, `start()` throws a `ShipPulseKitError` whose `code` is
`.iCloudContainerUnavailable` instead of crashing. CloudKit would crash an app that lacks
the entitlement, in a way no code can catch, so ShipPulseKit reads the entitlements from
your app's executable first and doesn't call CloudKit without them. Your app keeps running
without metrics.

## 2. Install

```swift
.package(url: "https://github.com/ShawnBaek/ShipPulseKit.git", from: "0.2.7")
```

### Apple Ads attribution

On iOS 17 and later, participating apps can select the `ShipPulseKit` product and report Apple Ads attribution from the same import:

```swift
import ShipPulseKit

// Call on launch. Call refresh() when the app returns to the foreground.
await ShipPulseKit.acquisition.start()
```

Use `ShipPulseKit.acquisition.purchase(_:)` for a StoreKit purchase, or use
`purchaseOptions()` and `observe(_:)` with a StoreKit paywall. The host still
verifies the transaction, grants access and finishes it. Acquisition uses the
first existing CloudKit container in the host’s entitlements. If you pass a custom
container to `ShipPulseKit.start`, pass the same identifier to
`ShipPulseKit.acquisition.start(containerIdentifier:)`. When upgrading from 0.2.4, replace
the first `refresh()` call with `start()` to select the destination before uploading. Add the
[`SPAcquisitionStage` schema](CloudKit/Acquisition.ckdb) to that container’s public
database. StoreKit continues to work in apps without an existing CloudKit container.
The metrics APIs require OS 27 and keep their separate `ShipPulseKit.start()` entry point.

## 3. Start

**SwiftUI**

```swift
@main
struct MyApp: App {
    init() {
        do { try ShipPulseKit.start() }
        catch { print(error.localizedDescription) }   // app runs on without metrics
    }
    var body: some Scene { WindowGroup { ContentView() } }
}
```

**UIKit**

```swift
func application(_ application: UIApplication,
                 didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
    do { try ShipPulseKit.start() } catch { print(error.localizedDescription) }
    return true
}
```

Upload problems never surface as errors in the app. To see why records stay queued, filter
Console (or `log stream --predicate 'subsystem == "ShipPulseKit"'`) by the `ShipPulseKit`
subsystem: it logs a missing iCloud account, CloudKit error codes and each batch's count.

Starting the SDK enables the platform's supported collection. For automatic UIKit screen
tracking, ShipPulseKit swizzles
`UIViewController.viewDidAppear(_:)` to report each content view controller's class name.
Turn it off with `Configuration(tracksScreensAutomatically: false)`.

## Optional: screens and regions

```swift
FeedView().shipPulseScreen()                       // per-screen metrics, named after the file

List(photos) { PhotoRow($0) }
    .shipPulseScrollHitches("PhotoFeed")           // SwiftUI: hitch time while scrolling

collectionView.shipPulseTrackScrollHitches("PhotoFeed")   // UIKit

ShipPulseKit.withAnimation("CardFlip", .spring) { flipped.toggle() }
```

More APIs: [docs/HitchTracking.md](docs/HitchTracking.md).

## Custom CloudKit

```swift
try ShipPulseKit.start(Configuration(
    containerIdentifier: "iCloud.com.example.metrics"
))
```

Omit `containerIdentifier` to use the first container in the app's entitlements.

Other options: `collectsMetrics`, `collectsDiagnostics`, `tracksRetention`, `sampling`,
`diagnosticSampling`, `additionalStateDomains`, `tracksScreensAutomatically`, `maxPendingRecordAge`
(default 30 days) and `maxPendingRecords` (default 500).

### Upgrading from 0.2.x

Remove the old `database:` argument from `Configuration` calls. The SDK reuses the
existing CloudKit schema. Every tagged release before 0.2.4 wrote to the public database,
so on first launch the SDK moves records left in the old `ShipPulseKit/Queue` folder into
the current queue and keeps the existing install ID, first launch and last active day. A
device that already ran 0.2.4 or 0.2.5 keeps the newer install ID instead, and its old
install and active-day records are dropped so it isn't counted twice. Records older than
`maxPendingRecordAge` are dropped as usual. Up to 0.2.2 a path bug kept
the SDK from reading that folder, so an updated device can upload weeks of earlier records
on its first launch. The install record is queued again until CloudKit accepts it, so an
install whose old record expired in the queue is still counted, with its original first
launch.

## MetricKit coverage

✅ means the SDK maps the Swift MetricKit result when the OS delivers it. Xcode 27.2's
iOS SDK defines 30 metric cases and six diagnostic cases.

| Status | Record | Category | Apple MetricKit results |
| --- | --- | --- | --- |
| ✅ | `SPMetricSummary` | Launch and responsiveness | `timeToFirstDraw`, `optimizedTimeToFirstDraw`, `extendedLaunch`, `applicationResumeTime`, `hangTime`, `hitchTime` |
| ✅ | `SPMetricSummary` | Termination and signposts | `foregroundTermination`, `backgroundTermination`, `signpostInterval` |
| ✅ | `SPMetricSummary` | Activity and location | `totalForegroundTime`, `totalBackgroundTime`, `totalBackgroundAudioTime`, `totalBackgroundLocationTime`, `locationActivityTime` |
| ✅ | `SPMetricSummary` | CPU, GPU, and memory | `cpuTime`, `cpuInstructionsCount`, `gpuTime`, `peakMemory`, `suspendedMemory` |
| ✅ | `SPMetricSummary` | Network | `totalWiFiUpload`, `totalWiFiDownload`, `totalCellularUpload`, `totalCellularDownload`, `cellularConditionTime` |
| ✅ | `SPMetricSummary` | Disk | `logicalDiskWrites`, `totalFileCount`, `totalFileSize`, `totalDiskSpaceCapacity` |
| ✅ | `SPMetricSummary` | Display and Metal | `pixelLuminance`, `metalFrameRate` |
| ✅ | `SPDiagnosticPayload` | Diagnostics | `crash`, `hang`, `appLaunch`, `cpuException`, `diskWriteException`, `memoryException` |

| Platform | Metrics | Diagnostics | Install and active-day records |
| --- | --- | --- | --- |
| iOS / iPadOS | ✅ 30 | ✅ 6 | ✅ |
| macOS | ✅ 16 | ✅ 5 | ✅ |
| visionOS | ❌ | ✅ 4 | ✅ |
| watchOS | ❌ | ❌ | ✅ |

On watchOS 27, ShipPulseKit runs on `arm64` watches and uploads retention records to the
host app’s CloudKit container. [Apple Watch compatibility](https://support.apple.com/en-us/108926)

- ⚠️ **Payload only.** Additional interval entries are kept in the raw metric report when
  available. Crash details such as `exceptionCode` and call stacks are stored in the
  redacted diagnostic payload. The structured metric summary covers full-day and per-state
  values, and CloudKit exposes selected diagnostic fields for queries.
- ❌ **Unsupported.** The SDK does not collect through legacy `MXMetricManager`. Apple
  removed the standalone `scrollHitchTime` result from the Swift API. The SDK marks scroll
  regions with signposts for hitch attribution.

[Apple MetricKit reference](https://developer.apple.com/documentation/metrickit)

## Architecture

![ShipPulseKit architecture](docs/design/architecture.png)

- **Collectors** turn MetricKit reports and app launches into records.
- **Engine** applies per-install upload sampling and hands records to **DataContainer**, the only owner of
  on-device state: pending records and a few UserDefaults keys.
- **CloudKitUploader** saves pending records to your CloudKit container. A record leaves the
  device only after CloudKit accepts it.

Source: [docs/design/ShipPulseKit-Architecture.sketch](docs/design/ShipPulseKit-Architecture.sketch).

## CloudKit record examples

See [CloudKitRecords.md](docs/CloudKitRecords.md) for all five record types, with stored
field samples and decoded metric and diagnostic payloads.

## Samples

`Examples/SwiftUISample` and `Examples/UIKitSample` show the same flow: launch tracking, a
home list, a photo grid (collection view) and a photo list (table view), each with screen and
hitch measurement. Open the sample's `.xcodeproj`, set your team, and run it on a device.

Open [DashboardSample](Examples/DashboardSample/DashboardSample.xcodeproj) in Xcode and
run the **DashboardSample** scheme on **My Mac** (macOS 27+). It opens with synthetic data.
Use **Open Export** to load a decoded JSON export or **Data source → CloudKit** to read the
last 30 days from a signed container. The Swift Charts dashboard shows launch p50, peak
memory, recorded hangs, and animation hitch rates. [Dashboard data sources](Examples/DashboardSample/README.md)

## Privacy

The SDK sends no IDFA, IDFV or app user data, and makes no network calls outside CloudKit.
Diagnostics are sent without Objective-C exception messages or arguments, which could
contain user data.

Each install gets a random ID kept in UserDefaults; it is per app, never shared across apps,
and reset when the app is deleted.

Public database records are readable by clients of the container.
CloudKit stamps each record with the creator's container-scoped user record ID
(`___createdBy`), which links records from one iCloud account. For the privacy label,
declare *Diagnostics → Performance Data* and *Crash Data*, used for app functionality and
analytics, not for tracking. Whether you also mark them linked to identity depends on your
own policy; see [docs/CloudKitSchema.md](docs/CloudKitSchema.md#privacy).

## License

Apache-2.0
