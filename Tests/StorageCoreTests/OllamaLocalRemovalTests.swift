@testable import StorageCore
import XCTest

final class OllamaLocalRemovalTests: XCTestCase {
    func testPreviewDoesNotRemoveAndConfirmationIsOneShot() async throws {
        let daemon = Fixture()
        let inventory = daemon.inventory()
        let service = daemon.service(inventory)
        let rows = try await inventory.ollamaModels()
        let target = try XCTUnwrap(rows.first { $0.identifier == "sample:latest" })

        let plan = try await service.preview(target)
        XCTAssertEqual(plan.name, "sample:latest")
        XCTAssertEqual(plan.revision, String(repeating: "a", count: 12))
        let before = await daemon.removals
        XCTAssertTrue(before.isEmpty)

        try await service.confirm(plan)
        let after = try await inventory.ollamaModels()
        XCTAssertEqual(after.map(\.identifier), ["neighbor:latest"])
        await expectError(.changed) { try await service.confirm(plan) }
        let invoked = await daemon.removals
        XCTAssertEqual(invoked, ["sample:latest"])
    }

    func testChangedRevisionAndLoadedAliasBothStopBeforeMutation() async throws {
        let daemon = Fixture()
        let inventory = daemon.inventory()
        let service = daemon.service(inventory)
        let initial = try await inventory.ollamaModels()
        let original = try XCTUnwrap(initial.first { $0.identifier == "sample:latest" })
        let plan = try await service.preview(original)
        await daemon.replaceRevision(with: "c")
        await expectError(.changed) { try await service.confirm(plan) }

        let refreshed = try await inventory.ollamaModels()
        let target = try XCTUnwrap(refreshed.first { $0.identifier == "sample:latest" })
        let next = try await service.preview(target)
        await daemon.loadAlias(ofRevision: "c")
        await expectError(.changed) { try await service.confirm(next) }
        let invoked = await daemon.removals
        XCTAssertTrue(invoked.isEmpty)
    }

    func testReplacementDaemonOrUnsupportedVersionDoesNotReceiveRemoval() async throws {
        let daemon = Fixture()
        let inventory = daemon.inventory()
        let service = daemon.service(inventory)
        let rows = try await inventory.ollamaModels()
        let target = try XCTUnwrap(rows.first { $0.identifier == "sample:latest" })
        let plan = try await service.preview(target)
        await daemon.restart()
        await expectError(.unverifiedService) { try await service.confirm(plan) }

        await daemon.changeVersion()
        do {
            _ = try await service.preview(target)
            XCTFail("Expected the unverified version to be rejected.")
        } catch {
            XCTAssertEqual(error as? OllamaRemovalError, .unverifiedService)
        }
        let invoked = await daemon.removals
        XCTAssertTrue(invoked.isEmpty)
    }

    func testUnconfirmedResponseIsNeverRetriedAndPlanCanBeDiscarded() async throws {
        let daemon = Fixture()
        let inventory = daemon.inventory()
        let service = daemon.service(inventory)
        let initial = try await inventory.ollamaModels()
        let target = try XCTUnwrap(initial.first { $0.identifier == "sample:latest" })
        let cancelled = try await service.preview(target)
        await service.discard(cancelled)
        await expectError(.changed) { try await service.confirm(cancelled) }

        let plan = try await service.preview(target)
        await daemon.simulateLostResponse()
        await expectError(.unconfirmed) { try await service.confirm(plan) }
        await expectError(.changed) { try await service.confirm(plan) }
        let invoked = await daemon.removals
        XCTAssertEqual(invoked, ["sample:latest"])
    }

    func testAnUnavailableEstimateDoesNotPreventNativeRemoval() async throws {
        let daemon = Fixture()
        await daemon.makeEstimateUnavailable()
        let inventory = daemon.inventory()
        let service = daemon.service(inventory)
        let rows = try await inventory.ollamaModels()
        let target = try XCTUnwrap(rows.first { $0.identifier == "sample:latest" })

        let plan = try await service.preview(target)
        XCTAssertNil(plan.estimatedReclaimableBytes)
        try await service.confirm(plan)

        let removed = await daemon.removals
        XCTAssertEqual(removed, ["sample:latest"])
        let checked = await daemon.estimateRequests
        XCTAssertEqual(checked, [.init(name: "sample:latest", digest: String(repeating: "a", count: 64))])
    }

    func testEstimateIsReverifiedAndSameBytesOnChangedGraphDoNotAuthorizeRemoval() async throws {
        let daemon = Fixture()
        let inventory = daemon.inventory()
        let service = daemon.service(inventory)
        let rows = try await inventory.ollamaModels()
        let target = try XCTUnwrap(rows.first { $0.identifier == "sample:latest" })
        await daemon.setEstimate(bytes: 8192, snapshot: "initial")

        let plan = try await service.preview(target)
        XCTAssertEqual(plan.estimatedReclaimableBytes, 8192)
        await daemon.setEstimate(bytes: 8192, snapshot: "changed")
        await expectError(.estimateChanged) { try await service.confirm(plan) }
        let before = await daemon.removals
        XCTAssertTrue(before.isEmpty)

        let next = try await service.preview(target)
        try await service.confirm(next)
        let removed = await daemon.removals
        XCTAssertEqual(removed, ["sample:latest"])
        let checked = await daemon.estimateRequests
        XCTAssertEqual(checked.count, 4)
    }

