import SwiftUI

/// UV first, then the values shown on the phone's Today, in the same order.
struct WatchTodayView: View {
    @EnvironmentObject private var store: WatchStore
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { timeline in
                let metrics = store.metrics(at: timeline.date)
                if metrics.isEmpty {
                    empty
                } else {
                    list(metrics, now: timeline.date)
                }
            }
            .navigationTitle("Today")
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { Task { await store.refresh(userInitiated: false) } }
        }
    }

    private func list(_ metrics: [DashboardMetric], now: Date) -> some View {
        let uv = metrics.first { $0.id == "uv" && store.layout.isShown("uv") }
        let sections = DashboardSection.sections(for: metrics.filter { $0.id != "uv" }, layout: store.layout)
        return List {
            if let uv {
                Section { UVReading(metric: uv, now: now) } header: { SourceAge(metrics: [uv], title: uv.title, now: now) }
            }
            ForEach(sections) { section in
                Section {
                    ForEach(Self.rows(in: section), id: \.metric.id) { row in
                        WatchReading(metric: row.metric, agenda: row.agenda, now: now)
                    }
                } header: {
                    SourceAge(metrics: section.metrics, title: section.title, now: now)
                }
            }
        }
        .refreshable { await store.refresh(userInitiated: true) }
    }

    /// Beside the next event, an agenda with nothing more adds nothing.
    private static func rows(in section: DashboardSection) -> [(metric: DashboardMetric, agenda: [AgendaItem])] {
        let next = section.metrics.first { $0.id == "nextEvent" }
        return section.metrics.compactMap { metric in
            guard metric.id == "agenda" else { return (metric, []) }
            let items = metric.agendaItems(besides: next)
            return items.isEmpty && next != nil ? nil : (metric, items)
        }
    }

    private var empty: some View {
        ScrollView {
            VStack(spacing: 8) {
                if store.isRefreshing {
                    ProgressView()
                } else {
                    Text(store.hasHeardFromPhone && store.connectedSources.isEmpty
                        ? "Connect a source in Readout on your iPhone."
                        : "Open Readout on your iPhone to send your values here.")
                        .multilineTextAlignment(.center)
                    Button("Try again") { Task { await store.refresh(userInitiated: true) } }
                }
            }
            .padding()
        }
    }
}

/// The group's name and how old its oldest value is, by the phone's rules.
private struct SourceAge: View {
    let metrics: [DashboardMetric]
    let title: String
    let now: Date

    var body: some View {
        let freshness = DashboardFreshness.stored(for: metrics)
        let ago = freshness.oldestFetchAt.map { UpdatedLabel.ago(since: $0, now: now) }
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.headline).foregroundStyle(Color.primary)
            if freshness.hasError || freshness.isStale(at: now) {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.arrow.circlepath").foregroundStyle(.orange)
                    Text([freshness.hasError ? "Refresh failed" : "Stale", ago].compactMap { $0 }.joined(separator: " · "))
                }
            } else if let ago {
                Text(ago).foregroundStyle(.secondary)
            }
        }
        .font(.caption2)
        .textCase(nil)
        .accessibilityElement(children: .combine)
    }
}

private struct UVReading: View {
    @ScaledMetric(relativeTo: .largeTitle) private var barHeight: CGFloat = 30
    let metric: DashboardMetric
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .lastTextBaseline, spacing: 10) {
                Text(metric.value)
                    .font(.system(.largeTitle, design: .rounded).bold().monospacedDigit())
                if let hourly = metric.hourly {
                    UVDayBars(hours: hourly, now: now).frame(height: barHeight)
                }
            }
            Text(metric.detail).font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

private struct WatchReading: View {
    let metric: DashboardMetric
    let agenda: [AgendaItem]
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(metric.title).font(.caption2).foregroundStyle(.secondary)
            if !agenda.isEmpty {
                ForEach(Array(agenda.prefix(3).enumerated()), id: \.offset) { _, item in
                    (Text(EventTiming.agendaText(item, now: now)).bold() + Text(" ") + item.labelText)
                        .font(.footnote)
                        .accessibilityLabel(EventTiming.spokenAgenda(item, now: now))
                }
            } else if metric.id == "nextEvent", let start = metric.observedAt {
                (Text(EventTiming.compactText(start: start, end: metric.endsAt, now: now)).bold() + Text(" " + metric.displayValue))
                    .font(.body)
            } else {
                Text(metric.displayValue)
                    .font(.system(.title3, design: .rounded).weight(.semibold).monospacedDigit())
                if !metric.detail.isEmpty {
                    Text(metric.detail).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        // Health and calendar values hide when the wrist is down, if the user set that.
        .privacySensitive(metric.source != .weather)
        .accessibilityElement(children: .combine)
    }
}
