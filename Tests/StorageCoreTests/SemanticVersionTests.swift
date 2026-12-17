@testable import StorageCore
import XCTest

final class SemanticVersionTests: XCTestCase {
    func testParsesAndComparesNumericDotVersions() throws {
        let baseline = try XCTUnwrap(SemanticVersion("26.1120.50957"))
        let newer = try XCTUnwrap(SemanticVersion("26.1201.41126"))
        let paddedA = try XCTUnwrap(SemanticVersion("4.23118"))
        let paddedB = try XCTUnwrap(SemanticVersion("4.23118.0"))
        let engineOld = try XCTUnwrap(SemanticVersion("158.0.8127.89"))
        let engineNew = try XCTUnwrap(SemanticVersion("158.0.8127.108"))

        XCTAssertLessThan(baseline, newer)
        XCTAssertEqual(paddedA, paddedB)
        XCTAssertEqual(paddedA.hashValue, paddedB.hashValue)
        XCTAssertLessThan(engineOld, engineNew)
    }

    func testRejectsMalformedAndNonNumericVersions() {
        for invalid in ["", "0", "4", "4.23118.0.unsupported", "3.32.25-beta", "1.2.3.4.5", "1.-2.0", " 1.2.3", "1..2", "v2.9.0"] {
            XCTAssertNil(SemanticVersion(invalid), "Expected \(invalid) to fail parsing")
        }
    }

    func testVersionCompatibilityEnforcesBaselineAndUpperMajorBound() {
        let policy = VersionCompatibility(baseline: SemanticVersion(26, 1120, 50957), maxMajorExclusive: 27)
        XCTAssertTrue(policy.matches("26.1120.50957"))
        XCTAssertTrue(policy.matches("26.1201.41126"))
        XCTAssertTrue(policy.matches("26.9999"))
        XCTAssertFalse(policy.matches("26.1119.99999"))
        XCTAssertFalse(policy.matches("25.9999.0"))
        XCTAssertFalse(policy.matches("27.0.0"))
        XCTAssertFalse(policy.matches("26.1201.41126-rc1"))
        XCTAssertFalse(policy.matches(nil))
    }

    func testAppDiscoveryDisplayNamesCoverAllKnownIdentifiers() {
        let expected: [(id: String, name: String)] = [
            ("openai-codex", "ChatGPT / Codex"),
            ("openai-chatgpt-classic", "ChatGPT Classic"),
            ("claude-desktop", "Claude"),
            ("claude-code", L10n.text("Claude Code")),
            ("gemini-cli", L10n.text("Gemini CLI")),
            ("gemini-desktop", L10n.text("Gemini Desktop")),
            ("gemini-web-chrome", L10n.text("Gemini Web · Chrome IndexedDB")),
            ("cursor", L10n.text("Cursor / Grok Build")),
            ("windsurf", L10n.text("Devin Desktop / Windsurf")),
            ("antigravity", L10n.text("Antigravity")),
            ("antigravity-ide", "Antigravity IDE"),
            ("opencode", L10n.text("OpenCode")),
            ("ollama", L10n.text("Ollama")),
            ("lm-studio", L10n.text("LM Studio")),
        ]
        for pair in expected {
            XCTAssertEqual(AppDiscovery.displayName(for: pair.id), pair.name)
        }
        XCTAssertEqual(AppDiscovery.displayName(for: "unknown-future-app"), "unknown-future-app")
    }
}
