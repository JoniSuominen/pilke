import SwiftUI
import WidgetKit

// Drawing parts shared by widgets, the app, and the watch app.

extension AgendaItem {
    /// The title. A reminder has an empty circle before it, as in Reminders.
    var labelText: Text {
        isReminder == true ? Text("\(Image(systemName: "circle")) \(displayTitle)") : Text(displayTitle)
    }
}

/// Today's UV hour by hour, past hours faded. Height carries the level and
/// color only repeats it. The value and detail speak, so VoiceOver skips it.
struct UVDayBars: View {
    let hours: [HourlyValue]
    let now: Date
    var scale: CGFloat = 1

    @Environment(\.widgetAppearanceStyle) private var appearance

    var body: some View {
        // Full height is at least High, so a weak day does not look like a strong one.
        let top = max(6, hours.map(\.value).max() ?? 0)
        GeometryReader { proxy in
            HStack(alignment: .bottom, spacing: 2 * scale) {
                ForEach(hours, id: \.startsAt) { hour in
                    RoundedRectangle(cornerRadius: 1 * scale)
                        .fill(appearance.tint(named: UVLevel(index: hour.value).tint))
                        .frame(maxWidth: 8 * scale)
                        .frame(height: max(2 * scale, proxy.size.height * CGFloat(hour.value / top)))
                        .opacity(hour.startsAt.addingTimeInterval(60 * 60) <= now ? 0.3 : 1)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottomLeading)
        }
        .widgetAccentable()
        .accessibilityHidden(true)
    }
}

enum TileTint {
    static let names = ["pink", "mint", "blue", "violet", "indigo", "orange", "yellow", "green", "red", "teal", "gray"]

    /// Light versions of every tint, for dark gradient backgrounds. Each is at
    /// least 4.5:1 against the gradients in `WidgetAppearance`.
    static func brightComponents(_ name: String) -> WidgetRGB {
        switch name {
        case "pink": return WidgetRGB(red: 1.00, green: 0.74, blue: 0.85)
        case "mint": return WidgetRGB(red: 0.55, green: 0.95, blue: 0.80)
        case "blue": return WidgetRGB(red: 0.62, green: 0.84, blue: 1.00)
        case "violet": return WidgetRGB(red: 0.86, green: 0.77, blue: 1.00)
        case "indigo": return WidgetRGB(red: 0.76, green: 0.78, blue: 1.00)
        case "orange": return WidgetRGB(red: 1.00, green: 0.75, blue: 0.45)
        case "yellow": return WidgetRGB(red: 1.00, green: 0.88, blue: 0.40)
        case "green": return WidgetRGB(red: 0.55, green: 0.95, blue: 0.60)
        case "red": return WidgetRGB(red: 1.00, green: 0.72, blue: 0.70)
        case "teal": return WidgetRGB(red: 0.45, green: 0.92, blue: 0.92)
        default: return WidgetRGB(red: 0.82, green: 0.84, blue: 0.88)
        }
    }

    static func bright(_ name: String) -> Color {
        brightComponents(name).color
    }

    static func color(_ name: String) -> Color {
        switch name {
        case "pink": return .pink
        case "mint": return .mint
        case "blue": return .blue
        case "violet": return .purple
        case "indigo": return .indigo
        case "orange": return .orange
        // System yellow is hard to read on a light widget background.
        case "yellow": return Color(red: 0.85, green: 0.65, blue: 0.0)
        case "green": return .green
        case "red": return .red
        case "teal": return .teal
        default: return .gray
        }
    }
}
