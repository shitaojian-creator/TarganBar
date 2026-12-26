//
//  TarganPanelController.swift
//  TarganBar
//
//  Borderless top-notch floating panel with multi-display mouse following,
//  zero-drop global hover detection, hitTest click pass-through, and file-drag expansion.
//

import AppKit
import Combine
import CoreGraphics
import Darwin
import NotchKit
import SwiftUI

final class TarganPanel: NSPanel {
    var allowsKeyFocus: Bool = false

    override var canBecomeKey: Bool { allowsKeyFocus }
    override var canBecomeMain: Bool { false }
}

final class NotchHostingView<Content: View>: NSHostingView<Content> {
    var interactiveRectProvider: (() -> NSRect)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        if let rect = interactiveRectProvider?(), !rect.contains(point) {
            return nil
        }
        return super.hitTest(point)
    }
}

@MainActor
final class TarganPanelController: NSObject {
    static let shared = TarganPanelController()

    private var panel: TarganPanel?
    private var hostingView: NSView?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var hoverOpenWorkItem: DispatchWorkItem?
    private var hoverCloseWorkItem: DispatchWorkItem?
    private var collapseResizeWorkItem: DispatchWorkItem?
    private var previousFrontApp: NSRunningApplication?
    private var cancellables: Set<AnyCancellable> = []

    private var activeScreen: NSScreen?
    private var activeScreenID: String?
    private(set) var hasPhysicalNotch: Bool = false
    private(set) var closedSize: CGSize = CGSize(width: 192, height: 30)
    private(set) var panelSize: CGSize = CGSize(width: 740, height: 520)

    private override init() {
        super.init()
    }

    func setup<Content: View>(rootView: Content) {
        guard let initialScreen = resolveTargetScreen(forMouse: NSEvent.mouseLocation) else { return }
        updateMetrics(for: initialScreen)

        let frame = computeCompactClosedFrame(for: initialScreen)
        let created = TarganPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        created.isFloatingPanel = true
        created.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        created.collectionBehavior = [
            .canJoinAllSpaces,
            .stationary,
            .ignoresCycle,
            .fullScreenAuxiliary
        ]
        created.isOpaque = false
        created.backgroundColor = .clear
        created.hasShadow = false
        created.isMovable = false
        created.hidesOnDeactivate = false
        created.ignoresMouseEvents = false
        created.acceptsMouseMovedEvents = true
        created.titleVisibility = .hidden
        created.titlebarAppearsTransparent = true

        let hosting = NotchHostingView(rootView: rootView)
        hosting.frame = NSRect(origin: .zero, size: frame.size)
        hosting.autoresizingMask = [.width, .height]
        hosting.interactiveRectProvider = { [weak self, weak hosting] in
            guard let self, let hosting else { return .zero }
            return self.currentInteractiveLocalRect(in: hosting.bounds)
        }
        created.contentView = hosting

        panel = created
        hostingView = hosting
        activeScreen = initialScreen
        activeScreenID = initialScreen.notch_stableID
        created.orderFrontRegardless()

        installEventMonitors()
        observeState()
        syncMousePassThrough()

        // Re-adapt after Space/display registration stabilizes on launch (fixes 16-inch cold-start mismatch)
        DispatchQueue.main.async { [weak self] in
            self?.recomputeScreenMetrics()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.recomputeScreenMetrics()
        }
    }

    func teardown() {
        hoverOpenWorkItem?.cancel()
        hoverCloseWorkItem?.cancel()
        collapseResizeWorkItem?.cancel()
        if let m = globalMouseMonitor { NSEvent.removeMonitor(m); globalMouseMonitor = nil }
        if let m = localMouseMonitor { NSEvent.removeMonitor(m); localMouseMonitor = nil }
        panel?.close()
        panel = nil
        hostingView = nil
    }

    // MARK: - Open / Close Lifecycle

    func open(tab: TarganTab? = nil, focusKeyboard: Bool = false) {
        hoverOpenWorkItem?.cancel()
        hoverOpenWorkItem = nil
        hoverCloseWorkItem?.cancel()
        hoverCloseWorkItem = nil
        collapseResizeWorkItem?.cancel()
        collapseResizeWorkItem = nil

        guard let mouseScreen = resolveTargetScreen(forMouse: NSEvent.mouseLocation) else { return }
        if activeScreenID != mouseScreen.notch_stableID || activeScreen !== mouseScreen {
            attachPanel(to: mouseScreen)
        } else {
            updateMetrics(for: mouseScreen)
        }

        // Restore full expanded panel bounds before opening animation starts
        if let panel {
            let fullFrame = computePanelFrame(for: mouseScreen)
            if panel.frame != fullFrame {
                panel.setFrame(fullFrame, display: false)
            }
        }

        let store = TarganStore.shared
        let wasClosed = !store.isOpen
        if wasClosed {
            let front = NSWorkspace.shared.frontmostApplication
            if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                previousFrontApp = front
            }
        }

