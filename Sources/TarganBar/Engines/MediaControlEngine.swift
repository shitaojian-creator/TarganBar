//
//  MediaControlEngine.swift
//  TarganBar
//
//  Event-driven dual-channel media & browser audio monitor:
//  1. MediaRemote bridge: captures NowPlaying metadata, artwork, duration, elapsed time,
//     playing state & client app from Chrome, Safari, Arc, Edge, Music, Spotify, etc.
//  2. CoreAudio ProcessObjectList (macOS 14.2+): fallback detector for any active audio
//     output process (e.g. web streams/calls without MediaSession), zero polling.
//

import AppKit
import CoreAudio
import Darwin
import Foundation

// MARK: - MediaRemote Dynamic Bridge

private final class MediaRemoteBridge {
    typealias RegisterFn = @convention(c) (DispatchQueue) -> Void
    typealias UnregisterFn = @convention(c) () -> Void
    typealias GetInfoFn = @convention(c) (DispatchQueue, @escaping @convention(block) (CFDictionary?) -> Void) -> Void
    typealias GetIsPlayingFn = @convention(c) (DispatchQueue, @escaping @convention(block) (Bool) -> Void) -> Void
    typealias GetClientFn = @convention(c) (DispatchQueue, @escaping @convention(block) (UnsafeRawPointer?) -> Void) -> Void
    typealias ClientStrFn = @convention(c) (UnsafeRawPointer) -> Unmanaged<CFString>?
    typealias SendCmdFn = @convention(c) (UInt32, CFDictionary?) -> Bool
    typealias SetElapsedFn = @convention(c) (Double) -> Void

    static let shared = MediaRemoteBridge()

    let isAvailable: Bool
    let registerNotifications: RegisterFn?
    let unregisterNotifications: UnregisterFn?
    let getNowPlayingInfo: GetInfoFn?
    let getIsPlaying: GetIsPlayingFn?
    let getNowPlayingClient: GetClientFn?
    let clientBundleID: ClientStrFn?
    let clientDisplayName: ClientStrFn?
    let sendCommand: SendCmdFn?
    let setElapsedTime: SetElapsedFn?

    let infoDidChangeNotification: Notification.Name
    let isPlayingDidChangeNotification: Notification.Name
    let clientDidChangeNotification: Notification.Name

    private var handle: UnsafeMutableRawPointer?

    private init() {
        let h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY)
        handle = h

        func sym<T>(_ name: String, as type: T.Type) -> T? {
            guard let h, let ptr = dlsym(h, name) else { return nil }
            return unsafeBitCast(ptr, to: type)
        }

        func notifName(_ symbol: String, fallback: String) -> Notification.Name {
            guard let h, let ptr = dlsym(h, symbol),
                  let cfStr = ptr.assumingMemoryBound(to: Unmanaged<CFString>?.self).pointee?.takeUnretainedValue() else {
                return Notification.Name(fallback)
            }
            return Notification.Name(cfStr as String)
        }

        registerNotifications = sym("MRMediaRemoteRegisterForNowPlayingNotifications", as: RegisterFn.self)
        unregisterNotifications = sym("MRMediaRemoteUnregisterForNowPlayingNotifications", as: UnregisterFn.self)
        getNowPlayingInfo = sym("MRMediaRemoteGetNowPlayingInfo", as: GetInfoFn.self)
        getIsPlaying = sym("MRMediaRemoteGetNowPlayingApplicationIsPlaying", as: GetIsPlayingFn.self)
        getNowPlayingClient = sym("MRMediaRemoteGetNowPlayingClient", as: GetClientFn.self)
        clientBundleID = sym("MRNowPlayingClientGetBundleIdentifier", as: ClientStrFn.self)
        clientDisplayName = sym("MRNowPlayingClientGetDisplayName", as: ClientStrFn.self)
        sendCommand = sym("MRMediaRemoteSendCommand", as: SendCmdFn.self)
        setElapsedTime = sym("MRMediaRemoteSetElapsedTime", as: SetElapsedFn.self)

        infoDidChangeNotification = notifName(
            "kMRMediaRemoteNowPlayingInfoDidChangeNotification",
            fallback: "kMRMediaRemoteNowPlayingInfoDidChangeNotification"
        )
        isPlayingDidChangeNotification = notifName(
            "kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
            fallback: "kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification"
        )
        clientDidChangeNotification = notifName(
            "kMRMediaRemoteNowPlayingApplicationDidChangeNotification",
            fallback: "kMRMediaRemoteNowPlayingApplicationDidChangeNotification"
        )

