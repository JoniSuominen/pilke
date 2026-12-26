import SwiftUI
import UIKit
import WidgetKit

/// Lists tile layouts by widget size. Each Home Screen widget picks one in
/// Edit Widget.
struct LayoutsView: View {
    @EnvironmentObject private var connectorManager: ConnectorManager
    @State private var designs = WidgetDesignStore.designs
    @State private var path = LayoutsView.initialPath
    /// Nil until WidgetKit has answered.
    @State private var hasWidget: Bool?
    /// The size whose starting layouts are being offered.
    @State private var newLayoutCanvas: WidgetCanvas?
    /// The layout just made, to open once the sheet has closed.
    @State private var createdID: String?

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if connectorManager.connectedSources.isEmpty {
                    Section { SampleDataNote() }
                }
                if hasWidget == false { howTo }
                ForEach(WidgetCanvas.allCases.filter { !$0.isPadOnly || UIDevice.current.userInterfaceIdiom == .pad }) { canvas in
                    Section(canvas.displayName) {
                        ForEach(designs.filter { $0.canvas == canvas }) { design in
                            NavigationLink(value: design.id) {
                                VStack(alignment: .leading, spacing: 8) {
                                    // The header above already says "Small".
                                    if design.name != canvas.displayName {
                                        Text(design.name.isEmpty ? "Untitled" : design.name).font(.headline)
                                    }
                                    LayoutPreview(
                                        design: design,
                                        metrics: connectorManager.metrics,
                                        connectedSources: connectorManager.connectedSources,
                                        scale: LayoutPreview.listScale(for: canvas)
                                    )
                                }
                                .padding(.vertical, 4)
                            }
                        }
                        Button {
                            newLayoutCanvas = canvas
                        } label: {
                            Label("New \(canvas.displayName.lowercased()) layout", systemImage: "plus")
                        }
                    }
                }
                if hasWidget != false { howTo }
            }
            .navigationTitle("Widgets")
            .navigationDestination(for: String.self) { id in
                if let design = designs.first(where: { $0.id == id }) {
                    LayoutEditorView(design: design) { reload() }
                }
            }
            .onAppear { reload() }
            .task { await checkForWidgets() }
            .sheet(item: $newLayoutCanvas, onDismiss: openCreated) { canvas in
                NewLayoutView(canvas: canvas) { create($0, for: canvas) }
            }
            #if DEBUG
            .onAppear { if ScreenshotDemo.openedPage == "new-layout" { newLayoutCanvas = .medium } }
            #endif
        }
    }

    private func create(_ template: WidgetTemplate, for canvas: WidgetCanvas) {
        let design = WidgetDesignStore.newDesign(for: canvas, from: template)
        WidgetDesignStore.save(design)
        reload()
        createdID = design.id
        newLayoutCanvas = nil
    }

    /// Pushing while the sheet is still closing can lose the navigation.
    private func openCreated() {
        guard let id = createdID else { return }
        createdID = nil
        path.append(id)
    }

    /// First in the list until a widget is on the Home or Lock Screen.
    private var howTo: some View {
        Section("Add a widget") {
            Text("Touch and hold the Home Screen, tap Edit, then Add Widget, and choose this app. To pick a layout, touch and hold the widget and choose Edit Widget.")
            Text("The refresh tile updates the widget. Its number is the minutes since the oldest value shown was fetched.")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    private func checkForWidgets() async {
        hasWidget = await withCheckedContinuation { continuation in
            WidgetCenter.shared.getCurrentConfigurations { result in
                // Unknown counts as yes, which keeps the layouts first.
                continuation.resume(returning: (try? result.get().isEmpty) != true)
            }
        }
    }

    private static var initialPath: [String] {
        #if DEBUG
        if ScreenshotDemo.openedPage == "editor" {
            return WidgetDesignStore.designs.first { $0.canvas == .medium }.map { [$0.id] } ?? []
        }
        #endif
        return []
    }

    private func reload() {
        designs = WidgetDesignStore.designs
    }
}

/// Shown wherever previews use sample values, so nobody takes them for their own.
struct SampleDataNote: View {
    var body: some View {
        Label("Sample data. Connect a source in Sources to see your own values.", systemImage: "info.circle")
            .font(.footnote)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A widget-sized, non-interactive rendering of a layout.
struct LayoutPreview: View {
    let design: WidgetDesign
    let metrics: [DashboardMetric]
    let connectedSources: Set<DataSource>
    var scale: CGFloat = 1

    /// The size of previews shown in a list.
    static func listScale(for canvas: WidgetCanvas) -> CGFloat {
        canvas == .small ? 0.8 : 0.72
    }

    /// Real values when anything is connected; sample values otherwise.
    private var shownMetrics: [DashboardMetric] {
        WidgetPrivacy.render(connectedSources.isEmpty ? DashboardMetric.defaults : metrics, mode: .showValues)
    }

    var body: some View {
        let size = design.canvas.previewSize
        let tileIDs = Set(design.tiles.map(\.metricID))
        TileGridView(
            design: design,
            canvas: design.canvas,
            metrics: shownMetrics,
            context: TileContext(
                now: .now,
                freshness: DashboardFreshness.stored(for: shownMetrics.filter { tileIDs.contains($0.id) }),
                privacyMode: .showValues,
                connectedSources: connectedSources.isEmpty ? Set(DataSource.allCases) : connectedSources,
                isInteractive: false,
                showsUnavailable: true,
                scale: scale
            )
        )
        .padding(WidgetCanvas.contentMargin * scale)
        .frame(width: size.width * scale, height: size.height * scale)
        .background {
            WidgetBackgroundView(appearance: design.appearance, photo: design.backgroundImage, isPreview: true)
                .clipShape(RoundedRectangle(cornerRadius: 22 * scale, style: .continuous))
        }
        .overlay(RoundedRectangle(cornerRadius: 22 * scale, style: .continuous).stroke(Color.secondary.opacity(0.25)))
        .widgetAppearance(design.appearance)
        .allowsHitTesting(false)
        .accessibilityElement(children: .contain)
    }
}
