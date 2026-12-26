//
//  TarganGlideEngine.swift
//  TarganBar
//
//  Clean, low-power Windows-style mouse wheel reversal, smooth exponential damping,
//  and side-button shortcut engine:
//  - Unconditionally reverses external mouse wheel when reverseWheel is enabled (Trackpad untouched)
//  - Exponential time-normalized damping synced to on-demand CVDisplayLink (0% idle CPU)
//  - Direct scrollWheelEvent2Source pixel delivery without FixedPt corruption
//  - On-demand side-button CGEventTap
//

import AppKit
import Combine
import CoreGraphics
import CoreVideo
import Foundation
import QuartzCore
import os

// MARK: - Sub-pixel Accumulator & Exponential Filter

private struct GlideSubpixelAccumulator {
    private var remY: Double = 0
    private var remX: Double = 0

    mutating func quantize(y: Double, x: Double) -> (y: Double, x: Double) {
        (consume(y, rem: &remY), consume(x, rem: &remX))
    }

    mutating func reset() {
        remY = 0
        remX = 0
    }

    private func consume(_ delta: Double, rem: inout Double) -> Double {
        let sum = delta + rem
        guard sum.isFinite else {
            rem = 0
            return 0
        }
        let whole = sum.rounded(.towardZero)
        rem = sum - whole
        return whole
    }
}

private final class GlidePeakFilter {
    private var output = (y: 0.0, x: 0.0)
    private var next = (y: 0.0, x: 0.0)
    private var prevScale = 1.0

    @inline(__always)
    func step(input: (y: Double, x: Double), scale: Double) -> (y: Double, x: Double) {
        let ratio = scale / max(0.1, prevScale)
        prevScale = scale
        let curY = next.y * ratio
        let curX = next.x * ratio
        let alpha = -expm1(log1p(-0.23) * scale)
        output = (curY, curX)
        next = (curY + alpha * (input.y - curY), curX + alpha * (input.x - curX))
        return output
    }

    func reset() {
        output = (0, 0)
        next = (0, 0)
        prevScale = 1.0
    }
}

// MARK: - Safe EventTap Wrapper

private final class GlideEventTap {
    typealias Callback = (CGEventTapProxy, CGEventType, CGEvent) -> Unmanaged<CGEvent>?

    private let callback: Callback
    private let lock = NSLock()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var runLoop: CFRunLoop?
    private var restartTimestamps: [CFTimeInterval] = []

    init?(
        location: CGEventTapLocation,
        placement: CGEventTapPlacement,
        options: CGEventTapOptions,
        mask: CGEventMask,
        callback: @escaping Callback
    ) {
        self.callback = callback
        let mainLoop = CFRunLoopGetMain()
        self.runLoop = mainLoop

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let created = CGEvent.tapCreate(
            tap: location,
            place: placement,
            options: options,
            eventsOfInterest: mask,
            callback: { proxy, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let owner = Unmanaged<GlideEventTap>.fromOpaque(userInfo).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    owner.recoverTap()
                    return Unmanaged.passUnretained(event)
                }
                return owner.callback(proxy, type, event)
            },
            userInfo: refcon
        ) else {
            return nil
        }

        guard let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0) else {
            CFMachPortInvalidate(created)
            return nil
        }

        self.tap = created
        self.source = src
        CFRunLoopAddSource(mainLoop, src, .commonModes)
        CGEvent.tapEnable(tap: created, enable: true)
    }

    deinit {
        stop()
    }

    private func recoverTap() {
        lock.lock()
        defer { lock.unlock() }
        let now = CACurrentMediaTime()
        restartTimestamps.removeAll { now - $0 >= 60.0 }
        guard restartTimestamps.count < 3, let tap, CFMachPortIsValid(tap) else { return }
        restartTimestamps.append(now)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    func stop() {
        lock.lock()
        let activeTap = tap
        let activeSrc = source
        let loop = runLoop
        tap = nil
        source = nil
        runLoop = nil
        lock.unlock()

        if let activeTap {
            if CFMachPortIsValid(activeTap) {
                CGEvent.tapEnable(tap: activeTap, enable: false)
                CFMachPortInvalidate(activeTap)
            }
        }
        if let activeSrc {
            if let loop { CFRunLoopRemoveSource(loop, activeSrc, .commonModes) }
            CFRunLoopSourceInvalidate(activeSrc)
        }
    }
}

