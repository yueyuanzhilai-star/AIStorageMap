import Foundation

/// Parsed numeric dot-separated version used to evaluate minimum verified baselines.
public struct SemanticVersion: Comparable, Equatable, Hashable, Sendable {
    public let components: [Int]

    public var major: Int { components[0] }

    public init(_ major: Int, _ minor: Int, _ patch: Int = 0, _ build: Int? = nil) {
        if let build {
            components = [max(0, major), max(0, minor), max(0, patch), max(0, build)]
        } else {
            components = [max(0, major), max(0, minor), max(0, patch)]
        }
    }

    public init?(_ raw: String) {
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...4).contains(parts.count) else { return nil }
        var parsed: [Int] = []
        parsed.reserveCapacity(parts.count)
        for part in parts {
            guard !part.isEmpty, part.utf8.allSatisfy({ (48...57).contains($0) }),
                  let value = Int(part) else {
                return nil
            }
            parsed.append(value)
        }
        components = parsed
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        let count = max(lhs.components.count, rhs.components.count)
        for index in 0..<count {
            let left = index < lhs.components.count ? lhs.components[index] : 0
            let right = index < rhs.components.count ? rhs.components[index] : 0
            if left != right { return left < right }
        }
        return false
    }

    public static func == (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }

    public func hash(into hasher: inout Hasher) {
        var trimmed = components
        while trimmed.count > 2, trimmed.last == 0 {
            trimmed.removeLast()
        }
        hasher.combine(trimmed)
    }
}

/// Restricts cleanup compatibility to verified builds at or above a baseline within allowed major releases.
public struct VersionCompatibility: Equatable, Sendable {
    public let baseline: SemanticVersion
    public let maxMajorExclusive: Int

    public init(baseline: SemanticVersion, maxMajorExclusive: Int? = nil) {
        self.baseline = baseline
        self.maxMajorExclusive = maxMajorExclusive ?? (baseline.major + 1)
    }

    public func matches(_ raw: String?) -> Bool {
        guard let raw, let version = SemanticVersion(raw) else { return false }
        return version >= baseline && version.major < maxMajorExclusive
    }
}
