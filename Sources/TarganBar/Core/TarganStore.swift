//
//  TarganStore.swift
//  TarganBar
//
//  Lightweight configuration & state store backed by UserDefaults.
//

import AppKit
import Combine
import Foundation
import ServiceManagement

/// Renders a file/app icon into a compact single-representation 2x NSImage so
/// multi-megabyte 512px/1024px ICNS representations are never retained in caches.
func targanRasterizedIcon(forFile path: String, pointSize: CGFloat) -> NSImage {
    autoreleasepool {
        let raw = NSWorkspace.shared.icon(forFile: path)
        let px = max(16, Int((pointSize * 2.0).rounded()))
        let targetSize = NSSize(width: pointSize, height: pointSize)

        guard let ctx = CGContext(
            data: nil,
            width: px,
            height: px,
            bitsPerComponent: 8,
            bytesPerRow: px * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            raw.size = targetSize
            return raw
        }

        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        raw.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()

        if let cg = ctx.makeImage() {
            return NSImage(cgImage: cg, size: targetSize)
        }
        raw.size = targetSize
        return raw
    }
}

// MARK: - Active Tabs & Display Modes

enum TarganExternalIdleStyle: String, Codable, CaseIterable, Identifiable {
    case floatingPill
    case slimNotch
    case standardNotch
    case completelyHidden

    var id: String { rawValue }

    var label: String {
        switch self {
        case .floatingPill: return "悬浮胶囊岛（不贴顶）"
        case .slimNotch: return "贴顶超薄额头"
        case .standardNotch: return "贴顶仿真刘海"
        case .completelyHidden: return "贴顶 0 像素隐形"
        }
    }
}

enum TarganDisplayMode: String, Codable, CaseIterable, Identifiable {
    case followMouse
    case primaryOnly
    case builtInNotchOnly

    var id: String { rawValue }

    var label: String {
        switch self {
        case .followMouse: return "自动跟随鼠标所在屏幕"
        case .primaryOnly: return "仅主显示器"
        case .builtInNotchOnly: return "仅内置刘海屏"
        }
    }
}

enum TarganTab: String, CaseIterable, Identifiable, Codable {
    case home
    case airdrop
    case clipboard
    case stats
    case devices
    case terminal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "主岛"
        case .airdrop: return "隔空传送"
        case .clipboard: return "粘贴板"
        case .stats: return "监控"
        case .devices: return "设备"
        case .terminal: return "终端"
        }
    }

    var icon: String {
        switch self {
        case .home: return "sparkles"
        case .airdrop: return "paperplane.fill"
        case .clipboard: return "doc.on.clipboard"
        case .stats: return "cpu"
        case .devices: return "headphones"
        case .terminal: return "apple.terminal"
        }
    }
}

// MARK: - Mouse Engine Configuration Models

enum TarganGlidePreset: String, Codable, CaseIterable, Identifiable {
    case gentle
    case smooth
    case swift

    var id: String { rawValue }

    var label: String {
        switch self {
        case .gentle: return "轻柔"
        case .smooth: return "顺滑"
        case .swift: return "疾速"
        }
    }

    var params: (step: Double, speed: Double, duration: Double) {
        switch self {
        case .gentle: return (26.0, 2.1, 3.4)
        case .smooth: return (33.6, 2.7, 4.35)
        case .swift: return (44.0, 3.6, 4.6)
        }
    }
}

enum TarganMouseAction: String, Codable, CaseIterable, Identifiable, Hashable {
    case copy
    case paste
    case cut
    case undo
    case navigateBack
    case navigateForward
    case closeWindow
    case missionControl
    case spaceLeft
    case spaceRight

    static var quickCases: [TarganMouseAction] { allCases }

    var id: String { rawValue }

    var label: String {
        switch self {
        case .copy: return "复制 (⌘C)"
        case .paste: return "粘贴 (⌘V)"
        case .cut: return "剪切 (⌘X)"
        case .undo: return "撤销 (⌘Z)"
        case .navigateBack: return "后退 (⌘[)"
        case .navigateForward: return "前进 (⌘])"
        case .closeWindow: return "关闭标签/窗口 (⌘W)"
        case .missionControl: return "调度中心 (Mission Control)"
        case .spaceLeft: return "左切桌面空间 (⌃←)"
        case .spaceRight: return "右切桌面空间 (⌃→)"
        }
    }

    struct KeyEventSpec {
        let keyCode: CGKeyCode
        let flags: CGEventFlags
    }

