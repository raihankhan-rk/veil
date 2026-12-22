import Darwin
import Foundation

struct SystemStatsSnapshot: Equatable {
    let cpuLoadString: String
    let memoryUsedString: String
    let memoryFraction: Double
    let diskFreeString: String
    let diskUsedFraction: Double
    let uptimeString: String
    let thermalLabel: String

    static func capture() -> SystemStatsSnapshot {
        // 1. CPU Load average
        var loads = [Double](repeating: 0, count: 3)
        let cores = max(1, ProcessInfo.processInfo.activeProcessorCount)
        let loadStr: String
        if getloadavg(&loads, 3) >= 1 {
            loadStr = String(format: "%.2f (%d cores)", loads[0], cores)
        } else {
            loadStr = "\(cores) cores"
        }

        // 2. Memory usage via host_statistics64
        let totalMem = Double(ProcessInfo.processInfo.physicalMemory)
        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let pageSize = Double(vm_kernel_page_size)
        var usedMem = totalMem * 0.45
        let kr = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        if kr == KERN_SUCCESS {
            let active = Double(vmStats.active_count) * pageSize
            let wired = Double(vmStats.wire_count) * pageSize
            let compressed = Double(vmStats.compressor_page_count) * pageSize
            usedMem = min(totalMem, active + wired + compressed)
        }
        let memFraction = totalMem > 0 ? min(1.0, usedMem / totalMem) : 0
        let usedGB = usedMem / 1_073_741_824.0
        let totalGB = totalMem / 1_073_741_824.0
        let memStr = String(format: "%.1f / %.0f GB", usedGB, totalGB)

        // 3. Disk capacity
        let rootURL = URL(fileURLWithPath: "/")
        let diskVals = try? rootURL.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        let totalDisk = Double(diskVals?.volumeTotalCapacity ?? 0)
        let freeDisk = Double(diskVals?.volumeAvailableCapacityForImportantUsage ?? 0)
        let diskUsedFraction = totalDisk > 0 ? min(1.0, max(0.0, (totalDisk - freeDisk) / totalDisk)) : 0
        let diskFreeStr = ByteCountFormatter.string(fromByteCount: Int64(freeDisk), countStyle: .file) + " free"

        // 4. Uptime
        let uptime = Int(ProcessInfo.processInfo.systemUptime)
        let days = uptime / 86400
        let hours = (uptime % 86400) / 3600
        let mins = (uptime % 3600) / 60
        let uptimeStr = days > 0 ? "\(days)d \(hours)h \(mins)m" : "\(hours)h \(mins)m"

        // 5. Thermal state
        let thermal: String
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: thermal = "Normal"
        case .fair: thermal = "Warm"
        case .serious: thermal = "Elevated"
        case .critical: thermal = "High"
        @unknown default: thermal = "Normal"
        }

        return SystemStatsSnapshot(
            cpuLoadString: loadStr,
            memoryUsedString: memStr,
            memoryFraction: memFraction,
            diskFreeString: diskFreeStr,
            diskUsedFraction: diskUsedFraction,
            uptimeString: uptimeStr,
            thermalLabel: thermal
        )
    }
}
