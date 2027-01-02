---
name: integrate-shippulsekit
description: Add ShipPulseKit to an iOS, macOS, watchOS or visionOS app, install its CloudKit schema, and check that records arrive. Use when someone asks to integrate ShipPulseKit, send MetricKit metrics or hitches to CloudKit with it, set up its CloudKit container or schema, or find out why ShipPulse shows no data.
---

# Integrate ShipPulseKit

ShipPulseKit collects MetricKit metrics, diagnostics and anonymous retention records and
uploads them to a **CloudKit container the developer owns**. There is no server. Work through
the steps in order and stop at each **Ask** until the person answers.

Source of truth: the package's `README.md`, `docs/CloudKitSchema.md` and
`docs/HitchTracking.md`. When this skill and those files disagree, follow the files.

## 1. Read the app before changing anything

Collect these facts and show them to the person:

- **Targets:** every app target that should run the SDK (iOS, macOS, watchOS, visionOS),
  and its build configurations.
- **Bundle IDs per configuration:** a configuration with its own bundle ID (Beta, Staging)
  is a separate app to CloudKit.
- **Entitlements:** the `com.apple.developer.icloud-container-identifiers` array of each
  target. Resolve variables: `iCloud.$(CFBundleIdentifier)` becomes a different container
  for each bundle ID.
- **Existing CloudKit use:** Core Data or SwiftData sync, `CKContainer` calls, and which
  database each uses.
- **Launch entry point:** SwiftUI `App.init`, `application(_:didFinishLaunchingWithOptions:)`,
  or both (for example a UIKit iOS app plus a SwiftUI Mac app).
- **Test and preview guards:** how the app already detects UI tests, unit tests and SwiftUI
  previews.

## 2. Choose the container

**Recommend one container shared by all apps of the person's team.** It needs one schema and one
API token, and every record carries its app's `bundleID`. **Ask** whether they already have a
ShipPulse container, and which choice they want:

- **Shared container (recommended):** use their existing ShipPulse container, or create
  `iCloud.<Team ID>.shippulse`, for example `iCloud.ABCDE12345.shippulse`. A container can't be
  renamed or deleted, so **Ask** before creating it. All apps must belong to the same team. Tell
  the person that one token then reads every app, and that `___createdBy` links one iCloud
  account's records across those apps.
- **A container per app:** name it with `.custom("iCloud.…")`. ShipPulseKit only adds `SP`-prefixed
  record types to its schema.

The choice is a required argument, and there is no fallback: `.default` is `iCloud.<Team ID>.shippulse`,
with the Team ID read from the app's signature. The app must also list the container in its
entitlements. If it doesn't, a signed debug build stops with an assertion; release and unsigned
builds throw `.iCloudContainerUnavailable` and send nothing.

To add a container, use **Signing & Capabilities → iCloud → CloudKit** on every target that runs
the SDK. This changes signing and the App ID, so **Ask** first. If the shared container doesn't exist
yet, tell the person to register it: click **+** under the containers list and enter
`iCloud.<Team ID>.shippulse`, with the Team ID from **Membership details** in their Apple Developer
account. In their other apps they refresh the list and check the same container.

- **Append it after the app's own containers.** Code that doesn't name a container uses the first
  one, so a new first entry can redirect the app's own sync.
- Pass the same choice to acquisition if the app uses it:
  `ShipPulseKit.start(Configuration(container: .default))` and
  `ShipPulseKit.acquisition.start(container: .default)`.

If a released version of the app already sends records to another container, read "Moving to
another container" in the README and **Ask** before changing it: history stays behind, and installs
that 0.2.7 or later already recorded get no `SPInstall` record in the new container.

ShipPulseKit writes to the container's public database for cross-user ShipPulse dashboards.

List every container that release builds will actually write to, one per bundle ID. Ask
which ones are in use; unused configurations can be skipped.

## 3. Add the package and start it

