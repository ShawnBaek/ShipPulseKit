import Foundation
import Testing
@testable import ShipPulseAcquisition

@Test func stageRetriesSurviveRelaunchWithoutDuplicates() throws {
    var state = AcquisitionState(now: .now)
    state.attribution = try JSONDecoder().decode(AppleAttribution.self, from: Data(
        #"{"attribution":true,"campaignId":50,"countryOrRegion":"EG"}"#.utf8))
    state.stages.formUnion([.trial, .paid])
    state.uploaded.insert(.install)
    let restored = try JSONDecoder().decode(AcquisitionState.self, from: JSONEncoder().encode(state))
    #expect(restored.pending == [.trial, .paid])
    #expect(restored.recordName(for: .trial) == state.recordName(for: .trial))
    #expect(restored.recordName(for: .trial) != state.recordName(for: .paid))
    #expect(restored.installKey != restored.purchaseToken)
}
@Test(arguments: [#"{"attribution":false}"#, #"{"attribution":true}"#,
                   #"{"attribution":true,"orgId":1234567890,"campaignId":1234567890}"#])
func noUploadForUnmatchedIncompleteOrDevelopmentPayload(_ json: String) throws {
    var state = AcquisitionState(now: .now)
    state.attribution = try JSONDecoder().decode(AppleAttribution.self, from: Data(json.utf8))
    #expect(state.pending.isEmpty)
}


@Test func existingCloudKitEntitlementsDetermineTheAcquisitionDestination() throws {
    let entitlements = CloudKitEntitlements(services: ["CloudKit"], containers: ["iCloud.com.app", "iCloud.com.app.metrics"])
    #expect(try AcquisitionCloud.resolveContainerIdentifier(nil, entitlements: entitlements) == "iCloud.com.app")
    #expect(try AcquisitionCloud.resolveContainerIdentifier("iCloud.com.app.metrics", entitlements: entitlements) == "iCloud.com.app.metrics")
    #expect(throws: AcquisitionCloud.AccessError.missingEntitlement) {
        try AcquisitionCloud.resolveContainerIdentifier("iCloud.com.unlisted", entitlements: entitlements)
    }
    #expect(throws: AcquisitionCloud.AccessError.missingEntitlement) {
        try AcquisitionCloud.resolveContainerIdentifier(nil, entitlements: nil)
    }
}

@Test func movingToAnotherContainerPreservesAttributionAndRetriesExistingStages() throws {
    var state = AcquisitionState(now: .now)
    state.attribution = try JSONDecoder().decode(AppleAttribution.self, from: Data(
        #"{"attribution":true,"campaignId":50}"#.utf8))
    state.stages.insert(.trial)
    state.uploaded.formUnion([.install, .trial])
    let previousRecord = state.recordName(for: .trial)

    state.useUploadContainer("iCloud.com.app")
    #expect(state.pending == [.install, .trial])
    #expect(state.recordName(for: .trial) == previousRecord)
    state.uploaded.insert(.install)
    state.useUploadContainer("iCloud.com.app")
    #expect(state.pending == [.trial])
}
