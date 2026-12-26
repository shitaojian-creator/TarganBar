//
//  TarganBarApp.swift
//  TarganBar
//
//  Pure AppKit lifecycle entry point with event-driven engines and concise state sync.
//

import AppKit
import Combine

@main
enum TarganBarMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = TarganBarAppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}

@MainActor
final class TarganBarAppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var cancellables: Set<AnyCancellable> = []
    private var smoothScrollMenuItem: NSMenuItem?
    private var reverseWheelMenuItem: NSMenuItem?
    private var sideButtonsMenuItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installMainMenu()

        let store = TarganStore.shared

        TarganPanelController.shared.setup(rootView: NotchShellView())

        GlobalHotKeyCenter.shared.install(
            onToggleNotch: { TarganPanelController.shared.toggle() },
            onOpenClipboard: { TarganPanelController.shared.toggle(tab: .clipboard) },
            onOpenTerminal: { TarganPanelController.shared.toggle(tab: .terminal) }
        )
        GlobalHotKeyCenter.shared.setEnabled(store.settings.enableGlobalHotKeys)

        ClipboardEngine.shared.start()
        DeviceAudioEngine.shared.start()
        MediaControlEngine.shared.start()
        LiveActivityEngine.shared.start()
        TarganMouseManager.shared.start()

        syncStatusBarItem(visible: store.settings.showMenuBarIcon)
        bindPowerObservers()
    }

    func applicationWillTerminate(_ notification: Notification) {
        TarganStore.shared.saveImmediately()
        TarganMouseManager.shared.stop()
        LiveActivityEngine.shared.stop()
        MediaControlEngine.shared.stop()
        DeviceAudioEngine.shared.stop()
        ClipboardEngine.shared.stop()
        SystemStatsEngine.shared.setMonitoringActive(false)
        TerminalSessionEngine.shared.terminateSession()
        AirDropShelfEngine.shared.stopLanServer()
        GlobalHotKeyCenter.shared.teardown()
        TarganPanelController.shared.teardown()
    }

    // MARK: - Main Menu

    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "TarganBar")
        appMenu.addItem(makeMenuItem(title: "TarganBar 设置...", action: #selector(openSettingsAction), keyEquivalent: ","))
        appMenu.addItem(.separator())
        appMenu.addItem(makeMenuItem(title: "退出 TarganBar", action: #selector(quitAction), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(NSMenuItem(title: "撤销", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(NSMenuItem(title: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }

    // MARK: - Power-Saving & Settings Synchronization

    private func bindPowerObservers() {
        let store = TarganStore.shared

        Publishers.CombineLatest(store.$isOpen, store.$selectedTab)
            .receive(on: RunLoop.main)
            .sink { [weak self] isOpen, tab in
                self?.syncSystemStatsMonitoring()
                MediaControlEngine.shared.syncTimerWithVisibility(isOpen: isOpen, isMediaTab: tab == .home)
                TerminalSessionEngine.shared.scheduleIdleReclaimIfClosed(isOpen: isOpen)
                if !isOpen {
                    ClipboardEngine.shared.clearDecodedThumbnailCache()
                }
            }
            .store(in: &cancellables)

        store.$settings
            .map(\.showMenuBarIcon)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.syncStatusBarItem(visible: $0) }
            .store(in: &cancellables)

        store.$settings
            .map(\.mouse.smoothScroll)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.smoothScrollMenuItem?.state = $0 ? .on : .off }
            .store(in: &cancellables)

        store.$settings
            .map(\.mouse.reverseWheel)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.reverseWheelMenuItem?.state = $0 ? .on : .off }
            .store(in: &cancellables)

        store.$settings
            .map(\.mouse.enableSideButtons)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.sideButtonsMenuItem?.state = $0 ? .on : .off }
            .store(in: &cancellables)

        store.$settings
            .map(\.enableGlobalHotKeys)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { GlobalHotKeyCenter.shared.setEnabled($0) }
            .store(in: &cancellables)

        store.$settings
            .map(\.statsIntervalSeconds)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { _ in SystemStatsEngine.shared.applyIntervalChange() }
            .store(in: &cancellables)

        store.$settings
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.syncSystemStatsMonitoring()
                ClipboardEngine.shared.syncSettings()
                store.ensureValidSelectedTab()
            }
            .store(in: &cancellables)
    }

    private func syncSystemStatsMonitoring() {
        let store = TarganStore.shared
        let shouldMonitor = store.settings.enableStats &&
            ((store.isOpen && store.selectedTab == .stats) || !store.settings.statsStopWhenClosed)
        SystemStatsEngine.shared.setMonitoringActive(shouldMonitor)
    }

    // MARK: - Menu Bar Item

    private func makeMenuItem(
        title: String,
        action: Selector,
        keyEquivalent: String = "",
        checked: Bool? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        if let checked {
            item.state = checked ? .on : .off
        }
        return item
    }

    private func syncStatusBarItem(visible: Bool) {
        if !visible {
            if let item = statusItem {
                NSStatusBar.system.removeStatusItem(item)
                statusItem = nil
            }
            return
        }

        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let btn = item.button {
            let img = NSImage(systemSymbolName: "menubar.rectangle", accessibilityDescription: "TarganBar")
            img?.isTemplate = true
            btn.image = img
        }

        let mouseCfg = TarganStore.shared.settings.mouse
        let menu = NSMenu()
        menu.addItem(makeMenuItem(title: "展开 / 收起灵动岛", action: #selector(toggleNotchAction)))
        menu.addItem(.separator())

        let smooth = makeMenuItem(title: "平滑滚动", action: #selector(toggleSmoothScrollAction), checked: mouseCfg.smoothScroll)
        smoothScrollMenuItem = smooth
        menu.addItem(smooth)

        let reverse = makeMenuItem(title: "还原 Windows 滚轮方向", action: #selector(toggleReverseWheelAction), checked: mouseCfg.reverseWheel)
        reverseWheelMenuItem = reverse
        menu.addItem(reverse)

        let side = makeMenuItem(title: "侧键快捷操作", action: #selector(toggleSideButtonsAction), checked: mouseCfg.enableSideButtons)
        sideButtonsMenuItem = side
        menu.addItem(side)

        menu.addItem(.separator())
        menu.addItem(makeMenuItem(title: "TarganBar 设置...", action: #selector(openSettingsAction), keyEquivalent: ","))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(title: "退出 TarganBar", action: #selector(quitAction), keyEquivalent: "q"))

        item.menu = menu
        statusItem = item
    }

    @objc private func toggleNotchAction() {
        TarganPanelController.shared.toggle()
    }

    @objc private func toggleSmoothScrollAction() {
        TarganStore.shared.settings.mouse.smoothScroll.toggle()
        if TarganStore.shared.settings.mouse.smoothScroll {
            TarganStore.shared.settings.mouse.enabled = true
        }
    }

    @objc private func toggleReverseWheelAction() {
        TarganStore.shared.settings.mouse.reverseWheel.toggle()
        if TarganStore.shared.settings.mouse.reverseWheel {
            TarganStore.shared.settings.mouse.enabled = true
        }
    }

    @objc private func toggleSideButtonsAction() {
        TarganStore.shared.settings.mouse.enableSideButtons.toggle()
        if TarganStore.shared.settings.mouse.enableSideButtons {
            TarganStore.shared.settings.mouse.enabled = true
        }
    }

    @objc private func openSettingsAction() {
        SettingsWindowController.shared.show()
    }

    @objc private func quitAction() {
        NSApp.terminate(nil)
    }
}
