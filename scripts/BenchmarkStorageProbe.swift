import Foundation

@main
struct BenchmarkStorageProbe {
    struct Measurement: Encodable {
        let scanMilliseconds: Double
        let targets: Int
        let completed: Int
        let incomplete: Bool
        let cancelled: Bool
        let cancellationMilliseconds: Double?
        let allocatedBytes: Int64?
        let logicalBytes: Int64?
        let skippedLinks: Int?
    }

    static func main() throws {
        let arguments = Array(CommandLine.arguments.dropFirst())
        let targets: [ScanTarget]
        let synthetic: Bool
        let cancelAfter: Int?
        if arguments == ["--installed"] {
            synthetic = false
            cancelAfter = nil
            targets = AppDiscovery().discover()
        } else {
            guard arguments.count == 3,
                  let sectionCount = Int(arguments[1]), sectionCount > 0,
                  let cutoff = Int(arguments[2]), (0..<sectionCount).contains(cutoff) else {
                throw CocoaError(.validationMissingMandatoryProperty)
            }
            synthetic = true
            cancelAfter = cutoff == 0 ? nil : cutoff
            let project = URL(fileURLWithPath: arguments[0], isDirectory: true)
            targets = (0..<sectionCount).map { index in
                let id = String(format: "section-%02d", index)
                let folder = project.appendingPathComponent(id, isDirectory: true)
                return ScanTarget(id: id, name: id, roots: [
                    ScanRoot(url: folder, category: .unknown),
                    ScanRoot(url: folder.appendingPathComponent("group-00", isDirectory: true), category: .cache),
                ])
            }
        }

        let clock = ProcessInfo.processInfo
        var requestedAt: TimeInterval?
        let report = StorageScanner().scan(targets, isCancelled: { requestedAt != nil }, onProgress: { progress in
            if progress.completed == cancelAfter, requestedAt == nil {
                requestedAt = clock.systemUptime
            }
        })
        let stoppedAt = clock.systemUptime
        let measurement = Measurement(
            scanMilliseconds: report.elapsed * 1_000,
            targets: report.apps.count,
            completed: report.apps.filter { $0.status == .complete }.count,
            incomplete: report.hasIncompleteCoverage,
            cancelled: report.cancelled,
            cancellationMilliseconds: requestedAt.map { (stoppedAt - $0) * 1_000 },
            allocatedBytes: synthetic ? report.totalAllocatedBytes : nil,
            logicalBytes: synthetic ? report.totalBytes : nil,
            skippedLinks: synthetic ? report.apps.reduce(0) { $0 + $1.skippedSymbolicLinkCount } : nil
        )
        print(String(decoding: try JSONEncoder().encode(measurement), as: UTF8.self))
    }
}
