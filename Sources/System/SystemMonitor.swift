import Foundation
import UIKit
import Darwin

/// Đọc thông tin hệ thống bằng API công khai (Mach, ProcessInfo, UIDevice).
@MainActor
final class SystemMonitor: ObservableObject {
    // RAM
    @Published var memTotal: UInt64 = ProcessInfo.processInfo.physicalMemory
    @Published var memUsed: UInt64 = 0
    @Published var memFree: UInt64 = 0
    @Published var memActive: UInt64 = 0
    @Published var memInactive: UInt64 = 0
    @Published var memWired: UInt64 = 0
    @Published var memCompressed: UInt64 = 0
    @Published var appFootprint: UInt64 = 0

    // CPU
    @Published var cpuUsage: Double = 0

    // Ổ đĩa
    @Published var diskTotal: Int64 = 0
    @Published var diskFree: Int64 = 0

    // Pin / nhiệt
    @Published var batteryLevel: Float = -1
    @Published var batteryState: UIDevice.BatteryState = .unknown
    @Published var lowPowerMode = false
    @Published var thermal: ProcessInfo.ThermalState = .nominal

    private var timer: Timer?
    private var prevTicks: (UInt32, UInt32, UInt32, UInt32)?

    // Thông tin tĩnh
    let modelIdentifier = SystemMonitor.readModelIdentifier()
    let cores = ProcessInfo.processInfo.processorCount
    var osVersion: String { "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)" }

    var memUsedFraction: Double {
        memTotal == 0 ? 0 : min(1, Double(memUsed) / Double(memTotal))
    }
    var diskUsedFraction: Double {
        diskTotal == 0 ? 0 : min(1, Double(diskTotal - diskFree) / Double(diskTotal))
    }

    func start() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        readMemory()
        readCPU()
        readDisk()
        let d = UIDevice.current
        batteryLevel = d.batteryLevel
        batteryState = d.batteryState
        lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        thermal = ProcessInfo.processInfo.thermalState
    }

    // MARK: - RAM

    private func readMemory() {
        var size = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        var stats = vm_statistics64_data_t()
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &size)
            }
        }
        if result == KERN_SUCCESS {
            let page = UInt64(getpagesize())
            memFree = UInt64(stats.free_count) * page
            memActive = UInt64(stats.active_count) * page
            memInactive = UInt64(stats.inactive_count) * page
            memWired = UInt64(stats.wire_count) * page
            memCompressed = UInt64(stats.compressor_page_count) * page
            memUsed = min(memTotal, memActive + memWired + memCompressed)
        }

        // RAM của chính app này
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        if kr == KERN_SUCCESS { appFootprint = UInt64(info.phys_footprint) }
    }

    // MARK: - CPU

    private func readCPU() {
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        var info = host_cpu_load_info_data_t()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return }
        let now = (info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3) // user, system, idle, nice
        if let p = prevTicks {
            let user = Double(now.0 &- p.0), sys = Double(now.1 &- p.1)
            let idle = Double(now.2 &- p.2), nice = Double(now.3 &- p.3)
            let total = user + sys + idle + nice
            if total > 0 { cpuUsage = (user + sys + nice) / total }
        }
        prevTicks = now
    }

    // MARK: - Ổ đĩa

    private func readDisk() {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        if let v = try? url.resourceValues(forKeys: keys) {
            diskTotal = Int64(v.volumeTotalCapacity ?? 0)
            diskFree = v.volumeAvailableCapacityForImportantUsage ?? 0
        }
    }

    // MARK: - Model máy

    private static func readModelIdentifier() -> String {
        var s = utsname()
        uname(&s)
        return withUnsafePointer(to: &s.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(_SYS_NAMELEN)) {
                String(cString: $0)
            }
        }
    }
}
