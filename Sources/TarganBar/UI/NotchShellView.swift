//
//  NotchShellView.swift
//  TarganBar
//
//  Powered by MIT-licensed NotchKit single-surface shape morphing,
//  hover-to-switch header tabs, fixed-size content clipping, and reusable UI components.
//

import AppKit
import NotchKit
import SwiftUI
import UniformTypeIdentifiers


// MARK: - Unified Island Shape (Single Concrete Animatable Shape, Zero AnyShape Erasure)

struct TarganIslandShape: Shape {
    var isFloating: Bool
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        guard rect.width > 0, rect.height > 0 else { return Path() }
        if isFloating {
            let r = max(0, min(bottomCornerRadius, rect.width / 2, rect.height / 2))
            return Path(roundedRect: rect, cornerRadius: r, style: .continuous)
        }
        return NotchShape(topCornerRadius: topCornerRadius, bottomCornerRadius: bottomCornerRadius).path(in: rect)
    }
}

// MARK: - Root Shell View (NotchKit Single-Surface Morph)

struct NotchShellView: View {
    @ObservedObject private var store = TarganStore.shared
    @ObservedObject private var live = LiveActivityEngine.shared
    @ObservedObject private var media = MediaControlEngine.shared
    @ObservedObject private var glide = TarganMouseManager.shared

    @State private var expandedMounted = false
    @State private var mountGeneration: UInt64 = 0
    @State private var hoverSwitchWorkItem: DispatchWorkItem?
    @State private var dismissedAXBanner = false

    private let motion = NotchMotion.resolved(.standard)
    private let style = NotchStyle.standard

    private var hasNotch: Bool { store.currentScreenHasNotch }
    private var closedSize: CGSize { store.currentClosedSize }
    private var isOpen: Bool { store.isOpen }

    private var hasActiveWing: Bool {
        TarganPanelController.shared.hasActiveClosedWing()
    }

    private var liveWingsExtraWidth: CGFloat {
        let s = store.settings
        if s.liveActivityBluetoothHUD, live.bluetoothHUD != nil { return 124 }
        if s.liveActivityPowerHUD, live.powerHUD != nil { return 118 }
        if s.liveActivityPrivacy, (live.isCameraActive || live.isMicrophoneActive) { return 76 }
        if s.liveActivityMedia, media.isPlaying { return 72 }
        return 0
    }

    private var isFloatingIsland: Bool {
        !hasNotch && store.settings.externalIdleStyle == .floatingPill
    }

    private var floatingTopOffset: CGFloat {
        guard isFloatingIsland else { return 0 }
        return CGFloat(max(4, min(48, store.settings.externalFloatingTopOffset)))
    }

    // Concave top corners ONLY when physical cutout exists and wings/panel extend beyond hardware notch
    private var topRadius: CGFloat {
        guard hasNotch else { return 0 }
        if isOpen { return 15 }
        return hasActiveWing ? 8 : 0
    }

    private var collapsedWidth: CGFloat {
        if !hasNotch && !hasActiveWing {
            switch store.settings.externalIdleStyle {
            case .floatingPill: return 168
            case .slimNotch: return 164
            case .standardNotch: return closedSize.width
            case .completelyHidden: return 176
            }
        }
        if isFloatingIsland {
            return 168 + liveWingsExtraWidth
        }
        return closedSize.width + topRadius * 2 + liveWingsExtraWidth
    }

    private var collapsedHeight: CGFloat {
        if !hasNotch && !hasActiveWing {
            switch store.settings.externalIdleStyle {
            case .floatingPill: return 30
            case .slimNotch: return 6
            case .standardNotch: return closedSize.height
            case .completelyHidden: return 4
            }
        }
        return closedSize.height
    }

    private var expandedSize: CGSize {
        let base = TarganPanelController.shared.currentExpandedSize(for: store.selectedTab)
        return CGSize(width: base.width + topRadius * 2, height: base.height)
    }

    private var surfaceWidth: CGFloat {
        isOpen ? expandedSize.width : collapsedWidth
    }

