import AppKit
import StorageCore
import SwiftUI

@main
enum StorageMapLauncher {
    static func main() {
        if MCPServer.shouldRunMCP(arguments: CommandLine.arguments) {
            Foundation.exit(MCPServer().runStdio())
        }
        if HeadlessCLIOptions.shouldRunHeadless(arguments: CommandLine.arguments) {
            let result = HeadlessReportFormatter.execute(
                arguments: CommandLine.arguments,
                executableName: "AIStorageMap"
            )
            if !result.stdout.isEmpty {
                FileHandle.standardOutput.write(Data(result.stdout.utf8))
            }
            if !result.stderr.isEmpty {
                FileHandle.standardError.write(Data(result.stderr.utf8))
            }
            Foundation.exit(result.exitCode)
        }
        StorageMapApp.main()
    }
}

struct StorageMapApp: App {
    @StateObject private var model = ScanModel()
    @StateObject private var cleanupModel = SampleCleanupModel()
    @StateObject private var liveCleanupModel = LiveCleanupModel()
    @StateObject private var autoCleanup = AutoCleanupController()
    @AppStorage(DiskMonitorPreference.showsMenuBar) private var showsDiskMonitor = false

    var body: some Scene {
        Window("AI Storage Map", id: "storage-map") {
            StorageMapView(model: model, cleanupModel: cleanupModel, liveCleanupModel: liveCleanupModel)
                .frame(minWidth: 740, minHeight: 495)
                .onAppear {
                    if let icon = StorageBrand.bundledIcon {
                        NSApplication.shared.applicationIconImage = icon
                    }
                    if model.report == nil, !model.isScanning, CommandLine.arguments.contains("--demo") {
                        model.loadDemo()
                    }
                }
                .task {
                    await autoCleanup.monitor(
                        shouldDefer: {
                            model.isScanning || model.isDemoMode || model.page == .cleanup ||
                                liveCleanupModel.isBusy || cleanupModel.isBusy
                        },
                        onStaged: model.start
                    )
                }
        }
        .defaultSize(width: 1000, height: 670)

        Settings {
            TabView {
                DiskMonitorSettings()
                    .tabItem { Label(L10n.text("Disk Monitor"), systemImage: "internaldrive") }
                AutoCleanupSettingsView(controller: autoCleanup)
                    .tabItem { Label(L10n.text("Automatic Cleanup"), systemImage: "sparkles") }
            }
            .frame(minWidth: 490, minHeight: 390)
        }

        MenuBarExtra(L10n.text("Disk Monitor"), systemImage: "internaldrive", isInserted: $showsDiskMonitor) {
            DiskMonitorMenu {
                guard !liveCleanupModel.isBusy, !cleanupModel.isBusy else { return }
                liveCleanupModel.discardPreview()
                model.page = .trends
            }
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
enum StorageBrand {
    static let bundledIcon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) }

    static let welcomeHero = Bundle.main.url(forResource: "WelcomeHero", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }

    static var icon: NSImage {
        bundledIcon ?? NSApplication.shared.applicationIconImage
    }
}

@MainActor
private final class ScanModel: ObservableObject {
    enum Screen {
        case ready
        case scanning(progress: ScanProgress?, stopping: Bool)
        case results
    }

    enum Page: Hashable {
        case overview
        case app(String)
        case cleanup
        case trends
        case reports
        case projectStorage
        case sessions
        case leftovers
        case externalArchive
        case localModels
        case practice
    }

    @Published var page: Page = .overview
    @Published private(set) var screen = Screen.ready
    @Published private(set) var report: ScanReport?
    @Published private(set) var isDemoMode = false
    @Published private(set) var historyRevision = 0
    @Published private(set) var historySaveFailed = false

    let history = StorageHistory()
    private let growthAlerts = DiskGrowthAlerts()
    private var scanID: UUID?
    private var worker: Task<ScanReport, Never>?

    var isScanning: Bool {
        if case .scanning = screen { return true }
        return false
    }

    func start() {
        guard worker == nil else { return }

        isDemoMode = false
        let id = UUID()
        scanID = id
        screen = .scanning(progress: nil, stopping: false)

        let task = Task.detached(priority: .userInitiated) {
            let targets = AppDiscovery().discover()
            return StorageScanner().scan(
                targets,
                isCancelled: { Task.isCancelled },
                onProgress: { progress in
                    Task { @MainActor in self.update(progress, id: id) }
                }
            )
        }

        worker = task
        Task { [weak self] in
            let report = await task.value
            self?.finish(report, id: id)
        }
    }