1. Add the package, then add the `ShipPulseKit` product to each target:

   ```swift
   .package(url: "https://github.com/ShawnBaek/ShipPulseKit.git", from: "0.3.0")
   ```

   Check the latest release tag first; tags are plain `major.minor.patch`.

2. Call `start(_:)` **once**, early, behind the app's test and preview guards. A second call
   throws `alreadyStarted`. Otherwise `start(_:)` throws `ShipPulseKitError` only when there is no
   usable iCloud container; log the error and let the app keep running.

   ```swift
   // UIKit: application(_:didFinishLaunchingWithOptions:)
   if !isRunningTestsOrPreviews {
       do {
           try ShipPulseKit.start(Configuration(container: .default))
       } catch {
           logger.error("ShipPulseKit disabled: \(error.localizedDescription, privacy: .public)")
       }
   }
   ```

   ```swift
   // SwiftUI
   @main
   struct MyApp: App {
       init() {
           do {
               try ShipPulseKit.start(Configuration(container: .default))
           } catch { /* log; the app runs on without metrics */ }
       }
       var body: some Scene { WindowGroup { ContentView() } }
   }
   ```

   Don't use `try!`, force unwraps, or `fatalError` around the SDK.

   `ShipPulseKit.acquisition.start(container:)` is separate. An app that only calls it sends no metrics,
   diagnostics or retention.

## 4. Optional: screens, regions and launch work

Nothing here is required. Add it where the person cares about a specific screen or interaction.

- **Screens:**
  - UIKit view controllers are reported automatically
    (`tracksScreensAutomatically`, on by default).
  - In SwiftUI, add `.shipPulseScreen()` or `.shipPulseScreen("Name")` to top-level screens.
- **Hitch regions:**
  - Use the APIs in `docs/HitchTracking.md`, for example
    `.shipPulseScrollHitches("Feed")`, `collectionView.shipPulseTrackScrollHitches("Feed")`
    or `ShipPulseKit.withAnimation("CardFlip", .spring) { … }`.
  - Names are `StaticString`. Use one stable name per region, never per item.
- **Launch work:** wrap work the user waits on at launch in
  `await ShipPulseKit.trackLaunchTask("LoadFeed") { … }`. This API exists on iOS and
  macOS only.
  - Start the task early, at scene connection or in the first view's task, not after an
    intro animation. MetricKit ignores launch tasks that begin after the first scene is
    active.

## 5. Privacy declarations

Add these to the app's `PrivacyInfo.xcprivacy` and App Store privacy label:

- **Data types:** Performance Data and Crash Data.
- **Purposes:** App Functionality and Analytics.
- **Tracking:** not tracking.

CloudKit stamps each record with a container-scoped iCloud user record ID (`___createdBy`).
Whether to declare the data as linked to identity is the developer's policy decision. Point
them to the README's Privacy section, and **Ask** them to decide.

## 6. Install the CloudKit schema in Development

Records arrive only after the schema exists. Do this once for each container from step 2. If a
shared container already has the complete schema in Production, skip to step 8. If the app uses
acquisition, check for `SPAcquisitionStage` from `CloudKit/Acquisition.ckdb` too.
`cktool import-schema` **replaces the whole environment schema**, so never import the
fragment by itself.

Prerequisites:
- Ask once for the team ID.
- `xcrun cktool save-token` must already be done by the person.

If the exported schema contains any `SP*` types or the `ShipPulseAdmin` role, compare them
with the package's `ShipPulseKit.ckdb`. Reuse a complete schema. If only part of the schema
is present, report the missing declarations and fields before preparing an additive merge.

For an existing schema, check that `SPMetricSummary` has `reportAsset` and `summaryAsset`
and that `SPDiagnosticPayload` has `payloadAsset`, all of type `ASSET`. Add missing
fields inside their existing declarations. Deploy the schema to Production before
shipping this version.

