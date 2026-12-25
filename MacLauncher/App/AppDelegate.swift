import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settingsStore: SettingsStore
    private let frecencyStore: FrecencyStore
    private let indexCoordinator: AppIndexCoordinator
    private let iconCache: IconCache
    private let hotKeyManager: HotKeyManager
    private let launchAtLoginManager: any LaunchAtLoginControlling

    private var launcherViewModel: LauncherViewModel?
    private var launcherPanel: LauncherPanel?
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?

    private var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    init(
        settingsStore: SettingsStore = SettingsStore(),
        frecencyStore: FrecencyStore = FrecencyStore(),
        indexCoordinator: AppIndexCoordinator = AppIndexCoordinator(),
        iconCache: IconCache = IconCache(),
        hotKeyManager: HotKeyManager = HotKeyManager(),
        launchAtLoginManager: any LaunchAtLoginControlling = LaunchAtLoginManager()
    ) {
        self.settingsStore = settingsStore
        self.frecencyStore = frecencyStore
        self.indexCoordinator = indexCoordinator
        self.iconCache = iconCache
        self.hotKeyManager = hotKeyManager
        self.launchAtLoginManager = launchAtLoginManager
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !isRunningTests else { return }

        setupLauncher()
        setupIndexing()
        setupHotKey()
        updateMenuBarVisibility()
    }

    func applicationWillTerminate(_ notification: Notification) {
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
            showSettingsWindow()
        }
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
            }
        )

        let panel = LauncherPanel(viewModel: viewModel, iconCache: iconCache)
        panel.onRevealInFinder = { [weak viewModel] in
            viewModel?.revealSelectedInFinder()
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

    private func setupIndexing() {
        indexCoordinator.onCatalogUpdated = { [weak self] apps in
            guard let self else { return }
            self.launcherViewModel?.updateCatalog(apps)
            self.iconCache.prewarm(apps: apps)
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
        guard let panel = launcherPanel, let viewModel = launcherViewModel else { return }
        if panel.isVisible {
            panel.hidePanel()
        } else {
            viewModel.prepareForShow()
            panel.updateHeight(viewModel.preferredPanelHeight)
            panel.showCenteredOnActiveScreen()
        }
    }

    private func updateMenuBarVisibility() {
        if settingsStore.isMenuBarIconHidden {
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
        }

        let menu = NSMenu()
        let openItem = NSMenuItem(title: "Open Mac Launcher", action: #selector(menuOpenLauncher), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings...", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Mac Launcher", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        statusItem = item
    }

    private func showSettingsWindow() {
        if let existing = settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let view = SettingsView(
            settingsStore: settingsStore,
            indexCoordinator: indexCoordinator,
            launchAtLoginManager: launchAtLoginManager,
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
            }
        )

        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        window.title = "Mac Launcher Settings"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        settingsWindow = window
    }

    @objc private func menuOpenLauncher() {
        toggleLauncher()
    }

    @objc private func menuOpenSettings() {
        showSettingsWindow()
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }
}