// MARK: - Core Glide Engine

final class TarganGlideCore {
    static let shared = TarganGlideCore()

    private static let syntheticScrollTag: Int64 = 0x5452474E5343524C
    private static let syntheticButtonTag: Int64 = 0x5452474E42544E

    private static let remoteKeywords = ["screensharingd", "ScreensharingAgent", "ARDAgent", "VirtualMachine", "Parallels", "VMware", "QEMU", "ToDesk", "Sunlogin"]
    private static let remoteBundles: Set<String> = [
        "com.teamviewer.TeamViewer", "com.teamviewer.TeamViewerHost",
        "com.anydesk.anydesk", "com.parsec.www", "tv.parsec.www", "com.rustdesk.RustDesk",
        "com.oray.sunlogin.macclient", "com.youqu.todesk.mac",
        "com.p5sys.jump.mac.viewer", "com.citrix.receiver.icaviewer.mac",
        "com.vmware.horizon", "com.microsoft.rdc.macos",
        "com.realvnc.vncviewer", "com.tigervnc.vncviewer",
        "com.netease.uuremote", "com.parallels.desktop.console",
        "com.vmware.fusion", "com.utmapp.UTM", "com.apple.ScreenSharing",
        "com.valvesoftware.steam", "com.moonlight-stream.Moonlight",
        "com.epicgames.EpicGamesLauncher", "net.battle.app",
        "com.mojang.minecraftlauncher", "com.roblox.RobloxPlayer"
    ]

