import Foundation
import StorageCore
import XCTest

final class StorageBudgetTests: XCTestCase {
    func testEvaluatorReturnsNilWhenPolicyDisabled() {
        let policy = StorageBudgetPolicy(maxTotalBytes: nil, maxPreviewableBytes: nil)
        XCTAssertFalse(policy.isEnabled)
        XCTAssertNil(
            StorageBudgetEvaluator.evaluate(
                totalAllocatedBytes: 10_000_000_000,
                previewableAllocatedBytes: 1_000_000_000,
                policy: policy
            )
        )
    }

    func testEvaluatorDistinguishesWithinApproachingAndExceededStates() throws {
        let limit = StorageBudgetPolicy.gigabytes(100)
        let policy = StorageBudgetPolicy(maxTotalBytes: limit)

        let within = try XCTUnwrap(
            StorageBudgetEvaluator.evaluate(
                totalAllocatedBytes: StorageBudgetPolicy.gigabytes(50),
                previewableAllocatedBytes: 0,
                policy: policy
            )
        )
        XCTAssertEqual(within.status, .withinBudget)
        XCTAssertFalse(within.exceeded)
        XCTAssertEqual(within.totalOverageBytes, 0)
        XCTAssertEqual(within.totalHeadroomBytes, StorageBudgetPolicy.gigabytes(50))
        XCTAssertEqual(within.freedBytes, 0)

        let approaching = try XCTUnwrap(
            StorageBudgetEvaluator.evaluate(
                totalAllocatedBytes: StorageBudgetPolicy.gigabytes(85),
                previewableAllocatedBytes: 0,
                policy: policy
            )
        )
        XCTAssertEqual(approaching.status, .approaching)
        XCTAssertFalse(approaching.exceeded)
        XCTAssertEqual(approaching.freedBytes, 0)

        let exceeded = try XCTUnwrap(
            StorageBudgetEvaluator.evaluate(
                totalAllocatedBytes: StorageBudgetPolicy.gigabytes(112),
                previewableAllocatedBytes: 0,
                policy: policy
            )
        )
        XCTAssertEqual(exceeded.status, .exceeded)
        XCTAssertTrue(exceeded.exceeded)
        XCTAssertTrue(exceeded.totalExceeded)
        XCTAssertEqual(exceeded.totalOverageBytes, StorageBudgetPolicy.gigabytes(12))
        XCTAssertEqual(exceeded.totalHeadroomBytes, 0)
        XCTAssertEqual(exceeded.freedBytes, 0)
    }

    func testPreviewableBudgetCanTriggerExceededIndependently() throws {
        let policy = StorageBudgetPolicy(
            maxTotalBytes: StorageBudgetPolicy.gigabytes(200),
            maxPreviewableBytes: StorageBudgetPolicy.gigabytes(5)
        )
        let eval = try XCTUnwrap(
            StorageBudgetEvaluator.evaluate(
                totalAllocatedBytes: StorageBudgetPolicy.gigabytes(40),
                previewableAllocatedBytes: StorageBudgetPolicy.gigabytes(7),
                policy: policy
            )
        )
        XCTAssertEqual(eval.status, .exceeded)
        XCTAssertTrue(eval.exceeded)
        XCTAssertFalse(eval.totalExceeded)
        XCTAssertTrue(eval.previewableExceeded)
        XCTAssertEqual(eval.previewableOverageBytes, StorageBudgetPolicy.gigabytes(2))
        XCTAssertEqual(eval.freedBytes, 0)
    }

    func testCLIParseRecognizesBudgetFlagsAndRejectsInvalidValues() throws {
        XCTAssertTrue(HeadlessCLIOptions.shouldRunHeadless(arguments: ["AIStorageMap", "--max-gb", "50"]))
        XCTAssertTrue(HeadlessCLIOptions.shouldRunHeadless(arguments: ["AIStorageMap", "--max-gb=50"]))
        XCTAssertTrue(HeadlessCLIOptions.shouldRunHeadless(arguments: ["AIStorageMap", "--max-previewable-gb=5.5"]))

        let parsed = try HeadlessCLIOptions.parse(["AIStorageMap", "--demo", "--max-gb", "50", "--max-previewable-gb=2.5", "--json"])
        XCTAssertEqual(parsed.maxTotalGB, 50)
        XCTAssertEqual(parsed.maxPreviewableGB, 2.5)

        XCTAssertThrowsError(try HeadlessCLIOptions.parse(["AIStorageMap", "--max-gb", "0"])) { error in
            XCTAssertEqual(error as? HeadlessCLIError, .invalidBudgetLimit("--max-gb", "0"))
        }
        XCTAssertThrowsError(try HeadlessCLIOptions.parse(["AIStorageMap", "--max-previewable-gb", "-3"])) { error in
            XCTAssertEqual(error as? HeadlessCLIError, .invalidBudgetLimit("--max-previewable-gb", "-3"))
        }
    }

    func testHeadlessCLIReturnsExitCode3WhenExceededAnd0WhenWithinBudget() throws {
        let exceeded = HeadlessReportFormatter.execute(
            arguments: ["AIStorageMap", "--demo", "--max-gb", "50", "--json", "--anonymize"],
            executableName: "AIStorageMap"
        )
        XCTAssertEqual(exceeded.exitCode, StorageBudgetEvaluator.exceededExitCode)
        XCTAssertEqual(exceeded.exitCode, 3)
        let exceededData = try XCTUnwrap(exceeded.stdout.data(using: .utf8))
        let exceededPayload = try JSONDecoder().decode(HeadlessDiagnosticPayload.self, from: exceededData)
        XCTAssertEqual(exceededPayload.toolVersion, HeadlessReportFormatter.toolVersion)
        XCTAssertEqual(exceededPayload.summary.freedBytes, 0)
        let budget = try XCTUnwrap(exceededPayload.budget)
        XCTAssertEqual(budget.status, .exceeded)
        XCTAssertTrue(budget.exceeded)
        XCTAssertEqual(budget.freedBytes, 0)
        XCTAssertFalse(exceeded.stdout.contains("/Users/"))

        let within = HeadlessReportFormatter.execute(
            arguments: ["AIStorageMap", "--demo", "--max-gb", "150", "--markdown"],
            executableName: "AIStorageMap"
        )
        XCTAssertEqual(within.exitCode, 0)
        XCTAssertTrue(within.stdout.contains("## Storage Budget Evaluation (Read-Only)"))
        XCTAssertTrue(within.stdout.contains("within_budget"))
    }
}
