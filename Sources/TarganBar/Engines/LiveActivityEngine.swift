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
    private var cameraSystemBlock: CMIOObjectPropertyListenerBlock?
    private var cameraDeviceBlock: CMIOObjectPropertyListenerBlock?
    private var micSystemBlock: AudioObjectPropertyListenerBlock?
    private var micDeviceBlock: AudioObjectPropertyListenerBlock?

    private init() {}

    func start() {
        guard !isStarted else { return }
        isStarted = true
        setupCameraPrivacyListener()
        setupMicPrivacyListener()
        setupPowerListener()
    }

    func stop() {
        isStarted = false
        bluetoothHUDTimer?.cancel()
        bluetoothHUDTimer = nil
        powerHUDTimer?.cancel()
        powerHUDTimer = nil
        if let src = powerRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
            powerRunLoopSource = nil
        }

        if let block = cameraSystemBlock {
            var camSysAddr = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
            )
            CMIOObjectRemovePropertyListenerBlock(CMIOObjectID(kCMIOObjectSystemObject), &camSysAddr, DispatchQueue.main, block)
            cameraSystemBlock = nil
        }
        if let block = cameraDeviceBlock {
            var camRunAddr = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard)
            )
            for id in trackedCameraIDs {
                CMIOObjectRemovePropertyListenerBlock(id, &camRunAddr, DispatchQueue.main, block)
            }
            cameraDeviceBlock = nil
        }
        trackedCameraIDs.removeAll()

        if let block = micSystemBlock {
            var micSysAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &micSysAddr, DispatchQueue.main, block)
            micSystemBlock = nil
        }
        if let block = micDeviceBlock {
            var micRunAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain
            )
            for id in trackedMicIDs {
                AudioObjectRemovePropertyListenerBlock(id, &micRunAddr, DispatchQueue.main, block)
            }
            micDeviceBlock = nil
        }
        trackedMicIDs.removeAll()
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
        let sysBlock: CMIOObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.refreshCameras() }
        }
        let devBlock: CMIOObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.evaluateCameraState() }
        }
        cameraSystemBlock = sysBlock
        cameraDeviceBlock = devBlock

        refreshCameras()
        var addr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        CMIOObjectAddPropertyListenerBlock(CMIOObjectID(kCMIOObjectSystemObject), &addr, DispatchQueue.main, sysBlock)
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
            trackedCameraIDs.removeAll()
            isCameraActive = false
            return
        }
        let count = Int(size) / MemoryLayout<CMIOObjectID>.size
        var ids = [CMIOObjectID](repeating: 0, count: count)
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, size, &used, &ids) == OSStatus(kCMIOHardwareNoError) else {
            return
        }

        var runAddr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard)
        )
        let currentSet = Set(ids)
        if let devBlock = cameraDeviceBlock {
            for oldID in trackedCameraIDs where !currentSet.contains(oldID) {
                CMIOObjectRemovePropertyListenerBlock(oldID, &runAddr, DispatchQueue.main, devBlock)
            }
            for id in ids where !trackedCameraIDs.contains(id) {
                CMIOObjectAddPropertyListenerBlock(id, &runAddr, DispatchQueue.main, devBlock)
            }
        }
        trackedCameraIDs = ids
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
        let sysBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.refreshMics() }
        }
        let devBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.evaluateMicState() }
        }
        micSystemBlock = sysBlock
        micDeviceBlock = devBlock

        refreshMics()
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, DispatchQueue.main, sysBlock)
    }

    private func refreshMics() {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr,
              size > 0 else {
            trackedMicIDs.removeAll()
            isMicrophoneActive = false
            return
        }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else {
            return
        }

        var activeInputMics: [AudioDeviceID] = []
        for id in ids {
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
            if abl.reduce(0, { $0 + Int($1.mNumberChannels) }) > 0 {
                activeInputMics.append(id)
            }
        }

        var runAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        let nextSet = Set(activeInputMics)
        if let devBlock = micDeviceBlock {
            for oldID in trackedMicIDs where !nextSet.contains(oldID) {
                AudioObjectRemovePropertyListenerBlock(oldID, &runAddr, DispatchQueue.main, devBlock)
            }
            for id in activeInputMics where !trackedMicIDs.contains(id) {
                AudioObjectAddPropertyListenerBlock(id, &runAddr, DispatchQueue.main, devBlock)
            }
        }
        trackedMicIDs = activeInputMics
        evaluateMicState()
    }

    private func evaluateMicState() {
        var runAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioDevicePropertyScopeInput,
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
