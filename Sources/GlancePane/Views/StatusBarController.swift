import AppKit
import Foundation

@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    struct MenuState {
        let displayTitle: String
        let pageDisplayTitle: String
        let configPath: String
        let clickNavigationEnabled: Bool
        let autoPageRotation: Bool
        let pageOrder: [DashboardPage]
        let enabledPages: Set<DashboardPage>
        let canMoveCurrentPageEarlier: Bool
        let canMoveCurrentPageLater: Bool
        let loginStatus: LoginItemStatus
        let requiresWatchdogApproval: Bool
    }

    struct Actions {
        let onPreviousPage: () -> Void
        let onNextPage: () -> Void
        let onToggleAutoPageRotation: () -> Void
        let onTogglePageVisibility: (DashboardPage) -> Void
        let onMoveCurrentPageEarlier: () -> Void
        let onMoveCurrentPageLater: () -> Void
        let onResetPageOrder: () -> Void
        let onToggleClickNavigation: () -> Void
        let onRepositionWindow: () -> Void
        let onShowSettings: () -> Void
        let onToggleLaunchAtLogin: () -> Void
        let onOpenLoginItemsSettings: () -> Void
        let onReloadConfig: () -> Void
        let onOpenConfigFolder: () -> Void
        let onQuit: () -> Void
        let onMenuOpened: (LoginItemStatus, Bool) -> Void
    }

    private var statusItem: NSStatusItem?
    private let statusMenu = NSMenu()
    private let stateProvider: () -> MenuState
    private let actions: Actions

    init(stateProvider: @escaping () -> MenuState, actions: Actions) {
        self.stateProvider = stateProvider
        self.actions = actions
        super.init()
        statusMenu.delegate = self
    }

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        configureStatusButton(item.button)
        item.menu = statusMenu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusMenu else { return }
        let state = stateProvider()
        rebuildMenu(menu, state: state)
        actions.onMenuOpened(state.loginStatus, state.requiresWatchdogApproval)
    }

    private func configureStatusButton(_ button: NSStatusBarButton?) {
        guard let button else { return }

        if let image = NSImage(systemSymbolName: "rectangle.grid.2x2.fill", accessibilityDescription: "GlancePane")
            ?? NSImage(systemSymbolName: "display", accessibilityDescription: "GlancePane") {
            image.isTemplate = true
            button.image = image
            button.imagePosition = .imageOnly
            button.toolTip = "GlancePane"
            return
        }

        button.title = "GP"
        button.toolTip = "GlancePane"
    }

    func rebuildMenu(_ menu: NSMenu, state: MenuState) {
        menu.removeAllItems()

        menu.addItem(menuItem(title: state.displayTitle, symbolName: "display", isEnabled: false))
        menu.addItem(menuItem(title: "Page: \(state.pageDisplayTitle)", symbolName: "rectangle.on.rectangle", isEnabled: false))
        menu.addItem(menuItem(title: "Config: \(state.configPath)", symbolName: "doc.text", isEnabled: false))

        menu.addItem(NSMenuItem.separator())
        addSectionTitle("Dashboard", to: menu)
        menu.addItem(menuItem(title: "Previous Page", symbolName: "chevron.left", action: #selector(previousPage), keyEquivalent: "["))
        menu.addItem(menuItem(title: "Next Page", symbolName: "chevron.right", action: #selector(nextPage), keyEquivalent: "]"))
        menu.addItem(menuItem(
            title: "Auto Page Rotation",
            symbolName: "play.rectangle",
            action: #selector(toggleAutoPageRotation),
            state: state.autoPageRotation ? .on : .off
        ))

        let pagesItem = menuItem(title: "Pages", symbolName: "rectangle.grid.2x2", action: nil)
        pagesItem.submenu = createPagesMenu(state: state)
        menu.addItem(pagesItem)

        menu.addItem(NSMenuItem.separator())
        addSectionTitle("Display & Interaction", to: menu)
        menu.addItem(menuItem(
            title: "Click Navigation",
            symbolName: "cursorarrow.click",
            action: #selector(toggleClickNavigation),
            state: state.clickNavigationEnabled ? .on : .off
        ))
        menu.addItem(menuItem(title: "Reposition Window", symbolName: "display", action: #selector(repositionWindow)))

        menu.addItem(NSMenuItem.separator())
        addSectionTitle("Configuration", to: menu)
        menu.addItem(menuItem(title: "Settings…", symbolName: "gearshape", action: #selector(showSettings), keyEquivalent: ","))

        let loginStatus = state.loginStatus
        let needsLoginApproval = loginStatus == .requiresApproval || state.requiresWatchdogApproval
        let loginItem = menuItem(
            title: "Launch at Login",
            symbolName: "arrow.clockwise.circle",
            action: #selector(toggleLaunchAtLogin),
            state: loginStatus == .requiresApproval ? .mixed : loginStatus.isEnabled ? .on : .off,
            isEnabled: loginStatus != .unavailable
        )
        menu.addItem(loginItem)

        if needsLoginApproval {
            if loginStatus.isEnabled && state.requiresWatchdogApproval {
                menu.addItem(menuItem(
                    title: "Crash Relaunch Needs Approval",
                    symbolName: "exclamationmark.triangle",
                    isEnabled: false
                ))
            }
            menu.addItem(menuItem(
                title: "Open Login Items Settings",
                symbolName: "gear",
                action: #selector(openLoginItemsSettings)
            ))
        }

        menu.addItem(menuItem(title: "Reload Config", symbolName: "arrow.clockwise", action: #selector(reloadConfig), keyEquivalent: "r"))
        menu.addItem(menuItem(title: "Open Config Folder", symbolName: "folder", action: #selector(openConfigFolder)))

        menu.addItem(NSMenuItem.separator())
        menu.addItem(menuItem(title: "Quit GlancePane", symbolName: "power", action: #selector(quit), keyEquivalent: "q"))
    }

    private func createPagesMenu(state: MenuState) -> NSMenu {
        let menu = NSMenu()

        for page in state.pageOrder {
            let item = menuItem(
                title: page.title,
                symbolName: page.symbolName,
                action: #selector(togglePageVisibility(_:)),
                state: state.enabledPages.contains(page) ? .on : .off
            )
            item.representedObject = page.rawValue
            menu.addItem(item)
        }

        menu.addItem(NSMenuItem.separator())

        menu.addItem(menuItem(
            title: "Move Current Page Earlier",
            symbolName: "arrow.up",
            action: #selector(moveCurrentPageEarlier),
            isEnabled: state.canMoveCurrentPageEarlier
        ))
        menu.addItem(menuItem(
            title: "Move Current Page Later",
            symbolName: "arrow.down",
            action: #selector(moveCurrentPageLater),
            isEnabled: state.canMoveCurrentPageLater
        ))
        menu.addItem(menuItem(title: "Reset Page Order", symbolName: "arrow.counterclockwise", action: #selector(resetPageOrder)))

        return menu
    }

    private func addSectionTitle(_ title: String, to menu: NSMenu) {
        menu.addItem(menuItem(title: title.uppercased(), symbolName: nil, isEnabled: false))
    }

    private func menuItem(
        title: String,
        symbolName: String?,
        action: Selector? = nil,
        keyEquivalent: String = "",
        state: NSControl.StateValue = .off,
        isEnabled: Bool = true
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = action == nil ? nil : self
        item.state = state
        item.isEnabled = isEnabled
        item.image = templateImage(named: symbolName)
        return item
    }

    private func templateImage(named symbolName: String?) -> NSImage? {
        guard let symbolName,
              let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) else {
            return nil
        }

        image.isTemplate = true
        return image
    }

    @objc private func previousPage() { actions.onPreviousPage() }
    @objc private func nextPage() { actions.onNextPage() }
    @objc private func toggleAutoPageRotation() { actions.onToggleAutoPageRotation() }
    @objc private func toggleClickNavigation() { actions.onToggleClickNavigation() }
    @objc private func repositionWindow() { actions.onRepositionWindow() }
    @objc private func showSettings() { actions.onShowSettings() }
    @objc private func toggleLaunchAtLogin() { actions.onToggleLaunchAtLogin() }
    @objc private func openLoginItemsSettings() { actions.onOpenLoginItemsSettings() }
    @objc private func reloadConfig() { actions.onReloadConfig() }
    @objc private func openConfigFolder() { actions.onOpenConfigFolder() }
    @objc private func moveCurrentPageEarlier() { actions.onMoveCurrentPageEarlier() }
    @objc private func moveCurrentPageLater() { actions.onMoveCurrentPageLater() }
    @objc private func resetPageOrder() { actions.onResetPageOrder() }
    @objc private func quit() { actions.onQuit() }

    @objc private func togglePageVisibility(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let page = DashboardPage(rawValue: rawValue) else {
            return
        }
        actions.onTogglePageVisibility(page)
    }
}