    func loadDemo() {
        guard worker == nil else { return }
        isDemoMode = true
        report = DemoStorageReport.make()
        screen = .results
        page = .overview
    }

    func exitDemo() {
        guard isDemoMode, worker == nil else { return }
        isDemoMode = false
        report = nil
        screen = .ready
        page = .overview
    }

    func cancel() {
        guard case let .scanning(progress, false) = screen else { return }
        screen = .scanning(progress: progress, stopping: true)
        worker?.cancel()
    }

    func historyChanged() {
        historySaveFailed = false
        historyRevision += 1
    }

    private func update(_ progress: ScanProgress, id: UUID) {
        guard scanID == id, case let .scanning(previous, stopping) = screen,
              progress.completed >= (previous?.completed ?? 0) else { return }
        screen = .scanning(progress: progress, stopping: stopping)
    }

    private func finish(_ report: ScanReport, id: UUID) {
        guard scanID == id else { return }
        worker = nil
        scanID = nil
        isDemoMode = false
        self.report = report
        screen = .results
        let recordedAt = Date()
        Task {
            do {
                try await history.record(report: report, date: recordedAt)
                historyChanged()
                if !report.cancelled, !report.hasIncompleteCoverage {
                    await growthAlerts.evaluate(history: history, now: recordedAt)
                }
            } catch {
                historySaveFailed = true
            }
        }
    }
}

private struct StorageMapView: View {
    @ObservedObject var model: ScanModel
    @ObservedObject var cleanupModel: SampleCleanupModel
    @ObservedObject var liveCleanupModel: LiveCleanupModel
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var archiveSource: ExternalArchiveView.Source?
    @State private var cleanupAppID: String?
    @State private var quickCleanupTargets: [LiveCleanupTarget] = []
    @State private var hoveredFocusTint: Color?

    private var activeAmbientTint: Color? {
        if case let .app(id) = model.page {
            return StorageTheme.appTint(id)
        }
        return hoveredFocusTint
    }