    func testAZeroEstimateIsKnownAndItsLossRequiresAnotherPreview() async throws {
        let daemon = Fixture()
        let inventory = daemon.inventory()
        let service = daemon.service(inventory)
        let rows = try await inventory.ollamaModels()
        let target = try XCTUnwrap(rows.first { $0.identifier == "sample:latest" })
        await daemon.setEstimate(bytes: 0, snapshot: "all-shared")

        let plan = try await service.preview(target)
        XCTAssertEqual(plan.estimatedReclaimableBytes, 0)
        await daemon.makeEstimateUnavailable()
        await expectError(.estimateChanged) { try await service.confirm(plan) }
        let before = await daemon.removals
        XCTAssertTrue(before.isEmpty)
    }

    private func expectError(
        _ expected: OllamaRemovalError, action: () async throws -> Void,
        file: StaticString = #filePath, line: UInt = #line
    ) async {
        do {
            try await action()
            XCTFail("Expected removal to stop.", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? OllamaRemovalError, expected, file: file, line: line)
        }
    }

    private actor Fixture {
        let digestB = String(repeating: "b", count: 64)
        var digestA = String(repeating: "a", count: 64)
        var runningAlias: String?
        var version = OllamaDaemonIdentity.verifiedVersion
        var processStart: UInt64 = 1
        var removesTarget = false
        var responseLost = false
        var removals: [String] = []
        var estimateValue: OllamaReclaimEstimator.Estimate?
        var estimateUnavailable = false
        var estimateRequests: [OllamaReclaimEstimator.Tag] = []

        nonisolated func inventory() -> LocalModelInventory {
            LocalModelInventory { try await self.fetch($0) }
        }

        nonisolated func service(_ inventory: LocalModelInventory) -> OllamaLocalRemoval {
            OllamaLocalRemoval(
                inventory: inventory, version: OllamaDaemonIdentity.verifiedVersion,
                verifyDaemon: { await self.owner() }, remove: { try await self.delete($0, peer: $1) },
                estimate: { try await self.checkEstimate($0, peer: $1) }
            )
        }

        nonisolated func rangeService(_ inventory: LocalModelInventory) -> OllamaLocalRemoval {
            OllamaLocalRemoval(
                inventory: inventory, isSupportedVersion: { OllamaDaemonIdentity.isSupportedVersion($0) },
                verifyDaemon: { await self.owner() }, remove: { try await self.delete($0, peer: $1) },
                estimate: { try await self.checkEstimate($0, peer: $1) }
            )
        }

        func replaceRevision(with digit: String) { digestA = String(repeating: digit, count: 64) }
        func loadAlias(ofRevision digit: String) { runningAlias = String(repeating: digit, count: 64) }
        func restart() { processStart += 1 }
        func changeVersion() { version = "0.40.99" }
        func simulateLostResponse() { responseLost = true }

        func setEstimate(bytes: Int64, snapshot: String) {
            estimateUnavailable = false
            estimateValue = .init(allocatedBytes: bytes, logicalBytes: bytes, exclusiveBlobCount: bytes == 0 ? 0 : 1,
                                  selectedModelBlobDigest: digestB, snapshotFingerprint: snapshot)
        }

        func makeEstimateUnavailable() { estimateUnavailable = true }

        private func checkEstimate(
            _ selected: OllamaReclaimEstimator.Tag, peer: OllamaDaemonIdentity
        ) throws -> OllamaReclaimEstimator.Estimate? {
            guard peer == owner() else { throw OllamaRemovalError.unverifiedService }
            estimateRequests.append(selected)
            if estimateUnavailable { throw OllamaReclaimEstimator.Failure.unavailable }
            return estimateValue
        }

        private func owner() -> OllamaDaemonIdentity {
            OllamaDaemonIdentity(pid: 42, startedSeconds: processStart, startedMicroseconds: 0)
        }

        private func fetch(_ endpoint: LocalModelInventory.Endpoint) throws -> Data {
            let record: [String: Any]
            switch endpoint {
            case .ollamaInstalled:
                var models: [[String: Any]] = [["name": "neighbor:latest", "size": 80, "digest": digestB]]
                if !removesTarget { models.append(["name": "sample:latest", "size": 100, "digest": digestA]) }
                record = ["models": models]
            case .ollamaRunning:
                let models = runningAlias.map { [["name": "sample-alias:latest", "digest": $0]] } ?? []
                record = ["models": models]
            case .ollamaVersion:
                record = ["version": version]
            case .lmStudioInstalled:
                record = ["models": []]
            }
            return try JSONSerialization.data(withJSONObject: record)
        }

        private func delete(_ name: String, peer: OllamaDaemonIdentity) throws {
            guard peer == owner() else { throw OllamaRemovalError.unverifiedService }
            removals.append(name)
            removesTarget = name == "sample:latest"
            if responseLost { throw URLError(.timedOut) }
        }

        func setVersion(_ next: String) { version = next }
    }

    func testSemanticVersionRangeAllowsCompatibleBuildsAndRejectsMidOperationChange() async throws {
        let daemon = Fixture()
        let inventory = daemon.inventory()
        let service = daemon.rangeService(inventory)
        let rows = try await inventory.ollamaModels()
        let target = try XCTUnwrap(rows.first { $0.identifier == "sample:latest" })

        for unsupported in ["0.40.18", "1.0.0", "0.40.19-dev"] {
            await daemon.setVersion(unsupported)
            await expectError(.unverifiedService) { _ = try await service.preview(target) }
        }

        await daemon.setVersion("0.41.0")
        let plan = try await service.preview(target)
        await daemon.setVersion("0.41.1")
        await expectError(.unverifiedService) { try await service.confirm(plan) }

        let nextPlan = try await service.preview(target)
        try await service.confirm(nextPlan)
        let invoked = await daemon.removals
        XCTAssertEqual(invoked, ["sample:latest"])
    }
}
