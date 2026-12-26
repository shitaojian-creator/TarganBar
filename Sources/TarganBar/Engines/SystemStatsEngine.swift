//
//  SystemStatsEngine.swift
//  TarganBar
//
//  Native Mach / IOKit / getifaddrs system monitor.
//  Zero external commands, zero background wakeups when notch is closed.
//

import AppKit
import Darwin
import Foundation
import IOKit

enum TarganStatsSortMode: String, CaseIterable, Identifiable {
    case memory
    case cpu

    var id: String { rawValue }

    var label: String {
        switch self {
        case .memory: return "按内存"
        case .cpu: return "按 CPU"
        }
    }
}

struct TarganAppUsageItem: Identifiable, Equatable {
    let id: String // appBundlePath
    let name: String
    let memoryMB: Double
    let cpuPercent: Double
    let bundleIdentifier: String?
    let pid: pid_t

    var memoryText: String {
        String(format: "%.0f MB", max(1, memoryMB))
    }

    var cpuText: String {
        String(format: "%.1f%%", cpuPercent)
    }
}

@MainActor
final class SystemStatsEngine: ObservableObject {
    static let shared = SystemStatsEngine()

    @Published private(set) var cpuPercent: Double = 0
    @Published private(set) var cpuUserPercent: Double = 0
    @Published private(set) var cpuSystemPercent: Double = 0
    @Published private(set) var memoryUsedGB: Double = 0
    @Published private(set) var memoryTotalGB: Double = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0
    @Published private(set) var memoryPercent: Double = 0
    @Published private(set) var gpuPercent: Double = 0
    @Published private(set) var netDownBytesPerSec: Double = 0
    @Published private(set) var netUpBytesPerSec: Double = 0
    @Published private(set) var diskReadBytesPerSec: Double = 0
    @Published private(set) var diskWriteBytesPerSec: Double = 0
    @Published private(set) var diskFreeGB: Double = 0

    @Published private(set) var cpuHistory: [Double] = []
    @Published private(set) var memHistory: [Double] = []
    @Published private(set) var gpuHistory: [Double] = []
    @Published private(set) var netHistory: [Double] = []
    @Published private(set) var diskHistory: [Double] = []
    @Published private(set) var topUsageApps: [TarganAppUsageItem] = []
    @Published var isAppDetailExpanded: Bool = false
    @Published var detailSortMode: TarganStatsSortMode = .memory

    private let maxPoints = 30
    private var timer: DispatchSourceTimer?
    private var isMonitoring = false
    private var appIconCache: [String: NSImage] = [:]
    private var prevProcCPUTimeNs: [pid_t: UInt64] = [:]
    private var prevProcSampleTime: CFTimeInterval = 0
    private let machNsPerTick: Double = {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        return tb.denom > 0 ? Double(tb.numer) / Double(tb.denom) : 1.0
    }()

    // Differential baselines
    private var prevCPUTicks: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
    private var prevNetBytes: (rx: UInt64, tx: UInt64)?
    private var prevDiskBytes: (read: UInt64, write: UInt64)?
    private var prevSampleTime: CFTimeInterval = 0

    private init() {}

    func setMonitoringActive(_ active: Bool) {
        if active {
            start()
        } else {
            stop()
        }
    }

    func applyIntervalChange() {
        guard isMonitoring else { return }
        timer?.cancel()
        timer = nil
        isMonitoring = false
        start()
    }

