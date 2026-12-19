import SwiftUI
import TraceCore

/// Local-only storage, website, app, and download-cadence insights powered directly by SQLite.
struct InsightsView: View {
    @Bindable var viewModel: TraceViewModel

    private var insights: InsightsSnapshot { viewModel.insights }
    private var stats: IndexStats { viewModel.stats }

    private var verifiedPercent: Int {
        guard stats.totalFiles > 0 else { return 0 }
        return Int(round(Double(stats.verifiedOriginFiles + stats.quarantineOnlyFiles) / Double(stats.totalFiles) * 100.0))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Header
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Origin & Storage Insights")
                            .font(.system(size: 18, weight: .semibold))
                        Text("Computed locally from your SQLite index. Click any website or app to filter.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                // 4 Summary KPI tiles
                LazyVGrid(columns: [
                    GridItem(.flexible(), spacing: 12),
                    GridItem(.flexible(), spacing: 12),
                    GridItem(.flexible(), spacing: 12),
                    GridItem(.flexible(), spacing: 12)
                ], spacing: 12) {
                    kpiCard(
                        title: "Indexed Files",
                        value: "\(stats.totalFiles)",
                        subtitle: "\(stats.presentFiles) present · \(stats.missingFiles) missing",
                        icon: "tray.full.fill",
                        tint: .blue
                    )
                    kpiCard(
                        title: "Disk Footprint",
                        value: TraceFormatters.fileSize(insights.presentBytes),
                        subtitle: "\(stats.domainCount) websites · \(stats.appCount) apps",
                        icon: "internaldrive.fill",
                        tint: .indigo
                    )
                    kpiCard(
                        title: "Origin Coverage",
                        value: "\(verifiedPercent)%",
                        subtitle: "\(stats.verifiedOriginFiles) URL · \(stats.quarantineOnlyFiles) app-only",
                        icon: "checkmark.seal.fill",
                        tint: .green
                    )
                    kpiCard(
                        title: "Reclaimable Copies",
                        value: TraceFormatters.fileSize(viewModel.totalReclaimableDuplicateBytes),
                        subtitle: "\(viewModel.duplicateGroups.count) duplicate groups",
                        icon: "doc.on.doc.fill",
                        tint: .pink
                    )
                    .onTapGesture {
                        viewModel.selection = .duplicates
                    }
                }

                // Origin Coverage Stacked Bar
                if stats.totalFiles > 0 {
                    originCoverageCard
                }

                // Monthly Download Activity Bar Chart
                if !insights.monthlyActivity.isEmpty {
                    monthlyActivityCard
                }

                // Two-column Top Websites + Top Apps breakdown
                HStack(alignment: .top, spacing: 14) {
                    topWebsitesCard
                    topAppsCard
                }
            }
            .padding(20)
        }
        .background(TraceTheme.canvasBackground)
    }

    @ViewBuilder
    private func kpiCard(title: String, value: String, subtitle: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .tracking(0.5)
            }

            Text(value)
                .font(.system(size: 22, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Text(subtitle)
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TraceTheme.cardBackground, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(TraceTheme.hairlineBorder, lineWidth: 1)
        )
    }

    @ViewBuilder
    private var originCoverageCard: some View {
        let total = max(1, stats.totalFiles)
        let verifiedRatio = CGFloat(stats.verifiedOriginFiles) / CGFloat(total)
        let appOnlyRatio = CGFloat(stats.quarantineOnlyFiles) / CGFloat(total)
        let unknownRatio = CGFloat(stats.unknownOriginFiles) / CGFloat(total)
        let uncertainRatio = CGFloat(stats.uncertainFiles) / CGFloat(total)

        InspectorSectionCard(title: "Provenance Breakdown", icon: "shield.lefthalf.filled") {
            VStack(alignment: .leading, spacing: 10) {
                GeometryReader { geo in
                    HStack(spacing: 2) {
                        if verifiedRatio > 0 {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color.green.opacity(0.85))
                                .frame(width: max(4, geo.size.width * verifiedRatio))
                        }
                        if appOnlyRatio > 0 {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color.blue.opacity(0.82))
                                .frame(width: max(4, geo.size.width * appOnlyRatio))
                        }
                        if uncertainRatio > 0 {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color.orange.opacity(0.85))
                                .frame(width: max(4, geo.size.width * uncertainRatio))
                        }
                        if unknownRatio > 0 {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color.secondary.opacity(0.32))
                                .frame(width: max(4, geo.size.width * unknownRatio))
                        }
                    }
                }
                .frame(height: 10)

                HStack(spacing: 16) {
                    legendDot("Verified URL", count: stats.verifiedOriginFiles, color: .green)
                    legendDot("App Only", count: stats.quarantineOnlyFiles, color: .blue)
                    legendDot("Unknown", count: stats.unknownOriginFiles, color: .secondary)
                    if stats.uncertainFiles > 0 {
                        legendDot("Uncertain", count: stats.uncertainFiles, color: .orange)
                    }
                    Spacer()
                }
            }
        }
    }

    @ViewBuilder
    private var monthlyActivityCard: some View {
        let maxCount = max(1, insights.monthlyActivity.map(\.fileCount).max() ?? 1)

        InspectorSectionCard(title: "Monthly Activity", icon: "chart.bar.fill") {
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(insights.monthlyActivity) { bucket in
                    let ratio = CGFloat(bucket.fileCount) / CGFloat(maxCount)
                    VStack(spacing: 5) {
                        Text("\(bucket.fileCount)")
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.accentColor.gradient)
                            .frame(height: max(8, 86 * ratio))
                        Text(bucket.label)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .help("\(bucket.monthKey): \(bucket.fileCount) files (\(TraceFormatters.fileSize(bucket.totalBytes)))")
                }
            }
            .frame(height: 124)
            .padding(.top, 4)
        }
    }

    @ViewBuilder
    private var topWebsitesCard: some View {
        let maxBytes = max(1, insights.topDomainsBySize.map(\.totalBytes).max() ?? 1)

        InspectorSectionCard(title: "Top Websites by Storage", icon: "globe") {
            if insights.topDomainsBySize.isEmpty {
                Text("No verified website origins indexed yet.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 9) {
                    ForEach(insights.topDomainsBySize) { item in
                        Button {
                            viewModel.selection = .domain(item.domain)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    DomainBadgeView(domain: item.domain, compact: true)
                                    Spacer()
                                    Text("\(item.fileCount) · \(TraceFormatters.fileSize(item.totalBytes))")
                                        .font(.system(size: 11).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.primary.opacity(0.06))
                                        Capsule()
                                            .fill(Color.accentColor.opacity(0.75))
                                            .frame(width: max(6, geo.size.width * CGFloat(item.totalBytes) / CGFloat(maxBytes)))
                                    }
                                }
                                .frame(height: 5)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var topAppsCard: some View {
        let maxCount = max(1, insights.topAppsBySize.map(\.fileCount).max() ?? 1)

        InspectorSectionCard(title: "Top Downloading Apps", icon: "arrow.down.app.fill") {
            if insights.topAppsBySize.isEmpty {
                Text("No quarantine agent metadata indexed yet.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 9) {
                    ForEach(insights.topAppsBySize) { item in
                        Button {
                            viewModel.selection = .app(item.appName)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    AppChipView(appName: item.appName)
                                    Spacer()
                                    Text("\(item.fileCount) · \(TraceFormatters.fileSize(item.totalBytes))")
                                        .font(.system(size: 11).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.primary.opacity(0.06))
                                        Capsule()
                                            .fill(Color.teal.opacity(0.75))
                                            .frame(width: max(6, geo.size.width * CGFloat(item.fileCount) / CGFloat(maxCount)))
                                    }
                                }
                                .frame(height: 5)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func legendDot(_ label: String, count: Int, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text("\(count)")
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
        }
    }
}
