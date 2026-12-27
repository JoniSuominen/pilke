import SwiftUI
import UIKit

/// Everything about one source: its state, its settings, and disconnecting.
struct SourceDetailView: View {
    @EnvironmentObject private var connectorManager: ConnectorManager
    @EnvironmentObject private var todayLayout: TodayLayoutModel
    let source: DataSource

    @State private var pendingSource: DataSource?
    @State private var choosingLocation = false
    @State private var showingCalendarSettings = false
    @State private var confirmingDisconnect = false
    @State private var ouraNeedsReconnect = false
    @AppStorage(UnitPreferences.temperatureKey, store: UnitPreferences.defaults) private var temperatureUnit: TemperatureUnit = .automatic
    @AppStorage(UnitPreferences.rainKey, store: UnitPreferences.defaults) private var rainUnit: RainUnit = .automatic
    @AppStorage(UnitPreferences.windKey, store: UnitPreferences.defaults) private var windUnit: WindUnit = .automatic
    @AppStorage(StepGoal.key, store: UnitPreferences.defaults) private var stepGoal = StepGoal.standard
    @AppStorage(UVAlertSettings.isOnKey, store: UnitPreferences.defaults) private var uvAlertsOn = false
    @AppStorage(UVAlertSettings.levelKey, store: UnitPreferences.defaults) private var uvAlertLevel = UVAlertLevel.moderate
    @Environment(\.scenePhase) private var scenePhase
    @State private var notificationsBlocked = false

    private var activity: ConnectorManager.Activity { connectorManager.activity(for: source) }
    private var isConnected: Bool { connectorManager.connectedSources.contains(source) }
    private var isLocked: Bool { activity.isBusy || connectorManager.isDeletingLocalData }
    private var catalog: [MetricDescriptor] { MetricCatalog.all.filter { $0.source == source } }

    var body: some View {
        List {
            statusSection
            switch source {
            case .weather: weatherSections
            case .appleHealth: if isConnected { goalSection }
            case .oura: ouraSection
            case .calendar: if isConnected { calendarSection }
            }
            Section {
                NavigationLink {
                    SourceMetricsView(source: source)
                } label: {
                    LabeledContent("Show on Today", value: "\(catalog.filter { todayLayout.isShown($0.id) }.count) of \(catalog.count)")
                }
            }
            if isConnected {
                Section {
                    Button("Disconnect", role: .destructive) { confirmingDisconnect = true }
                        .disabled(isLocked)
                }
            }
        }
        .navigationTitle(source.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .connectSheets(pendingSource: $pendingSource, choosingLocation: $choosingLocation)
        .sheet(isPresented: $showingCalendarSettings) { CalendarSettingsView() }
        .confirmationDialog("Disconnect \(source.displayName)?", isPresented: $confirmingDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) {
                Task { await connectorManager.disconnect(source) }
            }
        } message: {
            Text(source == .oura && connectorManager.ouraConnectionMethod == .direct
                ? "This removes Oura values from the app and widgets. To connect again, you need to sign in to Oura."
                : "This removes \(source.displayName) values from the app and widgets.")
        }
    }

    // MARK: State

    private var statusSection: some View {
        Section {
            if case .failed(let message) = activity {
                WarningLabel(message, iconColor: .red).font(.subheadline)
            }
            if activity.isBusy {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(activity.busyLabel).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            } else if isConnected {
                TimelineView(.everyMinute) { timeline in
                    LabeledContent("Updated", value: DashboardStore.updatedAt(for: source)
                        .map { UpdatedLabel.ago(since: $0, now: timeline.date) } ?? "Not yet")
                }
                Button("Refresh") { Task { await connectorManager.refresh(source) } }
                    .disabled(isLocked)
            } else {
                Button("Connect") { pendingSource = source }
                    .disabled(!connectorManager.canConnect(source))
            }
            if let result = connectorManager.disconnectResults[source] {
                DisconnectFeedbackView(source: source, result: result)
            }
        } footer: {
            Text(description)
        }
    }

    private var description: String {
        switch source {
        case .weather: return "Temperature, UV index, rain, wind, air quality, and tomorrow's forecast."
        case .appleHealth: return "Steps, activity, workouts, heart rate, and HRV."
        case .oura:
            return connectorManager.ouraConnectionMethod == .direct
                ? "Readiness, sleep, stress, activity, blood oxygen, and heart health from your Oura account."
                : "Oura sleep shared with Apple Health."
        case .calendar: return "Calendars on this iPhone, including Google and Outlook accounts, and your reminders if you add them."
        }
    }

    // MARK: Weather

