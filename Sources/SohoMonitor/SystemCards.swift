import SohoMonitorCore
import SwiftUI

/// Metrics of the compact CPU and memory cards: shorter than the other cards, same content.
private enum Compact {
    static let spacing: CGFloat = 6
    static let padding = EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
    static let sparklineHeight: CGFloat = 22
}

/// The CPU card: total usage, chip name, thin bar, history and core pills.
struct CPUCard: View {
    let card: MetricCardModel

    var body: some View {
        MetricCard(card: card, symbol: "cpu", title: "CPU", accent: CardColor.cpu)
    }
}

/// The memory card: used share, used / total, thin bar, history, pressure and swap pills.
struct MemoryCard: View {
    let card: MetricCardModel

    var body: some View {
        MetricCard(card: card, symbol: "memorychip", title: "Memory", accent: CardColor.memory)
    }
}

/// A compact card. Its body reads only the header; the bar, the line and the pills read their own property in their
/// own view, so a tick that changes only the line redraws only the line (#107).
private struct MetricCard: View {
    let card: MetricCardModel
    let symbol: String
    let title: String
    let accent: Color

    var body: some View {
        let header = card.header
        let tint = CardColor.tint(header.level, accent: accent)
        GlassCard(sheen: CardColor.sheen(accent), spacing: Compact.spacing, padding: Compact.padding) {
            MetricHeader(
                symbol: symbol, title: title, subtitle: header.subtitle, figure: header.figure, tint: tint,
                compact: true
            )
            .help(header.help)
            CardBar(card: card, tint: tint)
            CardLine(card: card, tint: tint)
            CardPills(card: card, accent: accent)
        }
    }
}

private struct CardBar: View {
    let card: MetricCardModel
    let tint: Color

    var body: some View {
        ThinBar(fraction: card.fraction, tint: tint)
    }
}

private struct CardLine: View {
    let card: MetricCardModel
    let tint: Color

    var body: some View {
        Sparkline(
            values: card.line, capacity: SystemModel.historyCapacity, tint: tint, height: Compact.sparklineHeight)
    }
}

private struct CardPills: View {
    let card: MetricCardModel
    let accent: Color

    var body: some View {
        PillRow(
            pills: card.pills.map { pill in
                InfoPill(text: pill.text, tint: color(pill.tint), help: pill.help, spoken: pill.spoken)
            })
    }

    private func color(_ tint: CardPill.Tint?) -> Color? {
        switch tint {
        case nil: nil
        case .critical: CardColor.critical
        case .level(let level): CardColor.tint(level, accent: accent)
        }
    }
}

/// CPU and memory side by side, as on the desktop panel.
struct SystemCards: View {
    let model: SystemModel

    var body: some View {
        // Same height for both cards, whatever their pills.
        // 10 pt between the two glasses: their shadow margins overlap.
        HStack(alignment: .top, spacing: 10 - 2 * PanelMetrics.shadowMargin) {
            CPUCard(card: model.cpuCard)
                .frame(maxHeight: .infinity, alignment: .top)
            MemoryCard(card: model.memoryCard)
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .fixedSize(horizontal: false, vertical: true)
        // The pair is one handle: the gap between the cards and their square corners drag the panel too.
        .background { Color.clear.panelHandle(.rect).padding(PanelMetrics.shadowMargin) }
    }
}

// MARK: - Previews (states of the design system: normal, warning, critical, unavailable, loading)

private enum PreviewData {
    static let info = CPUInfo(
        name: "Apple M4", physicalCores: 10, logicalCores: 10, levels: [(4, "Performance"), (6, "Efficiency")])

    static func wave(_ base: Double, _ swing: Double) -> [Double] {
        // Split into typed steps: as one expression it exceeds the type checker's time limit on the CI runner.
        (0..<90).map { (index: Int) -> Double in
            let x = Double(index)
            let slow: Double = swing * sin(x / 6)
            let fast: Double = swing / 3 * sin(x / 1.7)
            return base + slow + fast
        }
    }

    static func cpu(_ total: Double) -> MetricStatus<CPUUsage> {
        .value(CPUUsage(total: total, user: total * 0.7, system: total * 0.3, perCore: []))
    }

    @MainActor static func cpuCard(_ status: MetricStatus<CPUUsage>, history: [Double]) -> CPUCard {
        CPUCard(
            card: MetricCardModel(
                MetricCardState(
                    capacity: SystemModel.historyCapacity, display: .cpu(status, info: info), history: history)))
    }

    @MainActor static func memoryCard(_ status: MetricStatus<MemoryReading>, history: [Double]) -> MemoryCard {
        MemoryCard(
            card: MetricCardModel(
                MetricCardState(capacity: SystemModel.historyCapacity, display: .memory(status), history: history)))
    }

    static func memory(usedPages: UInt64, pressure: MemoryPressure?) -> MetricStatus<MemoryReading> {
        let pages = VMPageCounts(
            free: 0, active: usedPages, inactive: 0, speculative: 0, wired: 80_000, compressed: 40_000, purgeable: 0,
            external: 120_000)
        return .value(
            MemoryReading(
                pages: pages, pageSize: 16_384, total: 17_179_869_184,
                swap: SwapUsage(total: 2_147_483_648, used: 805_306_368), pressure: pressure))
    }
}

#Preview("States") {
    VStack(spacing: 10) {
        HStack(alignment: .top, spacing: 10 - 2 * PanelMetrics.shadowMargin) {
            PreviewData.cpuCard(PreviewData.cpu(0.23), history: PreviewData.wave(0.25, 0.12))
            PreviewData.memoryCard(
                PreviewData.memory(usedPages: 400_000, pressure: .normal), history: PreviewData.wave(0.5, 0.05))
        }
        HStack(alignment: .top, spacing: 10 - 2 * PanelMetrics.shadowMargin) {
            PreviewData.cpuCard(PreviewData.cpu(0.78), history: PreviewData.wave(0.7, 0.15))
            PreviewData.memoryCard(
                PreviewData.memory(usedPages: 800_000, pressure: .warning), history: PreviewData.wave(0.8, 0.05)
            )
        }
        HStack(alignment: .top, spacing: 10 - 2 * PanelMetrics.shadowMargin) {
            PreviewData.cpuCard(PreviewData.cpu(0.96), history: PreviewData.wave(0.9, 0.08))
            PreviewData.memoryCard(
                PreviewData.memory(usedPages: 900_000, pressure: .critical),
                history: PreviewData.wave(0.9, 0.04))
        }
        HStack(alignment: .top, spacing: 10 - 2 * PanelMetrics.shadowMargin) {
            PreviewData.cpuCard(.unavailable("host_processor_info: (os/kern) failure"), history: [])
            PreviewData.memoryCard(.loading, history: [])
        }
    }
    .frame(width: PanelMetrics.outerWidth)
    .padding(24)
}
