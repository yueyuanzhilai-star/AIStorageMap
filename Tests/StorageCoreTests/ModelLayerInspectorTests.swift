import Foundation
import StorageCore
import XCTest

final class ModelLayerInspectorTests: XCTestCase {
    func testSupportsOnlyOllamaAndHuggingFace() {
        XCTAssertTrue(ModelLayerAuditor.supportsModelLayerInspector(appID: "ollama"))
        XCTAssertTrue(ModelLayerAuditor.supportsModelLayerInspector(appID: "huggingface-cache"))
        XCTAssertFalse(ModelLayerAuditor.supportsModelLayerInspector(appID: "claude-desktop"))
        XCTAssertFalse(ModelLayerAuditor.supportsModelLayerInspector(appID: "cursor"))
        XCTAssertFalse(ModelLayerAuditor.supportsModelLayerInspector(appID: ""))
    }

    func testDemoReportHasAttentionFindingsAndZeroFreedBytes() {
        let demo = ModelLayerAuditReport.demo()
        XCTAssertEqual(demo.freedBytes, 0)
        XCTAssertTrue(demo.ollama.present)
        XCTAssertTrue(demo.ollama.hasAttentionFindings)
        XCTAssertGreaterThan(demo.ollama.orphanedAllocatedBytes, 0)
        XCTAssertTrue(demo.huggingFace.present)
        XCTAssertTrue(demo.huggingFace.hasAttentionFindings)
        XCTAssertGreaterThan(demo.huggingFace.detachedOnlyAllocatedBytes, 0)
    }

    func testOfficialGuidanceCommandsAreSafeAndNonDestructive() {
        let demo = ModelLayerAuditReport.demo()

        let ollamaCmds = demo.ollama.officialGuidanceCommands
        XCTAssertFalse(ollamaCmds.isEmpty)
        XCTAssertTrue(ollamaCmds.contains { $0.command == "ollama list" })
        for cmd in ollamaCmds {
            XCTAssertFalse(cmd.command.contains("rm -rf"), "Must never suggest raw recursive shell deletion")
        }

        let hfCmds = demo.huggingFace.officialGuidanceCommands
        XCTAssertTrue(hfCmds.contains { $0.command == "huggingface-cli scan-cache" })
        XCTAssertTrue(hfCmds.contains { $0.command == "huggingface-cli delete-cache" })
        for cmd in hfCmds {
            XCTAssertFalse(cmd.command.contains("rm -rf"), "Must never suggest raw recursive shell deletion")
        }

        // Empty audits should still only offer safe read-only listing commands.
        XCTAssertFalse(OllamaLayerAudit.empty.hasAttentionFindings)
        XCTAssertFalse(HuggingFaceLayerAudit.empty.hasAttentionFindings)
        XCTAssertEqual(HuggingFaceLayerAudit.empty.officialGuidanceCommands.map(\.command), ["huggingface-cli scan-cache"])
    }

    func testAnonymizedModelLayerReportStripsPathsAndRepoNames() {
        let anon = ModelLayerAuditReport.demo().anonymized()
        XCTAssertEqual(anon.freedBytes, 0)
        XCTAssertNil(anon.ollama.rootAbbreviatedPath)
        XCTAssertNil(anon.huggingFace.rootAbbreviatedPath)
        XCTAssertTrue(anon.ollama.topOrphanedBlobs.allSatisfy { $0.digest.hasPrefix("orphan-blob-") })
        XCTAssertTrue(anon.huggingFace.repos.allSatisfy { $0.repoID.hasPrefix("repo-") })
    }
}
