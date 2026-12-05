import SwiftUI

@main
struct DashboardSampleApp: App {
    var body: some Scene {
        WindowGroup("ShipPulse Dashboard") { DashboardView() }
            .defaultSize(width: 980, height: 790)
    }
}