    private static let syntheticSource: CGEventSource? = {
        let src = CGEventSource(stateID: .hidSystemState)
        src?.userData = TarganGlideCore.syntheticScrollTag
        src?.localEventsSuppressionInterval = 0.0
        src?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitLocalKeyboardEvents, .permitSystemDefinedEvents],
            state: .eventSuppressionStateSuppressionInterval
        )
        return src
    }()

    private var stateLock = os_unfair_lock_s()
    private let postQueue = DispatchQueue(label: "com.targanbar.glide.post", qos: .userInteractive)

    private var settings = TarganMouseSettings()
    private var activeButtons: [Int: TarganMouseAction] = [:]

    private var scrollTap: GlideEventTap?
    private var leftClickTap: GlideEventTap?
    private var buttonTap: GlideEventTap?
    private var consumedButtonsDown: Set<Int> = []
    private var captureLock = os_unfair_lock_s()
    private var buttonCaptureCallback: ((Int) -> Void)?

    // On-demand DisplayLink
    private var displayLink: CVDisplayLink?
    private var lastTickTime: CFTimeInterval = 0

    // Damping state
    private let filter = GlidePeakFilter()
    private var accumulator = GlideSubpixelAccumulator()
    private var curY: Double = 0
    private var curX: Double = 0
    private var bufY: Double = 0
    private var bufX: Double = 0
    private var lastDeltaY: Double = 0
    private var lastDeltaX: Double = 0
    private var shiftHorizontal: Bool = false
    private var decayBase: Double = 0.1
    private var lastInputTime: CFTimeInterval = 0
    private var settleTime: CFTimeInterval?
    private var generation: UInt64 = 0
    private var inputRev: UInt64 = 0
    private var stopScheduled: Bool = false
    private var activeFlags: CGEventFlags = []

    // PID lookup cache
    private var cachedTargetPID: pid_t = 0
    private var cachedTargetBypass: Bool = false
    private var cachedSrcPID: pid_t = 0
    private var cachedSrcRemote: Bool = false

    private(set) var isRunning: Bool = false
    private(set) var displayHz: Double = 60.0

    private init() {}

    func applySettings(_ newSettings: TarganMouseSettings) {
        let btnMap: [Int: TarganMouseAction]
        if newSettings.enableSideButtons {
            btnMap = Dictionary(
                newSettings.buttonRules.filter { $0.isEnabled && $0.buttonNumber >= 2 }.map { ($0.buttonNumber, $0.action) },
                uniquingKeysWith: { _, latest in latest }
            )
        } else {
            btnMap = [:]
        }

        os_unfair_lock_lock(&stateLock)
        settings = newSettings
        activeButtons = btnMap
        os_unfair_lock_unlock(&stateLock)

        if isRunning {
            reconcileButtonTap()
        }
    }

    @discardableResult
    func start() -> Bool {
        if isRunning {
            reconcileButtonTap()
            return true
        }
        guard AXIsProcessTrusted() else { return false }

        let scrollMask = CGEventMask(1 << CGEventType.scrollWheel.rawValue)
        guard let sTap = GlideEventTap(
            location: .cgSessionEventTap,
            placement: .tailAppendEventTap,
            options: .defaultTap,
            mask: scrollMask,
            callback: { [weak self] _, type, event in
                guard let self else { return Unmanaged.passUnretained(event) }
                return self.handleScroll(type: type, event: event)
            }
        ) else {
            stop()
            return false
        }
        scrollTap = sTap

        let leftMask = CGEventMask(1 << CGEventType.leftMouseDown.rawValue)
        leftClickTap = GlideEventTap(
            location: .cgSessionEventTap,
            placement: .tailAppendEventTap,
            options: .listenOnly,
            mask: leftMask,
            callback: { [weak self] _, _, event in
                self?.haltGlideSession()
                return Unmanaged.passUnretained(event)
            }
        )

        prepareDisplayLink()
        isRunning = true
        reconcileButtonTap()
        return true
    }

    func stop() {
        isRunning = false
        haltGlideSession()
        teardownDisplayLink()
        scrollTap?.stop(); scrollTap = nil
        leftClickTap?.stop(); leftClickTap = nil
        buttonTap?.stop(); buttonTap = nil
        consumedButtonsDown.removeAll()
        cachedTargetPID = 0
        cachedTargetBypass = false
    }

    func rebuildDisplayLink() {
        guard isRunning else { return }
        haltGlideSession()
        prepareDisplayLink()
    }

    func setButtonCapture(_ callback: ((Int) -> Void)?) {
        os_unfair_lock_lock(&captureLock)
        buttonCaptureCallback = callback
        os_unfair_lock_unlock(&captureLock)
        if isRunning {
            reconcileButtonTap()
        }
    }

    private func reconcileButtonTap() {
        os_unfair_lock_lock(&stateLock)
        let hasRules = !activeButtons.isEmpty
        os_unfair_lock_unlock(&stateLock)

        os_unfair_lock_lock(&captureLock)
        let capturing = buttonCaptureCallback != nil
        os_unfair_lock_unlock(&captureLock)

        let shouldRun = isRunning && (hasRules || capturing || !consumedButtonsDown.isEmpty)
        if shouldRun {
            guard buttonTap == nil else { return }
            let mask = CGEventMask(1 << CGEventType.otherMouseDown.rawValue)
                | CGEventMask(1 << CGEventType.otherMouseUp.rawValue)
            buttonTap = GlideEventTap(
                location: .cgSessionEventTap,
                placement: .tailAppendEventTap,
                options: .defaultTap,
                mask: mask,
                callback: { [weak self] _, type, event in
                    guard let self else { return Unmanaged.passUnretained(event) }
                    return self.handleOtherMouse(type: type, event: event)
                }
            )
        } else {
            buttonTap?.stop()
            buttonTap = nil
            consumedButtonsDown.removeAll()
        }
    }

    // MARK: - DisplayLink

    private func prepareDisplayLink() {
        teardownDisplayLink()
        var created: CVDisplayLink?
        guard CVDisplayLinkCreateWithActiveCGDisplays(&created) == kCVReturnSuccess, let link = created else {
            displayHz = 60.0
            return
        }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        CVDisplayLinkSetOutputCallback(link, { _, _, _, _, _, ctx in
            guard let ctx else { return kCVReturnSuccess }
            Unmanaged<TarganGlideCore>.fromOpaque(ctx).takeUnretainedValue().onTick()
            return kCVReturnSuccess
        }, refcon)
        displayLink = link

        let period = CVDisplayLinkGetNominalOutputVideoRefreshPeriod(link)
        if period.timeValue != 0 && period.timeScale != 0 {
            let sec = Double(period.timeValue) / Double(period.timeScale)
            displayHz = sec > 0 ? (1.0 / sec) : 60.0
        } else {
            displayHz = 60.0
        }
    }

    private func teardownDisplayLink() {
        if let link = displayLink {
            if CVDisplayLinkIsRunning(link) { CVDisplayLinkStop(link) }
            displayLink = nil
        }
    }

    private func startDisplayLinkIfNeeded() {
        if displayLink == nil { prepareDisplayLink() }
        guard let link = displayLink, !CVDisplayLinkIsRunning(link) else { return }
        os_unfair_lock_lock(&stateLock)
        lastTickTime = 0
        stopScheduled = false
        os_unfair_lock_unlock(&stateLock)
        CVDisplayLinkStart(link)
    }

    private func haltGlideSession() {
        if let link = displayLink, CVDisplayLinkIsRunning(link) {
            CVDisplayLinkStop(link)
        }

        os_unfair_lock_lock(&stateLock)
        generation &+= 1
        inputRev &+= 1
        stopScheduled = true
        curY = 0; curX = 0
        bufY = 0; bufX = 0
        lastDeltaY = 0; lastDeltaX = 0
        settleTime = nil
        filter.reset()
        accumulator.reset()
        os_unfair_lock_unlock(&stateLock)
    }

    // MARK: - Windows Scroll Reversal & Smooth Handling

    private func handleScroll(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        guard type == .scrollWheel else { return Unmanaged.passUnretained(event) }

        if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticScrollTag {
            return Unmanaged.passUnretained(event)
        }
        // Keep Apple Trackpad & Magic Mouse gestures untouched
        if isTrackpadGesture(event) || isRemoteContinuous(event) {
            return Unmanaged.passUnretained(event)
        }

        os_unfair_lock_lock(&stateLock)
        let cfg = settings
        os_unfair_lock_unlock(&stateLock)

        guard cfg.enabled, (cfg.smoothScroll || cfg.reverseWheel) else {
            return Unmanaged.passUnretained(event)
        }

        let targetPID = pid_t(event.getIntegerValueField(.eventTargetUnixProcessID))
        if isRemoteTargetApp(pid: targetPID) {
            return Unmanaged.passUnretained(event)
        }

        var vFix = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        var vPt = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
        var vFixPt = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        var vVal = vPt != 0 ? vPt : (vFixPt != 0 ? vFixPt : Double(vFix))

        var hFix = event.getIntegerValueField(.scrollWheelEventDeltaAxis2)
        var hPt = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2)
        var hFixPt = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2)
        var hVal = hPt != 0 ? hPt : (hFixPt != 0 ? hFixPt : Double(hFix))

        let hasV = vVal != 0
        let hasH = hVal != 0
        guard hasV || hasH else { return Unmanaged.passUnretained(event) }

        // Reverse wheel direction for Windows scroll behavior
        if cfg.reverseWheel {
            if hasV {
                vFix = -vFix; vPt = -vPt; vFixPt = -vFixPt; vVal = -vVal
                event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: vFix)
                event.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: vPt)
                event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: vFixPt)
            }
            if hasH {
                hFix = -hFix; hPt = -hPt; hFixPt = -hFixPt; hVal = -hVal
                event.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: hFix)
                event.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: hPt)
                event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: hFixPt)
            }
        }

        let flags = event.flags
        // Bypass smooth damping when Command/Control zoom modifiers are held
        let isZoomGesture = flags.contains(.maskCommand) || flags.contains(.maskControl)
        guard cfg.smoothScroll, !isZoomGesture, displayLink != nil else {
            return Unmanaged.passUnretained(event)
        }

        let isShiftHoriz = flags.contains(.maskShift) && hasV && !hasH
        let p = cfg.glidePreset.params
        let impulseY = hasV ? (abs(vVal) < p.step ? (vVal > 0 ? p.step : -p.step) : vVal) : 0
        let impulseX = hasH ? (abs(hVal) < p.step ? (hVal > 0 ? p.step : -p.step) : hVal) : 0
        guard impulseY != 0 || impulseX != 0 else {
            return Unmanaged.passUnretained(event)
        }

        let mult = flags.contains(.maskAlternate) ? 4.0 : 1.0
        let durClamped = min(max(p.duration, 0.5), 5.0)
        let decay = max(0.03, 1.0 - (durClamped / 5.2).squareRoot())
        let now = CACurrentMediaTime()

        os_unfair_lock_lock(&stateLock)
        inputRev &+= 1
        stopScheduled = false
        shiftHorizontal = isShiftHoriz
        decayBase = decay
        lastInputTime = now
        settleTime = nil
        activeFlags = flags.subtracting(.maskShift)

        if impulseY * lastDeltaY > 0 {
            bufY += impulseY * p.speed * mult
        } else {
            bufY = impulseY * p.speed * mult
            curY = 0
        }
        if impulseX * lastDeltaX > 0 {
            bufX += impulseX * p.speed * mult
        } else {
            bufX = impulseX * p.speed * mult
            curX = 0
        }
        lastDeltaY = impulseY
        lastDeltaX = impulseX
        os_unfair_lock_unlock(&stateLock)

        startDisplayLinkIfNeeded()
        return nil
    }

    // MARK: - DisplayLink Tick

    private func onTick() {
        let now = CACurrentMediaTime()
        var emitY = 0.0
        var emitX = 0.0
        var shouldEmit = false
        var gen: UInt64 = 0
        var flags: CGEventFlags = []
        var shouldStop = false
        var capturedInRev: UInt64 = 0

        os_unfair_lock_lock(&stateLock)
        guard !stopScheduled else {
            os_unfair_lock_unlock(&stateLock)
            return
        }

        let dt = lastTickTime > 0 ? (now - lastTickTime) : (displayHz > 1 ? 1.0 / displayHz : 1.0 / 60.0)
        lastTickTime = now

        let scale = min(max(dt, 1.0 / 480.0), 0.1) * 60.0
        let frac = -expm1(log1p(-decayBase) * scale)

        let dY = (bufY - curY) * frac
        let dX = (bufX - curX) * frac
        curY += dY
        curX += dX

        let smoothed = filter.step(input: (dY, dX), scale: scale)
        let outY = (shiftHorizontal && smoothed.y != 0 && smoothed.x == 0) ? 0 : smoothed.y
        let outX = (shiftHorizontal && smoothed.y != 0 && smoothed.x == 0) ? smoothed.y : smoothed.x

        let deadZone = 0.85 * scale
        let residual = max(abs(bufY - curY), abs(bufX - curX))
        let outMag = max(abs(outY), abs(outX))

        if outMag > deadZone {
            let q = accumulator.quantize(y: outY, x: outX)
            if q.y != 0 || q.x != 0 {
                emitY = q.y
                emitX = q.x
                shouldEmit = true
                gen = generation
                flags = activeFlags
            }
            settleTime = nil
        } else if residual <= 1.0 && (now - lastInputTime) > 0.12 {
            if let settled = settleTime {
                if now - settled >= 0.06 {
                    shouldStop = true
                    stopScheduled = true
                    capturedInRev = inputRev
                }
            } else {
                settleTime = now
            }
        }
        os_unfair_lock_unlock(&stateLock)

        if shouldEmit {
            postQueue.async { [weak self] in
                self?.postFrame(y: emitY, x: emitX, flags: flags, gen: gen)
            }
        }

        if shouldStop {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                os_unfair_lock_lock(&self.stateLock)
                let valid = self.stopScheduled && self.inputRev == capturedInRev
                os_unfair_lock_unlock(&self.stateLock)
                if valid { self.haltGlideSession() }
            }
        }
    }

    private func postFrame(y: Double, x: Double, flags: CGEventFlags, gen: UInt64) {
        os_unfair_lock_lock(&stateLock)
        let curGen = generation
        os_unfair_lock_unlock(&stateLock)
        guard gen == curGen else { return }

        let wheelY = Int32(y.rounded())
        let wheelX = Int32(x.rounded())
        guard wheelY != 0 || wheelX != 0 else { return }

        guard let ev = CGEvent(
            scrollWheelEvent2Source: Self.syntheticSource,
            units: .pixel,
            wheelCount: 2,
            wheel1: wheelY,
            wheel2: wheelX,
            wheel3: 0
        ) else { return }

        ev.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        ev.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: y)
        ev.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: x)
        ev.setIntegerValueField(.eventSourceUserData, value: Self.syntheticScrollTag)
        if !flags.isEmpty {
            ev.flags = flags
        }
        ev.post(tap: .cgSessionEventTap)
    }

    // MARK: - Side Button Handling

    private func handleOtherMouse(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticButtonTag {
            return Unmanaged.passUnretained(event)
        }
        let btn = Int(event.getIntegerValueField(.mouseEventButtonNumber))
        guard btn >= 2 else { return Unmanaged.passUnretained(event) }

        os_unfair_lock_lock(&captureLock)
        let capture = buttonCaptureCallback
        os_unfair_lock_unlock(&captureLock)

        if let capture {
            if type == .otherMouseDown {
                os_unfair_lock_lock(&captureLock)
                buttonCaptureCallback = nil
                os_unfair_lock_unlock(&captureLock)
                DispatchQueue.main.async { [weak self] in
                    capture(btn)
                    self?.reconcileButtonTap()
                }
            }
            return nil
        }

        if type == .otherMouseUp {
            return consumedButtonsDown.remove(btn) != nil ? nil : Unmanaged.passUnretained(event)
        }
        guard type == .otherMouseDown else { return Unmanaged.passUnretained(event) }

        os_unfair_lock_lock(&stateLock)
        let action = activeButtons[btn]
        os_unfair_lock_unlock(&stateLock)
        guard let action else { return Unmanaged.passUnretained(event) }

        consumedButtonsDown.insert(btn)
        dispatchMouseAction(action)
        return nil
    }

    private func dispatchMouseAction(_ action: TarganMouseAction) {
        guard let src = CGEventSource(stateID: .hidSystemState) else { return }
        let spec = action.keySpec
        if let down = CGEvent(keyboardEventSource: src, virtualKey: spec.keyCode, keyDown: true) {
            down.flags = spec.flags
            down.setIntegerValueField(.eventSourceUserData, value: Self.syntheticButtonTag)
            down.post(tap: .cghidEventTap)
        }
        if let up = CGEvent(keyboardEventSource: src, virtualKey: spec.keyCode, keyDown: false) {
            up.setIntegerValueField(.eventSourceUserData, value: Self.syntheticButtonTag)
            up.post(tap: .cghidEventTap)
        }
    }

    // MARK: - Helpers

    private func isTrackpadGesture(_ event: CGEvent) -> Bool {
        event.getDoubleValueField(.scrollWheelEventMomentumPhase) != 0
            || event.getDoubleValueField(.scrollWheelEventScrollPhase) != 0
            || event.getDoubleValueField(.scrollWheelEventScrollCount) != 0
    }

    private func isRemoteContinuous(_ event: CGEvent) -> Bool {
        guard event.getDoubleValueField(.scrollWheelEventIsContinuous) == 1.0 else { return false }
        let srcPID = pid_t(event.getIntegerValueField(.eventSourceUnixProcessID))
        guard srcPID != 0 else { return false }
        if srcPID != cachedSrcPID {
            cachedSrcPID = srcPID
            cachedSrcRemote = matchesRemoteApp(pid: srcPID)
        }
        return cachedSrcRemote
    }

    private func isRemoteTargetApp(pid: pid_t) -> Bool {
        guard pid > 1 else { return false }
        if pid != cachedTargetPID {
            cachedTargetPID = pid
            cachedTargetBypass = matchesRemoteApp(pid: pid)
        }
        return cachedTargetBypass
    }

    private func matchesRemoteApp(pid: pid_t) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return false }
        if let bid = app.bundleIdentifier, Self.remoteBundles.contains(bid) {
            return true
        }
        if let path = app.executableURL?.path,
           Self.remoteKeywords.contains(where: { path.localizedCaseInsensitiveContains($0) }) {
            return true
        }
        return false
    }
}

