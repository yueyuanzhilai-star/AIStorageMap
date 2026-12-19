import Foundation

/// Pure-Foundation rectangle geometry for deterministic, platform-independent treemap layouts.
public struct TreemapRect: Equatable, Hashable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = max(0, width)
        self.height = max(0, height)
    }

    public var area: Double { width * height }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var minSide: Double { min(width, height) }
    public var aspectRatio: Double {
        guard width > 0, height > 0 else { return .infinity }
        return max(width / height, height / width)
    }
}

/// A single measurable item to place inside a squarified treemap.
public struct TreemapItem: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let bytes: Int64
    public let subtitle: String?
    public let appID: String?
    public let category: StorageCategory?
    public let isDrillable: Bool

    public init(
        id: String,
        title: String,
        bytes: Int64,
        subtitle: String? = nil,
        appID: String? = nil,
        category: StorageCategory? = nil,
        isDrillable: Bool = false
    ) {
        self.id = id
        self.title = title
        self.bytes = bytes
        self.subtitle = subtitle
        self.appID = appID
        self.category = category
        self.isDrillable = isDrillable
    }
}

/// A positioned tile produced by `SquarifiedTreemap.layout(_:in:)`.
public struct TreemapTile: Identifiable, Equatable, Sendable {
    public let item: TreemapItem
    public let rect: TreemapRect
    public let share: Double

    public var id: String { item.id }

    public init(item: TreemapItem, rect: TreemapRect, share: Double) {
        self.item = item
        self.rect = rect
        self.share = share
    }
}

/// Zero-dependency Bruls–Huizing–van Wijk (2000) squarified treemap layout engine.
/// Produces deterministic, non-overlapping rectangles whose areas are proportional to
/// each item's allocated disk bytes while minimizing worst-case rectangle aspect ratios.
public enum SquarifiedTreemap {
    public static func layout(_ items: [TreemapItem], in bounds: TreemapRect) -> [TreemapTile] {
        guard bounds.width > 0, bounds.height > 0 else { return [] }
        let positive = items
            .filter { $0.bytes > 0 }
            .sorted { lhs, rhs in
                if lhs.bytes != rhs.bytes { return lhs.bytes > rhs.bytes }
                return lhs.id < rhs.id
            }
        guard !positive.isEmpty else { return [] }

        let totalBytes = positive.reduce(Double(0)) { $0 + Double($1.bytes) }
        guard totalBytes > 0 else { return [] }

        let totalArea = bounds.area
        let entries: [(item: TreemapItem, area: Double, share: Double)] = positive.map { item in
            let share = Double(item.bytes) / totalBytes
            return (item, share * totalArea, share)
        }

        var result: [TreemapTile] = []
        result.reserveCapacity(entries.count)

        var remaining = entries[...]
        var container = bounds

        while !remaining.isEmpty, container.width > 0, container.height > 0 {
            let shortSide = max(container.minSide, 1e-9)
            var row: [(item: TreemapItem, area: Double, share: Double)] = []
            var rowSum: Double = 0
            var rowMin: Double = .infinity
            var rowMax: Double = 0

            while let next = remaining.first {
                if row.isEmpty {
                    row.append(next)
                    rowSum = next.area
                    rowMin = next.area
                    rowMax = next.area
                    remaining.removeFirst()
                    continue
                }
                let currentWorst = worstAspectRatio(
                    sum: rowSum,
                    minArea: rowMin,
                    maxArea: rowMax,
                    sideLength: shortSide
                )
                let candidateSum = rowSum + next.area
                let candidateMin = min(rowMin, next.area)
                let candidateMax = max(rowMax, next.area)
                let candidateWorst = worstAspectRatio(
                    sum: candidateSum,
                    minArea: candidateMin,
                    maxArea: candidateMax,
                    sideLength: shortSide
                )
                if candidateWorst <= currentWorst {
                    row.append(next)
                    rowSum = candidateSum
                    rowMin = candidateMin
                    rowMax = candidateMax
                    remaining.removeFirst()
                } else {
                    break
                }
            }

            let isHorizontalStrip = container.width >= container.height
            if isHorizontalStrip {
                // Place a vertical column on the left side of the remaining container.
                let stripWidth = remaining.isEmpty
                    ? container.width
                    : min(container.width, rowSum / max(container.height, 1e-9))
                var cursorY = container.y
                for (index, entry) in row.enumerated() {
                    let tileHeight = index == row.count - 1
                        ? max(0, container.maxY - cursorY)
                        : min(max(0, container.maxY - cursorY), entry.area / max(stripWidth, 1e-9))
                    let rect = TreemapRect(x: container.x, y: cursorY, width: stripWidth, height: tileHeight)
                    result.append(TreemapTile(item: entry.item, rect: rect, share: entry.share))
                    cursorY += tileHeight
                }
                container = TreemapRect(
                    x: container.x + stripWidth,
                    y: container.y,
                    width: max(0, container.width - stripWidth),
                    height: container.height
                )
            } else {
                // Place a horizontal row across the top of the remaining container.
                let stripHeight = remaining.isEmpty
                    ? container.height
                    : min(container.height, rowSum / max(container.width, 1e-9))
                var cursorX = container.x
                for (index, entry) in row.enumerated() {
                    let tileWidth = index == row.count - 1
                        ? max(0, container.maxX - cursorX)
                        : min(max(0, container.maxX - cursorX), entry.area / max(stripHeight, 1e-9))
                    let rect = TreemapRect(x: cursorX, y: container.y, width: tileWidth, height: stripHeight)
                    result.append(TreemapTile(item: entry.item, rect: rect, share: entry.share))
                    cursorX += tileWidth
                }
                container = TreemapRect(
                    x: container.x,
                    y: container.y + stripHeight,
                    width: container.width,
                    height: max(0, container.height - stripHeight)
                )
            }
        }

        return result
    }

