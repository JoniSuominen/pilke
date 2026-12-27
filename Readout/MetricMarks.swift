import SwiftUI

/// A small drawing of where a value sits. Only metrics with a real scale get
/// one: a forecast range, an index with fixed steps, a score, or a goal.
enum MetricMark: Equatable {
    /// 0 to 1 between two labelled ends.
    case range(position: Double, low: String, high: String)
    case segments(filled: Int, total: Int)
    /// 0 to 1 of a goal or full score.
    case bar(Double)
}

extension DashboardMetric {
    var mark: MetricMark? {
        switch id {
        case "temperature":
            guard let numericValue, let rangeLow, let rangeHigh, rangeHigh > rangeLow else { return nil }
            return .range(
                position: min(max((numericValue - rangeLow) / (rangeHigh - rangeLow), 0), 1),
                low: WeatherFormat.temperature(rangeLow),
                high: WeatherFormat.temperature(rangeHigh)
            )
        case "uv":
            guard let numericValue, let targetValue, numericValue.isFinite, targetValue >= 1 else { return nil }
            let total = Int(targetValue)
            return .segments(filled: min(max(Int(numericValue.rounded()), 0), total), total: total)
        case "airQuality", "readiness", "ouraSleepScore", "ouraActivityScore", "steps", "exercise":
            return gaugeProgress.map(MetricMark.bar)
        default:
            return nil
        }
    }

    /// Weather symbols change with the forecast; the rest only decorate a name.
    var symbolCarriesData: Bool { ["temperature", "tomorrow", "sun"].contains(id) }

    /// Agenda lines without the event already shown as next.
    func agendaItems(besides next: DashboardMetric?) -> [AgendaItem] {
        var items = self.items ?? []
        if let start = next?.observedAt,
           let index = items.firstIndex(where: { !$0.isAllDay && $0.isReminder != true && $0.startsAt == start && $0.endsAt == next?.endsAt }) {
            items.remove(at: index)
        }
        return items
    }
}

/// Hidden from VoiceOver: the value and detail beside it say the same.
struct MetricMarkView: View {
    let mark: MetricMark
    let tint: Color

    @ScaledMetric(relativeTo: .caption) private var thickness: CGFloat = 5

    var body: some View {
        Group {
            switch mark {
            case .range(let position, let low, let high):
                HStack(spacing: 8) {
                    Text(low)
                    GeometryReader { proxy in
                        let knob = thickness * 2
                        ZStack(alignment: .leading) {
                            track.frame(height: thickness)
                            Circle().fill(tint).frame(width: knob, height: knob)
                                .offset(x: position * (proxy.size.width - knob))
                        }
                        .frame(maxHeight: .infinity)
                    }
                    .frame(height: thickness * 2)
                    Text(high)
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            case .segments(let filled, let total):
                HStack(spacing: 2) {
                    ForEach(0..<total, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 1)
                            .fill(index < filled ? AnyShapeStyle(tint) : AnyShapeStyle(.quaternary))
                    }
                }
                .frame(height: thickness)
            case .bar(let fraction):
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        track
                        Capsule().fill(tint).frame(width: max(thickness, fraction * proxy.size.width))
                    }
                }
                .frame(height: thickness)
            }
        }
        .accessibilityHidden(true)
    }

    private var track: some View { Capsule().fill(.quaternary) }
}
