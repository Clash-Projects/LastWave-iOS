import Foundation

extension StatsRange {
    var title: String {
        switch self {
        case .today: "Today"
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        }
    }

    var periodTitle: String { self == .today ? title : "This \(title)" }

    var previousTitle: String { self == .today ? "yesterday" : "last \(title.lowercased())" }

    /// The name of one bar of the timeline in full.
    func barTitle(_ start: Date) -> String {
        switch self {
        case .today: start.formatted(date: .omitted, time: .shortened)
        case .week, .month: start.formatted(.dateTime.weekday(.wide).day().month(.wide))
        case .year: start.formatted(.dateTime.month(.wide).year())
        }
    }
}

extension ListeningStats.DayPart {
    var title: String {
        switch self {
        case .morning: "Morning"
        case .afternoon: "Afternoon"
        case .evening: "Evening"
        case .night: "Night"
        }
    }

    var symbol: String {
        switch self {
        case .morning: "sunrise.fill"
        case .afternoon: "sun.max.fill"
        case .evening: "sunset.fill"
        case .night: "moon.stars.fill"
        }
    }

    /// Who listens mostly then.
    var listener: String {
        switch self {
        case .morning: "Early Bird"
        case .afternoon: "Daylight Listener"
        case .evening: "Evening Listener"
        case .night: "Night Owl"
        }
    }
}

extension ListeningStats {
    /// "12% more than by this time last month"; nil when there is nothing to compare with.
    var changeText: String? {
        guard let change else { return nil }
        let moment = "by this time \(range.previousTitle)"
        if abs(change) < 0.005 { return "As \(comparesTime ? "much" : "many plays") as \(moment)" }
        let percent = abs(change).formatted(.percent.precision(.fractionLength(0)))
        return "\(percent) \(change > 0 ? "more" : comparesTime ? "less" : "fewer")\(comparesTime ? "" : " plays") than \(moment)"
    }
}

/// "3h 20m", or "3 hours, 20 minutes" for VoiceOver.
func listeningTime(_ seconds: TimeInterval, isSpoken: Bool = false) -> String {
    Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: isSpoken ? .wide : .narrow))
}

/// "1 play", "1,204 plays".
func counted(_ count: Int, _ noun: String) -> String { "\(count.formatted()) \(noun)\(count == 1 ? "" : "s")" }

/// `minutes` for "9:00 PM" in a sentence, without them for "9 PM" on an axis.
func hourName(_ hour: Int, minutes: Bool = true) -> String {
    // Any day on which clocks do not change will do.
    guard let date = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date(timeIntervalSince1970: 1_000_000_000)) else {
        return "\(hour)"
    }
    return minutes ? date.formatted(date: .omitted, time: .shortened) : date.formatted(.dateTime.hour())
}