    var body: some View {
        HStack(spacing: 0) {
            StorageSidebar(
                page: model.page,
                apps: sortedApps(model.report?.apps ?? []),
                scanning: model.isScanning,
                isDemoMode: model.isDemoMode,
                onNavigate: { destination in
                    withAnimation(StorageMotion.expressive(reduced)) {
                        navigate(to: destination)
                    }
                },
                onToggleDemo: {
                    withAnimation(StorageMotion.expressive(reduced)) {
                        if model.isDemoMode {
                            model.exitDemo()
                        } else {
                            model.loadDemo()
                        }
                    }
                }
            )
            .disabled((model.page == .practice && cleanupModel.isBusy) || liveCleanupModel.isBusy)

            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [StorageTheme.specularTop.opacity(0.45), StorageTheme.border],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 1)

            ZStack(alignment: .topLeading) {
                StorageAmbientBackdrop(focusTint: activeAmbientTint)

                content
                    .id(model.page)
                    .transition(StorageMotion.entry(reduced))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
            .animation(StorageMotion.settle(reduced), value: model.page)
        }
        .foregroundStyle(StorageTheme.ink)
        .tint(StorageTheme.accent)
        .onChange(of: model.page) { _ in
            hoveredFocusTint = nil
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.page {
        case .overview:
            overview
        case let .app(id):
            if let app = model.report?.apps.first(where: { $0.id == id }) {
                AppStorageDetailView(
                    app: app,
                    isDemoMode: model.isDemoMode,
                    onOverview: { navigate(to: .overview) },
                    onScanRealMac: {
                        navigate(to: .overview)
                        model.start()
                    },
                    onExitDemo: model.exitDemo,
                    onCleanup: { target in
                        if model.isDemoMode {
                            navigate(to: .practice)
                        } else {
                            let targets = target.map { [$0] } ?? LiveCleanup.availableTargets(for: app)
                            navigate(to: .cleanup, forApp: app.id, preview: targets)
                        }
                    }
                )
            } else {
                overview
            }
        case .cleanup:
            LiveCleanupView(
                model: liveCleanupModel,
                apps: model.isDemoMode ? [] : cleanupApps(for: cleanupAppID),
                quickTargets: model.isDemoMode ? [] : quickCleanupTargets,
                hasScan: !model.isDemoMode && model.report != nil,
                onScan: {
                    navigate(to: .overview)
                    model.start()
                },
                onChanged: model.start,
                onSelectApp: { navigate(to: .app($0)) }
            )
            .id(cleanupAppID)
        case .trends:
            StorageTrendsView(
                history: model.history,
                revision: model.historyRevision,
                historySaveFailed: model.historySaveFailed,
                onScan: {
                    navigate(to: .overview)
                    model.start()
                },
                onClear: model.historyChanged
            )
        case .reports:
            ReportPrivacyView(report: model.report, isScanning: model.isScanning) {
                navigate(to: .overview)
                model.start()
            }
        case .projectStorage:
            ProjectStorageView()
        case .sessions:
            SessionBrowserView(
                onSelectForArchive: { url in
                    archiveSource = .files([url])
                    navigate(to: .externalArchive)
                },
                onSelectGeminiArchiveGroup: { group in
                    guard model.page == .sessions else { return }
                    archiveSource = .geminiGroup(group)
                    navigate(to: .externalArchive)
                }
            )
        case .leftovers:
            StorageLeftoversView(
                report: model.isDemoMode ? nil : model.report,
                isScanning: model.isScanning,
                onScan: {
                    navigate(to: .overview)
                    model.start()
                },
                onSelectApp: { navigate(to: .app($0)) }
            )
        case .externalArchive:
            ExternalArchiveView(source: archiveSource)
        case .localModels:
            LocalModelsView()
        case .practice:
            SampleCleanupView(model: cleanupModel) { navigate(to: .overview) }
        }
    }

    private var overview: some View {
        let isScanning: Bool
        let progress: ScanProgress?
        let isStopping: Bool
        if case let .scanning(current, stopping) = model.screen {
            isScanning = true
            progress = current
            isStopping = stopping
        } else {
            isScanning = false
            progress = nil
            isStopping = false
        }

        return StorageOverviewView(
            report: model.report,
            isScanning: isScanning,
            isDemoMode: model.isDemoMode,
            progress: progress,
            isStopping: isStopping,
            onScan: model.start,
            onLoadDemo: model.loadDemo,
            onExitDemo: model.exitDemo,
            onCancel: model.cancel,
            onExport: { navigate(to: .reports) },
            onPreviewCleanup: { targets in
                if model.isDemoMode {
                    navigate(to: .practice)
                } else {
                    navigate(to: .cleanup, preview: targets, checkInstalled: targets.isEmpty)
                }
            },
            onChooseCaches: {
                if model.isDemoMode {
                    navigate(to: .practice)
                } else {
                    navigate(to: .cleanup)
                }
            },
            onSelectApp: { navigate(to: .app($0)) },
            onHoverFocusTint: { hoveredFocusTint = $0 }
        )
    }

    private func navigate(
        to page: ScanModel.Page,
        forApp appID: String? = nil,
        preview: [LiveCleanupTarget] = [],
        checkInstalled: Bool = false
    ) {
        guard model.page != page || (page == .cleanup && cleanupAppID != appID) else { return }
        if model.page == .practice {
            guard !cleanupModel.isBusy else { return }
            cleanupModel.returnToSelection()
        }
        if model.page == .cleanup {
            guard !liveCleanupModel.isBusy else { return }
            liveCleanupModel.discardPreview()
        }
        if page != .externalArchive { archiveSource = nil }
        cleanupAppID = page == .cleanup ? appID : nil
        let shouldCheckInstalled = page == .cleanup && !model.isDemoMode && appID == nil && (checkInstalled || model.report == nil)
        quickCleanupTargets = shouldCheckInstalled ? LiveCleanup.installedRuleTargets() : []
        model.page = page
        if page == .cleanup, !model.isDemoMode {
            liveCleanupModel.refreshRecovery(previewOnOpen: shouldCheckInstalled ? quickCleanupTargets : preview)
        }
    }

    private func cleanupApps(for appID: String?) -> [AppUsage] {
        sortedApps((model.report?.apps ?? []).filter { appID == nil || $0.id == appID })
    }
}

private struct StorageSidebar: View {
    let page: ScanModel.Page
    let apps: [AppUsage]
    let scanning: Bool
    let isDemoMode: Bool
    let onNavigate: (ScanModel.Page) -> Void
    let onToggleDemo: () -> Void

    @State private var showsMoreTools = false
    @Namespace private var navNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            brand
                .padding(.horizontal, 15)
                .padding(.top, 18)
                .padding(.bottom, 16)

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    link(.overview, title: L10n.text("Storage Overview"), identifier: "nav-overview") {
                        sidebarGlyph("chart.bar", selected: page == .overview)
                    }

                    link(.cleanup, title: L10n.text("Cache Cleanup"), identifier: "live-cleanup-entry") {
                        sidebarGlyph("sparkles", selected: page == .cleanup)
                    }

