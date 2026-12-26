//
//  NotchTabsView.swift
//  TarganBar
//
//  Secondary notch tabs: AirDrop shelf, Clipboard history, System monitor, Devices, and Terminal.
//

import AppKit
import SwiftUI

// MARK: - AirDrop & Shelf

struct AirDropTabView: View {
    @ObservedObject private var shelf = AirDropShelfEngine.shared

    var body: some View {
        VStack(spacing: 10) {
            if shelf.items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(.white.opacity(0.75))
                    Text("将文件或文件夹拖至顶部灵动岛")
                        .font(.system(size: 12.5, weight: .medium))
                    Text("拖入文件以隔空投送或局域网传输")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TarganKeycapHint(keys: "⌥Space", label: "开关灵动岛")
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .targanCardSurface(cornerRadius: 14)
            } else {
                HStack(spacing: 10) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(shelf.items) { shelfCard($0) }
                        }
                        .padding(8)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .targanCardSurface(cornerRadius: 14)

                    if shelf.isLanServerRunning, let qr = shelf.lanQRCodeImage {
                        VStack(spacing: 4) {
                            Image(nsImage: qr)
                                .interpolation(.none)
                                .resizable()
                                .frame(width: 82, height: 82)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            Text("手机扫码下载").font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                        .padding(8)
                        .targanCardSurface(cornerRadius: 14)
                    }
                }
            }

            HStack(spacing: 8) {
                TarganActionPill(title: "AirDrop 投送", systemImage: "paperplane.fill", prominent: true) {
                    shelf.sendViaAirDrop()
                }
                TarganActionPill(title: shelf.isLanServerRunning ? "关闭扫码" : "局域网快传", systemImage: "qrcode") {
                    shelf.toggleLanServer()
                }
                TarganActionPill(title: "添加", systemImage: "plus", action: chooseFilesToAdd)

                Spacer()

                if let toast = shelf.statusToast {
                    Text(toast).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                if !shelf.items.isEmpty {
                    Button("复制路径") { shelf.copyPaths() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.75))
                    Button("清空") { shelf.clearAll() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func shelfCard(_ item: TarganShelfItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if let thumb = shelf.thumbnails[item.id] {
                    Image(nsImage: thumb).resizable().aspectRatio(contentMode: .fit)
                        .frame(width: 30, height: 30)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                Spacer()
                Button { shelf.remove(item) } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(.white.opacity(0.45))
                }
                .buttonStyle(.plain)
            }
            Text(item.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
            Text(item.sizeText).font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .padding(8)
        .frame(width: 122, height: 92, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5))
        .onDrag { NSItemProvider(object: item.url as NSURL) }
    }

    private func chooseFilesToAdd() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        if panel.runModal() == .OK {
            shelf.addFiles(panel.urls)
        }
    }
}

// MARK: - Clipboard

struct ClipboardTabView: View {
    @ObservedObject private var store = TarganStore.shared
    @ObservedObject private var clipboard = ClipboardEngine.shared
    @State private var query: String = ""
    @State private var copiedItemID: UUID? = nil
    @FocusState private var searchFocused: Bool

    private var filtered: [TarganClipboardItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return clipboard.items }
        return clipboard.items.filter { $0.previewText.localizedCaseInsensitiveContains(q) || $0.kind.badge.contains(q) }
    }

    private func triggerCopiedFeedback(_ id: UUID) {
        copiedItemID = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            if copiedItemID == id {
                copiedItemID = nil
            }
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
                    TextField("搜索剪贴板...", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .focused($searchFocused)
                        .onSubmit {
                            if let first = filtered.first {
                                clipboard.copyToPasteboard(first, autoPaste: true)
                            }
                        }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .targanCardSurface(cornerRadius: 10)

                Text("\(filtered.count) 条").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)

                Button("清空未置顶") { clipboard.clearUnpinned() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.72))
            }

            if filtered.isEmpty {
                VStack(spacing: 6) {
                    Spacer()
                    Text("暂无剪贴板记录").font(.system(size: 12)).foregroundStyle(.secondary)
                    TarganKeycapHint(keys: "⇧⌘V", label: "快速搜索并回车粘贴")
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .targanCardSurface(cornerRadius: 14)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 5) {
                        ForEach(filtered) { item in
                            let isCopied = (copiedItemID == item.id)
                            HStack(spacing: 8) {
                                if let thumb = clipboard.thumbnail(for: item) {
                                    Image(nsImage: thumb)
                                        .resizable()
                                        .aspectRatio(contentMode: .fill)
                                        .frame(width: 20, height: 20)
                                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                } else {
                                    TarganBadge(text: item.kind.badge, fontSize: 10)
                                }
                                Text(item.previewText).font(.system(size: 11.5)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                if isCopied {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundStyle(Color.green)
                                } else {
                                    Text(item.relativeTime).font(.system(size: 10)).foregroundStyle(.secondary)
                                }

                                Button { clipboard.togglePin(item) } label: {
                                    Image(systemName: item.isPinned ? "pin.fill" : "pin")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(item.isPinned ? Color.orange : .white.opacity(0.5))
                                }
                                .buttonStyle(.plain)

                                Button("粘贴") { clipboard.copyToPasteboard(item, autoPaste: true) }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Capsule(style: .continuous).fill(Color.white.opacity(0.14)))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.05)))
                            .contentShape(Rectangle())
                            .onTapGesture {
                                clipboard.copyToPasteboard(item, autoPaste: false)
                                triggerCopiedFeedback(item.id)
                            }
                        }
                    }
                    .padding(6)
                }
                .targanCardSurface(cornerRadius: 14)
            }
        }
        .onAppear {
            if store.isOpen && store.selectedTab == .clipboard {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                    searchFocused = true
                }
            }
        }
        .onChange(of: store.clipboardSearchFocusToken) { _, _ in
            if store.isOpen && store.selectedTab == .clipboard {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                    searchFocused = true
                }
            }
        }
    }
}