1. **Back up and merge** (read-only):

   ```bash
   xcrun cktool export-schema --team-id TEAM --container-id CONTAINER --environment development --output-file backup.ckdb
   ```

   For an upgrade, copy the backup to `merged.ckdb` and add missing fields in place.
   For a fresh installation, append the fragment.

   ```bash
   { cat backup.ckdb; echo; sed '1d' ShipPulseKit.ckdb; } > merged.ckdb
   ```

   Get `ShipPulseKit.ckdb` from the package's `CloudKit/` folder at the version the app uses.

2. **Validate** (read-only):

   ```bash
   xcrun cktool validate-schema --team-id TEAM --container-id CONTAINER --environment development --file merged.ckdb
   ```

3. **Check that the merge only adds.** On upgrade, review each new field and verify
   that existing declarations, indexes and grants are intact. On a fresh installation,
   the merged file preserves the complete backup and adds `ShipPulseAdmin` and the
   five SDK record types.

4. **Ask** for approval to import. Name each container and environment, and state that the
   import replaces the Development schema with the merged file.

5. **Re-export right before importing.** If the result differs from `backup.ckdb`, someone
   changed the schema meanwhile: merge again rather than importing a stale file. Then import:

   ```bash
   xcrun cktool import-schema --team-id TEAM --container-id CONTAINER --environment development --file merged.ckdb
   ```

6. **Verify.** Export again and confirm:
   - the `SP*` types and the role are present;
   - no line from `backup.ckdb` is missing.

   Keep the backups and tell the person where they are.

Never run `cktool reset-schema`. Never import into Production.

## 7. Production deploy is the person's job

TestFlight and App Store builds require the developer to deploy the record types to
**Production** once per container. App users sign in to iCloud to write records. Records
wait on the device for up to 30 days (500 at most)
when the schema is missing.

The person deploys in CloudKit Console: **container → Deploy Schema Changes**. Deploy ships
**every** pending Development change, not just ShipPulseKit's.

When the person pastes the Console diff, review it:
- It may contain only `+` lines: `CREATE ROLE ShipPulseAdmin`, the five `SP*` types, and the
  `Users` index from step 8 if it was added.
- Any `-` line, or a change to one of the app's own types, is a reason to stop and investigate.

Afterwards, confirm with a read-only export of the `production` environment.

## 8. Optional: the ShipPulseAdmin role

Use this optional role to change sampling rates (`SPConfig`) or delete old records.

- **Not the Security Roles page:** that page only *defines* what the role may do. Its
  permissions already come from the schema; don't edit or save it.
- **Assign on the user record:** in each environment, open **Data → Records**, query `Users`
  in the public database, and add the role to the developer's own user record.
- **If the query fails:** `Users` lacks a queryable `recordName` index. Add it in
  Development and deploy it.
- **If the record is missing:** a user record exists only after that iCloud account has used
  the container in that environment.

## 9. Verify records arrive

- **Retention:** run a debug build on a device or simulator signed in to iCloud. Records go
  to **Development**. Query `SPInstall` and `SPActiveDay` in the public database in
  Console → Records.
- **Metrics and diagnostics:** these need a physical device.
  - MetricKit delivers reports about once a day, and diagnostics on the next launch.
  - To test sooner, use Xcode's **Debug → Simulate MetricKit Payloads**.
- **Nothing arrives:**
  - Check that the build writes to the environment where the schema is.
  - Check the container (step 2).
  - Check that the device is signed in to iCloud.
  - Check the app's log for the `start()` error.
  - Filter Console by subsystem `ShipPulseKit`, category `Upload`. It logs a missing iCloud
    account, CloudKit error codes per rejected record type, and how many records each
    batch uploaded.
  - Check the log for "ShipPulseKit is off". On an OS seed that lacks part of the Swift
    MetricKit API, the SDK turns itself off. The app runs normally, and no change is needed.

## Report back

Finish with a short table, one row per container:

| Container | Bundle IDs | Development schema | Production schema |
| --- | --- | --- | --- |

Add the release builds that depend on the Production deploy, and anything not verified.