        isAvailable = (getNowPlayingInfo != nil && registerNotifications != nil)
    }
}

// MARK: - Media Control Engine

@MainActor
final class MediaControlEngine: ObservableObject {
    static let shared = MediaControlEngine()

    @Published private(set) var title: String = "未在播放"
    @Published private(set) var artist: String = ""
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var elapsedSeconds: Double = 0
    @Published private(set) var durationSeconds: Double = 0
    @Published private(set) var artwork: NSImage?
    @Published private(set) var sourceAppIcon: NSImage?
    @Published private(set) var activeBundleID: String?

    private struct AudioProcessInfo {
        let name: String
        let bundleID: String
        let icon: NSImage?
    }

    private var dncObservers: [NSObjectProtocol] = []
    private var ncObservers: [NSObjectProtocol] = []
    private var progressTimer: DispatchSourceTimer?
    private let scriptQueue = DispatchQueue(label: "com.targanbar.media.script", qos: .utility)

    private var lastTrackSignature: String = ""
    private var mediaRemoteHasTitle: Bool = false
    private var mediaRemoteIsPlaying: Bool = false
    private var mediaRemoteTitle: String = ""
    private var mediaRemoteArtist: String = ""
    private var mediaRemoteDuration: Double = 0
    private var mediaRemoteElapsed: Double = 0
    private var mediaRemoteArtwork: NSImage?
    private var mediaRemoteBundleID: String?
    private var mediaRemoteClientName: String?

    private var activeAudioApp: AudioProcessInfo?
    private var appIconCache: [String: NSImage] = [:]
    private var pendingPlayState: Bool?
    private var pendingPlayStateDeadline: Date = .distantPast
    private var isFetchingBridge: Bool = false
    private var lastBridgeFetchAt: Date = .distantPast
    private var bridgeRefreshWorkItem: DispatchWorkItem?
    private var progressSyncTick: Int = 0

    // CoreAudio ProcessObjectList listener tracking
    private var trackedProcessObjects: [AudioObjectID] = []
    private var processListListenerBlock: AudioObjectPropertyListenerBlock?
    private var processStateListenerBlock: AudioObjectPropertyListenerBlock?

    private init() {}

    func start() {
        guard dncObservers.isEmpty && ncObservers.isEmpty else { return }

        installMediaRemoteListeners()
        installLegacyPlayerListeners()
        installAudioProcessListeners()

        refreshFromMediaRemote()
        refreshAudioProcessActivity()
    }

    func stop() {
        for obs in dncObservers {
            DistributedNotificationCenter.default().removeObserver(obs)
        }
        dncObservers.removeAll()

        for obs in ncObservers {
            NotificationCenter.default.removeObserver(obs)
        }
        ncObservers.removeAll()

        if MediaRemoteBridge.shared.isAvailable {
            MediaRemoteBridge.shared.unregisterNotifications?()
        }

        removeAudioProcessListeners()
        stopProgressTimer()
    }

    func syncTimerWithVisibility(isOpen: Bool, isMediaTab: Bool) {
        if isOpen && isMediaTab {
            refreshFromMediaRemote()
            refreshAudioProcessActivity()
        }
        updateProgressTimerState(isOpen: isOpen, isMediaTab: isMediaTab)
    }

    private func updateProgressTimerState(isOpen: Bool, isMediaTab: Bool) {
        if isPlaying && isOpen && isMediaTab {
            startProgressTimer()
        } else {
            stopProgressTimer()
        }
    }

    // MARK: - Playback Controls