    @ViewBuilder
    private var weatherSections: some View {
        if isConnected {
            Section {
                Button { choosingLocation = true } label: {
                    LabeledContent("Location", value: WeatherLocationStore.location?.name ?? "Current location")
                }
                .disabled(isLocked)
            }
            uvAlertSection
        }
        Section {
            Picker("Temperature", selection: $temperatureUnit) {
                ForEach(TemperatureUnit.allCases) { Text($0.displayName).tag($0) }
            }
            Picker("Rain", selection: $rainUnit) {
                ForEach(RainUnit.allCases) { Text($0.displayName).tag($0) }
            }
            Picker("Wind", selection: $windUnit) {
                ForEach(WindUnit.allCases) { Text($0.displayName).tag($0) }
            }
        } header: {
            Text("Units")
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text("Automatic follows your iPhone's region.")
                OpenMeteoCredit()
            }
        }
        .disabled(connectorManager.isDeletingLocalData)
        // Weather values are stored already formatted, so new units need a fetch.
        .onChange(of: temperatureUnit) { _, _ in refreshIfConnected() }
        .onChange(of: rainUnit) { _, _ in refreshIfConnected() }
        .onChange(of: windUnit) { _, _ in refreshIfConnected() }
    }

    private var uvAlertSection: some View {
        Section {
            Toggle("UV alert", isOn: uvAlertBinding)
            if uvAlertsOn {
                Picker("When UV is", selection: $uvAlertLevel) {
                    ForEach(UVAlertLevel.allCases) { Text($0.displayName).tag($0) }
                }
                .onChange(of: uvAlertLevel) { _, _ in UVAlerts.update() }
            }
            if notificationsBlocked {
                WarningLabel("Notifications are off for Readout.")
                Link("Open Settings", destination: URL(string: UIApplication.openNotificationSettingsURLString)!)
            }
        } footer: {
            Text("One alert a day at most, 30 minutes before UV reaches the level you pick. It uses the last forecast, so open Readout after you travel.")
        }
        .disabled(connectorManager.isDeletingLocalData)
        .task(id: scenePhase) { await checkNotifications() }
    }

    /// The system prompt appears only when the alert is turned on. A refusal
    /// turns the switch back off, since nothing would be sent.
    private var uvAlertBinding: Binding<Bool> {
        Binding(
            get: { uvAlertsOn },
            set: { isOn in
                uvAlertsOn = isOn
                notificationsBlocked = false
                Task {
                    if isOn, !(await UVAlerts.requestPermission()) {
                        uvAlertsOn = false
                        notificationsBlocked = true
                    }
                    UVAlerts.update()
                }
            }
        )
    }

    /// Permission can be taken away in Settings after the alert was turned on.
    private func checkNotifications() async {
        guard scenePhase == .active, uvAlertsOn || notificationsBlocked else { return }
        notificationsBlocked = !(await UVAlerts.isAllowed())
    }

    private func refreshIfConnected() {
        guard isConnected else { return }
        Task { await connectorManager.refresh(source) }
    }

    // MARK: Apple Health

    private var goalSection: some View {
        Section {
            Stepper(value: $stepGoal, in: StepGoal.range, step: StepGoal.increment) {
                LabeledContent("Step goal", value: stepGoal.formatted())
            }
            .disabled(connectorManager.isDeletingLocalData)
            // Waits for the last of several taps before reading the steps again.
            .task(id: stepGoal) {
                let shown = connectorManager.metrics.first { $0.id == "steps" }?.targetValue
                guard let shown, Int(shown) != stepGoal else { return }
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                // In its own task: another tap must not cancel a running fetch.
                Task { await connectorManager.refresh(.appleHealth) }
            }
        } footer: {
            Text("Your exercise goal comes from Fitness.")
        }
    }

    // MARK: Oura

    private var ouraMethodBinding: Binding<OuraConnectionMethod> {
        Binding(
            get: { connectorManager.ouraConnectionMethod },
            set: { method in
                guard method != .direct || connectorManager.directOuraAvailable else { return }
                Task { await connectorManager.setOuraConnectionMethod(method) }
            }
        )
    }

    private var ouraSection: some View {
        Section {
            Picker("Connect through", selection: ouraMethodBinding) {
                ForEach(OuraConnectionMethod.allCases) { method in
                    Text(method.displayName).tag(method)
                        .disabled(method == .direct && !connectorManager.directOuraAvailable)
                }
            }
            .pickerStyle(.menu)
            .disabled(isLocked)
            if ouraNeedsReconnect && isConnected && connectorManager.ouraConnectionMethod == .direct {
                Button("Reconnect to add blood oxygen and heart health") { pendingSource = .oura }
                    .disabled(isLocked)
            }
        } footer: {
            if !connectorManager.directOuraAvailable {
                Text("Oura account access is unavailable in this build. You can use sleep data that Oura shares with Apple Health.")
            } else if isConnected {
                Text("Changing this disconnects Oura. Connect again to use the new method.")
            }
        }
        .task(id: connectorManager.connectedSources) { checkOuraScope() }
        .onChange(of: activity.isBusy) { _, _ in checkOuraScope() }
    }

    /// A grant from before the wider Oura scope misses blood oxygen and heart health.
    private func checkOuraScope() {
        let scope = (try? OuraKeychainTokenStore().load())?.scope
        ouraNeedsReconnect = OuraConfiguration.grantMissesRequestedScopes(scope)
    }

    // MARK: Calendar

    private var calendarSection: some View {
        Section {
            Button("Choose calendars and reminders") { showingCalendarSettings = true }
                .disabled(connectorManager.isDeletingLocalData)
        } footer: {
            Text(CalendarPreferences.selectedCalendarIDs.isEmpty && CalendarPreferences.selectedReminderListIDs.isEmpty
                ? "No calendars selected. Choose at least one to show events."
                : "Titles are \(CalendarPreferences.showEventTitles ? "shown" : "hidden").")
        }
    }
}
