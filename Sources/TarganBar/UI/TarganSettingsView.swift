//
//  TarganSettingsView.swift
//  TarganBar
//
//  Clean, restrained macOS-native Settings window.
//

import AppKit
import Darwin
import SwiftUI

private enum TarganSettingsSection: String, CaseIterable, Identifiable {
    case general
    case island
    case mouse
    case advanced
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "通用"
        case .island: return "灵动岛"
        case .mouse: return "鼠标"
        case .advanced: return "高级"
        case .about: return "关于"
        }
    }

    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .island: return "sparkles"
        case .mouse: return "computermouse"
        case .advanced: return "slider.horizontal.3"
        case .about: return "info.circle"
        }
    }

    var tint: Color {
        switch self {
        case .general: return .blue
        case .island: return .purple
        case .mouse: return .indigo
        case .advanced: return .gray
        case .about: return .teal
        }
    }
}

// MARK: - Window Controller

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    var isVisible: Bool { window?.isVisible == true }

    private override init() {
        super.init()
    }

    func show() {
        TarganPanelController.shared.close(restorePreviousApp: false)
        NSApp.setActivationPolicy(.regular)

        if let window {
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            NSApp.activate(ignoringOtherApps: true)
            window.orderFrontRegardless()
            window.makeKeyAndOrderFront(nil)
            TarganMouseManager.shared.sync()
            return
        }

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 500),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "设置"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        win.minSize = NSSize(width: 640, height: 460)
        win.center()
        // ARC exclusively owns `self.window`; setting isReleasedWhenClosed = true causes an ObjC over-release crash on close.
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.contentView = NSHostingView(rootView: TarganSettingsView())

        self.window = win
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate(ignoringOtherApps: true)
        win.orderFrontRegardless()
        win.makeKeyAndOrderFront(nil)
        TarganMouseManager.shared.sync()
    }

    func windowWillClose(_ notification: Notification) {
        TarganStore.shared.saveImmediately()
        let closingWindow = notification.object as? NSWindow
        closingWindow?.delegate = nil
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let closingWindow, self.window === closingWindow {
                closingWindow.contentView = nil
                self.window = nil
            }
            if self.window?.isVisible != true {
                NSApp.setActivationPolicy(.accessory)
                malloc_zone_pressure_relief(nil, 0)
            }
        }
    }
}

// MARK: - Native Visual Effect

private struct VisualEffectSurface: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

// MARK: - Native Inset-Grouped Building Blocks

private struct SettingsGroupCard<Content: View>: View {
    let title: String?
    @ViewBuilder let content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }

            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
        }
    }
}

private struct SettingsInsetDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.075))
            .frame(height: 0.5)
            .padding(.vertical, 5)
    }
}

private struct SettingsToggleRow: View {
    let title: String
    var subtitle: String? = nil
    var icon: String? = nil
    var iconTint: Color = .accentColor
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 21, height: 21)
                    .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(iconTint.gradient))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 8)
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.vertical, 5.5)
    }
}

private struct SettingsKeycapView: View {
    let keys: [String]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                Text(key)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.primary.opacity(0.86))
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2.5)
                    .background(
                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                            .fill(Color.primary.opacity(0.07))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5)
                    )
            }
        }
    }
}

// MARK: - Root Settings View

struct TarganSettingsView: View {
    @State private var selection: TarganSettingsSection = .general
    @State private var hoveredSection: TarganSettingsSection? = nil

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 176)
                .frame(maxHeight: .infinity)
                .background(VisualEffectSurface(material: .sidebar, blendingMode: .behindWindow))

            Rectangle()
                .fill(Color.primary.opacity(0.09))
                .frame(width: 0.5)

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 18) {
                    Text(selection.title)
                        .font(.system(size: 18, weight: .bold))
                        .padding(.bottom, 2)

                    switch selection {
                    case .general:
                        GeneralSettingsPane()
                    case .island:
                        IslandSettingsPane()
                    case .mouse:
                        MouseSettingsPane()
                    case .advanced:
                        AdvancedSettingsPane()
                    case .about:
                        AboutTarganBarPane()
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 24)
                .padding(.bottom, 26)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(VisualEffectSurface(material: .underWindowBackground, blendingMode: .behindWindow))
        }
        .frame(minWidth: 640, minHeight: 460)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Spacer().frame(height: 36)

            ForEach(TarganSettingsSection.allCases) { section in
                let active = (selection == section)
                let hovered = (hoveredSection == section)
                Button {
                    selection = section
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: section.icon)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(section.tint.gradient)
                            )

                        Text(section.title)
                            .font(.system(size: 13, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? Color.primary : Color.primary.opacity(0.82))

                        Spacer()
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(
                                active
                                    ? Color.accentColor.opacity(0.18)
                                    : (hovered ? Color.primary.opacity(0.055) : Color.clear)
                            )
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { isHovering in
                    hoveredSection = isHovering ? section : (hoveredSection == section ? nil : hoveredSection)
                }
            }

            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 12)
    }
}