    func togglePlayPause() {
        let targetState = !isPlaying
        pendingPlayState = targetState
        pendingPlayStateDeadline = Date().addingTimeInterval(0.85)
        isPlaying = targetState
        mediaRemoteIsPlaying = targetState

        let store = TarganStore.shared
        updateProgressTimerState(isOpen: store.isOpen, isMediaTab: store.selectedTab == .home)

        // Prefer explicit Play (0) / Pause (1) MediaRemote command; fall back to Toggle (2)
        let explicitCmd: UInt32 = targetState ? 0 : 1
        let sentMR = (MediaRemoteBridge.shared.sendCommand?(explicitCmd, nil) == true)
            || (MediaRemoteBridge.shared.sendCommand?(2, nil) == true)

        if sentMR {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.refreshFromMediaRemote()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.95) { [weak self] in
                self?.refreshFromMediaRemote()
                self?.refreshAudioProcessActivity()
            }
            return
        }
        if let bid = activeBundleID, (bid == "com.apple.Music" || bid == "com.spotify.client"), isAppRunning(bid) {
            let appName = bid == "com.spotify.client" ? "Spotify" : "Music"
            runAppleScript("tell application \"\(appName)\" to playpause")
        } else {
            sendSystemMediaKey(16) // NX_KEYTYPE_PLAY
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.refreshFromMediaRemote()
        }
    }

    func nextTrack() {
        if MediaRemoteBridge.shared.sendCommand?(4, nil) == true { // kMRNextTrack
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.refreshFromMediaRemote()
            }
            return
        }
        if let bid = activeBundleID, (bid == "com.apple.Music" || bid == "com.spotify.client"), isAppRunning(bid) {
            let appName = bid == "com.spotify.client" ? "Spotify" : "Music"
            runAppleScript("tell application \"\(appName)\" to next track")
        } else {
            sendSystemMediaKey(17) // NX_KEYTYPE_NEXT
        }
    }

    func previousTrack() {
        if MediaRemoteBridge.shared.sendCommand?(5, nil) == true { // kMRPreviousTrack
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.refreshFromMediaRemote()
            }
            return
        }
        if let bid = activeBundleID, (bid == "com.apple.Music" || bid == "com.spotify.client"), isAppRunning(bid) {
            let appName = bid == "com.spotify.client" ? "Spotify" : "Music"
            runAppleScript("tell application \"\(appName)\" to previous track")
        } else {
            sendSystemMediaKey(18) // NX_KEYTYPE_PREVIOUS
        }
    }

    func seek(to seconds: Double) {
        elapsedSeconds = max(0, min(seconds, durationSeconds))
        if let setElapsed = MediaRemoteBridge.shared.setElapsedTime {
            setElapsed(elapsedSeconds)
            return
        }
        guard let bid = activeBundleID, (bid == "com.apple.Music" || bid == "com.spotify.client"), isAppRunning(bid) else {
            return
        }
        let appName = bid == "com.spotify.client" ? "Spotify" : "Music"
        runAppleScript("tell application \"\(appName)\" to set player position to \(Int(elapsedSeconds))")
    }

    // MARK: - MediaRemote Integration (Chrome / Safari / Arc / Native)

    private func installMediaRemoteListeners() {
        let mr = MediaRemoteBridge.shared
        guard mr.isAvailable else { return }
        mr.registerNotifications?(DispatchQueue.main)

        let nc = NotificationCenter.default
        let names = [
            mr.infoDidChangeNotification,
            mr.isPlayingDidChangeNotification,
            mr.clientDidChangeNotification
        ]
        for name in names {
            let obs = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshFromMediaRemote()
                }
            }
            ncObservers.append(obs)
        }
    }

    private func refreshFromMediaRemote() {
        let mr = MediaRemoteBridge.shared
        guard mr.isAvailable else { return }

        let group = DispatchGroup()
        var info: [String: Any] = [:]
        var playing = false
        var clientBID: String?
        var clientName: String?

        if let getInfo = mr.getNowPlayingInfo {
            group.enter()
            getInfo(DispatchQueue.main) { cfDict in
                info = (cfDict as? [String: Any]) ?? [:]
                group.leave()
            }
        }

        if let getIsPlaying = mr.getIsPlaying {
            group.enter()
            getIsPlaying(DispatchQueue.main) { state in
                playing = state
                group.leave()
            }
        }

        if let getClient = mr.getNowPlayingClient {
            group.enter()
            getClient(DispatchQueue.main) { clientPtr in
                if let ptr = clientPtr {
                    clientBID = mr.clientBundleID?(ptr)?.takeUnretainedValue() as String?
                    clientName = mr.clientDisplayName?(ptr)?.takeUnretainedValue() as String?
                }
                group.leave()
            }
        }

        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            if info.isEmpty && (clientBID == nil || clientBID?.isEmpty == true) {
                self.scheduleBridgeFetch(delay: 0)
            } else {
                self.applyMediaRemoteSnapshot(
                    info: info,
                    playing: playing,
                    clientBundleID: clientBID,
                    clientName: clientName
                )
            }
        }
    }

    private func scheduleBridgeFetch(delay: TimeInterval) {
        bridgeRefreshWorkItem?.cancel()
        if delay <= 0.01 {
            bridgeRefreshWorkItem = nil
            fetchViaPlatformBridge()
            return
        }
        let work = DispatchWorkItem { [weak self] in
            self?.bridgeRefreshWorkItem = nil
            self?.fetchViaPlatformBridge()
        }
        bridgeRefreshWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func fetchViaPlatformBridge() {
        let now = Date()
        guard !isFetchingBridge, now.timeIntervalSince(lastBridgeFetchAt) >= 0.20 else { return }
        isFetchingBridge = true
        lastBridgeFetchAt = now

        let needArtwork = (mediaRemoteArtwork == nil)
        let jxa = """
        ObjC.import('Foundation');
        const bundle = $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework');
        bundle.load;
        const cls = $.NSClassFromString('MRNowPlayingRequest');
        const player = cls ? cls.localNowPlayingPlayerPath : null;
        const item = cls ? cls.localNowPlayingItem : null;
        const m = item ? item.metadata : null;
        let artB64 = "";
        if (\(needArtwork ? "true" : "false") && m && m.artworkAvailable && item && item.artwork && item.artwork.imageData) {
            const d = item.artwork.imageData;
            if (d.length > 0 && d.length <= 2000000) {
                artB64 = ObjC.unwrap(d.base64EncodedStringWithOptions(0));
            }
        }
        const rate = m ? Number(m.playbackRate || 0) : 0;
        const result = {
            bundleID: (player && player.client && player.client.bundleIdentifier) ? ObjC.unwrap(player.client.bundleIdentifier) : "",
            clientName: (player && player.client && player.client.displayName) ? ObjC.unwrap(player.client.displayName) : "",
            title: (m && m.title) ? ObjC.unwrap(m.title) : "",
            artist: (m && m.trackArtistName) ? ObjC.unwrap(m.trackArtistName) : "",
            album: (m && m.albumName) ? ObjC.unwrap(m.albumName) : "",
            duration: m ? Number(m.duration || 0) : 0,
            elapsed: m ? Number(m.calculatedPlaybackPosition || m.elapsedTime || 0) : 0,
            rate: rate,
            isPlaying: rate > 0.01,
            artworkBase64: artB64
        };
        JSON.stringify(result);
        """

        scriptQueue.async { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-l", "JavaScript", "-e", jxa]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = FileHandle.nullDevice

            var parsed: MediaBridgeSnapshot?
            do {
                try proc.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                if proc.terminationStatus == 0 {
                    parsed = Self.parseBridgeSnapshot(from: data)
                }
            } catch {
                parsed = nil
            }

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isFetchingBridge = false
                guard let snap = parsed else { return }
                var syntheticInfo: [String: Any] = [:]
                if !snap.title.isEmpty {
                    syntheticInfo["kMRMediaRemoteNowPlayingInfoTitle"] = snap.title
                    syntheticInfo["kMRMediaRemoteNowPlayingInfoArtist"] = snap.artist
                    syntheticInfo["kMRMediaRemoteNowPlayingInfoAlbum"] = snap.album
                    syntheticInfo["kMRMediaRemoteNowPlayingInfoDuration"] = NSNumber(value: snap.duration)
                    syntheticInfo["kMRMediaRemoteNowPlayingInfoElapsedTime"] = NSNumber(value: snap.elapsed)
                    syntheticInfo["kMRMediaRemoteNowPlayingInfoPlaybackRate"] = NSNumber(value: snap.rate)
                    syntheticInfo["kMRMediaRemoteNowPlayingInfoTimestamp"] = Date()
                    if !snap.artworkBase64.isEmpty, let artData = Data(base64Encoded: snap.artworkBase64) {
                        syntheticInfo["kMRMediaRemoteNowPlayingInfoArtworkData"] = artData
                    }
                }
                self.applyMediaRemoteSnapshot(
                    info: syntheticInfo,
                    playing: snap.isPlaying,
                    clientBundleID: snap.bundleID.isEmpty ? nil : snap.bundleID,
                    clientName: snap.clientName.isEmpty ? nil : snap.clientName
                )
            }
        }
    }

    private func applyMediaRemoteSnapshot(
        info: [String: Any],
        playing: Bool,
        clientBundleID: String?,
        clientName: String?
    ) {
        let bid = clientBundleID ?? ""
        let cName = clientName ?? ""
        if Self.isIgnoredAudioApp(bundleID: bid, appName: cName) {
            mediaRemoteHasTitle = false
            mediaRemoteIsPlaying = false
            mediaRemoteTitle = ""
            mediaRemoteArtist = ""
            mediaRemoteDuration = 0
            mediaRemoteElapsed = 0
            mediaRemoteArtwork = nil
            mediaRemoteBundleID = nil
            mediaRemoteClientName = nil
            reconcileDisplayState()
            return
        }

        let rawTitle = (info["kMRMediaRemoteNowPlayingInfoTitle"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawArtist = (info["kMRMediaRemoteNowPlayingInfoArtist"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawAlbum = (info["kMRMediaRemoteNowPlayingInfoAlbum"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawDuration = (info["kMRMediaRemoteNowPlayingInfoDuration"] as? NSNumber)?.doubleValue ?? 0
        let rawElapsed = (info["kMRMediaRemoteNowPlayingInfoElapsedTime"] as? NSNumber)?.doubleValue ?? 0
        let rate = (info["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? NSNumber)?.doubleValue ?? (playing ? 1.0 : 0.0)
        let ts = info["kMRMediaRemoteNowPlayingInfoTimestamp"] as? Date
        let artData = info["kMRMediaRemoteNowPlayingInfoArtworkData"] as? Data

        let isEffectivePlaying = playing || (rate > 0.01 && !rawTitle.isEmpty)
        mediaRemoteHasTitle = !rawTitle.isEmpty
        mediaRemoteIsPlaying = isEffectivePlaying
        mediaRemoteTitle = rawTitle
        mediaRemoteArtist = !rawArtist.isEmpty ? rawArtist : rawAlbum
        mediaRemoteDuration = rawDuration > 0 ? rawDuration : 0
        mediaRemoteElapsed = Self.computeLiveElapsed(
            baseElapsed: rawElapsed,
            duration: mediaRemoteDuration,
            playbackRate: rate,
            timestamp: ts,
            isPlaying: isEffectivePlaying
        )
        mediaRemoteBundleID = clientBundleID
        mediaRemoteClientName = clientName

        let sig = "\(clientBundleID ?? "")|\(rawTitle)|\(rawArtist)"
        if let artData, let downsampled = Self.downsampleArtwork(artData, maxSide: 160) {
            mediaRemoteArtwork = downsampled
        } else if sig != lastTrackSignature {
            mediaRemoteArtwork = nil
        }
        lastTrackSignature = sig

        reconcileDisplayState()
    }

    // MARK: - CoreAudio Process Audio Activity (Zero-Polling Fallback for All Apps/Browsers)

    private func installAudioProcessListeners() {
        guard #available(macOS 14.2, *) else { return }

        var listAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let listBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.refreshAudioProcessActivity()
            }
        }
        processListListenerBlock = listBlock
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &listAddr, DispatchQueue.main, listBlock)

        let stateBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.refreshAudioProcessActivity()
            }
        }
        processStateListenerBlock = stateBlock
    }

    private func refreshAudioProcessActivity() {
        guard #available(macOS 14.2, *) else { return }

        var listAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &listAddr, 0, nil, &size) == noErr,
              size > 0 else {
            activeAudioApp = nil
            reconcileDisplayState()
            return
        }

        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var objs = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &listAddr, 0, nil, &size, &objs) == noErr else {
            return
        }

        // Maintain per-process running-output listeners without leaking stale object IDs
        let newSet = Set(objs)
        var runAddr = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyIsRunningOutput,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        if let stateBlock = processStateListenerBlock {
            for old in trackedProcessObjects where !newSet.contains(old) {
                AudioObjectRemovePropertyListenerBlock(old, &runAddr, DispatchQueue.main, stateBlock)
            }
            let existingSet = Set(trackedProcessObjects)
            for obj in objs where !existingSet.contains(obj) {
                AudioObjectAddPropertyListenerBlock(obj, &runAddr, DispatchQueue.main, stateBlock)
            }
        }
        trackedProcessObjects = objs

        // Inspect which user-facing app is actively outputting audio
        let myPID = ProcessInfo.processInfo.processIdentifier
        let ignoredDaemonPrefixes = [
            "com.apple.mediaremoted",
            "com.apple.audiomxd",
            "com.apple.audio",
            "systemsoundserverd",
            "com.apple.accessibility"
        ]

        var pidAddr = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyPID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var bidAddr = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyBundleID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var candidates: [AudioProcessInfo] = []
        for obj in objs {
            var running: UInt32 = 0
            var rSize = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(obj, &runAddr, 0, nil, &rSize, &running) == noErr, running != 0 else {
                continue
            }

            var pid: pid_t = 0
            var pSize = UInt32(MemoryLayout<pid_t>.size)
            _ = AudioObjectGetPropertyData(obj, &pidAddr, 0, nil, &pSize, &pid)
            if pid == myPID || pid <= 0 { continue }

            var cfBid: Unmanaged<CFString>?
            var bSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            _ = AudioObjectGetPropertyData(obj, &bidAddr, 0, nil, &bSize, &cfBid)
            let rawBID = (cfBid?.takeRetainedValue() as String?) ?? ""
            if ignoredDaemonPrefixes.contains(where: { rawBID.hasPrefix($0) }) { continue }

            if let resolved = resolveHostApp(pid: pid, fallbackBundleID: rawBID),
               !Self.isIgnoredAudioApp(bundleID: resolved.bundleID, appName: resolved.name),
               Self.mediaFallbackPriority(bundleID: resolved.bundleID, appName: resolved.name) > 0 {
                candidates.append(resolved)
            }
        }

        var detected: AudioProcessInfo?
        if let best = Self.selectBestAudioCandidate(candidates.map { ($0.name, $0.bundleID) }) {
            detected = candidates.first(where: { $0.bundleID == best.bundleID && $0.name == best.name })
        }

        let prevBundleID = activeAudioApp?.bundleID
        activeAudioApp = detected
        reconcileDisplayState()
        if prevBundleID != detected?.bundleID || detected != nil || mediaRemoteHasTitle {
            scheduleBridgeFetch(delay: 0.25)
        }
    }

    private func removeAudioProcessListeners() {
        guard #available(macOS 14.2, *) else { return }
        if let listBlock = processListListenerBlock {
            var listAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyProcessObjectList,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &listAddr, DispatchQueue.main, listBlock)
            processListListenerBlock = nil
        }
        if let stateBlock = processStateListenerBlock {
            var runAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningOutput,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            for obj in trackedProcessObjects {
                AudioObjectRemovePropertyListenerBlock(obj, &runAddr, DispatchQueue.main, stateBlock)
            }
            processStateListenerBlock = nil
        }
        trackedProcessObjects.removeAll()
    }

    // MARK: - Unified State Reconciliation

    private func reconcileDisplayState() {
        let sameClientAsAudio = (mediaRemoteBundleID != nil && mediaRemoteBundleID == activeAudioApp?.bundleID)
        let mrPriority = Self.mediaFallbackPriority(
            bundleID: mediaRemoteBundleID ?? "",
            appName: mediaRemoteClientName ?? ""
        )
        let audioPriority = activeAudioApp.map {
            Self.mediaFallbackPriority(bundleID: $0.bundleID, appName: $0.name)
        } ?? 0

        // Priority: Controllable MediaRemote playback > Higher-priority MediaPlayer CoreAudio > Idle
        if mediaRemoteHasTitle && (mediaRemoteIsPlaying || activeAudioApp == nil || sameClientAsAudio || mrPriority >= audioPriority) {
            // Trust MediaRemote's authoritative playing state so pausing doesn't flip back to "playing"
            // while CoreAudio output streams take 2-5 seconds to wind down.
            var resolvedPlaying = mediaRemoteIsPlaying
            if let pending = pendingPlayState {
                if resolvedPlaying == pending || Date() >= pendingPlayStateDeadline {
                    pendingPlayState = nil
                } else {
                    resolvedPlaying = pending
                }
            }
            isPlaying = resolvedPlaying
            title = mediaRemoteTitle
            let resolvedClientName = mediaRemoteClientName
                ?? activeAudioApp?.name
                ?? displayName(forBundleID: mediaRemoteBundleID)
            artist = !mediaRemoteArtist.isEmpty ? mediaRemoteArtist : (resolvedClientName ?? "")
            durationSeconds = mediaRemoteDuration
            elapsedSeconds = mediaRemoteElapsed
            artwork = mediaRemoteArtwork
            activeBundleID = mediaRemoteBundleID ?? activeAudioApp?.bundleID

            if let bid = activeBundleID {
                sourceAppIcon = iconForBundleID(bid) ?? activeAudioApp?.icon
            } else {
                sourceAppIcon = activeAudioApp?.icon
            }
        } else if let app = activeAudioApp {
            var resolvedPlaying = true
            if let pending = pendingPlayState {
                if Date() >= pendingPlayStateDeadline {
                    pendingPlayState = nil
                } else {
                    resolvedPlaying = pending
                }
            }
            isPlaying = resolvedPlaying
            title = "\(app.name) 正在播放音频"
            artist = "系统音频活动"
            durationSeconds = 0
            elapsedSeconds = 0
            artwork = nil
            sourceAppIcon = app.icon
            activeBundleID = app.bundleID
        } else {
            pendingPlayState = nil
            isPlaying = false
            title = "未在播放"
            artist = ""
            durationSeconds = 0
            elapsedSeconds = 0
            artwork = nil
            sourceAppIcon = nil
            activeBundleID = nil
        }

        let store = TarganStore.shared
        updateProgressTimerState(isOpen: store.isOpen, isMediaTab: store.selectedTab == .home)
    }

    // MARK: - Legacy Music & Spotify Listeners (Fallback if MediaRemote unavailable)

    private func installLegacyPlayerListeners() {
        let dnc = DistributedNotificationCenter.default()
        let musicObs = dnc.addObserver(
            forName: NSNotification.Name("com.apple.Music.playerInfo"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshFromMediaRemote()
            }
        }
        let spotifyObs = dnc.addObserver(
            forName: NSNotification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshFromMediaRemote()
            }
        }
        dncObservers = [musicObs, spotifyObs]
    }

    // MARK: - Timers & Pure Helpers

    private func startProgressTimer() {
        guard progressTimer == nil else { return }
        progressSyncTick = 0
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + 1.0, repeating: 1.0, leeway: .milliseconds(250))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.progressSyncTick &+= 1
            if self.isPlaying, self.durationSeconds > 0 {
                self.elapsedSeconds = min(self.durationSeconds, self.elapsedSeconds + 1.0)
            }
            if self.progressSyncTick % 3 == 0 {
                self.refreshFromMediaRemote()
            }
        }
        progressTimer = t
        t.resume()
    }

    private func stopProgressTimer() {
        progressTimer?.cancel()
        progressTimer = nil
    }

    private func resolveHostApp(pid: pid_t, fallbackBundleID: String) -> AudioProcessInfo? {
        if let app = NSRunningApplication(processIdentifier: pid),
           app.activationPolicy == .regular,
           let name = app.localizedName {
            let bid = app.bundleIdentifier ?? fallbackBundleID
            return AudioProcessInfo(name: name, bundleID: bid, icon: app.icon)
        }

        var pathBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        if proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count)) > 0 {
            let execPath = String(cString: pathBuf)
            if let appPath = Self.resolveAppBundlePath(fromExecutablePath: execPath) {
                let name = FileManager.default.displayName(atPath: appPath).replacingOccurrences(of: ".app", with: "")
                let bid = Bundle(path: appPath)?.bundleIdentifier ?? fallbackBundleID
                let icon = cachedIcon(forAppPath: appPath)
                return AudioProcessInfo(name: name, bundleID: bid, icon: icon)
            }
        }

        if !fallbackBundleID.isEmpty,
           let name = displayName(forBundleID: fallbackBundleID) {
            return AudioProcessInfo(name: name, bundleID: fallbackBundleID, icon: iconForBundleID(fallbackBundleID))
        }
        return nil
    }

    private func displayName(forBundleID bid: String?) -> String? {
        guard let bid, !bid.isEmpty else { return nil }
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bid).first,
           let name = app.localizedName {
            return name
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return nil
    }

    private func iconForBundleID(_ bid: String) -> NSImage? {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
            return cachedIcon(forAppPath: url.path)
        }
        return nil
    }

    private func cachedIcon(forAppPath path: String) -> NSImage {
        if let cached = appIconCache[path] { return cached }
        if appIconCache.count >= 12 { appIconCache.removeAll() }
        let img = targanRasterizedIcon(forFile: path, pointSize: 36)
        appIconCache[path] = img
        return img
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

    // MARK: - Testable Pure Helpers

    nonisolated static func computeLiveElapsed(
        baseElapsed: Double,
        duration: Double,
        playbackRate: Double,
        timestamp: Date?,
        now: Date = Date(),
        isPlaying: Bool
    ) -> Double {
        let clampedBase = max(0, baseElapsed)
        var result = clampedBase
        if isPlaying, playbackRate > 0, let ts = timestamp {
            let delta = max(0, now.timeIntervalSince(ts))
            result = clampedBase + delta * playbackRate
        }
        if duration > 0 {
            return min(duration, max(0, result))
        }
        return max(0, result)
    }

    nonisolated static func parseBridgeSnapshot(from data: Data) -> MediaBridgeSnapshot? {
        guard !data.isEmpty else { return nil }
        return try? JSONDecoder().decode(MediaBridgeSnapshot.self, from: data)
    }

    nonisolated static func resolveAppBundlePath(fromExecutablePath path: String) -> String? {
        guard let range = path.range(of: ".app/") else { return nil }
        return String(path[..<range.upperBound].dropLast())
    }

    nonisolated static func isIgnoredAudioApp(bundleID: String, appName: String) -> Bool {
        let bid = bundleID.lowercased()
        let name = appName.lowercased()
        let ignoredKeywords = [
            "uu", "uuremote", "uu远程", "netease.uu",
            "sunlogin", "oray", "向日葵",
            "todesk", "parsec", "teamviewer", "anydesk",
            "moonlight", "rustdesk", "jumpdesktop",
            "blackhole", "loopback", "soundsource", "rogueamoeba"
        ]
        if ignoredKeywords.contains(where: { bid.contains($0) || name.contains($0) }) {
            return true
        }
        return false
    }

    /// Priority for CoreAudio active-output fallback:
    /// 3 = Dedicated Music Players (NetEase Cloud Music, Apple Music, Spotify, QQ Music...)
    /// 2 = Dedicated Video/Podcast Players (IINA, VLC, Infuse, QuickTime, Bilibili...)
    /// 1 = Web Browsers (Chrome, Safari, Arc, Edge, Firefox...)
    /// 0 = Non-media apps (ignored in media HUD)
    nonisolated static func mediaFallbackPriority(bundleID: String, appName: String) -> Int {
        if isIgnoredAudioApp(bundleID: bundleID, appName: appName) { return 0 }
        let bid = bundleID.lowercased()
        let name = appName.lowercased()

        let musicKeys = [
            "com.apple.music", "com.spotify.client",
            "com.netease.163music", "neteasemusic", "网易云",
            "com.tencent.qqmusic", "qqmusic", "qq音乐",
            "kugou", "酷狗", "soda", "汽水音乐", "yesplaymusic",
            "tidal", "qobuz", "audirvana", "foobar2000"
        ]
        if musicKeys.contains(where: { bid.contains($0) || name.contains($0) }) {
            return 3
        }

        let videoKeys = [
            "iina", "vlc", "infuse", "quicktime", "bilibili", "哔哩哔哩",
            "potplayer", "elmedia", "mpv", "podcasts", "播客"
        ]
        if videoKeys.contains(where: { bid.contains($0) || name.contains($0) }) {
            return 2
        }

        let browserKeys = [
            "com.google.chrome", "com.apple.safari", "company.thebrowser.browser",
            "com.microsoft.edgemac", "org.mozilla.firefox", "com.brave.browser",
            "com.vivaldi.vivaldi", "com.operasoftware.opera", "zen", "orion", "chromium"
        ]
        if browserKeys.contains(where: { bid.contains($0) || name.contains($0) }) {
            return 1
        }
        return 0
    }

    nonisolated static func selectBestAudioCandidate(
        _ candidates: [(name: String, bundleID: String)]
    ) -> (name: String, bundleID: String)? {
        candidates
            .filter { mediaFallbackPriority(bundleID: $0.bundleID, appName: $0.name) > 0 }
            .max { a, b in
                mediaFallbackPriority(bundleID: a.bundleID, appName: a.name) <
                    mediaFallbackPriority(bundleID: b.bundleID, appName: b.name)
            }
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

struct MediaBridgeSnapshot: Decodable, Equatable {
    let bundleID: String
    let clientName: String
    let title: String
    let artist: String
    let album: String
    let duration: Double
    let elapsed: Double
    let rate: Double
    let isPlaying: Bool
    let artworkBase64: String
}
