import Foundation
import StorageCore

if MCPServer.shouldRunMCP(arguments: CommandLine.arguments) {
    Foundation.exit(MCPServer().runStdio())
}

let result = HeadlessReportFormatter.execute(
    arguments: CommandLine.arguments,
    executableName: "storage-map-check"
)
if !result.stdout.isEmpty {
    FileHandle.standardOutput.write(Data(result.stdout.utf8))
}
if !result.stderr.isEmpty {
    FileHandle.standardError.write(Data(result.stderr.utf8))
}
Foundation.exit(result.exitCode)
