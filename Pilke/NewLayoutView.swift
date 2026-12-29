import SwiftUI

/// Offers starting layouts for a new widget layout. Nothing is saved until
/// one is picked.
struct NewLayoutView: View {
    @EnvironmentObject private var connectorManager: ConnectorManager
    @Environment(\.dismiss) private var dismiss
    let canvas: WidgetCanvas
    let onPick: (WidgetTemplate) -> Void

    var body: some View {
        NavigationStack {
            List {
                if connectorManager.connectedSources.isEmpty {
                    Section { SampleDataNote() }
                }
                Section {
                    ForEach(WidgetTemplate.options(for: canvas)) { template in
                        row(template)
                    }
                }
            }
            .navigationTitle("New layout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func row(_ template: WidgetTemplate) -> some View {
        let caption = caption(for: template)
        return Button {
            onPick(template)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(template.displayName).font(.headline)
                    Text(caption).font(.footnote).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                LayoutPreview(
                    design: template.design(for: canvas),
                    metrics: connectorManager.metrics,
                    connectedSources: connectorManager.connectedSources,
                    scale: LayoutPreview.listScale(for: canvas)
                )
                .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
            // The preview takes no touches, so the row has to.
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(template.displayName), \(caption)")
    }

    /// Which sources the layout draws on, and which of them still need
    /// connecting. With nothing connected the sample data note covers that.
    private func caption(for template: WidgetTemplate) -> String {
        let needed = template.sources(for: canvas)
        guard !needed.isEmpty else { return "Start with a blank grid" }
        let uses = "Uses " + needed.map(\.displayName).joined(separator: ", ")
        let connected = connectorManager.connectedSources
        let missing = needed.filter { !connected.contains($0) }
        guard !connected.isEmpty, !missing.isEmpty else { return uses }
        return uses + ". Not connected: " + missing.map(\.displayName).joined(separator: ", ")
    }
}
