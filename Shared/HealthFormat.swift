import Foundation

enum HealthFormat {
    static func stepsDetail(goal: Int) -> String { "Goal \(goal.formatted())" }

    static func exerciseDetail(goal: Double) -> String { "min today · goal \(Int(goal.rounded()))" }

    /// "5.2 km" or "3.2 mi", following the iPhone's region.
    static func distance(meters: Double, locale: Locale = .current) -> String {
        Measurement(value: max(0, meters), unit: UnitLength.meters).formatted(
            .measurement(width: .abbreviated, usage: .road, numberFormatStyle: .number.precision(.fractionLength(1)))
                .locale(locale)
        )
    }

    /// "45m" or "1h 5m".
    static func duration(seconds: TimeInterval) -> String {
        let minutes = Int((max(0, seconds) / 60).rounded())
        return minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m"
    }
}
