import AppKit
import EkibenCore
import SwiftUI

/// What the menu bar icon opens: every widget's card, and the way to add more.
struct PanelView: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if model.widgets.isEmpty && model.state.broken.isEmpty {
                EmptyPanel(model: model) { show("add") }
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(model.widgets) { widget in
                            WidgetCard(model: model, widget: widget, sample: model.state.sample(widget.id))
                        }
                        ForEach(model.state.broken, id: \.file) { broken in
                            ProblemView(title: "\(broken.file) can't be read", lines: [broken.problem],
                                        symbol: "doc.badge.ellipsis", color: .red).card()
                        }
                    }
                }
                .scrollIndicators(.never)
                .frame(maxHeight: 620)
                .fixedSize(horizontal: false, vertical: true)
            }
            if let problem = model.serverProblem {
                Label(problem, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(12)
        .frame(width: Metrics.panelWidth)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text("Ekiben").font(.system(size: 15, weight: .bold))
            if !model.widgets.isEmpty {
                Text("\(model.widgets.count)").font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            Button { show("add") } label: { Image(systemName: "plus") }
                .buttonStyle(IconButtonStyle()).help("Add a widget")
            Menu {
                Button("Settings…") { show("settings") }
                Button("Copy MCP Setup for Claude Code") { model.copy(model.claudeCommand) }
                Button("Open Widgets Folder") { model.openFolder() }
                Divider()
                Button("Quit Ekiben") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.button)
            .buttonStyle(IconButtonStyle())
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 2)
    }

    private func show(_ id: String) {
        openWindow(id: id)
        NSApp.activate()
    }
}

/// First run: what Ekiben is, in two lines, and the two ways to fill it.
struct EmptyPanel: View {
    let model: AppModel
    let add: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "takeoutbag.and.cup.and.straw")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.secondary)
            VStack(spacing: 4) {
                Text("Your menu bar, packed your way").font(.headline)
                Text("Add a ready-made widget, or ask any agent to build one for you.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            HStack(spacing: 8) {
                Button("Add a Widget", action: add).buttonStyle(QuietButtonStyle(prominent: true))
                Button("Copy MCP Setup") { model.copy(model.claudeCommand) }.buttonStyle(QuietButtonStyle())
            }
        }
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity)
        .card()
    }
}
