import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let settingsStore: SettingsStore
    private let frecencyStore: FrecencyStore
    private let indexCoordinator: AppIndexCoordinator
    private let iconCache: IconCache
    private let hotKeyManager: HotKeyManager
    private let launchAtLoginManager: any LaunchAtLoginControlling
    private let updateManager: UpdateManager

    private var launcherViewModel: LauncherViewModel?
    private var launcherPanel: LauncherPanel?
    private var statusItem: NSStatusItem?
    private var menuBarPopover: NSPopover?
    private var isRecordingHotKey = false

    private var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    init(
        settingsStore: SettingsStore = SettingsStore(),
        frecencyStore: FrecencyStore = FrecencyStore(),
        indexCoordinator: AppIndexCoordinator = AppIndexCoordinator(),
        iconCache: IconCache = IconCache(),
        hotKeyManager: HotKeyManager = HotKeyManager(),
        launchAtLoginManager: any LaunchAtLoginControlling = LaunchAtLoginManager(),
        updateManager: UpdateManager = UpdateManager()
    ) {
        self.settingsStore = settingsStore
        self.frecencyStore = frecencyStore
        self.indexCoordinator = indexCoordinator
        self.iconCache = iconCache
        self.hotKeyManager = hotKeyManager
        self.launchAtLoginManager = launchAtLoginManager
        self.updateManager = updateManager
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !isRunningTests else { return }

        setupMainMenu()
        setupLauncher()
        setupWorkspaceObservers()
        setupIndexing()
        setupHotKey()
        updateManager.start()
        updateMenuBarVisibility()
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        closeMenuBarDropdown()
        updateManager.stop()
        hotKeyManager.unregister()
        indexCoordinator.stop()
        frecencyStore.flush()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        handleApplicationReopen()
        return true
    }

    func handleApplicationReopen() {
        if settingsStore.isMenuBarIconHidden {
            settingsStore.isMenuBarIconHidden = false
            updateMenuBarVisibility()
        }
        if !isRunningTests {
            updateManager.checkIfInvokedIntervalElapsed()
            showMenuBarDropdown()
        }
    }

    func popoverDidClose(_ notification: Notification) {
        menuBarPopover = nil
        if isRecordingHotKey {
            isRecordingHotKey = false
            _ = hotKeyManager.register(settingsStore.hotKey)
        }
    }

    func makeMainMenu() -> NSMenu {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "Quit Mac Launcher",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: ""
        )
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        return mainMenu
    }

    private func setupMainMenu() {
        NSApp.mainMenu = makeMainMenu()
    }

    private func setupLauncher() {
        let viewModel = LauncherViewModel(
            frecencyStore: frecencyStore,
            onRefreshCatalog: { [weak self] in
                self?.indexCoordinator.refreshIfNeeded()
            },
            onLaunchApp: { url in
                let config = NSWorkspace.OpenConfiguration()
                NSWorkspace.shared.openApplication(at: url, configuration: config)
            },
            onRevealInFinder: { url in
                NSWorkspace.shared.activateFileViewerSelecting([url])
            },
            onCopyResult: { value in
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(value, forType: .string)
            },
            canTrashApp: { app in
                AppTrashManager.canTrashApp(at: app.url, bundleIdentifier: app.bundleIdentifier)
            },
            onTrashApp: { [weak self] app in
                do {
                    try AppTrashManager.trashApp(at: app.url, bundleIdentifier: app.bundleIdentifier)
                    self?.indexCoordinator.forceReindex()
                    return true
                } catch {
                    NSSound.beep()
                    return false
                }
            },
            canQuitApp: { app in
                AppQuitManager.canQuitAppCached(app)
            },
            onQuitApp: { app in
                let didQuit = AppQuitManager.quitApp(app)
                if didQuit {
                    AppQuitManager.invalidateRunningAppIndex()
                }
                return didQuit
            }
        )

        let panel = LauncherPanel(viewModel: viewModel, iconCache: iconCache)
        panel.onDismissed = { [weak viewModel] in
            viewModel?.clearAfterDismiss()
        }
        panel.onRevealInFinder = { [weak viewModel] in
            viewModel?.revealSelectedInFinder()
        }
        panel.onTrashApp = { [weak viewModel] in
            viewModel?.trashSelectedApp() ?? false
        }
        panel.onQuitSelectedApp = { [weak viewModel] in
            viewModel?.quitSelectedApp() ?? false
        }
        viewModel.onDismiss = { [weak panel] in
            panel?.hidePanel()
        }
        viewModel.onPreferredHeightChanged = { [weak panel] newHeight in
            panel?.updateHeight(newHeight)
        }

        self.launcherViewModel = viewModel
        self.launcherPanel = panel
    }

    private func setupWorkspaceObservers() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceCenter.addObserver(
            self,
            selector: #selector(handleWorkspaceApplicationsChanged(_:)),
            name: NSWorkspace.didLaunchApplicationNotification,
            object: nil
        )
        workspaceCenter.addObserver(
            self,
            selector: #selector(handleWorkspaceApplicationsChanged(_:)),
            name: NSWorkspace.didTerminateApplicationNotification,
            object: nil
        )
    }

    @objc private func handleWorkspaceApplicationsChanged(_ notification: Notification) {
        AppQuitManager.invalidateRunningAppIndex()
        guard launcherPanel?.isVisible == true else { return }
        launcherViewModel?.refreshRunningState()
    }

    private func setupIndexing() {
        AppTrashManager.prewarmCache()
        indexCoordinator.onCatalogUpdated = { [weak self] apps in
            guard let self else { return }
            self.launcherViewModel?.updateCatalog(apps)
            let priorityKeys = self.frecencyStore.topAppKeys(limit: 40)
            self.iconCache.prewarm(apps: apps, priorityAppKeys: priorityKeys, limit: 40)
            AppTrashManager.prewarmCache()
        }
        indexCoordinator.start()
    }

    private func setupHotKey() {
        hotKeyManager.onHotKeyPressed = { [weak self] in
            self?.toggleLauncher()
        }
        _ = hotKeyManager.register(settingsStore.hotKey)
    }

    private func toggleLauncher() {
        guard let panel = launcherPanel else { return }
        if panel.isVisible {
            panel.hidePanel()
        } else {
            showLauncher()
        }
    }

    private func showLauncher() {
        guard let panel = launcherPanel, let viewModel = launcherViewModel else { return }
        closeMenuBarDropdown()
        AppQuitManager.invalidateRunningAppIndex()
        viewModel.prepareForShow()
        panel.updateHeight(viewModel.preferredPanelHeight)
        panel.showCenteredOnActiveScreen()
    }

    private func updateMenuBarVisibility() {
        if settingsStore.isMenuBarIconHidden {
            closeMenuBarDropdown()
            if let item = statusItem {
                NSStatusBar.system.removeStatusItem(item)
                statusItem = nil
            }
            return
        }

        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Mac Launcher")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "Mac Launcher"
            button.target = self
            button.action = #selector(toggleMenuBarDropdown(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
    }

    @objc private func toggleMenuBarDropdown(_ sender: Any?) {
        if menuBarPopover?.isShown == true {
            closeMenuBarDropdown()
        } else {
            showMenuBarDropdown()
        }
    }

    private func showMenuBarDropdown() {
        guard let button = statusItem?.button else { return }
        updateManager.checkIfInvokedIntervalElapsed()
        if menuBarPopover?.isShown == true {
            NSApp.activate(ignoringOtherApps: true)
            menuBarPopover?.contentViewController?.view.window?.makeKey()
            return
        }

        let view = SettingsView(
            settingsStore: settingsStore,
            indexCoordinator: indexCoordinator,
            updateManager: updateManager,
            launchAtLoginManager: launchAtLoginManager,
            onOpenLauncher: { [weak self] in
                self?.showLauncher()
            },
            onHotKeyChanged: { [weak self] combo in
                guard let self else { return nil }
                switch self.hotKeyManager.register(combo) {
                case .success:
                    self.settingsStore.hotKey = combo
                    return nil
                case .failure(let error):
                    return error.localizedDescription
                }
            },
            onHotKeyRecordingChanged: { [weak self] isRecording in
                guard let self else { return }
                self.isRecordingHotKey = isRecording
                if isRecording {
                    self.hotKeyManager.pause()
                } else {
                    _ = self.hotKeyManager.register(self.settingsStore.hotKey)
                }
            },
            onMenuBarVisibilityChanged: { [weak self] _ in
                self?.updateMenuBarVisibility()
            },
            onResetUsageHistory: { [weak self] in
                self?.frecencyStore.reset()
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )

        let controller = NSHostingController(rootView: view)
        controller.sizingOptions = .preferredContentSize

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentViewController = controller

        menuBarPopover = popover
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func closeMenuBarDropdown() {
        menuBarPopover?.performClose(nil)
    }
}
