import Foundation

/// Only the fields needed for the campaign report are retained from Apple's response.
struct AppleAttribution: Codable, Equatable, Sendable {
    let attribution: Bool
    let orgId: Int64?
    let campaignId: Int64?
    let adGroupId: Int64?
    let keywordId: Int64?
    let countryOrRegion: String?
    let conversionType: String?

    var isTestPayload: Bool { orgId == 1234567890 && campaignId == 1234567890 }
}

public enum AcquisitionStage: String, CaseIterable, Codable, Sendable {
    case install, trial, paid
}

/// Shared with the dashboard. A row counts one attributed installation reaching a stage.
/// The original StoreKit account token is never written to CloudKit.
public enum AcquisitionSchema {
    public static let container = "iCloud.com.sungwookbaek.shippulse.acquisition"
    public static let recordType = "SPAcquisitionStage"
}

struct AcquisitionState: Codable, Sendable {
    let installKey: UUID
    let purchaseToken: UUID
    let firstObserved: Date
    var attribution: AppleAttribution?
    var stages: Set<AcquisitionStage> = [.install]
    var uploaded: Set<AcquisitionStage> = []
    var uploadContainerIdentifier: String?

    mutating func useUploadContainer(_ identifier: String) {
        guard uploadContainerIdentifier != identifier else { return }
        // Older state stored receipts for uploads to the former shared container.
        uploaded.removeAll()
        uploadContainerIdentifier = identifier
    }

    init(now: Date) {
        installKey = UUID()
        purchaseToken = UUID()
        firstObserved = now
    }

    var pending: Set<AcquisitionStage> {
        guard let attribution, attribution.attribution, attribution.campaignId != nil,
              !attribution.isTestPayload else { return [] }
        return stages.subtracting(uploaded)
    }

    func recordName(for stage: AcquisitionStage) -> String {
        "\(installKey.uuidString)-\(stage.rawValue)"
    }
}
