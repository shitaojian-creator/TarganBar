//
//  ClipboardEngine.swift
//  TarganBar
//
//  Low-power clipboard history with timer coalescing (400ms leeway), sleep/lock auto-pause,
//  downsampled image compression, pinning, and instant search.
//

import AppKit
import Foundation

enum TarganClipboardKind: String, Codable {
    case text
    case link
    case code
    case image
    case file

    var badge: String {
        switch self {
        case .text: return "文本"
        case .link: return "链接"
        case .code: return "代码"
        case .image: return "图片"
        case .file: return "文件"
        }
    }
}

struct TarganClipboardItem: Identifiable, Codable, Equatable {
    let id: UUID
    let kind: TarganClipboardKind
    let previewText: String
    let fullText: String?
    let filePath: String?
    let imageData: Data?
    let timestamp: Date
    var isPinned: Bool

    var relativeTime: String {
        if isPinned { return "置顶" }
        let sec = Int(Date().timeIntervalSince(timestamp))
        if sec < 60 { return "刚刚" }
        if sec < 3600 { return "\(sec / 60) 分钟前" }
        if sec < 86400 { return "\(sec / 3600) 小时前" }
        return "\(sec / 86400) 天前"
    }
}

@MainActor
final class ClipboardEngine: ObservableObject {
    static let shared = ClipboardEngine()

    @Published private(set) var items: [TarganClipboardItem] = []

    private var timer: DispatchSourceTimer?
    private var isPausedForSleep = false
    private var lastChangeCount: Int = NSPasteboard.general.changeCount
    private var ignoreNextChangeCount: Int?
    private var lockObservers: [NSObjectProtocol] = []

    private let persistURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("TarganBar", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("clipboard_history.json")
    }()

    private init() {}

    func start() {
        loadPersistedIfEnabled()
        lastChangeCount = NSPasteboard.general.changeCount
        installPowerObservers()
        startCoalescedTimer()
    }