    private func start() {
        guard !isMonitoring else { return }
        isMonitoring = true
        sampleOnce()

        let interval = max(1.0, min(TarganStore.shared.settings.statsIntervalSeconds, 10.0))
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(300))
        t.setEventHandler { [weak self] in
            self?.sampleOnce()
        }
        timer = t
        t.resume()
    }

    private func stop() {
        isMonitoring = false
        isAppDetailExpanded = false
        prevProcCPUTimeNs.removeAll()
        prevProcSampleTime = 0
        appIconCache.removeAll()
        topUsageApps.removeAll()
        timer?.cancel()
        timer = nil
    }

    private func sampleOnce() {
        let now = CFAbsoluteTimeGetCurrent()
        let dt = prevSampleTime > 0 ? max(0.25, now - prevSampleTime) : 1.0
        prevSampleTime = now

        let cpu = readCPUPercent()
        let mem = readMemoryUsage()
        let gpu = readGPUUtilization()
        let net = readNetworkBytesPerSec(dt: dt)
        let disk = readDiskBytesPerSec(dt: dt)
        let freeGB = readDiskFreeGB()

        cpuPercent = cpu.total
        cpuUserPercent = cpu.user
        cpuSystemPercent = cpu.system
        memoryUsedGB = mem.usedGB
        memoryPercent = mem.percent
        gpuPercent = gpu
        netDownBytesPerSec = net.down
        netUpBytesPerSec = net.up
        diskReadBytesPerSec = disk.read
        diskWriteBytesPerSec = disk.write
        diskFreeGB = freeGB

        appendBounded(&cpuHistory, cpu.total)
        appendBounded(&memHistory, mem.percent)
        appendBounded(&gpuHistory, gpu)
        appendBounded(&netHistory, min(100.0, (net.down + net.up) / 102_400.0)) // scaled for mini sparkline
        appendBounded(&diskHistory, min(100.0, (disk.read + disk.write) / 1_048_576.0))

        if isAppDetailExpanded {
            refreshTopAppsNow()
        }
    }

    // MARK: - Zero-Subprocess Per-App CPU% & Memory Ranking (Darwin libproc)

    func icon(for appPath: String) -> NSImage {
        if let cached = appIconCache[appPath] {
            return cached
        }
        if appIconCache.count >= 24 {
            appIconCache.removeAll()
        }
        let img = targanRasterizedIcon(forFile: appPath, pointSize: 20)
        appIconCache[appPath] = img
        return img
    }

    func setDetailMode(_ mode: TarganStatsSortMode) {
        detailSortMode = mode
        isAppDetailExpanded = true
        refreshTopAppsNow()
    }

    func openActivityMonitor() {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    func refreshTopAppsNow() {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let bytes = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        let actual = Int(bytes) / MemoryLayout<pid_t>.stride

        let now = CFAbsoluteTimeGetCurrent()
        let hadBaseline = prevProcSampleTime > 0
        let dtNs = hadBaseline ? max(100_000_000.0, (now - prevProcSampleTime) * 1_000_000_000.0) : 0
        prevProcSampleTime = now

        var newCPUTimeMap: [pid_t: UInt64] = [:]
        var byApp: [String: (name: String, bytes: UInt64, cpu: Double, bundleID: String?, pid: pid_t)] = [:]
        var pathBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)

        for i in 0..<actual {
            let pid = pids[i]
            guard pid > 0 else { continue }

            var mem: UInt64 = 0
            var cpuPct: Double = 0
            var ri = rusage_info_v4()
            let rOk = withUnsafeMutablePointer(to: &ri) { ptr in
                ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
                }
            }
            if rOk == 0 {
                mem = ri.ri_phys_footprint
                let totalNs = UInt64(Double(ri.ri_user_time &+ ri.ri_system_time) * machNsPerTick)
                newCPUTimeMap[pid] = totalNs
                if hadBaseline, dtNs > 0, let prevNs = prevProcCPUTimeNs[pid], totalNs >= prevNs {
                    cpuPct = Double(totalNs - prevNs) / dtNs * 100.0
                }
            }
            if mem == 0 {
                var ti = proc_taskinfo()
                let sz = Int32(MemoryLayout<proc_taskinfo>.stride)
                if proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &ti, sz) == sz {
                    mem = ti.pti_resident_size
                }
            }
            guard mem > 0 else { continue }
            guard proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count)) > 0 else { continue }

            let path = String(cString: pathBuf)
            guard let range = path.range(of: ".app/") else { continue }
            let appPath = String(path[..<range.upperBound].dropLast())
            if appPath.hasPrefix("/System/Library/") || appPath.contains("/PlugIns/") { continue }

            let prev = byApp[appPath]
            let name = prev?.name ?? FileManager.default.displayName(atPath: appPath).replacingOccurrences(of: ".app", with: "")
            let bundleID = prev?.bundleID ?? Bundle(path: appPath)?.bundleIdentifier
            byApp[appPath] = (
                name: name,
                bytes: (prev?.bytes ?? 0) &+ mem,
                cpu: (prev?.cpu ?? 0) + cpuPct,
                bundleID: bundleID,
                pid: prev?.pid ?? pid
            )
        }
        prevProcCPUTimeNs = newCPUTimeMap

        let items = byApp.map { entry in
            TarganAppUsageItem(
                id: entry.key,
                name: entry.value.name,
                memoryMB: Double(entry.value.bytes) / 1_048_576.0,
                cpuPercent: entry.value.cpu,
                bundleIdentifier: entry.value.bundleID,
                pid: entry.value.pid
            )
        }

        let sorted: [TarganAppUsageItem]
        switch detailSortMode {
        case .memory:
            sorted = items.sorted { $0.memoryMB > $1.memoryMB }
        case .cpu:
            sorted = items.sorted { ($0.cpuPercent, $0.memoryMB) > ($1.cpuPercent, $1.memoryMB) }
        }
        topUsageApps = Array(sorted.prefix(10))

        // Quick 0.35s follow-up sample on first open so CPU% populates immediately
        if !hadBaseline && isAppDetailExpanded {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self, self.isAppDetailExpanded, self.isMonitoring else { return }
                self.refreshTopAppsNow()
            }
        }
    }

    func quitApp(_ item: TarganAppUsageItem) {
        let myPID = ProcessInfo.processInfo.processIdentifier
        guard item.pid != myPID else { return }
        if let bid = item.bundleIdentifier,
           let running = NSRunningApplication.runningApplications(withBundleIdentifier: bid).first(where: { $0.processIdentifier != myPID }) {
            running.terminate()
        } else if let running = NSRunningApplication(processIdentifier: item.pid), running.processIdentifier != myPID {
            running.terminate()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.refreshTopAppsNow()
        }
    }

    private func appendBounded(_ arr: inout [Double], _ value: Double) {
        arr.append(value)
        if arr.count > maxPoints {
            arr.removeFirst(arr.count - maxPoints)
        }
    }

    // MARK: - CPU (Mach host_processor_info)

    private func readCPUPercent() -> (total: Double, user: Double, system: Double) {
        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0

        let kr = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUs,
            &cpuInfo,
            &numCPUInfo
        )
        guard kr == KERN_SUCCESS, let info = cpuInfo else {
            return (cpuPercent, cpuUserPercent, cpuSystemPercent)
        }
        defer {
            let size = vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }

        var totalUser: UInt64 = 0
        var totalSys: UInt64 = 0
        var totalIdle: UInt64 = 0
        var totalNice: UInt64 = 0

        for i in 0..<Int(numCPUs) {
            let base = i * Int(CPU_STATE_MAX)
            totalUser &+= UInt64(bitPattern: Int64(info[base + Int(CPU_STATE_USER)]))
            totalSys &+= UInt64(bitPattern: Int64(info[base + Int(CPU_STATE_SYSTEM)]))
            totalIdle &+= UInt64(bitPattern: Int64(info[base + Int(CPU_STATE_IDLE)]))
            totalNice &+= UInt64(bitPattern: Int64(info[base + Int(CPU_STATE_NICE)]))
        }

        defer {
            prevCPUTicks = (totalUser, totalSys, totalIdle, totalNice)
        }

        guard let prev = prevCPUTicks else { return (0, 0, 0) }
        let dUser = totalUser >= prev.user ? totalUser - prev.user : 0
        let dSys = totalSys >= prev.system ? totalSys - prev.system : 0
        let dIdle = totalIdle >= prev.idle ? totalIdle - prev.idle : 0
        let dNice = totalNice >= prev.nice ? totalNice - prev.nice : 0
        let total = dUser + dSys + dIdle + dNice
        guard total > 0 else { return (0, 0, 0) }
        let userPct = min(100.0, max(0.0, Double(dUser + dNice) / Double(total) * 100.0))
        let sysPct = min(100.0, max(0.0, Double(dSys) / Double(total) * 100.0))
        return (min(100.0, userPct + sysPct), userPct, sysPct)
    }

    // MARK: - Memory (Mach host_statistics64)

    private func readMemoryUsage() -> (usedGB: Double, percent: Double) {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return (memoryUsedGB, memoryPercent) }

        let pageSize = UInt64(vm_kernel_page_size)
        let active = UInt64(stats.active_count) * pageSize
        let wired = UInt64(stats.wire_count) * pageSize
        let compressed = UInt64(stats.compressor_page_count) * pageSize
        let usedBytes = active + wired + compressed
        let totalBytes = ProcessInfo.processInfo.physicalMemory

        let usedGB = Double(usedBytes) / 1_073_741_824.0
        let pct = totalBytes > 0 ? min(100.0, Double(usedBytes) / Double(totalBytes) * 100.0) : 0
        return (usedGB, pct)
    }

    // MARK: - GPU (IOKit IOAccelerator)

    private func readGPUUtilization() -> Double {
        guard let matching = IOServiceMatching("IOAccelerator") else { return 0 }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return 0
        }
        defer { IOObjectRelease(iterator) }

        var maxUtil = 0.0
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer { IOObjectRelease(service) }
            if let props = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] {
                if let util = props["Device Utilization %"] as? NSNumber {
                    maxUtil = max(maxUtil, util.doubleValue)
                } else if let util = props["Renderer Utilization %"] as? NSNumber {
                    maxUtil = max(maxUtil, util.doubleValue)
                }
            }
            service = IOIteratorNext(iterator)
        }
        return min(100.0, max(0.0, maxUtil))
    }

    // MARK: - Network (getifaddrs AF_LINK)

    private func readNetworkBytesPerSec(dt: Double) -> (down: Double, up: Double) {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return (0, 0) }
        defer { freeifaddrs(ifaddr) }

        var totalRX: UInt64 = 0
        var totalTX: UInt64 = 0
        var ptr: UnsafeMutablePointer<ifaddrs>? = first

        while let current = ptr {
            if let addr = current.pointee.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_LINK),
               let namePtr = current.pointee.ifa_name {
                let name = String(cString: namePtr)
                if name.hasPrefix("en"), let data = current.pointee.ifa_data?.assumingMemoryBound(to: if_data.self) {
                    totalRX &+= UInt64(data.pointee.ifi_ibytes)
                    totalTX &+= UInt64(data.pointee.ifi_obytes)
                }
            }
            ptr = current.pointee.ifa_next
        }

        defer { prevNetBytes = (totalRX, totalTX) }
        guard let prev = prevNetBytes else { return (0, 0) }
        let drx = totalRX >= prev.rx ? Double(totalRX - prev.rx) : 0
        let dtx = totalTX >= prev.tx ? Double(totalTX - prev.tx) : 0
        return (drx / dt, dtx / dt)
    }

    // MARK: - Disk I/O (IOBlockStorageDriver) & Free Space

    private func readDiskBytesPerSec(dt: Double) -> (read: Double, write: Double) {
        guard let matching = IOServiceMatching("IOBlockStorageDriver") else { return (0, 0) }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return (0, 0)
        }
        defer { IOObjectRelease(iterator) }

        var totalRead: UInt64 = 0
        var totalWrite: UInt64 = 0
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer { IOObjectRelease(service) }
            if let stats = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] {
                if let r = stats["Bytes (Read)"] as? NSNumber { totalRead &+= r.uint64Value }
                if let w = stats["Bytes (Write)"] as? NSNumber { totalWrite &+= w.uint64Value }
            }
            service = IOIteratorNext(iterator)
        }

        defer { prevDiskBytes = (totalRead, totalWrite) }
        guard let prev = prevDiskBytes else { return (0, 0) }
        let dr = totalRead >= prev.read ? Double(totalRead - prev.read) : 0
        let dw = totalWrite >= prev.write ? Double(totalWrite - prev.write) : 0
        return (dr / dt, dw / dt)
    }

    private func readDiskFreeGB() -> Double {
        let url = URL(fileURLWithPath: "/")
        let vals = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        let bytes = vals?.volumeAvailableCapacityForImportantUsage ?? 0
        return Double(bytes) / 1_000_000_000.0
    }

    static func formatRate(_ bytesPerSec: Double) -> String {
        if bytesPerSec >= 1_048_576 {
            return String(format: "%.1f MB/s", bytesPerSec / 1_048_576.0)
        } else if bytesPerSec >= 1024 {
            return String(format: "%.0f KB/s", bytesPerSec / 1024.0)
        } else {
            return "0 KB/s"
        }
    }
}