// MARK: - System Monitor

struct StatsTabView: View {
    @ObservedObject private var stats = SystemStatsEngine.shared

    private var memoryColor: Color {
        if stats.memoryPercent > 85 { return .red }
        if stats.memoryPercent > 70 { return .orange }
        return .indigo
    }

    var body: some View {
        if stats.isAppDetailExpanded {
            appUsageDetailView
        } else {
            overviewView
        }
    }

    private var overviewView: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                StatCard(
                    title: "CPU",
                    value: String(format: "%.1f%%", stats.cpuPercent),
                    subtitle: String(format: "用户 %.0f%% · 系统 %.0f%%", stats.cpuUserPercent, stats.cpuSystemPercent),
                    color: .cyan,
                    series: stats.cpuHistory
                )
                .onTapGesture { stats.setDetailMode(.cpu) }

                StatCard(
                    title: "内存",
                    value: String(format: "%.1f GB", stats.memoryUsedGB),
                    subtitle: String(format: "总 %.0f GB (%.0f%%)", stats.memoryTotalGB, stats.memoryPercent),
                    color: memoryColor,
                    series: stats.memHistory
                )
                .onTapGesture { stats.setDetailMode(.memory) }

                StatCard(
                    title: "GPU",
                    value: String(format: "%.0f%%", stats.gpuPercent),
                    subtitle: "图形加速",
                    color: .green,
                    series: stats.gpuHistory
                )
                .onTapGesture { stats.setDetailMode(.cpu) }

                StatCard(
                    title: "网络",
                    value: SystemStatsEngine.formatRate(stats.netDownBytesPerSec),
                    subtitle: "↑ \(SystemStatsEngine.formatRate(stats.netUpBytesPerSec))",
                    color: .orange,
                    series: stats.netHistory
                )
                .onTapGesture { stats.setDetailMode(.memory) }

                StatCard(
                    title: "磁盘",
                    value: SystemStatsEngine.formatRate(stats.diskReadBytesPerSec + stats.diskWriteBytesPerSec),
                    subtitle: String(format: "余 %.0f GB", stats.diskFreeGB),
                    color: .pink,
                    series: stats.diskHistory
                )
                .onTapGesture { stats.setDetailMode(.memory) }
            }

            HStack {
                Spacer()
                Button("活动监视器") {
                    stats.openActivityMonitor()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
            }
        }
    }

    private var appUsageDetailView: some View {
        let isCPU = (stats.detailSortMode == .cpu)
        let maxVal = max(1.0, stats.topUsageApps.map { isCPU ? $0.cpuPercent : $0.memoryMB }.max() ?? 1.0)
        let myPID = ProcessInfo.processInfo.processIdentifier

        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 3) {
                    ForEach(TarganStatsSortMode.allCases) { mode in
                        let active = (stats.detailSortMode == mode)
                        Button(mode.label) {
                            stats.setDetailMode(mode)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: active ? .semibold : .regular))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(Capsule(style: .continuous).fill(active ? Color.white.opacity(0.16) : Color.clear))
                        .foregroundStyle(active ? Color.white : Color.white.opacity(0.58))
                    }
                }
                .padding(2)
                .background(Capsule(style: .continuous).fill(Color.white.opacity(0.06)))

                Text(String(format: "内存 %.1f / %.0f GB", stats.memoryUsedGB, stats.memoryTotalGB))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)

                Spacer()

                Button("活动监视器") {
                    stats.openActivityMonitor()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))

                Button("返回") {
                    stats.isAppDetailExpanded = false
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(Capsule(style: .continuous).fill(Color.white.opacity(0.14)))
            }

            if stats.topUsageApps.isEmpty {
                VStack {
                    Spacer()
                    Text("正在读取进程列表...").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .targanCardSurface(cornerRadius: 14)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 5) {
                        ForEach(stats.topUsageApps) { app in
                            let val = isCPU ? app.cpuPercent : app.memoryMB
                            HStack(spacing: 8) {
                                Image(nsImage: stats.icon(for: app.id))
                                    .resizable()
                                    .frame(width: 18, height: 18)
                                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

                                Text(app.name)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .lineLimit(1)
                                    .frame(width: 126, alignment: .leading)

                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule(style: .continuous).fill(Color.white.opacity(0.10))
                                        Capsule(style: .continuous)
                                            .fill(isCPU ? Color.cyan.opacity(0.85) : Color.indigo.opacity(0.85))
                                            .frame(width: max(4, geo.size.width * min(1.0, val / maxVal)))
                                    }
                                    .frame(height: 5)
                                    .frame(maxHeight: .infinity, alignment: .center)
                                }
                                .frame(height: 14)

                                Text(app.memoryText)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(isCPU ? Color.white.opacity(0.65) : Color.white.opacity(0.92))
                                    .frame(width: 62, alignment: .trailing)

                                Text(app.cpuText)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(isCPU ? Color.cyan : Color.white.opacity(0.65))
                                    .frame(width: 44, alignment: .trailing)

                                if app.pid != myPID {
                                    Button("退出") {
                                        stats.quitApp(app)
                                    }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 10, weight: .medium))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                                    .background(Capsule(style: .continuous).fill(Color.white.opacity(0.10)))
                                    .foregroundStyle(.white.opacity(0.75))
                                } else {
                                    Text("本应用")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 34)
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.05)))
                        }
                    }
                    .padding(6)
                }
                .targanCardSurface(cornerRadius: 14)
            }
        }
        .onDisappear {
            stats.isAppDetailExpanded = false
        }
    }
}