// MARK: - 1. General Pane

private struct GeneralSettingsPane: View {
    @ObservedObject private var store = TarganStore.shared

    var body: some View {
        SettingsGroupCard("常规") {
            SettingsToggleRow(
                title: "登录时打开",
                isOn: Binding(
                    get: { store.launchAtLogin },
                    set: { store.setLaunchAtLogin($0) }
                )
            )
            SettingsInsetDivider()
            SettingsToggleRow(title: "在菜单栏显示图标", isOn: $store.settings.showMenuBarIcon)
        }

        SettingsGroupCard("功能模块") {
            SettingsToggleRow(title: "媒体控制", icon: "music.note", iconTint: .pink, isOn: $store.settings.enableMedia)
            SettingsInsetDivider()
            SettingsToggleRow(title: "隔空传送", icon: "paperplane.fill", iconTint: .blue, isOn: $store.settings.enableAirDropShelf)
            SettingsInsetDivider()
            SettingsToggleRow(title: "粘贴板", icon: "doc.on.clipboard", iconTint: .orange, isOn: $store.settings.enableClipboard)
            SettingsInsetDivider()
            SettingsToggleRow(title: "系统监控", icon: "cpu", iconTint: .green, isOn: $store.settings.enableStats)
            SettingsInsetDivider()
            SettingsToggleRow(title: "音频与蓝牙", icon: "headphones", iconTint: .purple, isOn: $store.settings.enableDevices)
            SettingsInsetDivider()
            SettingsToggleRow(title: "终端", icon: "apple.terminal", iconTint: .gray, isOn: $store.settings.enableTerminal)
        }

        SettingsGroupCard("快捷键") {
            SettingsToggleRow(title: "启用全局快捷键", isOn: $store.settings.enableGlobalHotKeys)

            if store.settings.enableGlobalHotKeys {
                SettingsInsetDivider()
                HStack {
                    Text("展开 / 收起灵动岛").font(.system(size: 12.5)).foregroundStyle(.secondary)
                    Spacer()
                    SettingsKeycapView(keys: ["⌥", "Space"])
                }
                .padding(.vertical, 5)

                HStack {
                    Text("粘贴板").font(.system(size: 12.5)).foregroundStyle(.secondary)
                    Spacer()
                    SettingsKeycapView(keys: ["⇧", "⌘", "V"])
                }
                .padding(.vertical, 5)

                HStack {
                    Text("终端").font(.system(size: 12.5)).foregroundStyle(.secondary)
                    Spacer()
                    SettingsKeycapView(keys: ["⌃", "`"])
                }
                .padding(.vertical, 5)
            }
        }
    }
}

// MARK: - 2. Island Pane

private struct IslandSettingsPane: View {
    @ObservedObject private var store = TarganStore.shared
    @State private var adaptationSummary: String = TarganPanelController.shared.currentDisplayAdaptationSummary()

    var body: some View {
        SettingsGroupCard("屏幕与外观") {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("当前屏幕适配").font(.system(size: 13))
                    Text(adaptationSummary)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("重新适配") {
                    TarganPanelController.shared.recomputeScreenMetrics()
                    adaptationSummary = TarganPanelController.shared.currentDisplayAdaptationSummary()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.vertical, 6)

            SettingsInsetDivider()

            HStack {
                Text("多屏显示").font(.system(size: 13))
                Spacer()
                Picker("", selection: $store.settings.displayMode) {
                    ForEach(TarganDisplayMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 214)
            }
            .padding(.vertical, 6)

            SettingsInsetDivider()

            HStack {
                Text("外接/无刘海屏形态").font(.system(size: 13))
                Spacer()
                Picker("", selection: $store.settings.externalIdleStyle) {
                    ForEach(TarganExternalIdleStyle.allCases) { style in
                        Text(style.label).tag(style)
                    }
                }
                .labelsHidden()
                .frame(width: 214)
            }
            .padding(.vertical, 6)

            if store.settings.externalIdleStyle == .floatingPill {
                SettingsInsetDivider()
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("悬浮距顶部").font(.system(size: 13))
                            Text("约 30 pt 时位于菜单栏正下方悬浮，不贴屏顶")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(Int(store.settings.externalFloatingTopOffset)) pt")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $store.settings.externalFloatingTopOffset, in: 6...48, step: 2)
                }
                .padding(.vertical, 6)
            }
        }

        SettingsGroupCard("展开与交互") {
            SettingsToggleRow(title: "悬停打开灵动岛", isOn: $store.settings.openOnHover)

            if store.settings.openOnHover {
                SettingsInsetDivider()
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("悬停延迟").font(.system(size: 13))
                        Spacer()
                        Text(String(format: "%.2f 秒", store.settings.hoverOpenDelay))
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $store.settings.hoverOpenDelay, in: 0.00...0.30, step: 0.02)
                }
                .padding(.vertical, 6)
            }

