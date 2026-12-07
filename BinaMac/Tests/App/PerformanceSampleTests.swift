import Foundation
import Testing

@testable import BinaMac

@Suite("Performance sample calculations")
struct PerformanceSampleTests {
    @Test func firstSampleAndLongGapsOnlyShowInstantaneousReadings() {
        let before = counters(time: 1, cpu: .init(user: 2, system: 0, nice: 0, idle: 2))
        let after = counters(time: 5, cpu: .init(user: 5, system: 0, nice: 0, idle: 5))

        for previous in [nil, before] {
            let sample = after.sample(since: previous)
            #expect(sample.gpu == 0.25)
            #expect(sample.memory == 0.5)
            #expect(sample.cpu == nil)
            #expect(sample.disk == nil)
            #expect(sample.network == nil)
            #expect(sample.topProcesses == nil)
        }
    }

    @Test func cpuUsesCounterDeltasIncludingWraparound() {
        let before = counters(time: 7, cpu: .init(user: .max - 4, system: 30, nice: 4, idle: 900))
        let after = counters(time: 8, cpu: .init(user: 5, system: 34, nice: 6, idle: 948))
        let stationary = counters(time: 9, cpu: after.cpu)

        #expect(after.sample(since: before).cpu == 0.25)
        #expect(stationary.sample(since: after).cpu == nil)
    }

    @Test func diskUsesTheBusiestMatchingDeviceAndCapsOverlappingIO() {
        let before = counters(
            time: 1, disks: [1: .init(readTime: 10, writeTime: 10), 2: .init(readTime: 20, writeTime: 20)])
        let after = counters(
            time: 2,
            disks: [
                1: .init(readTime: 100_000_010, writeTime: 150_000_010),
                2: .init(readTime: 500_000_020, writeTime: 250_000_020),
                3: .init(readTime: 5_000_000_000, writeTime: 0),
            ])
        let overlap = counters(time: 3, disks: [2: .init(readTime: 1_600_000_020, writeTime: 450_000_020)])
        let reset = counters(time: 3, disks: [2: .init(readTime: 0, writeTime: 0)])

        #expect(after.sample(since: before).disk == 0.75)
        #expect(overlap.sample(since: after).disk == 1)
        #expect(reset.sample(since: after).disk == nil)
    }

    @Test func networkUsesLinkCapacityAndSkipsTheFirstIntervalAfterChangingInterfaces() {
        let before = counters(time: 1, network: link(index: 1, received: 1_000, sent: 2_000))
        let after = counters(time: 3, network: link(index: 1, received: 1_500, sent: 3_000))
        let changed = counters(time: 4, network: link(index: 2, received: 20_000, sent: 20_000))
        let unknown = counters(time: 4, network: link(index: 1, received: 20_000, sent: 20_000, capacity: 0))
        let reset = counters(time: 4, network: link(index: 1, received: 1, sent: 3_100))

        #expect(after.sample(since: before).network == 0.5)
        #expect(changed.sample(since: after).network == nil)
        #expect(unknown.sample(since: after).network == nil)
        #expect(reset.sample(since: after).network == nil)
    }

    @Test func processRankingUsesRecentCPUTimeAndSkipsReusedPIDs() throws {
        let before = counters(
            time: 1, machTicks: 1_000,
            processes: [
                11: process(300), 12: process(9_000), 13: process(0), 14: process(100),
                15: process(100), 16: process(100), 17: process(90), 18: process(900),
            ])
        let after = counters(
            time: 2, machTicks: 2_000,
            processes: [
                11: process(1_800), 12: process(9_001), 13: process(600), 14: process(700),
                15: process(400), 16: process(300), 17: process(9_000, startedAt: 2),
                18: process(100), 19: process(4_000),
            ])
        let top = try #require(after.sample(since: before).topProcesses)

        #expect(top.map(\.pid) == [11, 13, 14, 15, 16])
        #expect(top.first?.load == 1.5)
    }

    private func counters(
        time: TimeInterval, machTicks: UInt64 = 0, cpu: PerformanceCounters.CPU? = nil,
        disks: [UInt64: PerformanceCounters.Disk] = [:], network: PerformanceCounters.Network? = nil,
        processes: [Int32: PerformanceCounters.ProcessTime]? = nil
    ) -> PerformanceCounters {
        PerformanceCounters(
            time: time, machTicks: machTicks, cpu: cpu, gpu: 0.25, memory: 0.5,
            disks: disks, network: network, processes: processes)
    }

    private func link(index: UInt32, received: UInt64, sent: UInt64, capacity: Double = 8_000)
        -> PerformanceCounters.Network
    {
        PerformanceCounters.Network(index: index, bitsPerSecond: capacity, receivedBytes: received, sentBytes: sent)
    }

    private func process(_ ticks: UInt64, startedAt: UInt64 = 1) -> PerformanceCounters.ProcessTime {
        PerformanceCounters.ProcessTime(name: "Fixture", startedAt: startedAt, cpuTicks: ticks)
    }
}
