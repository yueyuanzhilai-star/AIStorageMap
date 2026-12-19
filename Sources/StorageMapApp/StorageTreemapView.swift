import StorageCore
import SwiftUI

/// Interactive Squarified Space Treemap with two-level drill-down (All Apps -> App Locations/Categories),
/// Liquid Glass canvas rendering, keyboard shortcuts, and full VoiceOver tile traversal.
struct StorageTreemapView: View {
    let report: ScanReport
    let compact: Bool
    let onSelectApp: (String) -> Void
    var onHoverFocusTint: (Color?) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drilledAppID: String?
    @State private var hoveredTileID: String?
    @FocusState private var focusedTileID: String?

    private var drilledApp: AppUsage? {
        guard let drilledAppID else { return nil }
        return report.apps.first { $0.id == drilledAppID }
    }

    private var items: [TreemapItem] {
        if let app = drilledApp {
            return SquarifiedTreemap.drillDownItems(for: app)
        }
        return SquarifiedTreemap.appItems(from: report)
    }

    private var activeTileID: String? {
        hoveredTileID ?? focusedTileID
    }

    var body: some View {
        let currentItems = items
        let totalBytes = max(currentItems.reduce(Int64(0)) { $0 + $1.bytes }, 1)

        VStack(alignment: .leading, spacing: 10) {
            breadcrumbBar
            treemapSurface(items: currentItems, totalBytes: totalBytes)
            inspectorBar(items: currentItems, totalBytes: totalBytes)
        }
        .onChange(of: report.totalAllocatedBytes) { _ in
            if let drilledAppID, !report.apps.contains(where: { $0.id == drilledAppID }) {
                self.drilledAppID = nil
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.text("Interactive space map"))
        .accessibilityIdentifier("overview-space-treemap")
    }

    private var breadcrumbBar: some View {
        HStack(spacing: 8) {
            if let app = drilledApp {
                Button {
                    exitDrillDown()
                } label: {
                    Label(L10n.text("Back to All Apps"), systemImage: "chevron.left")
                }
                .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("treemap-back-all-apps")

                HStack(spacing: 5) {
                    Text(L10n.text("All Apps"))
                        .font(.caption)
                        .foregroundStyle(StorageTheme.muted)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(StorageTheme.muted)
                        .accessibilityHidden(true)
                    Text(app.name)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StorageTheme.ink)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(L10n.text("Drilled into %@", app.name))

                Spacer(minLength: 6)

                Button {
                    onSelectApp(app.id)
                } label: {
                    Label(L10n.text("Open Details"), systemImage: "arrow.up.right")
                }
                .buttonStyle(StorageButtonStyle(.quiet, compact: true))
                .accessibilityIdentifier("treemap-open-app-details")
            } else {
                Label(L10n.text("All Apps"), systemImage: "square.grid.3x3.topleft.filled")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StorageTheme.ink)
                Spacer(minLength: 6)
                Text(L10n.text("Click a tile to drill into its folders"))
                    .font(.caption2)
                    .foregroundStyle(StorageTheme.muted)
                    .lineLimit(1)
            }
        }
    }