            SettingsInsetDivider()
            SettingsToggleRow(title: "拖入文件自动打开隔空传送", isOn: $store.settings.openOnFileDrag)
            SettingsInsetDivider()
            SettingsToggleRow(title: "展开时触控板轻震", isOn: $store.settings.hapticFeedback)
            SettingsInsetDivider()
            SettingsToggleRow(title: "全屏应用时屏蔽悬停", isOn: $store.settings.hideInFullscreen)
        }

        SettingsGroupCard("收起态实时活动") {
            SettingsToggleRow(title: "媒体播放", isOn: $store.settings.liveActivityMedia)
            SettingsInsetDivider()
            SettingsToggleRow(title: "相机与麦克风提示", isOn: $store.settings.liveActivityPrivacy)
            SettingsInsetDivider()
            SettingsToggleRow(title: "蓝牙接入提示", isOn: $store.settings.liveActivityBluetoothHUD)
            SettingsInsetDivider()
            SettingsToggleRow(title: "电源插拔提示", isOn: $store.settings.liveActivityPowerHUD)
        }
        .onAppear {
            adaptationSummary = TarganPanelController.shared.currentDisplayAdaptationSummary()
        }
    }
}

// MARK: - 2. Mouse Pane

private struct MouseSettingsPane: View {
    @ObservedObject private var store = TarganStore.shared
    @ObservedObject private var manager = TarganMouseManager.shared

    @State private var newButtonNumber: Int = 5
    @State private var newButtonAction: TarganMouseAction = .navigateBack

