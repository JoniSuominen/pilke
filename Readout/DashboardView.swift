import SwiftUI

struct DashboardView: View {
    @EnvironmentObject private var connectorManager: ConnectorManager
    @EnvironmentObject private var todayLayout: TodayLayoutModel
    @State private var showingEditor = false
    let openSources: () -> Void
    /// Opens the app that owns a metric: Calendar or Apple Health.
    let openExternally: (String) -> Void

    private var metrics: [DashboardMetric] { connectorManager.metrics }
    private var isRefreshing: Bool { connectorManager.activities.values.contains { $0.isBusy } }

    var body: some View {
        NavigationStack {
            Group {
                if metrics.isEmpty {
                    placeholder
                } else {
                    // Minute steps keep event countdowns and ages current.
                    TimelineView(.everyMinute) { timeline in
                        readings(now: timeline.date)
                    }
                }
            }
            .navigationTitle("Today")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Edit") { showingEditor = true }
                        .accessibilityLabel("Choose and arrange Today tiles")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await connectorManager.refreshConnectedSources() }
                    } label: {
                        if isRefreshing {
                            ProgressView()
                        } else {
                            Label("Refresh data", systemImage: "arrow.clockwise")
                        }
                    }
                    .disabled(isRefreshing || connectorManager.connectedSources.isEmpty)
                    .accessibilityLabel("Refresh connected data sources")
                }
            }
            .refreshable { await connectorManager.refreshConnectedSources() }
            .sheet(isPresented: $showingEditor) { TodayEditView() }
            #if DEBUG
            .onAppear { if ScreenshotDemo.openedPage == "edit-today" { showingEditor = true } }
            #endif
        }
    }

    private var placeholder: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SourceRefreshWarnings(openSources: openSources)
                if isRefreshing {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Refreshing…").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 240)
                } else {
                    emptyState.frame(minHeight: 240)
                }
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
    }

    private func readings(now: Date) -> some View {
        List {
            if connectorManager.hasFailedSource {
                Section { SourceRefreshWarnings(openSources: openSources) }
            }
            ForEach(DashboardSection.sections(for: metrics.current(at: now), layout: todayLayout.layout)) { section in
                Section {
                    ForEach(MetricReading.readings(in: section)) { reading in
                        row(reading, in: section, now: now)
                    }
                } header: {
                    SectionHeader(section: section, now: now, isRefreshing: isRefreshing)
                }
            }
            if !metrics.contains(where: { todayLayout.isShown($0.id) }) {
                Section {
                    Text("Every tile is hidden. Tap Edit to choose what Today shows.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            sourcesWithoutTiles(now: now)
        }
        .listStyle(.insetGrouped)
    }

    @ViewBuilder
    private func row(_ reading: MetricReading, in section: DashboardSection, now: Date) -> some View {
        let content = MetricReadingView(reading: reading, showsOrigin: section.showsOriginOnTiles, now: now)
        let destination = TileLink.externalURL(
            for: reading.metric.id, metrics: metrics, ouraMethod: connectorManager.ouraConnectionMethod
        )
        if let destination {
            Button { openExternally(reading.metric.id) } label: { content.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityHint(destination.scheme == "calshow" ? "Opens Calendar" : "Opens Apple Health")
        } else {
            content.accessibilityElement(children: .combine)
        }
    }

    private var emptyState: some View {
        let nothingConnected = connectorManager.connectedSources.isEmpty
        return ContentUnavailableView {
            Label(nothingConnected ? "Nothing connected" : "No data yet",
                  systemImage: nothingConnected ? "link.badge.plus" : "tray")
        } description: {
            Text(nothingConnected
                ? "Connect weather, Apple Health, Oura, or Calendar in Sources."
                : "Your connected sources have no values to show. Pull down to refresh, or check them in Sources.")
        } actions: {
            Button(action: openSources) { Text("Open Sources").prominentButtonLabel() }
                .buttonStyle(.borderedProminent)
        }
    }

    /// Section headers carry freshness for sources with tiles. A connected
    /// source that shows nothing is accounted for here instead.
    @ViewBuilder
    private func sourcesWithoutTiles(now: Date) -> some View {
        let idle = DataSource.allCases.filter { source in
            connectorManager.connectedSources.contains(source) && !metrics.contains { $0.source == source }
        }
        if !idle.isEmpty {
            Section {
                ForEach(idle) { source in
                    if let date = DashboardStore.updatedAt(for: source) {
                        Text("\(source.displayName): no data · \(UpdatedLabel.long(since: date, now: now).lowercased())")
                    } else {
                        Text("\(source.displayName): waiting for a successful refresh")
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
    }
}

extension View {
    /// The accent is light in dark mode, where white button text would vanish.
    func prominentButtonLabel() -> some View {
        foregroundStyle(Color(.systemBackground)).fontWeight(.semibold)
    }
}

/// The group's name and the age of its oldest fetch, which turns into a
/// warning by the same rule as the widgets' refresh tile.
private struct SectionHeader: View {
    let section: DashboardSection
    let now: Date
    let isRefreshing: Bool

    var body: some View {
        let freshness = DashboardFreshness.stored(for: section.metrics)
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                title.fixedSize()
                Spacer(minLength: 0)
                age(freshness).fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) {
                title
                age(freshness)
            }
        }
        .textCase(nil)
    }

    private var title: some View {
        Text(section.title)
            .font(.headline)
            .foregroundStyle(Color.primary)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func age(_ freshness: DashboardFreshness) -> some View {
        let ago = freshness.oldestFetchAt.map { UpdatedLabel.ago(since: $0, now: now) }
        let origin = section.headerOrigin
        if !isRefreshing && (freshness.hasError || freshness.isStale(at: now)) {
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.arrow.circlepath").foregroundStyle(.orange)
                Text([freshness.hasError ? "Refresh failed" : "Stale", ago].compactMap { $0 }.joined(separator: " · "))
                    .foregroundStyle(Color.primary)
            }
            .font(.caption)
            .accessibilityElement(children: .combine)
        } else {
            Text([origin, ago].compactMap { $0 }.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(Color.secondary)
        }
    }
}

/// One row of a group. The first leads in large type; the order comes from
/// Edit, so people choose the lead.
struct MetricReading: Identifiable {
    let metric: DashboardMetric
    let isLead: Bool
    /// Agenda lines to list. Empty for every other metric.
    var agenda: [AgendaItem] = []

    var id: String { metric.id }

    static let agendaLines = 3

    static func readings(in section: DashboardSection) -> [MetricReading] {
        let next = section.metrics.first { $0.id == "nextEvent" }
        let kept: [(DashboardMetric, [AgendaItem])] = section.metrics.compactMap { metric in
            guard metric.id == "agenda" else { return (metric, []) }
            let items = metric.agendaItems(besides: next)
            // Beside the next event, an agenda with nothing more adds nothing.
            return items.isEmpty && next != nil ? nil : (metric, items)
        }
        return kept.enumerated().map { MetricReading(metric: $1.0, isLead: $0 == 0, agenda: $1.1) }
    }
}

private struct MetricReadingView: View {
    let reading: MetricReading
    let showsOrigin: Bool
    let now: Date

    var body: some View {
        Group {
            if reading.metric.id == "agenda", !reading.agenda.isEmpty {
                AgendaReading(title: reading.metric.title, items: reading.agenda, now: now)
            } else if reading.metric.source == .calendar {
                EventReading(metric: reading.metric, isLead: reading.isLead, now: now)
            } else if reading.isLead {
                MetricLead(metric: reading.metric, showsOrigin: showsOrigin)
            } else {
                MetricRow(metric: reading.metric, showsOrigin: showsOrigin)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MetricLead: View {
    let metric: DashboardMetric
    let showsOrigin: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(metric.title).font(.subheadline)
                    Text(metric.displayValue)
                        .font(.system(.largeTitle, design: .rounded).bold().monospacedDigit())
                    if let detail = metric.todayDetail {
                        Text(detail).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if showsOrigin { OriginLabel(metric: metric) }
                }
                Spacer(minLength: 0)
                if metric.symbolCarriesData {
                    Image(systemName: metric.symbol)
                        .font(.largeTitle)
                        .foregroundStyle(TileTint.color(metric.tint))
                        .accessibilityHidden(true)
                }
            }
            if let mark = metric.mark {
                MetricMarkView(mark: mark, tint: TileTint.color(metric.tint))
            }
        }
        .padding(.vertical, 4)
    }
}

private struct MetricRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var markWidth: CGFloat = 92
    let metric: DashboardMetric
    let showsOrigin: Bool

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            // Side by side, large text would squeeze both columns.
            VStack(alignment: .leading, spacing: 4) {
                Text(metric.title).font(.subheadline)
                value
                mark
                notes
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(metric.title).font(.subheadline)
                    notes
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 6) {
                    value.multilineTextAlignment(.trailing)
                    mark.frame(width: markWidth)
                }
                .layoutPriority(1)
            }
        }
    }

    private var value: some View {
        HStack(spacing: 6) {
            if metric.symbolCarriesData {
                Image(systemName: metric.symbol)
                    .font(.subheadline)
                    .foregroundStyle(TileTint.color(metric.tint))
                    .accessibilityHidden(true)
            }
            Text(metric.displayValue)
                .font(.system(.body, design: .rounded).weight(.semibold).monospacedDigit())
        }
    }

    @ViewBuilder
    private var mark: some View {
        if let mark = metric.mark {
            MetricMarkView(mark: mark, tint: TileTint.color(metric.tint))
        }
    }

    @ViewBuilder
    private var notes: some View {
        if let detail = metric.todayDetail {
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
        if showsOrigin { OriginLabel(metric: metric) }
    }
}

/// The next event, whose times are worked out when shown.
private struct EventReading: View {
    let metric: DashboardMetric
    let isLead: Bool
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(metric.title).font(.subheadline)
            if metric.id == "nextEvent", let start = metric.observedAt {
                // Start time and title belong together on one line.
                (Text(EventTiming.isOngoing(start: start, end: metric.endsAt, now: now) ? "Now" : EventTiming.startText(start, now: now)).bold()
                    + Text(" " + metric.displayValue))
                    .font(isLead ? .title2 : .body)
                Text(EventTiming.relativeText(start: start, end: metric.endsAt, now: now))
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text(metric.displayValue).font(isLead ? .title3 : .body)
                if let detail = metric.todayDetail {
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, isLead ? 4 : 0)
    }
}

private struct AgendaReading: View {
    let title: String
    let items: [AgendaItem]
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline)
            ForEach(Array(items.prefix(MetricReading.agendaLines).enumerated()), id: \.offset) { _, item in
                (Text(EventTiming.agendaText(item, now: now)).bold() + Text(" ") + item.labelText)
                    .font(.subheadline)
                    .accessibilityLabel(EventTiming.spokenAgenda(item, now: now))
            }
            if items.count > MetricReading.agendaLines {
                Text("\(items.count - MetricReading.agendaLines) more").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct OriginLabel: View {
    let metric: DashboardMetric

    var body: some View {
        Text("From \(metric.originLabel)").font(.caption2).foregroundStyle(.secondary)
    }
}

private extension DashboardMetric {
    /// Leaves out what the row already says: the humidity detail only names
    /// the value, and the temperature mark is labelled with the day's range.
    var todayDetail: String? {
        if id == "humidity" || detail.isEmpty { return nil }
        if id == "temperature", mark != nil { return detail.components(separatedBy: " · ").first }
        return detail
    }
}

/// A warning whose icon carries the color, so the text stays readable.
struct WarningLabel: View {
    let message: String
    var iconColor: Color = .orange

    init(_ message: String, iconColor: Color = .orange) {
        self.message = message
        self.iconColor = iconColor
    }

    var body: some View {
        // Not a `Label`, which loses its text in a list row that measures it.
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(iconColor)
                .accessibilityHidden(true)
            Text(message).foregroundStyle(Color.primary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct SourceRefreshWarnings: View {
    @EnvironmentObject private var connectorManager: ConnectorManager
    let openSources: () -> Void

    private var failedSources: [DataSource] {
        DataSource.allCases.filter {
            if case .failed = connectorManager.activity(for: $0) { return true }
            return false
        }
    }

    var body: some View {
        if !failedSources.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                WarningLabel("Some sources need attention")
                    .font(.subheadline.bold())
                ForEach(failedSources) { source in
                    if case .failed(let message) = connectorManager.activity(for: source) {
                        Text("\(source.displayName): \(message)").font(.footnote)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text("Values shown may be older.").font(.footnote).foregroundStyle(.secondary)
                Button("Open Sources", action: openSources)
                    .font(.subheadline)
                    .buttonStyle(.borderless)
            }
        }
    }
}