    private var surfaceHeight: CGFloat {
        isOpen ? expandedSize.height : collapsedHeight
    }

    private var bottomRadius: CGFloat {
        if isOpen { return 26 }
        if isFloatingIsland { return collapsedHeight / 2 }
        if hasNotch && !hasActiveWing { return 10 }
        if !hasNotch && !hasActiveWing && store.settings.externalIdleStyle == .slimNotch {
            return 4
        }
        return collapsedHeight / 2
    }

    private var isExternalCompletelyHidden: Bool {
        !isOpen && !hasNotch && !hasActiveWing && store.settings.externalIdleStyle == .completelyHidden
    }

    var body: some View {
        let shape = TarganIslandShape(
            isFloating: isFloatingIsland,
            topCornerRadius: topRadius,
            bottomCornerRadius: bottomRadius
        )

        VStack(spacing: 0) {
            if floatingTopOffset > 0 {
                Spacer().frame(height: floatingTopOffset)
            }

            ZStack(alignment: .top) {
                collapsedContent(width: collapsedWidth, height: collapsedHeight)

                if expandedMounted {
                    expandedContent(width: expandedSize.width, height: expandedSize.height)
                }
            }
            .frame(width: surfaceWidth, height: surfaceHeight, alignment: .top)
            .background(style.ink)
            .clipShape(shape)
            .overlay(
                Group {
                    if store.isFileDragHovering {
                        shape.stroke(Color.accentColor.opacity(0.85), lineWidth: 1.5)
                    } else if isFloatingIsland {
                        shape.stroke(Color.white.opacity(isOpen ? 0.14 : 0.18), lineWidth: 0.5)
                    }
                }
            )
            .shadow(
                color: style.contactShadow.color,
                radius: isOpen ? style.contactShadow.radius : (isFloatingIsland ? 4 : 0),
                y: isOpen ? style.contactShadow.offsetY : (isFloatingIsland ? 2 : 0)
            )
            .shadow(
                color: style.ambientShadow.color,
                radius: isOpen ? style.ambientShadow.radius : (isFloatingIsland ? 12 : 0),
                y: isOpen ? style.ambientShadow.offsetY : (isFloatingIsland ? 6 : 0)
            )
            .opacity(isExternalCompletelyHidden ? 0 : 1)
            .animation(motion.animation(for: isOpen ? .expanded : .collapsed), value: isOpen)
            .onDrop(of: [.fileURL], isTargeted: $store.isFileDragHovering) { providers in
                handleFileDrop(providers)
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .preferredColorScheme(.dark)
        .onAppear { syncMount(immediately: true) }
        .onChange(of: store.isOpen) { _, _ in syncMount() }
    }

    // MARK: - Staggered Mount Lifecycle

    private func syncMount(immediately: Bool = false) {
        mountGeneration &+= 1
        let gen = mountGeneration

        if isOpen {
            expandedMounted = true
            return
        }

        hoverSwitchWorkItem?.cancel()
        hoverSwitchWorkItem = nil

        if immediately {
            expandedMounted = false
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + motion.expandedUnmountDelay) {
            guard mountGeneration == gen, !store.isOpen else { return }
            expandedMounted = false
        }
    }

    // MARK: - Collapsed Live Activities

    private func collapsedContent(width: CGFloat, height: CGFloat) -> some View {
        Group {
            if hasActiveWing {
                HStack(spacing: 8) {
                    leftLiveWing
                    Spacer(minLength: 8)
                    rightLiveWing
                }
                .padding(.horizontal, topRadius + 10)
            } else {
                Color.clear
            }
        }
        .frame(width: width, height: height)
        .opacity(isOpen ? 0 : 1)
        .allowsHitTesting(!isOpen)
        .animation(motion.contentFade(isIncoming: !isOpen), value: isOpen)
    }

    @ViewBuilder
    private var leftLiveWing: some View {
        let s = store.settings
        if s.liveActivityBluetoothHUD, let hud = live.bluetoothHUD {
            HStack(spacing: 5) {
                Image(systemName: "headphones")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(hud.name)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
        } else if s.liveActivityPowerHUD, let pwr = live.powerHUD {
            HStack(spacing: 5) {
                Image(systemName: pwr.isCharging ? "bolt.fill" : "battery.75percent")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(pwr.isCharging ? Color.green : Color.orange)
                Text(pwr.text)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
        } else if s.liveActivityPrivacy, (live.isCameraActive || live.isMicrophoneActive) {
            HStack(spacing: 5) {
                if live.isCameraActive { Circle().fill(Color.green).frame(width: 6.5, height: 6.5) }
                if live.isMicrophoneActive { Circle().fill(Color.orange).frame(width: 6.5, height: 6.5) }
            }
        } else if s.liveActivityMedia, media.isPlaying {
            if let art = media.artwork {
                Image(nsImage: art)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 18, height: 18)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            } else if let appIcon = media.sourceAppIcon {
                Image(nsImage: appIcon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 18, height: 18)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.88))
            }
        }
    }

    @ViewBuilder
    private var rightLiveWing: some View {
        let s = store.settings
        if s.liveActivityBluetoothHUD, let hud = live.bluetoothHUD {
            Text(hud.battery ?? "已连接")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color.green)
        } else if s.liveActivityPowerHUD, live.powerHUD != nil {
            Image(systemName: "powerplug.fill")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.75))
        } else if s.liveActivityPrivacy, (live.isCameraActive || live.isMicrophoneActive) {
            Text(live.isCameraActive ? "相机" : "麦克风")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.78))
        } else if s.liveActivityMedia, media.isPlaying {
            Image(systemName: "waveform")
                .font(.system(size: 11, weight: .medium))
                .symbolEffect(.variableColor.iterative, isActive: media.isPlaying)
                .foregroundStyle(Color(white: 0.9))
        }
    }

    // MARK: - Expanded Container (Hover-to-Switch Tabs + Physical Notch Reserve)

    private func expandedContent(width: CGFloat, height: CGFloat) -> some View {
        let topReserve: CGFloat = hasNotch ? closedSize.height : 0
        return VStack(spacing: 0) {
            if topReserve > 0 {
                Color.clear
                    .frame(height: topReserve)
                    .allowsHitTesting(false)
            }

            VStack(spacing: 10) {
                headerBar
                if shouldShowAXBanner {
                    accessibilityActivationBanner
                }
                tabBody
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, topRadius + 16)
            .padding(.top, hasNotch ? 4 : 12)
            .padding(.bottom, 14)
        }
        .frame(width: width, height: height, alignment: .top)
        .foregroundStyle(style.foreground)
        .opacity(isOpen ? 1 : 0)
        .allowsHitTesting(isOpen)
        .animation(motion.contentFade(isIncoming: isOpen), value: isOpen)
    }

    private var headerBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 3) {
                ForEach(store.visibleTabs) { tab in
                    let active = (store.selectedTab == tab)
                    Button {
                        switchToTab(tab)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 11, weight: active ? .semibold : .medium))
                            if active {
                                Text(tab.title)
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, active ? 9 : 7)
                        .padding(.vertical, 5)
                        .foregroundStyle(active ? Color.white : Color.white.opacity(0.56))
                        .background(
                            Capsule(style: .continuous)
                                .fill(active ? Color.white.opacity(0.14) : Color.clear)
                        )
                        .contentShape(Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        handleTabHover(tab: tab, hovering: hovering)
                    }
                }
            }

            Spacer(minLength: 12)

            HStack(spacing: 5) {
                TarganIconCircleButton(systemImage: "gearshape", help: "打开 TarganBar 设置") {
                    SettingsWindowController.shared.show()
                }

                TarganIconCircleButton(systemImage: "chevron.up", help: "收起灵动岛", iconSize: 10.5) {
                    TarganPanelController.shared.close()
                }
            }
        }
        .frame(height: 28)
    }

    private var shouldShowAXBanner: Bool {
        !glide.isAuthorized && !dismissedAXBanner && store.settings.mouse.enabled
    }

    private var accessibilityActivationBanner: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(Color.orange)
                .frame(width: 6, height: 6)
            Text("需要辅助功能权限以启用滚轮与自动粘贴")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.88))
                .lineLimit(1)
            Spacer(minLength: 4)
            Button("授权") {
                glide.requestAccessibility()
                glide.openAccessibilitySettings()
            }
            .buttonStyle(.plain)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.black)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule(style: .continuous).fill(Color.white))

            Button {
                dismissedAXBanner = true
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4.5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.orange.opacity(0.14))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.32), lineWidth: 0.5)
                )
        )
    }

    private func switchToTab(_ tab: TarganTab) {
        hoverSwitchWorkItem?.cancel()
        hoverSwitchWorkItem = nil
        guard store.selectedTab != tab else { return }
        withAnimation(motion.contentMorph) {
            store.selectedTab = tab
        }
    }

    private func handleTabHover(tab: TarganTab, hovering: Bool) {
        guard isOpen else { return }
        if hovering {
            guard store.selectedTab != tab else { return }
            hoverSwitchWorkItem?.cancel()
            let work = DispatchWorkItem { [tab] in
                guard store.isOpen, store.selectedTab != tab else { return }
                withAnimation(motion.contentMorph) {
                    store.selectedTab = tab
                }
            }
            hoverSwitchWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.045, execute: work)
        } else {
            hoverSwitchWorkItem?.cancel()
            hoverSwitchWorkItem = nil
        }
    }

    @ViewBuilder
    private var tabBody: some View {
        switch store.selectedTab {
        case .home: HomeDashboardView()
        case .airdrop: AirDropTabView()
        case .clipboard: ClipboardTabView()
        case .stats: StatsTabView()
        case .devices: DevicesTabView()
        case .terminal: TerminalTabView()
        }
    }

    private func handleFileDrop(_ providers: [NSItemProvider]) -> Bool {
        var matched = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            matched = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url: URL? = (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) } ?? (item as? URL)
                if let url {
                    Task { @MainActor in
                        AirDropShelfEngine.shared.addFiles([url])
                        TarganStore.shared.selectedTab = .airdrop
                    }
                }
            }
        }
        return matched
    }
}