    var keySpec: KeyEventSpec {
        switch self {
        case .copy: return KeyEventSpec(keyCode: 8, flags: .maskCommand)
        case .paste: return KeyEventSpec(keyCode: 9, flags: .maskCommand)
        case .cut: return KeyEventSpec(keyCode: 7, flags: .maskCommand)
        case .undo: return KeyEventSpec(keyCode: 6, flags: .maskCommand)
        case .navigateBack: return KeyEventSpec(keyCode: 33, flags: .maskCommand)
        case .navigateForward: return KeyEventSpec(keyCode: 30, flags: .maskCommand)
        case .closeWindow: return KeyEventSpec(keyCode: 13, flags: .maskCommand)
        case .missionControl: return KeyEventSpec(keyCode: 160, flags: .maskSecondaryFn)
        case .spaceLeft: return KeyEventSpec(keyCode: 123, flags: .maskControl)
        case .spaceRight: return KeyEventSpec(keyCode: 124, flags: .maskControl)
        }
    }
}

struct TarganButtonRule: Codable, Identifiable, Equatable, Hashable {
    var id: UUID = UUID()
    var buttonNumber: Int
    var action: TarganMouseAction
    var isEnabled: Bool = true

    var buttonName: String { Self.label(for: buttonNumber) }

    static let supportedButtons: [Int] = [2, 3, 4, 5, 6, 7]

    static func label(for buttonNumber: Int) -> String {
        switch buttonNumber {
        case 2: return "鼠标中键 (键 3)"
        case 3: return "后退侧键 (键 4)"
        case 4: return "前进侧键 (键 5)"
        default: return "扩展侧键 (键 \(buttonNumber + 1))"
        }
    }
}

struct TarganMouseSettings: Codable, Equatable {
    var enabled: Bool = true
    var smoothScroll: Bool = true
    var reverseWheel: Bool = true
    var glidePreset: TarganGlidePreset = .smooth
    var enableSideButtons: Bool = true
    var buttonRules: [TarganButtonRule] = [
        TarganButtonRule(buttonNumber: 4, action: .copy, isEnabled: true),
        TarganButtonRule(buttonNumber: 3, action: .paste, isEnabled: true)
    ]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        smoothScroll = try c.decodeIfPresent(Bool.self, forKey: .smoothScroll) ?? true
        reverseWheel = try c.decodeIfPresent(Bool.self, forKey: .reverseWheel) ?? true
        glidePreset = try c.decodeIfPresent(TarganGlidePreset.self, forKey: .glidePreset) ?? .smooth
        enableSideButtons = try c.decodeIfPresent(Bool.self, forKey: .enableSideButtons) ?? true
        buttonRules = try c.decodeIfPresent([TarganButtonRule].self, forKey: .buttonRules) ?? [
            TarganButtonRule(buttonNumber: 4, action: .copy, isEnabled: true),
            TarganButtonRule(buttonNumber: 3, action: .paste, isEnabled: true)
        ]
    }

    mutating func setAction(_ action: TarganMouseAction?, forButton buttonNumber: Int) {
        if let action {
            if let idx = buttonRules.firstIndex(where: { $0.buttonNumber == buttonNumber }) {
                buttonRules[idx].action = action
                buttonRules[idx].isEnabled = true
            } else {
                buttonRules.append(TarganButtonRule(buttonNumber: buttonNumber, action: action, isEnabled: true))
            }
        } else {
            buttonRules.removeAll { $0.buttonNumber == buttonNumber }
        }
    }
}

// MARK: - Root Settings

struct TarganSettings: Codable, Equatable {
    // Notch & Appearance
    var showMenuBarIcon: Bool = true
    var externalIdleStyle: TarganExternalIdleStyle = .floatingPill
    var externalFloatingTopOffset: Double = 30.0
    var displayMode: TarganDisplayMode = .followMouse
    var hapticFeedback: Bool = true
    var openOnHover: Bool = true
    var hoverOpenDelay: Double = 0.04
    var hoverCloseDelay: Double = 0.26
    var openOnFileDrag: Bool = true
    var hideInFullscreen: Bool = false
    var autoAdaptWidth: Bool = true
    var openWidth: Double = 640

    // Feature Toggles
    var enableMedia: Bool = true
    var enableAirDropShelf: Bool = true
    var enableClipboard: Bool = true
    var clipboardMaxItems: Int = 50
    var clipboardPersistToDisk: Bool = false
    var enableStats: Bool = true
    var statsIntervalSeconds: Double = 2.0
    var statsStopWhenClosed: Bool = true
    var enableDevices: Bool = true
    var enableTerminal: Bool = true

    // Live Activities
    var liveActivityMedia: Bool = true
    var liveActivityPrivacy: Bool = true
    var liveActivityBluetoothHUD: Bool = true
    var liveActivityPowerHUD: Bool = true

    // Hotkeys
    var enableGlobalHotKeys: Bool = true

