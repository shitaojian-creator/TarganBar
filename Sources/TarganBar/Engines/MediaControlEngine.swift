//
//  MediaControlEngine.swift
//  TarganBar
//
//  Zero-child-process media controller:
//  - Subscribes to Apple Music & Spotify DistributedNotifications (0 polling when idle/paused)
//  - Falls back to native HID system media keys (Play/Next/Previous) for web browsers & other players
//

import AppKit
import Foundation

@MainActor
final class MediaControlEngine: ObservableObject {
    static let shared = MediaControlEngine()

    @Published private(set) var title: String = "未在播放"
    @Published private(set) var artist: String = "支持 Apple Music / Spotify / 全局媒体键"
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var elapsedSeconds: Double = 0
    @Published private(set) var durationSeconds: Double = 0
    @Published private(set) var artwork: NSImage?
    @Published private(set) var activeBundleID: String?

    private var observers: [NSObjectProtocol] = []
    private var progressTimer: DispatchSourceTimer?
    private let scriptQueue = DispatchQueue(label: "com.targanbar.media.script", qos: .utility)
    private var lastTrackSignature: String = ""

    private init() {}

    func start() {
        guard observers.isEmpty else { return }
        let dnc = DistributedNotificationCenter.default()

        let musicObs = dnc.addObserver(
            forName: NSNotification.Name("com.apple.Music.playerInfo"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let info = note.userInfo
            Task { @MainActor [weak self] in
                self?.handlePlayerNotification(bundleID: "com.apple.Music", userInfo: info)
            }
        }

        let spotifyObs = dnc.addObserver(
            forName: NSNotification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let info = note.userInfo
            Task { @MainActor [weak self] in
                self?.handlePlayerNotification(bundleID: "com.spotify.client", userInfo: info)
            }
        }

        observers = [musicObs, spotifyObs]
        probeRunningNativePlayerOnce()
    }

    func stop() {
        for obs in observers {
            DistributedNotificationCenter.default().removeObserver(obs)
        }
        observers.removeAll()
        stopProgressTimer()
    }

    func syncTimerWithVisibility(isOpen: Bool, isMediaTab: Bool) {
        if isPlaying && isOpen && isMediaTab {
            startProgressTimer()
        } else {
            stopProgressTimer()
        }
    }

    // MARK: - Playback Controls

    func togglePlayPause() {
        if let bid = activeBundleID, isAppRunning(bid) {
            let appName = bid == "com.spotify.client" ? "Spotify" : "Music"
            runAppleScript("tell application \"\(appName)\" to playpause")
            isPlaying.toggle()
        } else {
            sendSystemMediaKey(16) // NX_KEYTYPE_PLAY
            isPlaying.toggle()
        }
    }

    func nextTrack() {
        if let bid = activeBundleID, isAppRunning(bid) {
            let appName = bid == "com.spotify.client" ? "Spotify" : "Music"
            runAppleScript("tell application \"\(appName)\" to next track")
        } else {
            sendSystemMediaKey(17) // NX_KEYTYPE_NEXT
        }
    }

    func previousTrack() {
        if let bid = activeBundleID, isAppRunning(bid) {
            let appName = bid == "com.spotify.client" ? "Spotify" : "Music"
            runAppleScript("tell application \"\(appName)\" to previous track")
        } else {
            sendSystemMediaKey(18) // NX_KEYTYPE_PREVIOUS
        }
    }

    func seek(to seconds: Double) {
        elapsedSeconds = max(0, min(seconds, durationSeconds))
        guard let bid = activeBundleID, isAppRunning(bid) else { return }
        let appName = bid == "com.spotify.client" ? "Spotify" : "Music"
        runAppleScript("tell application \"\(appName)\" to set player position to \(Int(elapsedSeconds))")
    }

    // MARK: - Event Handling

    private func handlePlayerNotification(bundleID: String, userInfo: [AnyHashable: Any]?) {
        guard let info = userInfo else { return }
        let stateStr = (info["Player State"] as? String) ?? ""
        let newTitle = (info["Name"] as? String) ?? ""
        let newArtist = (info["Artist"] as? String) ?? ""

        if stateStr.caseInsensitiveCompare("Stopped") == .orderedSame {
            isPlaying = false
            stopProgressTimer()
            return
        }

        activeBundleID = bundleID
        isPlaying = (stateStr.caseInsensitiveCompare("Playing") == .orderedSame)

        if !newTitle.isEmpty {
            title = newTitle
            artist = newArtist.isEmpty ? (bundleID == "com.spotify.client" ? "Spotify" : "Apple Music") : newArtist
        }

        if let totalMs = info["Total Time"] as? NSNumber {
            // Music sends milliseconds; Spotify sends seconds or ms depending on version
            let raw = totalMs.doubleValue
            durationSeconds = raw > 1000 ? (raw / 1000.0) : raw
        }

        let sig = "\(bundleID)|\(newTitle)|\(newArtist)"
        if sig != lastTrackSignature && !newTitle.isEmpty {
            lastTrackSignature = sig
            elapsedSeconds = 0
            fetchArtworkAndPosition(for: bundleID)
        }

        let store = TarganStore.shared
        syncTimerWithVisibility(isOpen: store.isOpen, isMediaTab: store.selectedTab == .home)
    }

    private func probeRunningNativePlayerOnce() {
        if isAppRunning("com.apple.Music") {
            fetchTrackSnapshot(for: "com.apple.Music")
        } else if isAppRunning("com.spotify.client") {
            fetchTrackSnapshot(for: "com.spotify.client")
        }
    }

    private func fetchTrackSnapshot(for bundleID: String) {
        let appName = bundleID == "com.spotify.client" ? "Spotify" : "Music"
        let src = """
        tell application "\(appName)"
            if player state is not stopped then
                set tName to name of current track
                set tArtist to artist of current track
                set tDur to duration of current track
                set tPos to player position
                set tState to (player state as string)
                return tState & "||" & tName & "||" & tArtist & "||" & (tDur as string) & "||" & (tPos as string)
            end if
        end tell
        """
        scriptQueue.async { [weak self] in
            guard let script = NSAppleScript(source: src) else { return }
            var err: NSDictionary?
            let res = script.executeAndReturnError(&err)
            guard err == nil, let raw = res.stringValue else { return }
            let parts = raw.components(separatedBy: "||")
            guard parts.count >= 5 else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.activeBundleID = bundleID
                self.isPlaying = parts[0].localizedCaseInsensitiveContains("playing")
                self.title = parts[1]
                self.artist = parts[2]
                let dur = Double(parts[3]) ?? 0
                self.durationSeconds = (bundleID == "com.spotify.client" && dur > 1000) ? dur / 1000.0 : dur
                self.elapsedSeconds = Double(parts[4]) ?? 0
                self.fetchArtworkAndPosition(for: bundleID)
            }
        }
    }

