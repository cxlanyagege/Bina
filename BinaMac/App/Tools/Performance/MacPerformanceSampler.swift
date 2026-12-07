import Darwin
import Foundation
import IOKit

/// Owns the counters for one monitoring session and reads them off the main actor.
actor MacPerformanceSampler {
    private var previous: PerformanceCounters?

    func read() -> PerformanceSample? {
        guard !Task.isCancelled else { return nil }
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let counters = PerformanceCounters(
            time: Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1_000_000_000,
            machTicks: mach_absolute_time(),
            cpu: Self.readCPU(host: host), gpu: Self.readGPU(), memory: Self.readMemory(host: host),
            disks: Self.readDisks(), network: MacNetworkCounters.read(), processes: Self.readProcesses())
        guard !Task.isCancelled else { return nil }
        let sample = counters.sample(since: previous)
        previous = counters
        return sample
    }

    private static func readCPU(host: host_t) -> PerformanceCounters.CPU? {
        var info = host_cpu_load_info()
        let capacity = MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(capacity)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard status == KERN_SUCCESS, count == capacity else { return nil }
        let (user, system, idle, nice) = info.cpu_ticks
        return PerformanceCounters.CPU(user: user, system: system, nice: nice, idle: idle)
    }

    private static func readMemory(host: host_t) -> Double? {
        var info = vm_statistics64()
        let capacity = MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(capacity)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        let physicalMemory = ProcessInfo.processInfo.physicalMemory
        var pageSize: vm_size_t = 0
        guard status == KERN_SUCCESS, physicalMemory > 0, host_page_size(host, &pageSize) == KERN_SUCCESS,
            pageSize > 0
        else { return nil }

        // Anonymous pages exclude the file cache. Count the compressor's physical pages.
        let usedPages =
            Double(info.internal_page_count) + Double(info.wire_count) + Double(info.compressor_page_count)
            - Double(info.purgeable_count)
        return min(1, max(0, usedPages) * Double(pageSize) / Double(physicalMemory))
    }

    private static func readGPU() -> Double? {
        var peak: Double?
        forEachService(matching: "IOAccelerator") { service in
            guard let statistics = statistics(for: service, key: "PerformanceStatistics") else { return }
            let utilization = ["Device Utilization %", "GPU Activity(%)"].lazy
                .compactMap { (statistics[$0] as? NSNumber)?.doubleValue }
                .first { (0...100).contains($0) }
            if let utilization {
                peak = max(peak ?? 0, utilization / 100)
            }
        }
        return peak
    }

    private static func readDisks() -> [UInt64: PerformanceCounters.Disk] {
        var counters: [UInt64: PerformanceCounters.Disk] = [:]
        forEachService(matching: "IOBlockStorageDriver") { service in
            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS,
                let statistics = statistics(for: service, key: "Statistics"),
                let read = statistics["Total Time (Read)"] as? NSNumber,
                let write = statistics["Total Time (Write)"] as? NSNumber
            else { return }
            counters[id] = PerformanceCounters.Disk(readTime: read.uint64Value, writeTime: write.uint64Value)
        }
        return counters
    }

    private static func forEachService(matching serviceClass: String, _ visit: (io_service_t) -> Void) {
        var iterator: io_iterator_t = 0
        guard let matching = IOServiceMatching(serviceClass),
            IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS
        else { return }
        defer { IOObjectRelease(iterator) }
        var service = IOIteratorNext(iterator)
        while service != 0 {
            visit(service)
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
    }

    private static func statistics(for service: io_service_t, key: String) -> [String: Any]? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            as? [String: Any]
    }

    private static func readProcesses() -> [Int32: PerformanceCounters.ProcessTime]? {
        let estimate = Int(proc_listallpids(nil, 0))
        guard estimate > 0 else { return nil }
        // Leave space for processes created between listing and filling the buffer.
        var pids = [pid_t](repeating: 0, count: estimate * 2)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        guard count > 0 else { return nil }
        var counters: [Int32: PerformanceCounters.ProcessTime] = [:]
        counters.reserveCapacity(Int(count))

        let size = Int32(MemoryLayout<proc_taskallinfo>.size)
        for pid in pids.prefix(Int(count)) where pid > 0 {
            guard !Task.isCancelled else { return nil }
            var info = proc_taskallinfo()
            guard proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &info, size) == size else { continue }
            let name = processName(info.pbsd.pbi_name)
            let fallback = name.isEmpty ? processName(info.pbsd.pbi_comm) : name
            let startedAt = info.pbsd.pbi_start_tvsec * 1_000_000 + info.pbsd.pbi_start_tvusec
            // Task CPU time is reported in Mach absolute ticks, the same unit as mach_absolute_time().
            let cpuTicks = info.ptinfo.pti_total_user + info.ptinfo.pti_total_system
            counters[pid] = PerformanceCounters.ProcessTime(
                name: fallback.isEmpty ? "PID \(pid)" : fallback, startedAt: startedAt, cpuTicks: cpuTicks)
        }
        return counters.isEmpty ? nil : counters
    }

    private static func processName<Name>(_ name: Name) -> String {
        withUnsafeBytes(of: name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
