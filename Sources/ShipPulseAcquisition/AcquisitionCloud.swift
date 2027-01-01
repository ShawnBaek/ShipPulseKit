import CloudKit
import Foundation
import ShipPulseKitCore

public enum AcquisitionCloud {
    public enum AccessError: LocalizedError {
        case missingEntitlement
        public var errorDescription: String? { "This build does not have access to the requested CloudKit container." }
    }

    /// Opens a container already configured in the host app's CloudKit entitlements.
    /// Pass nil to select the first listed container.
    public static func container(identifier: String?) throws -> CKContainer {
        let entitlements = CloudKitEntitlements.ofRunningApp()
        guard let identifier = identifier ?? entitlements?.containers.first else { throw AccessError.missingEntitlement }
        return CKContainer(identifier: try resolve(.custom(identifier), entitlements: entitlements))
    }

    static func resolve(_ container: ShipPulseContainer, entitlements: CloudKitEntitlements?) throws -> String {
        guard let entitlements, entitlements.problem(opening: container) == nil,
              let resolved = entitlements.identifier(for: container) else {
            throw AccessError.missingEntitlement
        }
        return resolved
    }

    /// The destination used by older releases. Only dashboards reading historical rows need this.
    @available(*, deprecated, message: "Pass the host's configured container identifier, or nil for its default.")
    public static func container() throws -> CKContainer {
        try container(identifier: AcquisitionSchema.container)
    }
}