    func stop() {
        stopTimer()
        for obs in lockObservers {
            DistributedNotificationCenter.default().removeObserver(obs)
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        lockObservers.removeAll()
    }

    func syncSettings() {
        if TarganStore.shared.settings.enableClipboard {
            if timer == nil { startCoalescedTimer() }
        } else {
            stopTimer()
        }
        sortAndTrim()
        if TarganStore.shared.settings.clipboardPersistToDisk {
            persistIfEnabled()
        } else {
            try? FileManager.default.removeItem(at: persistURL)
        }
    }

    // MARK: - Coalesced Low-Power Polling

    private func startCoalescedTimer() {
        guard timer == nil, TarganStore.shared.settings.enableClipboard else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        // 0.9s interval with 400ms leeway allows macOS Timer Coalescing to batch CPU wakeups
        t.schedule(deadline: .now() + 0.9, repeating: .milliseconds(900), leeway: .milliseconds(400))
        t.setEventHandler { [weak self] in
            self?.checkPasteboard()
        }
        timer = t
        if !isPausedForSleep {
            t.resume()
        }
    }

    private func stopTimer() {
        guard let t = timer else { return }
        if isPausedForSleep {
            t.resume() // DispatchSourceTimer must be resumed before cancel
            isPausedForSleep = false
        }
        t.cancel()
        timer = nil
    }

    private func pauseForSleep() {
        guard let t = timer, !isPausedForSleep else { return }
        isPausedForSleep = true
        t.suspend()
    }

    private func resumeFromSleep() {
        guard let t = timer, isPausedForSleep else { return }
        isPausedForSleep = false
        lastChangeCount = NSPasteboard.general.changeCount
        t.resume()
    }

    private func installPowerObservers() {
        guard lockObservers.isEmpty else { return }
        let dnc = DistributedNotificationCenter.default()
        let ws = NSWorkspace.shared.notificationCenter

        let o1 = dnc.addObserver(forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.pauseForSleep() }
        }
        let o2 = dnc.addObserver(forName: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.resumeFromSleep() }
        }
        let o3 = ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.pauseForSleep() }
        }
        let o4 = ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.resumeFromSleep() }
        }
        lockObservers = [o1, o2, o3, o4]
    }

    // MARK: - Capture & Compression

    private func checkPasteboard() {
        guard TarganStore.shared.settings.enableClipboard else { return }
        let pb = NSPasteboard.general
        let current = pb.changeCount
        guard current != lastChangeCount else { return }
        lastChangeCount = current

        if let ignored = ignoreNextChangeCount, ignored == current {
            ignoreNextChangeCount = nil
            return
        }

        // Ignore transient / concealed password-manager entries
        let types = pb.types ?? []
        if types.contains(NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) ||
           types.contains(NSPasteboard.PasteboardType("org.nspasteboard.TransientType")) {
            return
        }

        // 1. File URL
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let first = urls.first {
            let item = TarganClipboardItem(
                id: UUID(),
                kind: .file,
                previewText: first.lastPathComponent,
                fullText: first.path,
                filePath: first.path,
                imageData: nil,
                timestamp: Date(),
                isPinned: false
            )
            insertItem(item)
            return
        }

        // 2. Text / Link / Code
        if let str = pb.string(forType: .string) {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let kind = Self.classifyText(trimmed)
            let preview = String(trimmed.replacingOccurrences(of: "\n", with: " ").prefix(120))
            let cappedFull = str.count > 64_000 ? String(str.prefix(64_000)) : str
            let item = TarganClipboardItem(
                id: UUID(),
                kind: kind,
                previewText: preview,
                fullText: cappedFull,
                filePath: nil,
                imageData: nil,
                timestamp: Date(),
                isPinned: false
            )
            insertItem(item)
            return
        }

        // 3. Image (downsampled to max 512px PNG to cap RAM usage)
        if let img = NSImage(pasteboard: pb),
           let compressed = Self.downsampleImageToPNG(img, maxDimension: 512) {
            let kb = max(1, compressed.count / 1024)
            let item = TarganClipboardItem(
                id: UUID(),
                kind: .image,
                previewText: "剪贴板图片 (\(Int(img.size.width))×\(Int(img.size.height)) · \(kb) KB)",
                fullText: nil,
                filePath: nil,
                imageData: compressed,
                timestamp: Date(),
                isPinned: false
            )
            insertItem(item)
        }
    }

    static func classifyText(_ text: String) -> TarganClipboardKind {
        if text.hasPrefix("http://") || text.hasPrefix("https://") {
            return .link
        }
        let codeTokens = ["func ", "let ", "const ", "import ", "class ", "struct ", "=>", "sudo ", "git ", "swift ", "{", "};"]
        if codeTokens.contains(where: { text.contains($0) }) {
            return .code
        }
        return .text
    }

    private func insertItem(_ newItem: TarganClipboardItem) {
        // Deduplicate identical text/file entries while preserving pin status
        if let existingIdx = items.firstIndex(where: { existing in
            if let t1 = existing.fullText, let t2 = newItem.fullText {
                return t1 == t2
            }
            return false
        }) {
            var updated = items.remove(at: existingIdx)
            let wasPinned = updated.isPinned
            updated = TarganClipboardItem(
                id: updated.id,
                kind: newItem.kind,
                previewText: newItem.previewText,
                fullText: newItem.fullText,
                filePath: newItem.filePath,
                imageData: newItem.imageData,
                timestamp: Date(),
                isPinned: wasPinned
            )
            items.insert(updated, at: 0)
        } else {
            items.insert(newItem, at: 0)
        }

        sortAndTrim()
        persistIfEnabled()
    }

    private func sortAndTrim() {
        let pinned = items.filter(\.isPinned)
        var unpinned = items.filter { !$0.isPinned }
        let limit = max(10, min(TarganStore.shared.settings.clipboardMaxItems, 200))
        if unpinned.count > limit {
            unpinned = Array(unpinned.prefix(limit))
        }
        items = pinned + unpinned
    }

    // MARK: - User Actions

    func copyToPasteboard(_ item: TarganClipboardItem, autoPaste: Bool = false) {
        let pb = NSPasteboard.general
        pb.clearContents()

        switch item.kind {
        case .file:
            if let path = item.filePath {
                pb.writeObjects([URL(fileURLWithPath: path) as NSURL])
            }
        case .image:
            if let data = item.imageData, let img = NSImage(data: data) {
                pb.writeObjects([img])
            }
        case .text, .link, .code:
            if let text = item.fullText {
                pb.setString(text, forType: .string)
            }
        }

        ignoreNextChangeCount = pb.changeCount
        lastChangeCount = pb.changeCount

        if autoPaste {
            TarganPanelController.shared.restorePreviousAppAndPaste()
        }
    }

    func togglePin(_ item: TarganClipboardItem) {
        guard let idx = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[idx].isPinned.toggle()
        sortAndTrim()
        persistIfEnabled()
    }

    func remove(_ item: TarganClipboardItem) {
        items.removeAll { $0.id == item.id }
        persistIfEnabled()
    }

    func clearUnpinned() {
        items.removeAll { !$0.isPinned }
        persistIfEnabled()
    }

    // MARK: - Persistence & Image Compression

    private func loadPersistedIfEnabled() {
        guard TarganStore.shared.settings.clipboardPersistToDisk,
              let data = try? Data(contentsOf: persistURL),
              let decoded = try? JSONDecoder().decode([TarganClipboardItem].self, from: data) else {
            return
        }
        items = decoded
    }

    private func persistIfEnabled() {
        guard TarganStore.shared.settings.clipboardPersistToDisk else { return }
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: persistURL, options: .atomic)
        }
    }

    private static func downsampleImageToPNG(_ image: NSImage, maxDimension: CGFloat) -> Data? {
        let origSize = image.size
        guard origSize.width > 0, origSize.height > 0 else { return nil }
        let ratio = min(1.0, maxDimension / max(origSize.width, origSize.height))
        let targetW = max(1, Int((origSize.width * ratio).rounded()))
        let targetH = max(1, Int((origSize.height * ratio).rounded()))

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: targetW,
            pixelsHigh: targetH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: targetW, height: targetH))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
