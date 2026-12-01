import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    let viewModel: SettingsViewModel

    init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
        let content = SettingsView(model: viewModel)
            .frame(minWidth: 780, minHeight: 580)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "GlancePane Settings"
        window.contentView = NSHostingView(rootView: content)
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self
    }

    required init?(coder: NSCoder) {
        nil
    }

    func windowWillClose(_ notification: Notification) {
        viewModel.commitAllDrafts()
    }
}

private enum SettingsSection: String, CaseIterable, Identifiable {
    case dashboard = "Dashboard"
    case monitoring = "Monitoring"
    case agents = "Agents"
    case appearance = "Appearance"
    case behavior = "Display & Behavior"
    case data = "Data & Advanced"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .dashboard: return "rectangle.grid.2x2"
        case .monitoring: return "waveform.path.ecg"
        case .agents: return "terminal"
        case .appearance: return "paintpalette"
        case .behavior: return "display"
        case .data: return "externaldrive"
        }
    }
}

private struct SettingsView: View {
    @ObservedObject var model: SettingsViewModel
    @ViewState private var selection: SettingsSection? = .dashboard

    var body: some View {
        NavigationSplitView {
            List(SettingsSection.allCases, selection: $selection) { section in
                Label(section.rawValue, systemImage: section.symbol)
                    .tag(section)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
        } detail: {
            Group {
                switch selection ?? .dashboard {
                case .dashboard: DashboardSettingsView(model: model)
                case .monitoring: MonitoringSettingsView(model: model)
                case .agents: AgentsSettingsView(model: model)
                case .appearance: AppearanceSettingsView(model: model)
                case .behavior: BehaviorSettingsView(model: model)
                case .data: DataSettingsView(model: model)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onChange(of: selection) { _, _ in
            model.commitAllDrafts()
        }
    }
}
