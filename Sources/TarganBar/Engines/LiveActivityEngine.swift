//
//  LiveActivityEngine.swift
//  TarganBar
//
//  Pure event-driven Live Activities:
//  - Camera & Microphone privacy via CoreMediaIO & CoreAudio callbacks
//  - Bluetooth connection 3s transient HUD
//  - Power adapter plug/unplug 3s transient HUD via IOKit.ps (0 polling, 0 keyboard hooks)
//

import AppKit
import CoreAudio
import CoreMediaIO
import Foundation
import IOKit.ps

@MainActor
final class LiveActivityEngine: ObservableObject {
    static let shared = LiveActivityEngine()

    @Published private(set) var isCameraActive: Bool = false
    @Published private(set) var isMicrophoneActive: Bool = false
    @Published private(set) var bluetoothHUD: (name: String, battery: String?)? = nil
    @Published private(set) var powerHUD: (text: String, isCharging: Bool)? = nil

    private var bluetoothHUDTimer: DispatchWorkItem?
    private var powerHUDTimer: DispatchWorkItem?
    private var powerRunLoopSource: CFRunLoopSource?
    private var lastOnACPower: Bool?
    private var isStarted = false

    private var trackedCameraIDs: [CMIOObjectID] = []
    private var trackedMicIDs: [AudioDeviceID] = []

    private init() {}

    func start() {
        guard !isStarted else { return }
        isStarted = true
        setupCameraPrivacyListener()
        setupMicPrivacyListener()
        setupPowerListener()
    }

    func stop() {
        bluetoothHUDTimer?.cancel()
        bluetoothHUDTimer = nil
        powerHUDTimer?.cancel()
        powerHUDTimer = nil
        if let src = powerRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
            powerRunLoopSource = nil
        }
    }

    func showBluetoothHUD(deviceName: String, batteryText: String?) {
        bluetoothHUDTimer?.cancel()
        bluetoothHUD = (deviceName, batteryText)
        let work = DispatchWorkItem { [weak self] in
            self?.bluetoothHUD = nil
        }
        bluetoothHUDTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: work)
    }

    private func showPowerHUD(text: String, isCharging: Bool) {
        powerHUDTimer?.cancel()
        powerHUD = (text, isCharging)
        let work = DispatchWorkItem { [weak self] in
            self?.powerHUD = nil
        }
        powerHUDTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: work)
    }

    // MARK: - CoreMediaIO Camera Privacy

    private func setupCameraPrivacyListener() {
        refreshCameras()
        var addr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        CMIOObjectAddPropertyListenerBlock(CMIOObjectID(kCMIOObjectSystemObject), &addr, DispatchQueue.main) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.refreshCameras() }
        }
    }

    private func refreshCameras() {
        var addr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        var size: UInt32 = 0
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, &size) == OSStatus(kCMIOHardwareNoError),
              size > 0 else {
            isCameraActive = false
            return
        }
        let count = Int(size) / MemoryLayout<CMIOObjectID>.size
        var ids = [CMIOObjectID](repeating: 0, count: count)
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, size, &used, &ids) == OSStatus(kCMIOHardwareNoError) else {
            return
        }

        for id in ids where !trackedCameraIDs.contains(id) {
            trackedCameraIDs.append(id)
            var runAddr = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard)
            )
            CMIOObjectAddPropertyListenerBlock(id, &runAddr, DispatchQueue.main) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.evaluateCameraState() }
            }
        }
        evaluateCameraState()
    }

    private func evaluateCameraState() {
        var runAddr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard)
        )
        var anyRunning = false
        for id in trackedCameraIDs {
            var running: UInt32 = 0
            var used: UInt32 = 0
            let size = UInt32(MemoryLayout<UInt32>.size)
            if CMIOObjectGetPropertyData(id, &runAddr, 0, nil, size, &used, &running) == OSStatus(kCMIOHardwareNoError),
               running != 0 {
                anyRunning = true
                break
            }
        }
        isCameraActive = anyRunning
    }

    // MARK: - CoreAudio Microphone Privacy

    private func setupMicPrivacyListener() {
        refreshMics()
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, DispatchQueue.main) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.refreshMics() }
        }
    }

    private func refreshMics() {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr,
              size > 0 else { return }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else {
            return
        }

        for id in ids where !trackedMicIDs.contains(id) {
            var inAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreamConfiguration,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain
            )
            var inSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &inAddr, 0, nil, &inSize) == noErr, inSize > 0 else { continue }
            let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(inSize), alignment: MemoryLayout<AudioBufferList>.alignment)
            defer { raw.deallocate() }
            guard AudioObjectGetPropertyData(id, &inAddr, 0, nil, &inSize, raw) == noErr else { continue }
            let abl = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
            let channels = abl.reduce(0) { $0 + Int($1.mNumberChannels) }
            guard channels > 0 else { continue }

            trackedMicIDs.append(id)
            var runAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectAddPropertyListenerBlock(id, &runAddr, DispatchQueue.main) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.evaluateMicState() }
            }
        }
        evaluateMicState()
    }

    private func evaluateMicState() {
        var runAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var anyRunning = false
        for id in trackedMicIDs {
            var running: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(id, &runAddr, 0, nil, &size, &running) == noErr, running != 0 {
                anyRunning = true
                break
            }
        }
        isMicrophoneActive = anyRunning
    }

    // MARK: - Power Adapter Notification (IOKit.ps)

    private func setupPowerListener() {
        evaluatePowerState(notifyOnChange: false)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        guard let unmanaged = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let owner = Unmanaged<LiveActivityEngine>.fromOpaque(ctx).takeUnretainedValue()
            Task { @MainActor in
                owner.evaluatePowerState(notifyOnChange: true)
            }
        }, ctx) else {
            return
        }
        let src = unmanaged.takeRetainedValue()
        powerRunLoopSource = src
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
    }

    private func evaluatePowerState(notifyOnChange: Bool) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef],
              let first = list.first,
              let desc = IOPSGetPowerSourceDescription(info, first)?.takeUnretainedValue() as? [String: Any] else {
            return
        }

        let sourceState = desc[kIOPSPowerSourceStateKey as String] as? String
        let isOnAC = (sourceState == kIOPSACPowerValue as String)
        let capacity = desc[kIOPSCurrentCapacityKey as String] as? Int ?? 0

        let previous = lastOnACPower
        lastOnACPower = isOnAC

        if notifyOnChange, let previous, previous != isOnAC, TarganStore.shared.settings.liveActivityPowerHUD {
            let text = isOnAC ? "正在充电 \(capacity)%" : "已断开电源 \(capacity)%"
            showPowerHUD(text: text, isCharging: isOnAC)
        }
    }
}
