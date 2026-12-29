import SwiftUI

/// One line per source. Everything a source can be set to is on its own page.
struct SourcesView: View {
    @EnvironmentObject private var connectorManager: ConnectorManager
    @State private var path = SourcesView.initialPath
    @State private var showingDeleteConfirmation = false
    @State private var showingPrivacy = false
    @State private var pendingSource: DataSource?
    @State private var choosingLocation = false

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    ForEach(DataSource.allCases) { source in
                        NavigationLink(value: source) {
                            SourceRow(source: source) { pendingSource = source }
                        }
                    }
                } footer: {
                    OpenMeteoCredit()
                }

                Section {
                    Button("Read privacy policy") { showingPrivacy = true }
                } footer: {
                    Text("Values stay on your devices and are shared only with your widgets and Apple Watch. Weather sends an approximate location to Open-Meteo. An Oura account also contacts Oura and the secure sign-in service.")
                }

                Section {
                    Button("Delete local data", role: .destructive) { showingDeleteConfirmation = true }
                        .disabled(connectorManager.isDeletingLocalData)
                    if connectorManager.isDeletingLocalData {
                        ProgressView("Deleting local data and disconnecting…")
                    }
                    if let result = connectorManager.dataDeletionResult {
                        Text("Cached dashboard and widget data removed.")
                            .font(.footnote).foregroundStyle(.secondary)
                        DisconnectFeedbackView(source: .oura, result: result)
                    }
                }
            }
            .navigationTitle("Sources")
            .navigationDestination(for: DataSource.self) { SourceDetailView(source: $0) }
            .connectSheets(pendingSource: $pendingSource, choosingLocation: $choosingLocation)
            .sheet(isPresented: $showingPrivacy) { PrivacyPolicyView() }
            .confirmationDialog(
                "Delete local data?",
                isPresented: $showingDeleteConfirmation,
                titleVisibility: .visible
            ) {
                Button("Delete local data", role: .destructive) {
                    Task { await connectorManager.deleteLocalData() }
                }
            } message: {
                Text("This removes cached metrics, widget layouts, the weather location, app preferences, and connection state. Saved Oura credentials are removed and Oura access is revoked where possible; the result is shown here. Provider records and iOS permissions remain unchanged.")
            }
        }
    }

    private static var initialPath: [DataSource] {
        #if DEBUG
        return ScreenshotDemo.openedSource.map { [$0] } ?? []
        #else
        return []
        #endif
    }
}

/// Open-Meteo data is licensed CC BY 4.0 and requires this credit.
struct OpenMeteoCredit: View {
    var body: some View {
        Link("Weather data by Open-Meteo.com", destination: URL(string: "https://open-meteo.com/")!)
            .font(.footnote)
    }
}

/// "Weather · Helsinki · 2 min ago", or a Connect button.
private struct SourceRow: View {
    @EnvironmentObject private var connectorManager: ConnectorManager
    let source: DataSource
    let connect: () -> Void

    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 28

    private var activity: ConnectorManager.Activity { connectorManager.activity(for: source) }

    /// The one thing on the source's page that needs a hand, if any.
    private var problem: String? {
        if case .failed = activity { return "Refresh failed" }
        if connectorManager.disconnectResults[source]?.requiresAttention == true { return "Needs attention" }
        guard connectorManager.connectedSources.contains(source) else { return nil }
        if source == .calendar && CalendarPreferences.selectedCalendarIDs.isEmpty { return "No calendars selected" }
        return nil
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                name.fixedSize()
                Spacer(minLength: 0)
                state.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                name
                state
            }
        }
        .frame(minHeight: 34)
    }

    /// Not a `Label`: a list lays those out itself, and one measured at its
    /// ideal width loses its text.
    private var name: some View {
        HStack(spacing: 12) {
            Image(systemName: source.symbol)
                .foregroundStyle(.tint)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            Text(source.displayName)
        }
    }

    @ViewBuilder
    private var state: some View {
        if activity.isBusy {
            ProgressView().accessibilityLabel(activity.busyLabel)
        } else if let problem {
            WarningLabel(problem).font(.subheadline)
        } else if connectorManager.connectedSources.contains(source) {
            TimelineView(.everyMinute) { timeline in
                Text([place, DashboardStore.updatedAt(for: source).map { UpdatedLabel.ago(since: $0, now: timeline.date) }]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } else {
            Button("Connect", action: connect)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!connectorManager.canConnect(source))
                .accessibilityLabel("Connect \(source.displayName)")
        }
    }

    /// Where the values come from, when that is a choice.
    private var place: String? {
        switch source {
        case .weather: return WeatherLocationStore.location?.name ?? "Current location"
        case .oura: return connectorManager.ouraConnectionMethod == .direct ? "Account" : "Apple Health"
        case .appleHealth, .calendar: return nil
        }
    }
}

extension ConnectorManager {
    func canConnect(_ source: DataSource) -> Bool {
        !isDeletingLocalData && !activity(for: source).isBusy
            && disconnectResults[source]?.localCredentialsCleared != false
            && !(source == .oura && ouraConnectionMethod == .direct && !directOuraAvailable)
    }
}