// MARK: - Home Dashboard

private struct HomeDashboardView: View {
    @ObservedObject private var store = TarganStore.shared
    @ObservedObject private var media = MediaControlEngine.shared
    @ObservedObject private var dev = DeviceAudioEngine.shared
    @ObservedObject private var clipboard = ClipboardEngine.shared
    @ObservedObject private var shelf = AirDropShelfEngine.shared

    @State private var showVolumeSheet: Bool = false
    @State private var isHoveringVolumeBar: Bool = false
    @State private var volumeDismissWorkItem: DispatchWorkItem? = nil
    @State private var copiedItemID: UUID? = nil

    private var activeOutputName: String {
        dev.outputs.first(where: \.isDefault)?.name ?? "系统输出"
    }

    private var mediaProgress: Double {
        guard media.durationSeconds > 0 else { return 0 }
        return min(1.0, max(0.0, media.elapsedSeconds / media.durationSeconds))
    }

    var body: some View {
        HStack(spacing: 12) {
            if store.settings.enableMedia || store.settings.enableDevices {
                Group {
                    if store.settings.enableMedia {
                        fullMediaCard
                    } else if store.settings.enableDevices {
                        standaloneVolumeCard
                    }
                }
                .frame(width: 252)
                .frame(maxHeight: .infinity)
                .targanCardSurface(cornerRadius: 14)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .onChange(of: store.isOpen) { _, open in
                    if !open { closeVolumeBar() }
                }
                .onDisappear { closeVolumeBar() }
            }

            VStack(spacing: 8) {
                if store.settings.enableClipboard { clipboardQuickBlock }
                if store.settings.enableAirDropShelf { airdropQuickStrip }
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .targanCardSurface(cornerRadius: 14)
        }
    }

    private var fullMediaCard: some View {
        ZStack {
            if let art = media.artwork {
                Image(nsImage: art)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .blur(radius: 26)
                    .opacity(0.22)
                    .allowsHitTesting(false)
            }

            VStack(spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    Group {
                        if let art = media.artwork {
                            Image(nsImage: art).resizable().aspectRatio(contentMode: .fill)
                        } else if let appIcon = media.sourceAppIcon {
                            LinearGradient(
                                colors: [Color(red: 0.16, green: 0.18, blue: 0.28), Color(red: 0.09, green: 0.11, blue: 0.18)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            .overlay(
                                Image(nsImage: appIcon)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 36, height: 36)
                            )
                        } else {
                            LinearGradient(
                                colors: [Color(red: 0.24, green: 0.16, blue: 0.42), Color(red: 0.10, green: 0.16, blue: 0.30)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            .overlay(Image(systemName: "music.note").font(.system(size: 20, weight: .medium)).foregroundStyle(Color(white: 0.88)))
                        }
                    }
                    .frame(width: 58, height: 58)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(media.title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .lineLimit(1)
                        if !media.artist.isEmpty {
                            Text(media.artist)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if store.settings.enableDevices {
                        Button {
                            if showVolumeSheet {
                                closeVolumeBar()
                            } else {
                                openVolumeBar()
                            }
                        } label: {
                            Image(systemName: dev.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(
                                    showVolumeSheet ? Color.black : (dev.isMuted ? Color.orange : Color.white.opacity(0.86))
                                )
                                .frame(width: 24, height: 24)
                                .background(
                                    Circle().fill(showVolumeSheet ? Color.white : Color.white.opacity(0.10))
                                )
                        }
                        .buttonStyle(.plain)
                        .help("调节系统音量")
                    }
                }

                // Dedicated middle slot directly below title row: swaps smoothly between scrubber and inline volume bar without overlapping any icon
                Group {
                    if store.settings.enableDevices && showVolumeSheet {
                        compactVolumeBar
                            .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    } else {
                        VStack(spacing: 3.5) {
                            TarganScrubberBar(progress: mediaProgress, height: 4, interactive: media.durationSeconds > 0) { ratio in
                                media.seek(to: ratio * media.durationSeconds)
                            }

                            HStack {
                                Text(formatDuration(media.elapsedSeconds))
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(media.durationSeconds > 0 ? formatDuration(media.durationSeconds) : "--:--")
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .transition(.opacity)
                    }
                }
                .frame(height: 28, alignment: .center)

                Spacer(minLength: 0)

                HStack(spacing: 8) {
                    if store.settings.enableDevices {
                        Button {
                            store.selectedTab = .devices
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "hifispeaker")
                                    .font(.system(size: 9.5))
                                Text(activeOutputName)
                                    .font(.system(size: 10, weight: .medium))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(.white.opacity(0.70))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(Capsule(style: .continuous).fill(Color.white.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                        .help("切换音频输出与蓝牙设备")
                    }

                    Spacer(minLength: 4)

                    HStack(spacing: 7) {
                        mediaControlBtn("backward.fill", action: media.previousTrack)
                        Button { media.togglePlayPause() } label: {
                            Image(systemName: media.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.black)
                                .frame(width: 34, height: 26)
                                .background(Capsule(style: .continuous).fill(Color.white))
                        }
                        .buttonStyle(.plain)
                        mediaControlBtn("forward.fill", action: media.nextTrack)
                    }
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture {
                if showVolumeSheet { closeVolumeBar() }
            }
        }
    }

    private func mediaControlBtn(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.88))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.white.opacity(0.09)))
        }
        .buttonStyle(.plain)
    }

    private func openVolumeBar() {
        cancelVolumeDismiss()
        withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
            showVolumeSheet = true
        }
        // Grace period right after opening so user can move pointer onto the slider comfortably
        scheduleVolumeDismiss(after: 2.2)
    }

    private func closeVolumeBar() {
        cancelVolumeDismiss()
        isHoveringVolumeBar = false
        guard showVolumeSheet else { return }
        withAnimation(.spring(response: 0.20, dampingFraction: 0.88)) {
            showVolumeSheet = false
        }
    }

    private func cancelVolumeDismiss() {
        volumeDismissWorkItem?.cancel()
        volumeDismissWorkItem = nil
    }

    private func scheduleVolumeDismiss(after delay: Double) {
        cancelVolumeDismiss()
        let work = DispatchWorkItem {
            guard !isHoveringVolumeBar else { return }
            withAnimation(.spring(response: 0.20, dampingFraction: 0.88)) {
                showVolumeSheet = false
            }
        }
        volumeDismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private var compactVolumeBar: some View {
        HStack(spacing: 8) {
            Button {
                cancelVolumeDismiss()
                dev.toggleMute()
            } label: {
                Image(systemName: dev.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(dev.isMuted ? Color.orange : .white.opacity(0.92))
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .help(dev.isMuted ? "取消静音" : "静音")

            TarganScrubberBar(progress: Double(dev.volume), height: 5.5, interactive: true, continuous: true) { ratio in
                cancelVolumeDismiss()
                dev.setVolume(Float(ratio))
            }
            .frame(maxWidth: .infinity)
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        cancelVolumeDismiss()
                    }
                    .onEnded { _ in
                        if !isHoveringVolumeBar {
                            scheduleVolumeDismiss(after: 0.55)
                        }
                    }
            )

            Text("\(Int((dev.volume * 100).rounded()))%")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.84))
                .frame(width: 32, alignment: .trailing)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4.5)
        .frame(maxWidth: .infinity)
        .background(
            Capsule(style: .continuous)
                .fill(Color.white.opacity(0.10))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
        )
        .onHover { hovering in
            isHoveringVolumeBar = hovering
            if hovering {
                cancelVolumeDismiss()
            } else {
                scheduleVolumeDismiss(after: 0.45)
            }
        }
    }

    private var standaloneVolumeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("音量与输出").font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Text("\(Int((dev.volume * 100).rounded()))%")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.72))
            }
            TarganVolumeControlBar()
            Spacer(minLength: 0)
        }
        .padding(12)
    }