    /// Builds root-level treemap items for every measured positive-byte AI tool in a scan report.
    public static func appItems(from report: ScanReport) -> [TreemapItem] {
        report.apps
            .filter { $0.status != .notScanned && $0.allocatedBytes > 0 }
            .sorted { lhs, rhs in
                if lhs.allocatedBytes != rhs.allocatedBytes { return lhs.allocatedBytes > rhs.allocatedBytes }
                return lhs.id < rhs.id
            }
            .map { app in
                let primaryCategory = app.categories.max(by: { $0.allocatedBytes < $1.allocatedBytes })?.category
                let positiveLocations = (app.locations ?? []).filter { $0.status != .notScanned && $0.allocatedBytes > 0 }
                let positiveCategories = app.categories.filter { $0.allocatedBytes > 0 }
                let canDrill = !positiveLocations.isEmpty || !positiveCategories.isEmpty
                return TreemapItem(
                    id: "app-\(app.id)",
                    title: app.name,
                    bytes: app.allocatedBytes,
                    subtitle: primaryCategory?.displayName,
                    appID: app.id,
                    category: primaryCategory,
                    isDrillable: canDrill
                )
            }
    }

    /// Builds second-level drill-down treemap items for an individual AI tool (locations first, falling back to categories).
    public static func drillDownItems(for app: AppUsage) -> [TreemapItem] {
        let reviewItems = StorageReview.items(for: app)
            .filter { $0.location.status != .notScanned && $0.location.allocatedBytes > 0 }
        if !reviewItems.isEmpty {
            return reviewItems
                .sorted { lhs, rhs in
                    if lhs.location.allocatedBytes != rhs.location.allocatedBytes {
                        return lhs.location.allocatedBytes > rhs.location.allocatedBytes
                    }
                    return lhs.location.path < rhs.location.path
                }
                .enumerated()
                .map { index, item in
                    TreemapItem(
                        id: "loc-\(app.id)-\(index)",
                        title: item.title,
                        bytes: item.location.allocatedBytes,
                        subtitle: DemoStorageReport.abbreviatePath(item.location.path),
                        appID: app.id,
                        category: item.location.category,
                        isDrillable: false
                    )
                }
        }

        return app.categories
            .filter { $0.allocatedBytes > 0 }
            .sorted { lhs, rhs in
                if lhs.allocatedBytes != rhs.allocatedBytes { return lhs.allocatedBytes > rhs.allocatedBytes }
                return lhs.category.rawValue < rhs.category.rawValue
            }
            .map { usage in
                TreemapItem(
                    id: "cat-\(app.id)-\(usage.category.rawValue)",
                    title: usage.category.displayName,
                    bytes: usage.allocatedBytes,
                    subtitle: app.name,
                    appID: app.id,
                    category: usage.category,
                    isDrillable: false
                )
            }
    }

    /// Builds category-level treemap items aggregated across all measured apps.
    public static func categoryItems(from report: ScanReport) -> [TreemapItem] {
        var totals: [StorageCategory: Int64] = [:]
        for app in report.apps where app.status != .notScanned {
            for usage in app.categories where usage.allocatedBytes > 0 {
                let current = totals[usage.category] ?? 0
                let (next, overflow) = current.addingReportingOverflow(usage.allocatedBytes)
                totals[usage.category] = overflow ? Int64.max : next
            }
        }
        return StorageCategory.allCases.compactMap { category -> TreemapItem? in
            guard let bytes = totals[category], bytes > 0 else { return nil }
            return TreemapItem(
                id: "cat-\(category.rawValue)",
                title: category.displayName,
                bytes: bytes,
                subtitle: nil,
                appID: nil,
                category: category,
                isDrillable: false
            )
        }.sorted { lhs, rhs in
            if lhs.bytes != rhs.bytes { return lhs.bytes > rhs.bytes }
            return lhs.id < rhs.id
        }
    }

    private static func worstAspectRatio(sum: Double, minArea: Double, maxArea: Double, sideLength: Double) -> Double {
        guard sum > 0, minArea > 0, maxArea > 0, sideLength > 0 else { return .infinity }
        let s2 = sum * sum
        let w2 = sideLength * sideLength
        return max((w2 * maxArea) / s2, s2 / (w2 * minArea))
    }
}