extension ConnectorManager.Activity {
    var busyLabel: String {
        self == .connecting ? "Connecting…" : self == .disconnecting ? "Disconnecting…" : "Refreshing…"
    }
}

struct DisconnectFeedbackView: View {
    @EnvironmentObject private var connectorManager: ConnectorManager
    let source: DataSource
    let result: DisconnectResult

    private var color: Color {
        if !result.localCredentialsCleared { return .red }
        return result.requiresAttention ? .orange : .secondary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text(result.warningMessage ?? result.statusMessage)
                    .foregroundStyle(result.requiresAttention ? Color.primary : Color.secondary)
            } icon: {
                Image(systemName: result.requiresAttention ? "exclamationmark.triangle.fill" : "checkmark.shield")
                    .foregroundStyle(color)
            }
            .font(.footnote)
            .fixedSize(horizontal: false, vertical: true)

            if source == .oura {
                if !result.localCredentialsCleared {
                    Button("Retry removing Oura credentials") {
                        Task { await connectorManager.retryOuraDisconnection() }
                    }
                    .buttonStyle(.borderless)
                    .disabled(connectorManager.isDeletingLocalData || connectorManager.activity(for: .oura).isBusy)
                }
                if result.requiresAttention || result.remoteAuthorization == .noStoredCredentials {
                    Link("Review access in your Oura account", destination: URL(string: "https://cloud.ouraring.com/")!)
                        .buttonStyle(.borderless)
                        .font(.footnote)
                }
            }
        }
    }
}

extension View {
    /// The sheets that connect a source. What was chosen runs only once the
    /// sheet is gone: iOS cannot present the Health permission, or a second
    /// sheet, over one that is still closing.
    func connectSheets(pendingSource: Binding<DataSource?>, choosingLocation: Binding<Bool>) -> some View {
        modifier(ConnectSheets(pendingSource: pendingSource, choosingLocation: choosingLocation))
    }
}

private struct ConnectSheets: ViewModifier {
    @EnvironmentObject private var connectorManager: ConnectorManager
    @Binding var pendingSource: DataSource?
    @Binding var choosingLocation: Bool
    @State private var afterDismiss: (() -> Void)?

    func body(content: Content) -> some View {
        content
            .sheet(item: $pendingSource, onDismiss: {
                afterDismiss?()
                afterDismiss = nil
            }) { source in
                PermissionPrimer(source: source, ouraMethod: connectorManager.ouraConnectionMethod) {
                    afterDismiss = { Task { await connectorManager.connect(source) } }
                    pendingSource = nil
                } chooseCity: {
                    afterDismiss = { choosingLocation = true }
                    pendingSource = nil
                }
            }
            .sheet(isPresented: $choosingLocation) {
                LocationPickerView { location in
                    choosingLocation = false
                    Task { await connectorManager.setWeatherLocation(location) }
                }
            }
    }
}

struct PermissionPrimer: View {
    @Environment(\.dismiss) private var dismiss
    let source: DataSource
    let ouraMethod: OuraConnectionMethod
    let connect: () -> Void
    let chooseCity: () -> Void

    private struct Facts {
        let reads: String
        let sends: String
        let never: String
    }

    private var facts: Facts {
        switch source {
        case .weather:
            return Facts(
                reads: "Your approximate location, or a city you choose instead.",
                sends: "A coordinate rounded to about 1 km, to Open-Meteo.",
                never: "Your exact location, or your location while the app is closed."
            )
        case .appleHealth:
            return Facts(
                reads: "Steps, distance, active energy, exercise and its goal, workouts, heart rates, and heart rate variability. You pick which on the next screen.",
                sends: "Nothing. The values stay on your devices.",
                never: "Writes to your health records."
            )
        case .oura where ouraMethod == .direct:
            return Facts(
                reads: "Readiness, sleep, activity, stress, resilience, blood oxygen, and heart health. You can decline any on Oura's screen.",
                sends: "Sign-in codes, to Oura and the secure sign-in service that renews them.",
                never: "Sees your Oura password. Access is kept in the iOS Keychain."
            )
        case .oura:
            return Facts(
                reads: "Sleep that Oura saved in Apple Health, without Readiness or sleep scores. Turn on sharing in the Oura app first.",
                sends: "Nothing. The values stay on your devices.",
                never: "Writes to your health records."
            )
        case .calendar:
            return Facts(
                reads: "Events from calendars you pick after connecting. None are picked for you.",
                sends: "Nothing. Events stay on your devices.",
                never: "Changes an event, or shows titles unless you turn them on."
            )
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 16) {
                        fact("Reads", facts.reads)
                        fact("Sends", facts.sends)
                        fact("Never", facts.never)
                    }
                    Button(action: connect) {
                        Text(primaryActionTitle).prominentButtonLabel().frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    if source == .weather {
                        Button(action: chooseCity) {
                            Text("Choose a city").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered).controlSize(.large)
                    }
                    Text("Disconnect any time in Sources, which also clears the cached values. iOS keeps its own permissions in Settings.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding()
            }
            .navigationTitle("Connect \(source.displayName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func fact(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.headline)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var primaryActionTitle: String {
        switch source {
        case .weather: return "Use my location"
        case .oura where ouraMethod == .direct: return "Continue to Oura"
        default: return "Continue"
        }
    }
}