    private func triggerCopiedFeedback(_ id: UUID) {
        copiedItemID = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            if copiedItemID == id {
                copiedItemID = nil
            }
        }
    }

    private var clipboardQuickBlock: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("最近剪贴板").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.75))
                Spacer()
                Button("全部") { store.selectedTab = .clipboard }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            if clipboard.items.isEmpty {
                Spacer()
                VStack(spacing: 6) {
                    Text("复制内容后自动收录").font(.system(size: 11)).foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        TarganKeycapHint(keys: "⇧⌘V", label: "剪贴板")
                        TarganKeycapHint(keys: "⌃`", label: "终端")
                    }
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ForEach(clipboard.items.prefix(3)) { item in
                    let isCopied = (copiedItemID == item.id)
                    HStack(spacing: 6) {
                        if let thumb = clipboard.thumbnail(for: item) {
                            Image(nsImage: thumb)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: 20, height: 20)
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        } else {
                            TarganBadge(text: item.kind.badge, fontSize: 9)
                        }
                        Text(item.previewText).font(.system(size: 11)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        if isCopied {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Color.green)
                                .frame(width: 20, height: 18)
                        } else {
                            Button {
                                clipboard.copyToPasteboard(item, autoPaste: true)
                            } label: {
                                Image(systemName: "arrow.turn.down.left")
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.72))
                                    .frame(width: 20, height: 18)
                                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.white.opacity(0.09)))
                            }
                            .buttonStyle(.plain)
                            .help("自动粘贴到上一应用")
                        }
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.055)))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        clipboard.copyToPasteboard(item, autoPaste: false)
                        triggerCopiedFeedback(item.id)
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var airdropQuickStrip: some View {
        HStack(spacing: 8) {
            Button {
                store.selectedTab = .airdrop
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "paperplane.fill").font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.84))
                    Text(shelf.items.isEmpty ? "拖入文件隔空传送" : "已暂存 \(shelf.items.count) 个文件")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.86))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            if !shelf.items.isEmpty {
                Button("AirDrop") { shelf.sendViaAirDrop() }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule(style: .continuous).fill(Color.white))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.06)))
    }
}
