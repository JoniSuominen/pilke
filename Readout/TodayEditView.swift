import SwiftUI

/// Choose which tiles Today shows and arrange them. Groups come first; each
/// opens its own tiles.
struct TodayEditView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var todayLayout: TodayLayoutModel
    @State private var path: [String] = []
    @State private var addingGroup = false
    @State private var newGroupTitle = ""
    @State private var confirmingReset = false

    private var groups: [TodayGroup] { todayLayout.layout.groups }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    ForEach(groups) { group in
                        // A button, because navigation links ignore taps in edit mode.
                        Button { path.append(group.id) } label: { groupRow(group) }
                            .buttonStyle(.plain)
                            .accessibilityHint("Opens the group's tiles")
                    }
                    .onMove { offsets, destination in
                        todayLayout.update { $0.moveGroups(from: offsets, to: destination) }
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { groups[$0].id }
                        todayLayout.update { layout in ids.forEach { layout.deleteGroup($0) } }
                    }
                    .deleteDisabled(groups.count <= 1)
                    Button {
                        newGroupTitle = ""
                        addingGroup = true
                    } label: {
                        Label("New group", systemImage: "plus")
                    }
                } footer: {
                    Text("Tap a group to choose its tiles. Drag to reorder. Deleting a group moves its tiles back to their usual group.")
                }

                Section {
                    Button("Reset Today layout", role: .destructive) { confirmingReset = true }
                } footer: {
                    Text("Hidden tiles also stay off Lock Screen widgets set to Automatic. Home Screen widgets keep the tiles you placed in Widgets.")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Edit Today")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { TodayGroupView(groupID: $0) }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("New group", isPresented: $addingGroup) {
                TextField("Name", text: $newGroupTitle)
                Button("Add") { todayLayout.update { _ = $0.addGroup(title: newGroupTitle) } }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Reset Today layout?", isPresented: $confirmingReset, titleVisibility: .visible) {
                Button("Reset", role: .destructive) { todayLayout.reset() }
            } message: {
                Text("Groups, order, and hidden tiles go back to the defaults.")
            }
        }
    }

    private func groupRow(_ group: TodayGroup) -> some View {
        HStack {
            Text(group.title)
            Spacer()
            Text("\(group.metricIDs.filter { todayLayout.isShown($0) }.count) of \(group.metricIDs.count)")
                .monospacedDigit().foregroundStyle(.secondary)
                .accessibilityLabel("\(group.metricIDs.filter { todayLayout.isShown($0) }.count) of \(group.metricIDs.count) shown")
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }
}

/// One group's name and tiles: which show, in what order, and which to take
/// over from other groups.
private struct TodayGroupView: View {
    @EnvironmentObject private var todayLayout: TodayLayoutModel
    @EnvironmentObject private var connectorManager: ConnectorManager
    let groupID: String

    private var group: TodayGroup? { todayLayout.layout.groups.first { $0.id == groupID } }
    private var otherGroups: [TodayGroup] {
        todayLayout.layout.groups.filter { $0.id != groupID && !$0.metricIDs.isEmpty }
    }

    var body: some View {
        List {
            if let group {
                Section("Name") {
                    GroupNameField(title: group.title) { title in
                        todayLayout.update { $0.renameGroup(groupID, to: title) }
                    }
                }
                Section {
                    if group.metricIDs.isEmpty {
                        Text("No tiles yet. Move some here below.").foregroundStyle(.secondary)
                    }
                    ForEach(group.metricIDs, id: \.self) { metricRow($0) }
                        .onMove { offsets, destination in
                            todayLayout.update { $0.moveMetrics(inGroup: groupID, from: offsets, to: destination) }
                        }
                    if !otherGroups.isEmpty { moveMenu }
                } header: {
                    Text("Tiles")
                } footer: {
                    Text("Drag to reorder. The first shown tile appears large on Today.")
                }
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle(group?.title ?? "Group")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var moveMenu: some View {
        Menu {
            ForEach(otherGroups) { other in
                Menu(other.title) {
                    ForEach(other.metricIDs, id: \.self) { metricID in
                        Button(MetricCatalog.descriptor(for: metricID)?.name ?? metricID) {
                            todayLayout.update { $0.moveMetric(metricID, toGroup: groupID) }
                        }
                    }
                }
            }
        } label: {
            Label("Move a tile here", systemImage: "plus")
        }
    }

    private func metricRow(_ metricID: String) -> some View {
        let descriptor = MetricCatalog.descriptor(for: metricID)
        return Toggle(isOn: todayLayout.shownBinding(metricID)) {
            VStack(alignment: .leading, spacing: 2) {
                Text(descriptor?.name ?? metricID)
                Text(caption(for: metricID, source: descriptor?.source))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// "Oura · 86", "Oura · no data yet", or "Oura · not connected".
    private func caption(for metricID: String, source: DataSource?) -> String {
        guard let source else { return "" }
        if let metric = connectorManager.metrics.first(where: { $0.id == metricID }) {
            return "\(source.displayName) · \(metric.displayValue)"
        }
        return "\(source.displayName) · \(connectorManager.connectedSources.contains(source) ? "no data yet" : "not connected")"
    }
}

/// Keeps its own text, so clearing the field to type a new name does not put
/// the old one back mid-edit.
private struct GroupNameField: View {
    @State private var text: String
    let save: (String) -> Void

    init(title: String, save: @escaping (String) -> Void) {
        _text = State(initialValue: title)
        self.save = save
    }

    var body: some View {
        TextField("Name", text: $text)
            .submitLabel(.done)
            .onChange(of: text) { _, title in save(title) }
    }
}

/// Every value one source can give, with a switch for whether Today shows it.
struct SourceMetricsView: View {
    @EnvironmentObject private var todayLayout: TodayLayoutModel
    @EnvironmentObject private var connectorManager: ConnectorManager
    let source: DataSource

    private var descriptors: [MetricDescriptor] {
        MetricCatalog.all.filter { $0.source == source }
    }

    var body: some View {
        List {
            Section {
                ForEach(descriptors) { descriptor in
                    Toggle(isOn: todayLayout.shownBinding(descriptor.id)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Label(descriptor.name, systemImage: descriptor.symbol)
                            if let metric = connectorManager.metrics.first(where: { $0.id == descriptor.id }) {
                                Text(metric.displayValue).font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text("No data yet").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } footer: {
                Text("Hidden values still update, so widgets you placed keep working. Arrange groups and order with Edit on Today.")
            }
            Section {
                Button("Show all") { todayLayout.update { layout in descriptors.forEach { layout.setShown($0.id, true) } } }
                Button("Hide all") { todayLayout.update { layout in descriptors.forEach { layout.setShown($0.id, false) } } }
            }
        }
        .navigationTitle("Show on Today")
        .navigationBarTitleDisplayMode(.inline)
    }
}