        if let tab {
            store.selectedTab = tab
        } else {
            store.ensureValidSelectedTab()
        }

        store.isOpen = true

        if wasClosed && store.settings.hapticFeedback {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        }

        let needsKey = focusKeyboard || store.selectedTab == .terminal || store.selectedTab == .clipboard
        updateKeyFocus(needsKey)
        if focusKeyboard && store.selectedTab == .clipboard {
            store.clipboardSearchFocusToken &+= 1
        }
        syncMousePassThrough()
    }

    func close(restorePreviousApp: Bool = true) {
        hoverOpenWorkItem?.cancel()
        hoverOpenWorkItem = nil
        hoverCloseWorkItem?.cancel()
        hoverCloseWorkItem = nil

        let store = TarganStore.shared
        guard store.isOpen else { return }

        store.isOpen = false
        store.isFileDragHovering = false
        updateKeyFocus(false)
        syncMousePassThrough()
        scheduleCompactPanelShrink()

        if restorePreviousApp,
           !SettingsWindowController.shared.isVisible,
           let prev = previousFrontApp,
           !prev.isTerminated {
            previousFrontApp = nil
            prev.activate()
        }
    }

    func toggle(tab: TarganTab? = nil) {
        let store = TarganStore.shared
        if store.isOpen && (tab == nil || store.selectedTab == tab) {
            close()
        } else {
            open(tab: tab, focusKeyboard: tab == .terminal || tab == .clipboard)
        }
    }

    func restorePreviousAppAndPaste() {
        let target = previousFrontApp
        close(restorePreviousApp: false)
        if let target, !target.isTerminated {
            target.activate()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            guard AXIsProcessTrusted(),
                  let source = CGEventSource(stateID: .hidSystemState) else { return }
            let down = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true) // V
            down?.flags = .maskCommand
            down?.post(tap: .cghidEventTap)
            let up = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false)
            up?.flags = .maskCommand
            up?.post(tap: .cghidEventTap)
        }
    }

    func updateKeyFocus(_ needsKey: Bool) {
        guard let panel else { return }
        panel.allowsKeyFocus = needsKey
        if needsKey {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        } else if panel.isKeyWindow {
            panel.resignKey()
        }
    }

    // MARK: - Stealth Pass-Through & Live Wing Awareness

    func hasActiveClosedWing() -> Bool {
        let s = TarganStore.shared.settings
        let live = LiveActivityEngine.shared
        let media = MediaControlEngine.shared
        if s.liveActivityBluetoothHUD && live.bluetoothHUD != nil { return true }
        if s.liveActivityPowerHUD && live.powerHUD != nil { return true }
        if s.liveActivityPrivacy && (live.isCameraActive || live.isMicrophoneActive) { return true }
        if s.liveActivityMedia && media.isPlaying { return true }
        return false
    }

    func syncMousePassThrough() {
        guard let panel else { return }
        // Always pass through all mouse events when collapsed so lower windows (e.g. Settings) are never blocked
        let shouldIgnore = !TarganStore.shared.isOpen
        if panel.ignoresMouseEvents != shouldIgnore {
            panel.ignoresMouseEvents = shouldIgnore
        }
    }

    // MARK: - Multi-Screen Resolution & Geometry

    func resolveTargetScreen(forMouse loc: NSPoint) -> NSScreen? {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return NSScreen.main }

        switch TarganStore.shared.settings.displayMode {
        case .followMouse:
            if let hit = screens.first(where: { $0.frame.contains(loc) }) {
                return hit
            }
            return NSScreen.main ?? screens[0]
        case .builtInNotchOnly:
            return screens.first(where: { $0.notch_hasPhysicalNotch }) ?? NSScreen.main ?? screens[0]
        case .primaryOnly:
            return screens[0]
        }
    }

    func attachPanel(to screen: NSScreen) {
        activeScreen = screen
        activeScreenID = screen.notch_stableID
        updateMetrics(for: screen)
        let frame = TarganStore.shared.isOpen ? computePanelFrame(for: screen) : computeCompactClosedFrame(for: screen)
        panel?.setFrame(frame, display: true)
        syncMousePassThrough()
    }

    func recomputeScreenMetrics() {
        let screens = NSScreen.screens
        let matched = activeScreenID.flatMap { id in screens.first(where: { $0.notch_stableID == id }) }
        guard let screen = matched ?? resolveTargetScreen(forMouse: NSEvent.mouseLocation) else { return }
        attachPanel(to: screen)
    }

    nonisolated static func computeScreenMetrics(
        screenFrame: CGRect,
        safeAreaTop: CGFloat,
        auxLeftWidth: CGFloat,
        auxRightWidth: CGFloat,
        statusBarHeight: CGFloat
    ) -> (hasNotch: Bool, closedSize: CGSize) {
        let hasNotch = safeAreaTop > 0 || auxLeftWidth > 0 || auxRightWidth > 0
        if hasNotch {
            let notchW: CGFloat
            if auxLeftWidth > 0 && auxRightWidth > 0 {
                let raw = screenFrame.width - auxLeftWidth - auxRightWidth
                if (120...340).contains(raw) {
                    notchW = min(340, max(164, raw + 4))
                } else {
                    notchW = 196
                }
            } else {
                notchW = 196
            }
            let notchH = min(56, max(28, safeAreaTop > 0 ? safeAreaTop : max(32, statusBarHeight)))
            return (true, CGSize(width: notchW, height: notchH))
        }
        return (false, CGSize(width: 192, height: 30))
    }

    func currentTopOffset(for screen: NSScreen? = nil) -> CGFloat {
        let targetHasNotch = screen?.notch_hasPhysicalNotch ?? hasPhysicalNotch
        let s = TarganStore.shared.settings
        guard !targetHasNotch, s.externalIdleStyle == .floatingPill else { return 0 }
        return CGFloat(max(4, min(48, s.externalFloatingTopOffset)))
    }

    private func updateMetrics(for screen: NSScreen) {
        let metrics = Self.computeScreenMetrics(
            screenFrame: screen.frame,
            safeAreaTop: screen.safeAreaInsets.top,
            auxLeftWidth: screen.auxiliaryTopLeftArea?.width ?? 0,
            auxRightWidth: screen.auxiliaryTopRightArea?.width ?? 0,
            statusBarHeight: screen.notch_statusBarHeight
        )
        hasPhysicalNotch = metrics.hasNotch
        closedSize = metrics.closedSize

        let width = resolvedExpandedWidth(for: screen)
        let maxPanelW = min(max(width + 120, 780), max(320, screen.frame.width - 20))
        let topOffset = currentTopOffset(for: screen)
        panelSize = CGSize(width: maxPanelW, height: max(520, 430 + topOffset))

        let store = TarganStore.shared
        if store.currentScreenHasNotch != hasPhysicalNotch {
            store.currentScreenHasNotch = hasPhysicalNotch
        }
        if store.currentClosedSize != closedSize {
            store.currentClosedSize = closedSize
        }
    }

    func resolvedExpandedWidth(for screen: NSScreen) -> CGFloat {
        let s = TarganStore.shared.settings
        if s.autoAdaptWidth {
            let w = screen.frame.width
            if w <= 1520 { return 600 }
            if w <= 1800 { return 640 }
            return 680
        }
        return max(560, min(CGFloat(s.openWidth), 860))
    }

    func currentDisplayAdaptationSummary() -> String {
        let screen = activeScreen ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return "已自动适配（640 pt）" }
        let width = Int(resolvedExpandedWidth(for: screen))
        let screenW = Int(screen.frame.width)
        let screenH = Int(screen.frame.height)
        if screen.notch_hasPhysicalNotch {
            let nw = Int(closedSize.width)
            let nh = Int(closedSize.height)
            return "内置刘海屏（\(screenW)×\(screenH) · 刘海 \(nw)×\(nh) · 展开 \(width) pt）"
        }
        return "外接显示器（\(screenW)×\(screenH) · 展开 \(width) pt）"
    }

    func currentExpandedSize(for tab: TarganTab) -> CGSize {
        let screen = activeScreen ?? NSScreen.main ?? NSScreen.screens.first
        let width = screen.map { resolvedExpandedWidth(for: $0) } ?? 640
        let topReserve: CGFloat = hasPhysicalNotch ? closedSize.height : 0
        let baseHeight: CGFloat
        let finalWidth: CGFloat
        switch tab {
        case .home:
            finalWidth = width
            baseHeight = 218
        case .airdrop:
            finalWidth = width
            baseHeight = 238
        case .clipboard:
            finalWidth = width
            baseHeight = 282
        case .stats:
            finalWidth = width
            baseHeight = 276
        case .devices:
            finalWidth = width
            baseHeight = 248
        case .terminal:
            finalWidth = max(width, 660)
            baseHeight = 342
        }
        return CGSize(width: finalWidth, height: baseHeight + topReserve)
    }

    private func computePanelFrame(for screen: NSScreen) -> NSRect {
        let originX = (screen.frame.midX - panelSize.width / 2.0).rounded()
        let originY = (screen.frame.maxY - panelSize.height).rounded()
        return NSRect(x: originX, y: originY, width: panelSize.width, height: panelSize.height)
    }

    private func computeCompactClosedFrame(for screen: NSScreen) -> NSRect {
        let topOffset = currentTopOffset(for: screen)
        let compactW = min(max(380, closedSize.width + 180), max(320, screen.frame.width - 20))
        let compactH = topOffset + max(64, closedSize.height + 24)
        let originX = (screen.frame.midX - compactW / 2.0).rounded()
        let originY = (screen.frame.maxY - compactH).rounded()
        return NSRect(x: originX, y: originY, width: compactW, height: compactH)
    }

    private func scheduleCompactPanelShrink() {
        collapseResizeWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.collapseResizeWorkItem = nil
            guard let self, !TarganStore.shared.isOpen, let panel = self.panel,
                  let screen = self.activeScreen ?? self.resolveTargetScreen(forMouse: NSEvent.mouseLocation) else { return }
            let compact = self.computeCompactClosedFrame(for: screen)
            if panel.frame != compact {
                panel.setFrame(compact, display: false)
            }
            malloc_zone_pressure_relief(nil, 0)
        }
        collapseResizeWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    /// Interactive area in panel-local coordinates (origin bottom-left, top at bounds.height).
    private func currentInteractiveLocalRect(in bounds: NSRect) -> NSRect {
        let store = TarganStore.shared
        let topOffset = currentTopOffset()
        if store.isOpen {
            let sz = currentExpandedSize(for: store.selectedTab)
            let w = sz.width + 28
            let h = sz.height + 6
            return NSRect(
                x: (bounds.width - w) / 2,
                y: bounds.height - topOffset - h,
                width: w,
                height: h
            )
        } else {
            let w = max(220, closedSize.width + 40)
            let h: CGFloat = hasPhysicalNotch ? (closedSize.height + 6) : max(28, closedSize.height)
            return NSRect(
                x: (bounds.width - w) / 2,
                y: bounds.height - topOffset - h,
                width: w,
                height: h
            )
        }
    }

    // MARK: - Zero-Drop Event-Driven Hover & Drag Detection

    private func installEventMonitors() {
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged, .leftMouseDown]
        ) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handlePointerEvent(event)
            }
        }

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged, .leftMouseDown, .keyDown]
        ) { [weak self] event in
            // Only process events targeting the notch panel itself (never interfere with Settings window)
            if let win = event.window, win !== self?.panel {
                return event
            }
            if event.type == .keyDown && event.keyCode == 53 {
                if TarganStore.shared.isOpen {
                    self?.close()
                    return nil
                }
            }
            self?.handlePointerEvent(event)
            return event
        }
    }

    private func handlePointerEvent(_ event: NSEvent) {
        let store = TarganStore.shared
        let loc = NSEvent.mouseLocation

        if !store.isOpen {
            guard let targetScreen = resolveTargetScreen(forMouse: loc) else { return }
            let topOffset = currentTopOffset(for: targetScreen)
            if loc.y < targetScreen.frame.maxY - (topOffset + 68) {
                cancelPendingHover()
                return
            }

            if activeScreenID != targetScreen.notch_stableID || activeScreen !== targetScreen {
                attachPanel(to: targetScreen)
            }

            if store.settings.hideInFullscreen && isFrontAppFullscreen(on: targetScreen) {
                cancelPendingHover()
                return
            }

            let closedHitRect = currentClosedHitRect(on: targetScreen)
            if NotchGeometry.contains(closedHitRect, loc) {
                let isDragging = (event.type == .leftMouseDragged)
                if isDragging && store.settings.openOnFileDrag && hasDraggedFileInPasteboard() {
                    store.isFileDragHovering = true
                    open(tab: .airdrop, focusKeyboard: false)
                } else if event.type == .leftMouseDown {
                    open()
                } else if store.settings.openOnHover {
                    triggerHoverOpen()
                }
            } else {
                cancelPendingHover()
            }
        } else {
            guard let screen = activeScreen ?? resolveTargetScreen(forMouse: loc) else { return }
            let openHitRect = currentOpenHitRect(on: screen)

            if event.type == .leftMouseDown && !NotchGeometry.contains(openHitRect, loc) {
                close(restorePreviousApp: false)
                return
            }

            if NotchGeometry.contains(openHitRect, loc) {
                hoverCloseWorkItem?.cancel()
                hoverCloseWorkItem = nil
            } else if store.selectedTab != .terminal {
                scheduleHoverClose()
            }
        }
    }

    private func isFrontAppFullscreen(on screen: NSScreen) -> Bool {
        return screen.visibleFrame.maxY >= screen.frame.maxY - 1
    }

    private func currentClosedHitRect(on screen: NSScreen) -> NSRect {
        let topOffset = currentTopOffset(for: screen)
        if hasPhysicalNotch {
            let w = closedSize.width + 32
            let h = closedSize.height + 6
            return NSRect(
                x: screen.frame.midX - w / 2,
                y: screen.frame.maxY - h,
                width: w,
                height: h
            )
        } else if TarganStore.shared.settings.externalIdleStyle == .floatingPill {
            let w = max(200, closedSize.width + 36)
            let h: CGFloat = 40
            return NSRect(
                x: screen.frame.midX - w / 2,
                y: screen.frame.maxY - topOffset - h + 5,
                width: w,
                height: h
            )
        } else {
            let w = max(220, closedSize.width + 28)
            let h: CGFloat = 28
            return NSRect(
                x: screen.frame.midX - w / 2,
                y: screen.frame.maxY - h,
                width: w,
                height: h
            )
        }
    }

    private func currentOpenHitRect(on screen: NSScreen) -> NSRect {
        let size = currentExpandedSize(for: TarganStore.shared.selectedTab)
        let topOffset = currentTopOffset(for: screen)
        let pad: CGFloat = 16
        return NSRect(
            x: screen.frame.midX - size.width / 2 - pad,
            y: screen.frame.maxY - topOffset - size.height - pad,
            width: size.width + pad * 2,
            height: size.height + pad + (topOffset > 0 ? 10 : 0)
        )
    }

    private func triggerHoverOpen() {
        let store = TarganStore.shared
        guard !store.isOpen else { return }

        let delay = store.settings.hoverOpenDelay
        if delay <= 0.01 {
            open()
            return
        }

        guard hoverOpenWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.hoverOpenWorkItem = nil
            guard let self else { return }
            let loc = NSEvent.mouseLocation
            guard let screen = self.resolveTargetScreen(forMouse: loc) else { return }
            if NotchGeometry.contains(self.currentClosedHitRect(on: screen), loc) {
                self.open()
            }
        }
        hoverOpenWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func cancelPendingHover() {
        hoverOpenWorkItem?.cancel()
        hoverOpenWorkItem = nil
    }

    private func scheduleHoverClose() {
        guard hoverCloseWorkItem == nil else { return }
        let delay = max(0.12, TarganStore.shared.settings.hoverCloseDelay)
        let work = DispatchWorkItem { [weak self] in
            self?.hoverCloseWorkItem = nil
            guard let self else { return }
            let loc = NSEvent.mouseLocation
            guard let screen = self.activeScreen ?? self.resolveTargetScreen(forMouse: loc) else { return }
            if !NotchGeometry.contains(self.currentOpenHitRect(on: screen), loc) {
                self.close(restorePreviousApp: false)
            }
        }
        hoverCloseWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func hasDraggedFileInPasteboard() -> Bool {
        let dragPB = NSPasteboard(name: .drag)
        return dragPB.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }

    private func observeState() {
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.recomputeScreenMetrics()
            }
            .store(in: &cancellables)

        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.recomputeScreenMetrics()
            }
            .store(in: &cancellables)

        TarganStore.shared.$settings
            .map(\.openWidth)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.recomputeScreenMetrics()
            }
            .store(in: &cancellables)

        TarganStore.shared.$settings
            .map(\.autoAdaptWidth)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.recomputeScreenMetrics()
            }
            .store(in: &cancellables)

        TarganStore.shared.$settings
            .map(\.externalIdleStyle)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.recomputeScreenMetrics()
            }
            .store(in: &cancellables)

        TarganStore.shared.$settings
            .map(\.externalFloatingTopOffset)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.recomputeScreenMetrics()
            }
            .store(in: &cancellables)

        TarganStore.shared.$settings
            .map(\.displayMode)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, let s = self.resolveTargetScreen(forMouse: NSEvent.mouseLocation) else { return }
                self.attachPanel(to: s)
            }
            .store(in: &cancellables)

        TarganStore.shared.$isOpen
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.syncMousePassThrough()
            }
            .store(in: &cancellables)

        TarganStore.shared.$selectedTab
            .receive(on: RunLoop.main)
            .sink { [weak self] tab in
                guard let self, TarganStore.shared.isOpen else { return }
                self.updateKeyFocus(tab == .clipboard || tab == .terminal)
            }
            .store(in: &cancellables)
    }
}
