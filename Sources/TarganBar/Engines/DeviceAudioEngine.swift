//
//  DeviceAudioEngine.swift
//  TarganBar
//
//  Event-driven CoreAudio output switcher + volume control + IOBluetooth peripheral monitor.
//

import AudioToolbox
import CoreAudio
import Foundation
import IOBluetooth
import IOKit

struct TarganAudioOutput: Identifiable, Equatable {
    let id: AudioDeviceID
    let name: String
    let isDefault: Bool
}

struct TarganBluetoothPeripheral: Identifiable, Equatable {
    let id: String // addressString
    let name: String
    let isConnected: Bool
    let batteryText: String?
}

@MainActor
final class DeviceAudioEngine: NSObject, ObservableObject {
    static let shared = DeviceAudioEngine()

    @Published private(set) var outputs: [TarganAudioOutput] = []
    @Published private(set) var volume: Float = 0.5
    @Published private(set) var isMuted: Bool = false
    @Published private(set) var bluetoothDevices: [TarganBluetoothPeripheral] = []

    private var defaultOutputID: AudioDeviceID = kAudioObjectUnknown
    private var listenedOutputID: AudioDeviceID = kAudioObjectUnknown
    private var volumeListenerBlock: AudioObjectPropertyListenerBlock?
    private var systemAudioListenerBlock: AudioObjectPropertyListenerBlock?
    private var btConnectNotification: IOBluetoothUserNotification?
    private var isStarted = false

    private override init() {
        super.init()
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        installAudioListeners()
        installBluetoothListener()
        refreshAudioOutputs()
        refreshBluetoothDevices()
    }

    func stop() {
        isStarted = false
        removeVolumeListeners()
        if let block = systemAudioListenerBlock {
            let sys = AudioObjectID(kAudioObjectSystemObject)
            var devAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var defAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(sys, &devAddr, DispatchQueue.main, block)
            AudioObjectRemovePropertyListenerBlock(sys, &defAddr, DispatchQueue.main, block)
            systemAudioListenerBlock = nil
        }
        btConnectNotification?.unregister()
        btConnectNotification = nil
    }

    // MARK: - CoreAudio Output Enumeration & Volume

    func refreshAudioOutputs() {
        var defAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var defID: AudioDeviceID = kAudioObjectUnknown
        var defSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &defAddr, 0, nil, &defSize, &defID)
        defaultOutputID = defID