    private func treemapSurface(items: [TreemapItem], totalBytes: Int64) -> some View {
        let mapHeight: CGFloat = compact ? 210 : 246
        let containerShape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        return GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let height = max(geometry.size.height, 1)
            let tiles = SquarifiedTreemap.layout(
                items,
                in: TreemapRect(x: 0, y: 0, width: Double(width), height: Double(height))
            )

            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    for tile in tiles {
                        let gap: CGFloat = 2.0
                        let cgRect = CGRect(
                            x: CGFloat(tile.rect.x) + gap,
                            y: CGFloat(tile.rect.y) + gap,
                            width: max(0, CGFloat(tile.rect.width) - gap * 2),
                            height: max(0, CGFloat(tile.rect.height) - gap * 2)
                        )
                        guard cgRect.width > 1, cgRect.height > 1 else { continue }
                        let tint = tileTint(tile.item)
                        let isHighlighted = activeTileID == tile.id
                        let isDimmed = activeTileID != nil && !isHighlighted
                        let radius = min(8, min(cgRect.width, cgRect.height) * 0.22)
                        let path = Path(roundedRect: cgRect, cornerRadius: radius)

                        var tileContext = context
                        tileContext.opacity = isDimmed ? 0.38 : 1.0
                        tileContext.fill(
                            path,
                            with: .linearGradient(
                                Gradient(colors: [
                                    tint.opacity(isHighlighted ? 0.96 : 0.84),
                                    tint.opacity(isHighlighted ? 0.78 : 0.66)
                                ]),
                                startPoint: CGPoint(x: cgRect.minX, y: cgRect.minY),
                                endPoint: CGPoint(x: cgRect.maxX, y: cgRect.maxY)
                            )
                        )
                        tileContext.stroke(
                            path,
                            with: .color(isHighlighted ? Color.white.opacity(0.85) : Color.white.opacity(0.24)),
                            lineWidth: isHighlighted ? 1.8 : 0.9
                        )
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)

                ForEach(Array(tiles.enumerated()), id: \.element.id) { index, tile in
                    treemapTileOverlay(tile: tile, index: index, totalBytes: totalBytes, totalCount: tiles.count)
                }
            }
        }
        .frame(height: mapHeight)
        .padding(3)
        .background {
            containerShape
                .fill(StorageTheme.raised.opacity(0.82))
                .overlay {
                    containerShape
                        .strokeBorder(StorageTheme.border.opacity(0.75), lineWidth: 0.9)
                        .allowsHitTesting(false)
                }
        }
        .clipShape(containerShape)
        .animation(StorageMotion.expressive(reduceMotion), value: drilledAppID)
    }

    private func treemapTileOverlay(
        tile: TreemapTile,
        index: Int,
        totalBytes: Int64,
        totalCount: Int
    ) -> some View {
        let gap: CGFloat = 2.0
        let tileWidth = max(4, CGFloat(tile.rect.width) - gap * 2)
        let tileHeight = max(4, CGFloat(tile.rect.height) - gap * 2)
        let originX = CGFloat(tile.rect.x) + gap
        let originY = CGFloat(tile.rect.y) + gap
        let isFocused = focusedTileID == tile.id
        let showTitle = tileWidth >= 56 && tileHeight >= 26
        let showSize = tileWidth >= 68 && tileHeight >= 44
        let showShare = tileWidth >= 96 && tileHeight >= 64
        let sizeText = storageSize(tile.item.bytes)
        let pctText = formattedShare(tile.share)
        let hintText = drilledApp == nil
            ? L10n.text("Click a tile to drill into its folders")
            : L10n.text("Click a tile to inspect app details")

        return Button {
            handleTileAction(tile.item)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                if showTitle {
                    Text(tile.item.title)
                        .font(.system(size: tileWidth > 120 ? 12.5 : 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.32), radius: 1.5, x: 0, y: 1)
                        .lineLimit(tileHeight > 78 ? 2 : 1)
                }
                if showSize {
                    Text(sizeText)
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.92))
                        .shadow(color: .black.opacity(0.28), radius: 1, x: 0, y: 1)
                        .lineLimit(1)
                }
                if showShare {
                    Text(pctText)
                        .font(.system(size: 10, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(6)
            .frame(width: tileWidth, height: tileHeight, alignment: .topLeading)
            .overlay {
                if isFocused {
                    RoundedRectangle(cornerRadius: min(8, min(tileWidth, tileHeight) * 0.22), style: .continuous)
                        .strokeBorder(StorageTheme.ink, lineWidth: 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focusedTileID, equals: tile.id)
        .position(x: originX + tileWidth / 2, y: originY + tileHeight / 2)
        .onHover { inside in
            withAnimation(StorageMotion.quick(reduceMotion)) {
                if inside {
                    hoveredTileID = tile.id
                    onHoverFocusTint(tileTint(tile.item))
                } else if hoveredTileID == tile.id {
                    hoveredTileID = nil
                    onHoverFocusTint(nil)
                }
            }
        }
        .help(L10n.text("%1$@ · %2$@ (%3$@)", tile.item.title, sizeText, pctText))
        .accessibilityLabel(L10n.text("%1$@, %2$@", tile.item.title, sizeText))
        .accessibilityValue(pctText)
        .accessibilityHint(hintText)
        .accessibilitySortPriority(Double(max(totalCount - index, 1)))
        .accessibilityIdentifier("treemap-tile-\(tile.id)")
    }

    @ViewBuilder
    private func inspectorBar(items: [TreemapItem], totalBytes: Int64) -> some View {
        if let activeID = activeTileID,
           let active = items.first(where: { $0.id == activeID }) {
            let tint = tileTint(active)
            let share = Double(active.bytes) / Double(totalBytes)
            HStack(spacing: 8) {
                Circle()
                    .fill(tint)
                    .frame(width: 9, height: 9)
                    .accessibilityHidden(true)
                Text(
                    drilledApp == nil
                        ? L10n.text("%1$@ · %2$@ (%3$@) · Press Return to drill down", active.title, storageSize(active.bytes), formattedShare(share))
                        : L10n.text("%1$@ · %2$@ (%3$@)", active.title, storageSize(active.bytes), formattedShare(share))
                )
                .font(.callout.weight(.semibold))
                .foregroundStyle(StorageTheme.ink)
                .monospacedDigit()
                .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(tint.opacity(0.11), in: Capsule())
            .overlay {
                Capsule().strokeBorder(tint.opacity(0.24), lineWidth: 0.8)
            }
        } else if let app = drilledApp {
            HStack(spacing: 7) {
                Circle()
                    .fill(StorageTheme.appTint(app.id))
                    .frame(width: 7.5, height: 7.5)
                    .accessibilityHidden(true)
                Text(L10n.text("Click a tile to inspect app details"))
                    .font(.caption)
                    .foregroundStyle(StorageTheme.muted)
            }
            .padding(.vertical, 4)
        } else if let largest = items.first {
            HStack(spacing: 7) {
                Circle()
                    .fill(tileTint(largest))
                    .frame(width: 7.5, height: 7.5)
                    .accessibilityHidden(true)
                Text(L10n.text("%@ uses the most space", largest.title))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(StorageTheme.ink)
            }
            .padding(.vertical, 4)
        }
    }

    private func handleTileAction(_ item: TreemapItem) {
        if drilledApp == nil {
            if let appID = item.appID, item.isDrillable {
                withAnimation(StorageMotion.expressive(reduceMotion)) {
                    drilledAppID = appID
                    hoveredTileID = nil
                    focusedTileID = nil
                    onHoverFocusTint(StorageTheme.appTint(appID))
                }
            } else if let appID = item.appID {
                onSelectApp(appID)
            }
        } else if let appID = item.appID {
            onSelectApp(appID)
        }
    }

    private func exitDrillDown() {
        withAnimation(StorageMotion.expressive(reduceMotion)) {
            drilledAppID = nil
            hoveredTileID = nil
            focusedTileID = nil
            onHoverFocusTint(nil)
        }
    }

    private func tileTint(_ item: TreemapItem) -> Color {
        if drilledApp != nil, let category = item.category {
            return StorageTheme.categoryTint(category)
        }
        if let appID = item.appID {
            return StorageTheme.appTint(appID)
        }
        if let category = item.category {
            return StorageTheme.categoryTint(category)
        }
        return StorageTheme.accent
    }

    private func formattedShare(_ share: Double) -> String {
        let pct = share * 100.0
        if pct < 0.1 { return "<0.1%" }
        if pct >= 10 {
            return pct.formatted(.number.precision(.fractionLength(0))) + "%"
        }
        return pct.formatted(.number.precision(.fractionLength(1))) + "%"
    }
}
