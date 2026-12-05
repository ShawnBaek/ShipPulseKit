import CloudKit
import Foundation

public enum AcquisitionCloud {
    public enum AccessError: LocalizedError {
        case missingEntitlement
        public var errorDescription: String? { "This build is not entitled to the ShipPulse acquisition container." }
    }

    public static func container() throws -> CKContainer {
        guard let entitlements = CloudKitEntitlements.ofRunningApp(),
              entitlements.problem(opening: AcquisitionSchema.container) == nil else {
            throw AccessError.missingEntitlement
        }
        return CKContainer(identifier: AcquisitionSchema.container)
    }
}