        var devAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &devAddr, 0, nil, &dataSize) == noErr else {
            return
        }
        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &devAddr, 0, nil, &dataSize, &ids) == noErr else {
            return
        }

        var list: [TarganAudioOutput] = []
        for devID in ids where Self.hasOutputChannels(devID) {
            let name = Self.deviceName(devID) ?? "音频设备"
            list.append(TarganAudioOutput(id: devID, name: name, isDefault: devID == defID))
        }
        outputs = list
        rebindVolumeListenersIfNeeded(for: defID)
        refreshVolumeAndMute()
    }

    func selectOutput(_ id: AudioDeviceID) {
        var devID = id
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            0,
            nil,
            UInt32(MemoryLayout<AudioDeviceID>.size),
            &devID
        )
        refreshAudioOutputs()
    }

    func setVolume(_ newVolume: Float) {
        let clamped = min(1.0, max(0.0, newVolume))
        volume = clamped
        guard defaultOutputID != kAudioObjectUnknown else { return }
        if clamped > 0 && isMuted {
            var unmute: UInt32 = 0
            var muteAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            if AudioObjectSetPropertyData(defaultOutputID, &muteAddr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &unmute) == noErr {
                isMuted = false
            }
        }
        var val = Float32(clamped)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectSetPropertyData(defaultOutputID, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &val)
    }

    func toggleMute() {
        guard defaultOutputID != kAudioObjectUnknown else { return }
        var muteVal: UInt32 = isMuted ? 0 : 1
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectSetPropertyData(defaultOutputID, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &muteVal) == noErr {
            isMuted = (muteVal != 0)
        }
    }

    private func refreshVolumeAndMute() {
        guard defaultOutputID != kAudioObjectUnknown else { return }
        var vol: Float32 = 0.5
        var volSize = UInt32(MemoryLayout<Float32>.size)
        var volAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(defaultOutputID, &volAddr, 0, nil, &volSize, &vol) == noErr {
            volume = vol
        }

        var muteVal: UInt32 = 0
        var muteSize = UInt32(MemoryLayout<UInt32>.size)
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(defaultOutputID, &muteAddr, 0, nil, &muteSize, &muteVal) == noErr {
            isMuted = (muteVal != 0)
        }
    }

    private static func hasOutputChannels(_ devID: AudioDeviceID) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(devID, &addr, 0, nil, &size) == noErr, size > 0 else {
            return false
        }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(devID, &addr, 0, nil, &size, raw) == noErr else {
            return false
        }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) } > 0
    }

    private static func deviceName(_ devID: AudioDeviceID) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfName: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(devID, &addr, 0, nil, &size, &cfName) == noErr,
              let cfStr = cfName?.takeRetainedValue() else {
            return nil
        }
        return cfStr as String
    }

    private func installAudioListeners() {
        let sys = AudioObjectID(kAudioObjectSystemObject)
        var devAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var defAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.refreshAudioOutputs()
            }
        }
        systemAudioListenerBlock = block
        AudioObjectAddPropertyListenerBlock(sys, &devAddr, DispatchQueue.main, block)
        AudioObjectAddPropertyListenerBlock(sys, &defAddr, DispatchQueue.main, block)
    }

    private func rebindVolumeListenersIfNeeded(for deviceID: AudioDeviceID) {
        guard deviceID != listenedOutputID else { return }
        removeVolumeListeners()
        guard deviceID != kAudioObjectUnknown else { return }

        var volAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.refreshVolumeAndMute()
            }
        }
        volumeListenerBlock = block
        listenedOutputID = deviceID
        AudioObjectAddPropertyListenerBlock(deviceID, &volAddr, DispatchQueue.main, block)
        AudioObjectAddPropertyListenerBlock(deviceID, &muteAddr, DispatchQueue.main, block)
    }

    private func removeVolumeListeners() {
        guard listenedOutputID != kAudioObjectUnknown, let block = volumeListenerBlock else {
            listenedOutputID = kAudioObjectUnknown
            volumeListenerBlock = nil
            return
        }
        var volAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(listenedOutputID, &volAddr, DispatchQueue.main, block)
        AudioObjectRemovePropertyListenerBlock(listenedOutputID, &muteAddr, DispatchQueue.main, block)
        listenedOutputID = kAudioObjectUnknown
        volumeListenerBlock = nil
    }

    // MARK: - Bluetooth Peripherals & Battery

    func refreshBluetoothDevices() {
        let batteries = readIOKitBluetoothBatteries()
        guard let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else {
            bluetoothDevices = []
            return
        }

        let mapped: [TarganBluetoothPeripheral] = paired.compactMap { dev in
            guard let addr = dev.addressString else { return nil }
            let name = dev.name ?? addr
            let connected = dev.isConnected()
            let pct = batteries[name] ?? batteries.first(where: { name.localizedCaseInsensitiveContains($0.key) })?.value
            let batText = pct.map { "电量 \($0)%" }
            return TarganBluetoothPeripheral(id: addr, name: name, isConnected: connected, batteryText: batText)
        }
        bluetoothDevices = mapped.sorted { ($0.isConnected ? 0 : 1, $0.name) < ($1.isConnected ? 0 : 1, $1.name) }
    }

    func toggleBluetoothConnection(_ peripheral: TarganBluetoothPeripheral) {
        guard let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice],
              let dev = paired.first(where: { $0.addressString == peripheral.id }) else {
            return
        }
        if dev.isConnected() {
            dev.closeConnection()
        } else {
            dev.openConnection()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.refreshBluetoothDevices()
        }
    }

    private func installBluetoothListener() {
        btConnectNotification = IOBluetoothDevice.register(
            forConnectNotifications: self,
            selector: #selector(handleBluetoothConnect(_:device:))
        )
    }

    @objc private func handleBluetoothConnect(_ notification: IOBluetoothUserNotification?, device: IOBluetoothDevice?) {
        guard let device else { return }
        let name = device.name ?? "蓝牙设备"
        device.register(forDisconnectNotification: self, selector: #selector(handleBluetoothDisconnect(_:device:)))

        Task { @MainActor [weak self] in
            self?.refreshBluetoothDevices()
            self?.refreshAudioOutputs()
            if TarganStore.shared.settings.liveActivityBluetoothHUD {
                let bat = self?.bluetoothDevices.first(where: { $0.id == device.addressString })?.batteryText
                LiveActivityEngine.shared.showBluetoothHUD(deviceName: name, batteryText: bat)
            }
        }
    }

    @objc private func handleBluetoothDisconnect(_ notification: IOBluetoothUserNotification?, device: IOBluetoothDevice?) {
        Task { @MainActor [weak self] in
            self?.refreshBluetoothDevices()
            self?.refreshAudioOutputs()
        }
    }

    private func readIOKitBluetoothBatteries() -> [String: Int] {
        var result: [String: Int] = [:]
        guard let matching = IOServiceMatching("AppleDeviceManagementHIDEventService") else { return result }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return result
        }
        defer { IOObjectRelease(iterator) }

        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer { IOObjectRelease(service) }
            if let product = IORegistryEntryCreateCFProperty(service, "Product" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
               let pct = IORegistryEntryCreateCFProperty(service, "BatteryPercent" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber {
                result[product] = pct.intValue
            }
            service = IOIteratorNext(iterator)
        }
        return result
    }
}