    private func fetchArtworkAndPosition(for bundleID: String) {
        if bundleID == "com.apple.Music" {
            let src = """
            tell application "Music"
                if player state is not stopped then
                    set tPos to player position
                    set rawArt to raw data of artwork 1 of current track
                    return {tPos, rawArt}
                end if
            end tell
            """
            scriptQueue.async { [weak self] in
                guard let script = NSAppleScript(source: src) else { return }
                var err: NSDictionary?
                let desc = script.executeAndReturnError(&err)
                guard err == nil, desc.numberOfItems >= 2 else { return }
                let pos = desc.atIndex(1)?.doubleValue ?? 0
                let imgData = desc.atIndex(2)?.data
                let downsampled = imgData.flatMap { Self.downsampleArtwork($0, maxSide: 160) }
                Task { @MainActor [weak self] in
                    self?.elapsedSeconds = pos
                    if let downsampled {
                        self?.artwork = downsampled
                    }
                }
            }
        } else if bundleID == "com.spotify.client" {
            let src = """
            tell application "Spotify"
                if player state is not stopped then
                    return {player position, artwork url of current track}
                end if
            end tell
            """
            scriptQueue.async { [weak self] in
                guard let script = NSAppleScript(source: src) else { return }
                var err: NSDictionary?
                let desc = script.executeAndReturnError(&err)
                guard err == nil, desc.numberOfItems >= 2 else { return }
                let pos = desc.atIndex(1)?.doubleValue ?? 0
                let urlStr = desc.atIndex(2)?.stringValue ?? ""
                Task { @MainActor [weak self] in
                    self?.elapsedSeconds = pos
                }
                if let url = URL(string: urlStr) {
                    var req = URLRequest(url: url, timeoutInterval: 4.0)
                    req.cachePolicy = .returnCacheDataElseLoad
                    URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
                        guard let data, let img = Self.downsampleArtwork(data, maxSide: 160) else { return }
                        Task { @MainActor [weak self] in
                            self?.artwork = img
                        }
                    }.resume()
                }
            }
        }
    }

    private func startProgressTimer() {
        guard progressTimer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + 1.0, repeating: 1.0, leeway: .milliseconds(250))
        t.setEventHandler { [weak self] in
            guard let self, self.isPlaying else { return }
            if self.durationSeconds > 0 {
                self.elapsedSeconds = min(self.durationSeconds, self.elapsedSeconds + 1.0)
            }
        }
        progressTimer = t
        t.resume()
    }

    private func stopProgressTimer() {
        progressTimer?.cancel()
        progressTimer = nil
    }

    private func runAppleScript(_ source: String) {
        scriptQueue.async {
            var err: NSDictionary?
            NSAppleScript(source: source)?.executeAndReturnError(&err)
        }
    }

    private func isAppRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    /// Posts native macOS media key (Play=16, Next=17, Prev=18) for browser/universal control.
    private func sendSystemMediaKey(_ key: Int) {
        func post(down: Bool) {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xa00 : 0xb00)
            let data1 = (key << 16) | ((down ? 0xa : 0xb) << 8)
            if let ev = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            ) {
                ev.cgEvent?.post(tap: .cghidEventTap)
            }
        }
        post(down: true)
        post(down: false)
    }

    private nonisolated static func downsampleArtwork(_ data: Data, maxSide: CGFloat) -> NSImage? {
        guard let image = NSImage(data: data),
              image.size.width > 0,
              image.size.height > 0 else { return nil }
        let ratio = min(1.0, maxSide / max(image.size.width, image.size.height))
        let w = max(1, Int((image.size.width * ratio).rounded()))
        let h = max(1, Int((image.size.height * ratio).rounded()))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()
        let out = NSImage(size: NSSize(width: w, height: h))
        out.addRepresentation(rep)
        return out
    }
}
