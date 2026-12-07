import SwiftUI

struct PerformanceMonitorView: View {
    @State private var samples: [PerformanceSample] = []

    var body: some View {
        PerformanceDashboard(samples: samples)
            .navigationTitle("性能监测")
            .task { await monitor() }
    }

    private func monitor() async {
        samples = []
        let sampler = MacPerformanceSampler()
        while let sample = await sampler.read(), !Task.isCancelled {
            samples.removeAll { $0.time < sample.time - PerformanceSample.historyDuration }
            samples.append(sample)
            do {
                try await Task.sleep(for: .seconds(1), tolerance: .milliseconds(50))
            } catch {
                return
            }
        }
    }
}

struct PerformanceDashboard: View {
    let samples: [PerformanceSample]

    var body: some View {
        GeometryReader { geometry in
            let inset: CGFloat = 14
            let gap: CGFloat = 10
            let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: gap), count: 3)
            let width = max(3 * 132 + 2 * gap, geometry.size.width - 2 * inset)
            let cardHeight = max(146, (geometry.size.height - 2 * inset - gap) / 2)

            ScrollView([.vertical, .horizontal]) {
                LazyVGrid(columns: columns, spacing: gap) {
                    ForEach(PerformanceMetric.all) { metric in
                        metricCard(metric).frame(height: cardHeight)
                    }
                    processesCard.frame(height: cardHeight)
                }
                .frame(width: width)
                .padding(inset)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func metricCard(_ metric: PerformanceMetric) -> some View {
        let current = samples.last?[keyPath: metric.value]
        let percentage = current.map(Self.percent)
        let status = samples.count < 2 ? "采集中…" : metric.unavailableMessage

        return card {
            HStack(spacing: 4) {
                heading(metric.title, systemImage: metric.symbol, tint: metric.tint)
                Spacer(minLength: 0)
                Text(percentage ?? "—")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            }
            PerformanceHistoryChart(
                samples: samples, value: metric.value, tint: metric.tint, gap: current == nil ? status : nil)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(metric.title))
        .accessibilityValue(Text(percentage ?? status))
        .help(metric.explanation)
    }

    private var processesCard: some View {
        card {
            HStack {
                heading("进程", systemImage: "list.bullet.rectangle", tint: .secondary)
                Spacer(minLength: 0)
                Text("CPU").font(.caption).foregroundStyle(.secondary)
            }

            if let processes = samples.last?.topProcesses, !processes.isEmpty {
                VStack(spacing: 4) {
                    ForEach(processes) { process in
                        HStack(spacing: 4) {
                            Text(process.name).lineLimit(1).truncationMode(.tail)
                                .help("\(process.name) · PID \(process.pid)")
                            Spacer(minLength: 0)
                            Text(Self.percent(process.load)).monospacedDigit().foregroundStyle(.secondary)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .font(.caption)
                Spacer(minLength: 0)
            } else {
                Text(samples.count < 2 ? "采集中…" : "暂无进程数据")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .help("按最近一次采样区间的 CPU 占用率排序。100% 表示用满一个逻辑核心。")
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8, content: content)
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.09))
            }
    }

    private func heading(_ title: String, systemImage: String, tint: Color) -> some View {
        Label {
            Text(title).lineLimit(1)
        } icon: {
            Image(systemName: systemImage).foregroundStyle(tint)
        }
        .font(.subheadline.weight(.semibold))
        .accessibilityAddTraits(.isHeader)
    }

    private static func percent(_ load: Double) -> String {
        if load > 0, load < 0.001 { return "<0.1%" }
        return load.formatted(.percent.precision(.fractionLength(0...1)))
    }
}

private struct PerformanceMetric: Identifiable {
    let title: String
    let symbol: String
    let tint: Color
    let value: KeyPath<PerformanceSample, Double?>
    let explanation: String
    var unavailableMessage = "暂无数据"

    var id: String { title }

    static var all: [Self] {
        [
            Self(title: "CPU", symbol: "cpu", tint: .blue, value: \.cpu, explanation: "所有逻辑核心的平均占用率。"),
            Self(
                title: "GPU", symbol: "display", tint: .indigo, value: \.gpu,
                explanation: "图形驱动提供的 GPU 占用率，多块 GPU 取最高值。"),
            Self(title: "内存", symbol: "memorychip", tint: .purple, value: \.memory, explanation: "已用物理内存比例，包含常驻和压缩内存。"),
            Self(
                title: "硬盘", symbol: "internaldrive", tint: .green, value: \.disk, explanation: "以最忙磁盘的读写用时估算 I/O 占用率。"),
            Self(
                title: "网络", symbol: "network", tint: .orange, value: \.network,
                explanation: "当前链路中流量较高的方向占链路速率的比例。", unavailableMessage: "暂无链路数据"),
        ]
    }
}
