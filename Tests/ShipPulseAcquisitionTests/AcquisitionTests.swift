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