    // Integrated Mouse Smooth & Button Engine
    var mouse: TarganMouseSettings = TarganMouseSettings()

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        showMenuBarIcon = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? true
        externalIdleStyle = try c.decodeIfPresent(TarganExternalIdleStyle.self, forKey: .externalIdleStyle) ?? .floatingPill
        externalFloatingTopOffset = try c.decodeIfPresent(Double.self, forKey: .externalFloatingTopOffset) ?? 30.0
        displayMode = try c.decodeIfPresent(TarganDisplayMode.self, forKey: .displayMode) ?? .followMouse
        hapticFeedback = try c.decodeIfPresent(Bool.self, forKey: .hapticFeedback) ?? true
        openOnHover = try c.decodeIfPresent(Bool.self, forKey: .openOnHover) ?? true
        hoverOpenDelay = try c.decodeIfPresent(Double.self, forKey: .hoverOpenDelay) ?? 0.04
        hoverCloseDelay = try c.decodeIfPresent(Double.self, forKey: .hoverCloseDelay) ?? 0.26
        openOnFileDrag = try c.decodeIfPresent(Bool.self, forKey: .openOnFileDrag) ?? true
        hideInFullscreen = try c.decodeIfPresent(Bool.self, forKey: .hideInFullscreen) ?? false
        autoAdaptWidth = try c.decodeIfPresent(Bool.self, forKey: .autoAdaptWidth) ?? true
        openWidth = try c.decodeIfPresent(Double.self, forKey: .openWidth) ?? 640
        enableMedia = try c.decodeIfPresent(Bool.self, forKey: .enableMedia) ?? true
        enableAirDropShelf = try c.decodeIfPresent(Bool.self, forKey: .enableAirDropShelf) ?? true
        enableClipboard = try c.decodeIfPresent(Bool.self, forKey: .enableClipboard) ?? true
        clipboardMaxItems = try c.decodeIfPresent(Int.self, forKey: .clipboardMaxItems) ?? 50
        clipboardPersistToDisk = try c.decodeIfPresent(Bool.self, forKey: .clipboardPersistToDisk) ?? false
        enableStats = try c.decodeIfPresent(Bool.self, forKey: .enableStats) ?? true
        statsIntervalSeconds = try c.decodeIfPresent(Double.self, forKey: .statsIntervalSeconds) ?? 2.0
        statsStopWhenClosed = try c.decodeIfPresent(Bool.self, forKey: .statsStopWhenClosed) ?? true
        enableDevices = try c.decodeIfPresent(Bool.self, forKey: .enableDevices) ?? true
        enableTerminal = try c.decodeIfPresent(Bool.self, forKey: .enableTerminal) ?? true
        liveActivityMedia = try c.decodeIfPresent(Bool.self, forKey: .liveActivityMedia) ?? true
        liveActivityPrivacy = try c.decodeIfPresent(Bool.self, forKey: .liveActivityPrivacy) ?? true
        liveActivityBluetoothHUD = try c.decodeIfPresent(Bool.self, forKey: .liveActivityBluetoothHUD) ?? true
        liveActivityPowerHUD = try c.decodeIfPresent(Bool.self, forKey: .liveActivityPowerHUD) ?? true
        enableGlobalHotKeys = try c.decodeIfPresent(Bool.self, forKey: .enableGlobalHotKeys) ?? true
        mouse = try c.decodeIfPresent(TarganMouseSettings.self, forKey: .mouse) ?? TarganMouseSettings()
    }
}

// MARK: - Main Store

@MainActor
final class TarganStore: ObservableObject {
    static let shared = TarganStore()

    @Published var settings: TarganSettings {
        didSet {
            if settings != oldValue {
                scheduleSave()
            }
        }
    }

    @Published var isOpen: Bool = false
    @Published var selectedTab: TarganTab = .home
    @Published var isFileDragHovering: Bool = false
    @Published var launchAtLogin: Bool = false
    @Published var currentScreenHasNotch: Bool = false
    @Published var currentClosedSize: CGSize = CGSize(width: 192, height: 32)
    @Published var clipboardSearchFocusToken: Int = 0

    private let defaultsKey = "com.targanbar.settings.v2"
    private var saveWorkItem: DispatchWorkItem?

    private init() {
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode(TarganSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = TarganSettings()
        }
        self.launchAtLogin = (SMAppService.mainApp.status == .enabled)
    }

    var visibleTabs: [TarganTab] {
        var result: [TarganTab] = [.home]
        if settings.enableAirDropShelf { result.append(.airdrop) }
        if settings.enableClipboard { result.append(.clipboard) }
        if settings.enableStats { result.append(.stats) }
        if settings.enableDevices { result.append(.devices) }
        if settings.enableTerminal { result.append(.terminal) }
        return result
    }

    func ensureValidSelectedTab() {
        let tabs = visibleTabs
        if !tabs.contains(selectedTab), let first = tabs.first {
            selectedTab = first
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // Keep UI synchronized with actual SMAppService status
        }
        launchAtLogin = (SMAppService.mainApp.status == .enabled)
    }

    func saveImmediately() {
        saveWorkItem?.cancel()
        saveWorkItem = nil
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    private func scheduleSave() {
        saveWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.saveImmediately()
        }
        saveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }
}
