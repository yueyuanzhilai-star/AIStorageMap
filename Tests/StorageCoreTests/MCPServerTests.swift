import Foundation
import XCTest
@testable import StorageCore

final class MCPServerTests: XCTestCase {
    private func parseJSON(_ raw: String?) throws -> [String: Any] {
        let text = try XCTUnwrap(raw)
        let data = Data(text.utf8)
        let obj = try JSONSerialization.jsonObject(with: data, options: [])
        return try XCTUnwrap(obj as? [String: Any])
    }

    func testInitializePingAndNotificationsFollowJSONRPC2() throws {
        let server = MCPServer()

        let initLine = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"test","version":"1.0"}}}"#
        let initResp = try parseJSON(server.processLine(initLine))
        XCTAssertEqual(initResp["jsonrpc"] as? String, "2.0")
        XCTAssertEqual(initResp["id"] as? Int, 1)

        let result = try XCTUnwrap(initResp["result"] as? [String: Any])
        XCTAssertEqual(result["protocolVersion"] as? String, "2025-03-26")
        let serverInfo = try XCTUnwrap(result["serverInfo"] as? [String: Any])
        XCTAssertEqual(serverInfo["name"] as? String, "ai-storage-map")
        XCTAssertEqual(serverInfo["version"] as? String, HeadlessReportFormatter.toolVersion)

        // Notifications must not emit a response.
        XCTAssertNil(server.processLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#))

        // Ping must return an empty object result.
        let pingResp = try parseJSON(server.processLine(#"{"jsonrpc":"2.0","id":"ping-1","method":"ping"}"#))
        XCTAssertEqual(pingResp["id"] as? String, "ping-1")
        let pingResult = try XCTUnwrap(pingResp["result"] as? [String: Any])
        XCTAssertTrue(pingResult.isEmpty)
    }

    func testToolsListDeclaresFiveStrictlyReadOnlyTools() throws {
        let server = MCPServer()
        let resp = try parseJSON(server.processLine(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#))
        let result = try XCTUnwrap(resp["result"] as? [String: Any])
        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.count, 5)

        let names = Set(tools.compactMap { $0["name"] as? String })
        XCTAssertEqual(names, [
            "scan_ai_storage",
            "audit_model_layers",
            "audit_git_worktrees",
            "audit_runtime_versions",
            "audit_time_machine"
        ])

        for tool in tools {
            let annotations = try XCTUnwrap(tool["annotations"] as? [String: Any])
            XCTAssertEqual(annotations["readOnlyHint"] as? Bool, true)
            XCTAssertEqual(annotations["destructiveHint"] as? Bool, false)
            XCTAssertEqual(annotations["idempotentHint"] as? Bool, true)
            XCTAssertEqual(annotations["openWorldHint"] as? Bool, false)
        }
    }

    func testToolsCallExecutesAllFiveAuditorsInDemoAndAnonymizedMode() throws {
        let server = MCPServer()

        // 1. scan_ai_storage
        let scanResp = try parseJSON(server.processLine(
            #"{"jsonrpc":"2.0","id":10,"method":"tools/call","params":{"name":"scan_ai_storage","arguments":{"demo":true,"anonymize":true,"top":3}}}"#
        ))
        let scanResult = try XCTUnwrap(scanResp["result"] as? [String: Any])
        XCTAssertEqual(scanResult["isError"] as? Bool, false)
        let scanText = try XCTUnwrap(((scanResult["content"] as? [[String: Any]])?.first)?["text"] as? String)
        XCTAssertTrue(scanText.contains("\"freedBytes\" : 0"))
        XCTAssertTrue(scanText.contains("\"isAnonymized\" : true"))
        XCTAssertTrue(scanText.contains("\"app-1\""))

        // 2. audit_model_layers
        let layersResp = try parseJSON(server.processLine(
            #"{"jsonrpc":"2.0","id":11,"method":"tools/call","params":{"name":"audit_model_layers","arguments":{"demo":true}}}"#
        ))
        let layersText = try XCTUnwrap((((layersResp["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first)?["text"] as? String)
        XCTAssertTrue(layersText.contains("\"freedBytes\" : 0"))
        XCTAssertTrue(layersText.contains("\"orphanedBlobCount\" : 2"))

        // 3. audit_git_worktrees
        let wtResp = try parseJSON(server.processLine(
            #"{"jsonrpc":"2.0","id":12,"method":"tools/call","params":{"name":"audit_git_worktrees","arguments":{"demo":true}}}"#
        ))
        let wtText = try XCTUnwrap((((wtResp["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first)?["text"] as? String)
        XCTAssertTrue(wtText.contains("\"freedBytes\" : 0"))
        XCTAssertTrue(wtText.contains("\"totalWorktreeCount\" : 4"))

        // 4. audit_runtime_versions (markdown + anonymize)
        let rvResp = try parseJSON(server.processLine(
            #"{"jsonrpc":"2.0","id":13,"method":"tools/call","params":{"name":"audit_runtime_versions","arguments":{"demo":true,"anonymize":true,"format":"markdown"}}}"#
        ))
        let rvText = try XCTUnwrap((((rvResp["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first)?["text"] as? String)
        XCTAssertTrue(rvText.contains("## AI Runtime & Auto-Updater Version Audit (Read-Only · 0 B Freed)"))
        XCTAssertTrue(rvText.contains("version-1"))
        XCTAssertFalse(rvText.contains(".refresh-261105-01"))
        XCTAssertFalse(rvText.contains("### Non-Destructive Inspection Commands"))

        // 5. audit_time_machine
        let tmResp = try parseJSON(server.processLine(
            #"{"jsonrpc":"2.0","id":14,"method":"tools/call","params":{"name":"audit_time_machine","arguments":{"demo":true}}}"#
        ))
        let tmText = try XCTUnwrap((((tmResp["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first)?["text"] as? String)
        XCTAssertTrue(tmText.contains("\"freedBytes\" : 0"))
    }

    func testProtocolAndToolErrorHandling() throws {
        let server = MCPServer()

        // Invalid JSON -> -32700
        let parseErr = try parseJSON(server.processLine("{not valid json"))
        let parseErrObj = try XCTUnwrap(parseErr["error"] as? [String: Any])
        XCTAssertEqual(parseErrObj["code"] as? Int, -32700)

        // Unknown method -> -32601
        let methodErr = try parseJSON(server.processLine(#"{"jsonrpc":"2.0","id":20,"method":"resources/list"}"#))
        let methodErrObj = try XCTUnwrap(methodErr["error"] as? [String: Any])
        XCTAssertEqual(methodErrObj["code"] as? Int, -32601)

        // Unknown tool -> isError: true
        let toolErr = try parseJSON(server.processLine(#"{"jsonrpc":"2.0","id":21,"method":"tools/call","params":{"name":"delete_everything","arguments":{}}}"#))
        let toolErrResult = try XCTUnwrap(toolErr["result"] as? [String: Any])
        XCTAssertEqual(toolErrResult["isError"] as? Bool, true)
    }

    func testShouldRunMCPFlagDetection() {
        XCTAssertTrue(MCPServer.shouldRunMCP(arguments: ["AIStorageMap", "--mcp"]))
        XCTAssertTrue(MCPServer.shouldRunMCP(arguments: ["storage-map-check", "--mcp-server"]))
        XCTAssertFalse(MCPServer.shouldRunMCP(arguments: ["AIStorageMap", "--demo", "--json"]))
        XCTAssertFalse(MCPServer.shouldRunMCP(arguments: ["AIStorageMap"]))
    }
}