// MARK: - MainActor Manager

@MainActor
final class TarganMouseManager: ObservableObject {
    static let shared = TarganMouseManager()

    @Published private(set) var isAuthorized: Bool = AXIsProcessTrusted()
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var isCapturingButton: Bool = false
    @Published private(set) var statusDetail: String = "正在初始化..."

    private let core = TarganGlideCore.shared
    private var cancellables: Set<AnyCancellable> = []
    private var permissionTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var started = false

    private init() {}

    func start() {
        guard !started else {
            sync()
            return
        }
        started = true
        TarganStore.shared.$settings
            .map(\.mouse)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.sync()
            }
            .store(in: &cancellables)

        let ws = NSWorkspace.shared.notificationCenter
        let wake = ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.core.rebuildDisplayLink()
                self?.sync()
            }
        }
        let screen = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.core.rebuildDisplayLink()
            }
        }
        observers = [wake, screen]
        sync()
    }

    func stop() {
        started = false
        permissionTimer?.invalidate()
        permissionTimer = nil
        cancellables.removeAll()
        for obs in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            NotificationCenter.default.removeObserver(obs)
        }
        observers.removeAll()
        core.setButtonCapture(nil)
        isCapturingButton = false
        core.stop()
        isRunning = false
    }

    func beginButtonCapture(onCaptured: @escaping (Int) -> Void) {
        guard isRunning else { return }
        isCapturingButton = true
        core.setButtonCapture { [weak self] buttonNumber in
            Task { @MainActor [weak self] in
                self?.isCapturingButton = false
                onCaptured(buttonNumber)
            }
        }
    }

    func cancelButtonCapture() {
        core.setButtonCapture(nil)
        isCapturingButton = false
    }

    func sync() {
        let trusted = AXIsProcessTrusted()
        if isAuthorized != trusted { isAuthorized = trusted }

        let cfg = TarganStore.shared.settings.mouse
        core.applySettings(cfg)

        let anyActive = cfg.enabled && (cfg.smoothScroll || cfg.reverseWheel || cfg.enableSideButtons)
        if !anyActive {
            core.stop()
            isRunning = false
            statusDetail = "已关闭"
            permissionTimer?.invalidate()
            permissionTimer = nil
            return
        }

        if trusted {
            let ok = core.start()
            isRunning = ok
            if ok {
                statusDetail = "运行中"
                permissionTimer?.invalidate()
                permissionTimer = nil
            } else {
                statusDetail = "事件拦截未生效，请在辅助功能中重新勾选"
                startPermissionPollIfNeeded()
            }
        } else {
            core.stop()
            isRunning = false
            statusDetail = "需要开启辅助功能权限"
            startPermissionPollIfNeeded()
        }
    }

    func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        sync()
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        startPermissionPollIfNeeded()
    }

    private func startPermissionPollIfNeeded() {
        guard permissionTimer == nil else { return }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if AXIsProcessTrusted() { self.sync() }
            }
        }
    }
}