                    if !apps.isEmpty {
                        Text(scanning ? L10n.text("Last scan") : L10n.text("Detected apps"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(StorageTheme.muted)
                            .padding(.leading, 10)
                            .padding(.top, 14)
                            .padding(.bottom, 3)
                            .accessibilityAddTraits(.isHeader)

                        ForEach(apps, id: \.id) { app in
                            link(
                                .app(app.id),
                                title: app.name,
                                detail: caption(for: app),
                                identifier: "nav-app-\(app.id)"
                            ) {
                                AppStorageGlyph(appID: app.id, size: 27)
                            }
                            .disabled(scanning)
                            .opacity(scanning ? 0.60 : 1)
                        }
                    }

                    moreToolsToggle
                        .padding(.top, 12)

                    if showsMoreTools {
                        moreToolsLinks
                            .transition(
                                reduceMotion
                                    ? .identity
                                    : .opacity.combined(with: .offset(y: -4))
                            )
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }

            Rectangle()
                .fill(StorageTheme.border.opacity(0.75))
                .frame(height: 1)
                .padding(.horizontal, 15)

            VStack(alignment: .leading, spacing: 5) {
                link(.practice, title: L10n.text("Cleanup Practice"), detail: L10n.text("Test samples only"), identifier: "cleanup-lab-entry") {
                    sidebarGlyph("flask", selected: page == .practice)
                }

                Button(action: onToggleDemo) {
                    HStack(spacing: 9) {
                        sidebarGlyph(isDemoMode ? "xmark.circle" : "sparkles.tv", selected: isDemoMode)
                            .frame(width: 27)
                            .accessibilityHidden(true)
                        Text(isDemoMode ? L10n.text("Exit Demo") : L10n.text("Load Demo Data"))
                            .font(.callout.weight(isDemoMode ? .semibold : .medium))
                            .foregroundStyle(isDemoMode ? StorageTheme.accent : StorageTheme.ink)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(StorageRowStyle(selected: isDemoMode))
                .disabled(scanning)
                .accessibilityIdentifier("sidebar-demo-toggle")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 11)
        }
        .frame(width: 222)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Rectangle().fill(StorageTheme.sidebar.opacity(0.76))
                LinearGradient(
                    colors: [StorageTheme.specularTop.opacity(0.18), .clear],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
            .ignoresSafeArea()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.text("Storage navigation"))
        .onAppear {
            if isMoreToolsPage(page) { showsMoreTools = true }
        }
        .onChange(of: page) { nextPage in
            if isMoreToolsPage(nextPage) { showsMoreTools = true }
        }
    }

    private var moreToolsToggle: some View {
        Button {
            withAnimation(StorageMotion.expressive(reduceMotion)) {
                showsMoreTools.toggle()
            }
        } label: {
            HStack(spacing: 6) {
                Text(L10n.text("More Tools"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StorageTheme.muted)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(StorageTheme.muted)
                    .rotationEffect(.degrees(showsMoreTools ? 90 : 0))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(StorageRowStyle())
        .accessibilityIdentifier("nav-more-tools")
    }

    @ViewBuilder
    private var moreToolsLinks: some View {
        link(.projectStorage, title: L10n.text("Project Storage"), identifier: "nav-project-storage") {
            sidebarGlyph("folder", selected: page == .projectStorage)
        }

        link(.sessions, title: L10n.text("Sessions"), identifier: "nav-sessions") {
            sidebarGlyph("clock", selected: page == .sessions)
        }

        link(.leftovers, title: L10n.text("Possible Leftovers"), identifier: "nav-leftovers") {
            sidebarGlyph("archivebox", selected: page == .leftovers)
        }

        link(.localModels, title: L10n.text("Local models"), identifier: "nav-local-models") {
            sidebarGlyph("cube.box", selected: page == .localModels)
        }

        link(.trends, title: L10n.text("Storage Trends"), identifier: "nav-trends") {
            sidebarGlyph("chart.xyaxis.line", selected: page == .trends)
        }

        link(.externalArchive, title: L10n.text("External Drive Archive"), identifier: "nav-external-archive") {
            sidebarGlyph("externaldrive", selected: page == .externalArchive)
        }

        link(.reports, title: L10n.text("Reports"), identifier: "nav-reports") {
            sidebarGlyph("doc.text", selected: page == .reports)
        }
    }

    private func isMoreToolsPage(_ page: ScanModel.Page) -> Bool {
        switch page {
        case .projectStorage, .sessions, .leftovers, .localModels, .trends, .externalArchive, .reports:
            true
        case .overview, .app, .cleanup, .practice:
            false
        }
    }

    private var brand: some View {
        HStack(spacing: 10) {
            Image(nsImage: StorageBrand.icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 40, height: 40)
                .shadow(color: StorageTheme.glassShadow.opacity(0.18), radius: 5, x: 0, y: 2)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(verbatim: "AI Storage Map")
                        .font(.system(size: 15.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(StorageTheme.ink)
                        .lineLimit(1)

                    if isDemoMode {
                        Text(verbatim: "DEMO")
                            .font(.system(size: 8.5, weight: .bold, design: .rounded))
                            .tracking(0.4)
                            .foregroundStyle(StorageTheme.onAccent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(StorageTheme.accent, in: Capsule())
                            .transition(.scale.combined(with: .opacity))
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func link<Glyph: View>(
        _ destination: ScanModel.Page,
        title: String,
        detail: String? = nil,
        identifier: String,
        @ViewBuilder glyph: () -> Glyph
    ) -> some View {
        let selected = page == destination
        let pillShape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        return Button {
            onNavigate(destination)
        } label: {
            HStack(spacing: 9) {
                glyph()
                    .frame(width: 27)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.callout.weight(selected ? .semibold : .medium))
                        .foregroundStyle(selected ? StorageTheme.accent : StorageTheme.ink)
                        .lineLimit(2)
                    if let detail {
                        Text(detail)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(StorageTheme.muted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if selected {
                    ZStack {
                        pillShape.fill(StorageTheme.panel.opacity(0.72))
                        pillShape.fill(StorageTheme.accentWash.opacity(0.76))
                        pillShape.strokeBorder(
                            LinearGradient(
                                colors: [StorageTheme.specularTop.opacity(0.58), StorageTheme.accent.opacity(0.24)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                    }
                    .shadow(color: StorageTheme.glassShadow.opacity(0.06), radius: 5, x: 0, y: 2)
                    .matchedGeometryEffect(id: "sidebar-active-pill", in: navNamespace)
                }
            }
            .contentShape(pillShape)
        }
        .buttonStyle(SidebarLinkButtonStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    private func sidebarGlyph(_ symbol: String, selected: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return Image(systemName: symbol)
            .font(.system(size: 13.5, weight: selected ? .semibold : .medium))
            .foregroundStyle(selected ? StorageTheme.onAccent : StorageTheme.accent)
            .frame(width: 27, height: 27)
            .background(
                selected ? StorageTheme.accent : StorageTheme.accentWash.opacity(0.85),
                in: shape
            )
            .overlay {
                shape.strokeBorder(
                    selected ? .white.opacity(0.24) : StorageTheme.accent.opacity(0.12),
                    lineWidth: 0.75
                )
            }
    }

    private func caption(for app: AppUsage) -> String {
        switch app.status {
        case .complete: storageSize(app.allocatedBytes)
        case .partial: L10n.text("%@ · Partial", storageSize(app.allocatedBytes))
        case .notScanned: L10n.text("Not Scanned")
        }
    }
}

private struct SidebarLinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Chrome(configuration: configuration)
    }

    private struct Chrome: View {
        let configuration: Configuration
        @State private var hovered = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduced

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            configuration.label
                .background {
                    if hovered && enabled {
                        shape.fill(StorageTheme.raised.opacity(0.55))
                    }
                }
                .scaleEffect(configuration.isPressed && !reduced ? 0.986 : 1)
                .onHover { hovered = $0 }
                .animation(StorageMotion.quick(reduced), value: hovered)
                .animation(StorageMotion.quick(reduced), value: configuration.isPressed)
        }
    }
}

func sortedApps(_ apps: [AppUsage]) -> [AppUsage] {
    apps.sorted {
        let leftScanned = $0.status != .notScanned
        let rightScanned = $1.status != .notScanned
        if leftScanned != rightScanned { return leftScanned }
        if $0.allocatedBytes != $1.allocatedBytes { return $0.allocatedBytes > $1.allocatedBytes }
        return $0.name.localizedStandardCompare($1.name) == .orderedAscending
    }
}

func storageSize(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

func scannedCacheBytes(_ candidates: [LiveCleanupCandidate]) -> Int64 {
    candidates.reduce(0) { total, candidate in
        let (sum, overflow) = total.addingReportingOverflow(candidate.scannedBytes)
        return overflow ? .max : sum
    }
}

func scanDuration(_ seconds: TimeInterval) -> String {
    let precision = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1))
    if seconds < 0.1 { return L10n.text("Under %@ s", 0.1.formatted(precision)) }
    return L10n.text("%@ s", seconds.formatted(precision))
}
