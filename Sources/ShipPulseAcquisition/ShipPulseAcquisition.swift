import Foundation
@_exported import enum ShipPulseKitCore.ShipPulseContainer
import StoreKit
#if os(iOS)
import CloudKit
#endif

/// First-party Apple Ads reporting. The host continues to verify purchases and deliver access.
public actor ShipPulseAcquisition {
    public static let shared = ShipPulseAcquisition()
    private init() {}

    #if os(iOS)
    private var state: AcquisitionState?
    private var containerIdentifier: String?
    private var listener: Task<Void, Never>?
    private var working = false
    private var needsFlush = false
    private let directory = URL.applicationSupportDirectory.appending(path: "ShipPulseAcquisition")
    private var file: URL { directory.appending(path: "install.json") }

    private func load() throws -> AcquisitionState {
        if let state { return state }
        if FileManager.default.fileExists(atPath: file.path) {
            let restored = try JSONDecoder().decode(AcquisitionState.self, from: Data(contentsOf: file))
            state = restored
            return restored
        }
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try folder.setResourceValues(attributes)
        let fresh = AcquisitionState(now: .now)
        try save(fresh)
        return fresh
    }

    private func save(_ updated: AcquisitionState) throws {
        try JSONEncoder().encode(updated).write(to: file, options: .atomic)
        state = updated
    }

    private func update(_ change: (inout AcquisitionState) -> Void) throws {
        var value = try load()
        change(&value)
        try save(value)
    }
    #endif

    /// Starts reporting to a CloudKit container listed in the host app's entitlements.
    ///
    /// Without that entitlement, reporting stays inactive and StoreKit works normally. A signed
    /// debug build on a device stops with an assertion instead, so the mistake is noticed early.
    ///
    /// - Parameter container: The same container as performance monitoring.
    public func start(container: ShipPulseContainer) async {
        #if os(iOS) && !targetEnvironment(simulator)
        if self.containerIdentifier == nil {
            let entitlements = CloudKitEntitlements.ofRunningApp()
            self.containerIdentifier = try? AcquisitionCloud.resolve(container, entitlements: entitlements)
            if let problem = entitlements?.problem(opening: container) {
                assertionFailure("ShipPulseKit can't use container \(container.label): \(problem).")
            }
        }
        await refresh()
        #endif
    }

    /// Starts reporting to a container named by its identifier.
    @available(*, deprecated, message: "Use start(container:) with .default or .custom(_:).")
    public func start(containerIdentifier: String) async {
        await start(container: .custom(containerIdentifier))
    }

    /// Retries attribution and pending writes after the app calls `start(container:)`.
    public func refresh() async {
        #if os(iOS) && !targetEnvironment(simulator)
        guard let containerIdentifier else { return }
        guard !working else { needsFlush = true; return }
        working = true
        defer { working = false }
        guard let verification = try? await AppTransaction.shared,
              case .verified(let app) = verification, app.environment == .production else { return }
        do {
            if try load().uploadContainerIdentifier != containerIdentifier {
                try update { $0.useUploadContainer(containerIdentifier) }
            }
            if listener == nil {
                listener = Task {
                    for await purchase in Transaction.updates { await self.observe(purchase) }
                }
            }
            if state?.attribution == nil {
                let result = try await AttributionClient.lookup()
                try update { $0.attribution = result }
            }
            guard state?.attribution?.attribution == true else { return }
            // Catches a renewal or a deferred purchase delivered while the app was closed.
            for await purchase in Transaction.all { try remember(purchase) }
            repeat {
                needsFlush = false
                try await upload()
            } while needsFlush
        } catch {
            // No change to access or checkout. The last durable state remains available for retry.
        }
        #endif
    }

    /// Purchase options for this installation. Callers with an existing account token must keep theirs.
    public func purchaseOptions() -> Set<Product.PurchaseOption> {
        #if os(iOS) && !targetEnvironment(simulator)
        guard containerIdentifier != nil, let state = try? load(),
              state.attribution?.attribution != false else { return [] }
        return [.appAccountToken(state.purchaseToken)]
        #else
        return []
        #endif
    }

    /// Preserves StoreKit's result and leaves finishing the transaction to the host.
    public func purchase(_ product: Product) async throws -> Product.PurchaseResult {
        let result = try await product.purchase(options: purchaseOptions())
        if case .success(let transaction) = result { await observe(transaction) }
        return result
    }

    public func observe(_ verification: VerificationResult<Transaction>) async {
        #if os(iOS) && !targetEnvironment(simulator)
        do {
            try remember(verification)
            guard state?.pending.isEmpty == false else { return }
            if working { needsFlush = true; return }
            // The host can deliver the purchase immediately; CloudKit work runs separately.
            Task { await refresh() }
        } catch {}
        #endif
    }

    #if os(iOS)
    private func remember(_ result: VerificationResult<Transaction>) throws {
        guard case .verified(let transaction) = result, let state,
              transaction.environment == .production, transaction.productType == .autoRenewable,
              transaction.ownershipType == .purchased, transaction.revocationDate == nil,
              transaction.appAccountToken == state.purchaseToken else { return }
        let stage: AcquisitionStage
        let isTrial: Bool
        if #available(iOS 17.2, *) {
            isTrial = transaction.offer?.paymentMode == .freeTrial
        } else {
            isTrial = transaction.offerPaymentModeStringRepresentation == "FREE_TRIAL"
        }
        if isTrial {
            stage = .trial
        } else if let price = transaction.price, price > 0 {
            stage = .paid
        } else { return }
        guard !state.stages.contains(stage) else { return }
        try update { $0.stages.insert(stage) }
    }

    private func upload() async throws {
        guard let snapshot = state, let attribution = snapshot.attribution,
              let campaign = attribution.campaignId, let bundle = Bundle.main.bundleIdentifier,
              !snapshot.pending.isEmpty else { return }
        guard let containerIdentifier else { return }
        let container = try AcquisitionCloud.container(identifier: containerIdentifier)
        guard try await container.accountStatus() == .available else { return }
        for stage in snapshot.pending {
            let id = CKRecord.ID(recordName: snapshot.recordName(for: stage))
            let record = CKRecord(recordType: AcquisitionSchema.recordType, recordID: id)
            record["bundleID"] = bundle
            record["campaignID"] = campaign
            record["adGroupID"] = attribution.adGroupId
            record["keywordID"] = attribution.keywordId
            record["country"] = attribution.countryOrRegion
            record["conversionType"] = attribution.conversionType
            record["cohortDate"] = snapshot.firstObserved
            record["stage"] = stage.rawValue
            do { _ = try await container.publicCloudDatabase.save(record) }
            catch let error as CKError where error.code == .serverRecordChanged {
                // An earlier attempt already created this immutable installation/stage pair.
            }
            try update { $0.uploaded.insert(stage) }
        }
    }
    #endif
}
