import Foundation

struct PerformanceSample: Sendable {
    static let historyDuration: TimeInterval = 60
    static let maximumInterval: TimeInterval = 3

    let time: TimeInterval
    let gpu: Double?
    let memory: Double?
    var cpu: Double?
    var disk: Double?
    var network: Double?
    var topProcesses: [PerformanceProcess]?
}

struct PerformanceProcess: Identifiable, Sendable {
    let pid: Int32
    let name: String
    /// A load of 1 uses one logical core for the entire sample interval.
    let load: Double

    var id: Int32 { pid }
}

struct PerformanceCounters {
    struct CPU {
        let user: UInt32
        let system: UInt32
        let nice: UInt32
        let idle: UInt32

        func load(since previous: Self) -> Double? {
            // Mach exposes these counters as 32-bit values, including on 64-bit Macs.
            let active =
                UInt64(user &- previous.user) + UInt64(system &- previous.system) + UInt64(nice &- previous.nice)
            let total = active + UInt64(idle &- previous.idle)
            return total > 0 ? Double(active) / Double(total) : nil
        }
    }

    struct Disk {
        let readTime: UInt64
        let writeTime: UInt64

        func seconds(since previous: Self) -> TimeInterval? {
            guard readTime >= previous.readTime, writeTime >= previous.writeTime else { return nil }
            return (Double(readTime - previous.readTime) + Double(writeTime - previous.writeTime)) / 1_000_000_000
        }
    }

    struct Network {
        let index: UInt32
        let bitsPerSecond: Double
        let receivedBytes: UInt64
        let sentBytes: UInt64

        func load(since previous: Self, interval: TimeInterval) -> Double? {
            guard index == previous.index, bitsPerSecond.isFinite, bitsPerSecond > 0,
                receivedBytes >= previous.receivedBytes, sentBytes >= previous.sentBytes
            else { return nil }
            let busiestDirection = max(receivedBytes - previous.receivedBytes, sentBytes - previous.sentBytes)
            return min(1, Double(busiestDirection) * 8 / interval / bitsPerSecond)
        }
    }

    struct ProcessTime {
        let name: String
        let startedAt: UInt64
        let cpuTicks: UInt64
    }

    let time: TimeInterval
    let machTicks: UInt64
    let cpu: CPU?
    let gpu: Double?
    let memory: Double?
    let disks: [UInt64: Disk]
    let network: Network?
    let processes: [Int32: ProcessTime]?

    func sample(since previous: Self?) -> PerformanceSample {
        var result = PerformanceSample(time: time, gpu: gpu, memory: memory)
        guard let previous else { return result }
        let interval = time - previous.time
        guard interval > 0, interval <= PerformanceSample.maximumInterval else { return result }

        if let cpu, let previousCPU = previous.cpu {
            result.cpu = cpu.load(since: previousCPU)
        }
        // Read and write operations can overlap. Cap the estimate at a fully occupied device.
        result.disk = disks.compactMap { id, disk in previous.disks[id].flatMap(disk.seconds) }.max().map {
            min(1, $0 / interval)
        }
        if let network, let previousNetwork = previous.network {
            result.network = network.load(since: previousNetwork, interval: interval)
        }
        result.topProcesses = topProcesses(since: previous)
        return result
    }

    private func topProcesses(since previous: Self) -> [PerformanceProcess]? {
        guard let processes, let previousProcesses = previous.processes, machTicks > previous.machTicks else {
            return nil
        }
        let elapsed = Double(machTicks - previous.machTicks)
        let loads = processes.compactMap { pid, process -> PerformanceProcess? in
            guard let prior = previousProcesses[pid], prior.startedAt == process.startedAt,
                process.cpuTicks >= prior.cpuTicks
            else { return nil }
            return PerformanceProcess(
                pid: pid, name: process.name, load: Double(process.cpuTicks - prior.cpuTicks) / elapsed)
        }
        return Array(
            loads.sorted { first, second in
                first.load == second.load ? first.pid < second.pid : first.load > second.load
            }.prefix(5))
    }
}
