# ``ShipPulseKit``

Record every MetricKit metric and diagnostic in your own CloudKit container, with one line.

## Overview

ShipPulseKit measures nothing itself: no frame timers or sampling of the render loop.
Hitches, hangs, launch time, memory and every other metric come from Apple's daily MetricKit
reports, broken down by screen. Records are written to disk first and uploaded to the public
database of a CloudKit container you own. The ShipPulse app reads those records directly.
There is no server.

visionOS has no daily metric reports, so it sends diagnostics and retention only. watchOS
has no MetricKit, so it sends retention only.

```swift
do {
    try ShipPulseKit.start(Configuration(container: .default))
} catch {
    print(error.localizedDescription)
}
```

`.default` is one container for all apps of your team, `iCloud.<Team ID>.shippulse`: you deploy the
schema once and read every app with one API token. Use `.custom(_:)` for a container per app.

Enable **Signing & Capabilities → iCloud → CloudKit** with a container before calling
``ShipPulseKit/ShipPulseKit/start(_:)``. Without a usable container a signed debug build stops with
an assertion, and any other build throws
``ShipPulseKitError`` with code ``ShipPulseKitError/Code/iCloudContainerUnavailable`` instead of
crashing, and the app runs on without metrics.

### Screens

UIKit screens are tracked automatically: ShipPulseKit swizzles
`UIViewController.viewDidAppear(_:)` to report each content view controller's class name to
StateReporting. Set ``Configuration/tracksScreensAutomatically`` to `false` to turn it off.
SwiftUI screens use `shipPulseScreen(_:fileID:)`.

### Records and privacy

Records go to the container's public database for cross-user ShipPulse dashboards.
The app developer deploys the schema to Production. Records the device can't upload yet
stay on disk for
``Configuration/maxPendingRecordAge`` (30 days by default), up to ``Configuration/maxPendingRecords``
(500).

## Topics

### Starting

- ``ShipPulseKit/ShipPulseKit/start(_:)``
- ``Configuration``
- ``ShipPulseContainer``
- ``SamplingMode``
- ``ShipPulseKitError``

### Screens and launch

- ``ShipPulseKit/ShipPulseKit/reportScreen(_:)``
- ``ShipPulseKit/ShipPulseKit/trackLaunchTask(_:_:)``

### Hitch regions

The hitch APIs exist on iOS and macOS only; the UIKit ones on iOS only. watchOS and
visionOS have no MetricKit animation signposts, so these symbols aren't compiled there.

SwiftUI and UIKit get parallel APIs. SwiftUI's are view modifiers, so they are nouns that
describe what is measured; UIKit's are methods, so they are verbs:

| Measures | SwiftUI | UIKit |
| --- | --- | --- |
| An animation | `ShipPulseKit.withAnimation(_:_:category:_:)` | `UIView.shipPulseAnimate(_:withDuration:delay:options:category:animations:completion:)`, `UIViewPropertyAnimator.shipPulseTrackHitches(_:category:)` |
| Scrolling | `View.shipPulseScrollHitches(_:category:)` | `UIScrollView.shipPulseTrackScrollHitches(_:category:)` |
| A region you open and close | `View.shipPulseHitches(_:category:)` (while visible) | ``ShipPulseKit/ShipPulseKit/beginHitchInterval(_:category:)`` and ``HitchInterval/end()`` |

- ``ShipPulseKit/ShipPulseKit/beginHitchInterval(_:category:)``
- ``ShipPulseKit/ShipPulseKit/measureHitches(_:category:_:)``
- ``ShipPulseKit/ShipPulseKit/withAnimation(_:_:category:_:)``
- ``HitchInterval``

### Delivery

- ``ShipPulseKit/ShipPulseKit/flush()``