private struct StatCard: View {
    let title: String
    let value: String
    let subtitle: String
    let color: Color
    let series: [Double]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Circle().fill(color).frame(width: 6, height: 6)
            }
            Text(value).font(.system(size: 13.5, weight: .semibold, design: .monospaced)).lineLimit(1)
            ZStack {
                SparklineShape(values: series, closed: true)
                    .fill(
                        LinearGradient(
                            colors: [color.opacity(0.32), color.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                SparklineShape(values: series, closed: false)
                    .stroke(color, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            }
            .frame(height: 44)
            Text(subtitle).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .targanCardSurface(cornerRadius: 14)
        .contentShape(Rectangle())
    }
}

// MARK: - Devices

struct DevicesTabView: View {
    @ObservedObject private var dev = DeviceAudioEngine.shared

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                Text("音频输出").font(.system(size: 12, weight: .semibold))

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 5) {
                        ForEach(dev.outputs) { out in
                            Button { dev.selectOutput(out.id) } label: {
                                HStack {
                                    Text(out.name).font(.system(size: 11.5)).lineLimit(1)
                                    Spacer()
                                    if out.isDefault {
                                        Image(systemName: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(Color.accentColor)
                                    }
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(out.isDefault ? Color.white.opacity(0.14) : Color.white.opacity(0.05)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                TarganVolumeControlBar(showPercent: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .targanCardSurface(cornerRadius: 14)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("蓝牙外设").font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Button { dev.refreshBluetoothDevices() } label: {
                        Image(systemName: "arrow.clockwise").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }

                if dev.bluetoothDevices.isEmpty {
                    Spacer()
                    Text("暂无已配对蓝牙设备").font(.system(size: 11.5)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                    Spacer()
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 5) {
                            ForEach(dev.bluetoothDevices) { bt in
                                HStack {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(bt.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                                        if let bat = bt.batteryText {
                                            Text(bat).font(.system(size: 10)).foregroundStyle(Color.green.opacity(0.9))
                                        }
                                    }
                                    Spacer()
                                    Button(bt.isConnected ? "已连接" : "连接") {
                                        dev.toggleBluetoothConnection(bt)
                                    }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Capsule(style: .continuous).fill(bt.isConnected ? Color.green.opacity(0.22) : Color.white.opacity(0.12)))
                                    .foregroundStyle(bt.isConnected ? Color.green : .white.opacity(0.85))
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.05)))
                            }
                        }
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .targanCardSurface(cornerRadius: 14)
        }
    }
}

// MARK: - Terminal

struct TerminalTabView: View {
    @ObservedObject private var terminal = TerminalSessionEngine.shared
    @State private var closedByUser = false

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                Text("终端").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                if terminal.isSessionActive || !closedByUser {
                    Button("清屏") { terminal.clearScreen() }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.white.opacity(0.82))
                    Button("重启") {
                        closedByUser = false
                        terminal.restartSession()
                    }
                    .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.white.opacity(0.82))
                    Button("关闭") {
                        closedByUser = true
                        terminal.terminateSession()
                    }
                    .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Color.pink)
                }
            }

            if closedByUser && !terminal.isSessionActive {
                VStack(spacing: 8) {
                    Spacer()
                    Text("终端会话已关闭").font(.system(size: 12)).foregroundStyle(.secondary)
                    Button("重新打开终端") {
                        closedByUser = false
                        _ = terminal.ensureTerminalView()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Capsule(style: .continuous).fill(Color.white))
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .targanCardSurface(cornerRadius: 13)
            } else {
                SwiftTermHostView(sessionVersion: terminal.sessionVersion)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5))
            }
        }
    }
}
