import Foundation

/// The CloudKit container an app sends its records to.
///
/// Every app chooses one; there is no fallback to the app's own container.
public enum ShipPulseContainer: Sendable, Hashable {
    /// The container all apps of your team share: `iCloud.<Team ID>.shippulse`.
    ///
    /// The Team ID comes from the app's own signature, so the same code works in every app of a
    /// team. Register the container once and add it to each app's iCloud entitlements.
    case `default`
    /// A container you name, such as `.custom("iCloud.com.example.app")`.
    ///
    /// The app must list it in its iCloud entitlements.
    case custom(String)

    /// Finds the container's identifier for an app.
    ///
    /// - Parameters:
    ///   - teamIdentifier: The Team ID the app is signed with, or `nil` if its signature has none.
    ///   - containers: The containers the app may use. Without a Team ID, as in some Simulator
    ///     builds, ``default`` is the one named like a shared container. An app can only list
    ///     containers of its own team, so the match can't be another developer's.
    /// - Returns: The identifier, or `nil` when ``default`` can't be worked out.
    package func identifier(teamIdentifier: String?, containers: [String]) -> String? {
        switch self {
        case .custom(let identifier): identifier
        case .default:
            if let teamIdentifier { "iCloud.\(teamIdentifier).shippulse" }
            else { containers.first { $0.wholeMatch(of: /iCloud\.[A-Z0-9]{10}\.shippulse/) != nil } }
        }
    }

    /// The container's name for messages, when its identifier may be unknown.
    package var label: String {
        switch self {
        case .custom(let identifier): identifier
        case .default: "iCloud.<Team ID>.shippulse"
        }
    }
}