    var body: some View {
        let anyActive = store.settings.mouse.enabled &&
            (store.settings.mouse.smoothScroll || store.settings.mouse.reverseWheel || store.settings.mouse.enableSideButtons)

        if anyActive && (!manager.isAuthorized || !manager.isRunning) {
            SettingsGroupCard("需要辅助功能权限") {
                VStack(alignment: .leading, spacing: 8) {
                    Label(manager.statusDetail, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.orange)
                    Text("请在「系统设置 -> 隐私与安全性 -> 辅助功能」中勾选 TarganBar。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Button("授权") { manager.requestAccessibility() }
                            .buttonStyle(.borderedProminent)
                        Button("打开系统设置") { manager.openAccessibilitySettings() }
                            .buttonStyle(.bordered)
                        Button("访达中显示") {
                            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                        }
                        .buttonStyle(.bordered)
                        Button("刷新") { manager.forceRecheck() }
                            .buttonStyle(.bordered)
                    }
                    .controlSize(.small)
                }
                .padding(.vertical, 6)
            }
        }

        SettingsGroupCard("滚动") {
            SettingsToggleRow(
                title: "还原 Windows 滚轮方向",
                subtitle: "仅作用于外接鼠标，不影响触控板",
                isOn: reverseWheelBinding
            )

            SettingsInsetDivider()
            SettingsToggleRow(title: "平滑滚动", isOn: smoothScrollBinding)

            if store.settings.mouse.smoothScroll {
                SettingsInsetDivider()
                HStack {
                    Text("速度").font(.system(size: 13))
                    Spacer()
                    Picker("", selection: $store.settings.mouse.glidePreset) {
                        ForEach(TarganGlidePreset.allCases) { preset in
                            Text(preset.label).tag(preset)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 210)
                }
                .padding(.vertical, 6)
            }
        }

        SettingsGroupCard("侧键快捷键") {
            SettingsToggleRow(title: "启用侧键与中键映射", isOn: sideButtonsBinding)

            if store.settings.mouse.enableSideButtons {
                SettingsInsetDivider()
                if store.settings.mouse.buttonRules.isEmpty {
                    Text("暂未添加快捷键")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    ForEach(Array($store.settings.mouse.buttonRules.enumerated()), id: \.element.id) { idx, $rule in
                        if idx > 0 { SettingsInsetDivider() }
                        HStack(spacing: 10) {
                            Toggle("", isOn: $rule.isEnabled)
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                            Text(rule.buttonName)
                                .font(.system(size: 12.5))
                                .frame(minWidth: 112, alignment: .leading)
                            Spacer()
                            Picker("", selection: $rule.action) {
                                ForEach(TarganMouseAction.quickCases) { act in
                                    Text(act.label).tag(act)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 192)

                            Button(role: .destructive) {
                                store.settings.mouse.buttonRules.removeAll { $0.id == rule.id }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.vertical, 4)
                    }
                }

                SettingsInsetDivider()

                HStack(spacing: 8) {
                    Picker("按键", selection: $newButtonNumber) {
                        ForEach(TarganButtonRule.supportedButtons, id: \.self) { btn in
                            Text(TarganButtonRule.label(for: btn)).tag(btn)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 126)

                    if manager.isRunning {
                        Button(manager.isCapturingButton ? "请按鼠标键..." : "捕获按键") {
                            if manager.isCapturingButton {
                                manager.cancelButtonCapture()
                            } else {
                                manager.beginButtonCapture { btn in
                                    newButtonNumber = btn
                                }
                            }
                        }
                        .controlSize(.small)
                    }

                    Picker("动作", selection: $newButtonAction) {
                        ForEach(TarganMouseAction.quickCases) { act in
                            Text(act.label).tag(act)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity)

                    Button("添加") {
                        store.settings.mouse.setAction(newButtonAction, forButton: newButtonNumber)
                        store.settings.mouse.enableSideButtons = true
                        store.settings.mouse.enabled = true
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(.vertical, 6)
            }
        }
        .onAppear { manager.sync() }
        .onDisappear { manager.cancelButtonCapture() }
    }

    private var smoothScrollBinding: Binding<Bool> {
        Binding(
            get: { store.settings.mouse.smoothScroll },
            set: { val in
                store.settings.mouse.smoothScroll = val
                if val { store.settings.mouse.enabled = true }
            }
        )
    }

    private var reverseWheelBinding: Binding<Bool> {
        Binding(
            get: { store.settings.mouse.reverseWheel },
            set: { val in
                store.settings.mouse.reverseWheel = val
                if val { store.settings.mouse.enabled = true }
            }
        )
    }

    private var sideButtonsBinding: Binding<Bool> {
        Binding(
            get: { store.settings.mouse.enableSideButtons },
            set: { val in
                store.settings.mouse.enableSideButtons = val
                if val { store.settings.mouse.enabled = true }
            }
        )
    }
}

// MARK: - 4. Advanced Pane

private struct AdvancedSettingsPane: View {
    @ObservedObject private var store = TarganStore.shared

    var body: some View {
        SettingsGroupCard("尺寸微调") {
            SettingsToggleRow(title: "自动适配屏幕宽度", isOn: $store.settings.autoAdaptWidth)

            if !store.settings.autoAdaptWidth {
                SettingsInsetDivider()
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("展开宽度").font(.system(size: 13))
                        Spacer()
                        Text("\(Int(store.settings.openWidth)) pt")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $store.settings.openWidth, in: 560...820, step: 10)
                }
                .padding(.vertical, 6)
            }
        }

        SettingsGroupCard("性能与存储") {
            SettingsToggleRow(title: "收起后暂停系统监控", isOn: $store.settings.statsStopWhenClosed)

            SettingsInsetDivider()
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("刷新频率").font(.system(size: 13))
                    Spacer()
                    Text(String(format: "%.1f 秒", store.settings.statsIntervalSeconds))
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Slider(value: $store.settings.statsIntervalSeconds, in: 1.0...5.0, step: 0.5)
            }
            .padding(.vertical, 6)

            SettingsInsetDivider()
            SettingsToggleRow(title: "保存剪贴板历史到本地磁盘", isOn: $store.settings.clipboardPersistToDisk)

            SettingsInsetDivider()
            HStack {
                Text("剪贴板保留条数").font(.system(size: 13))
                Spacer()
                Stepper("\(store.settings.clipboardMaxItems) 条", value: $store.settings.clipboardMaxItems, in: 20...150, step: 10)
            }
            .padding(.vertical, 6)
        }
    }
}

// MARK: - 4. About Pane

private struct AboutTarganBarPane: View {
    @State private var showLicenses = false

    private var licensesText: String {
        if let url = Bundle.main.url(forResource: "THIRD_PARTY_LICENSES", withExtension: "txt"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            return text
        }
        return "TarganBar 使用以下 MIT 开源组件：\n1. SwiftTerm (MIT License)\n2. NotchKit (MIT License)"
    }

    var body: some View {
        SettingsGroupCard {
            VStack(spacing: 10) {
                if let icon = NSApp.applicationIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 68, height: 68)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }

                Text("TarganBar")
                    .font(.system(size: 18, weight: .bold))

                Text("版本 1.0.0")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)

                Button(showLicenses ? "收起开源许可" : "开源许可 (MIT)") {
                    showLicenses.toggle()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(.top, 2)

                if showLicenses {
                    ScrollView(.vertical) {
                        Text(licensesText)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(height: 170)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.04)))
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
        }
    }
}
