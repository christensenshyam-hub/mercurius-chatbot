import Foundation

/// A calendar day with no time and no time zone (2026-12-22). Every "days
/// apart" rule in the learning loop counts these, so a 23- or 25-hour day
/// (DST) is still one day, and a saved test date stays on its day when the
/// student travels.
///
/// Always Gregorian: a device set to another calendar still counts the same days.
public struct StudyDay: Hashable, Comparable, Sendable {
    /// Days since 1970-01-01.
    public let ordinal: Int

    public init(ordinal: Int) { self.ordinal = ordinal }

    /// The day `date` falls on in `calendar`'s time zone.
    public init(_ date: Date, calendar: Calendar) {
        let parts = Self.gregorian(calendar.timeZone).dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year ?? 1970, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    public init(year: Int, month: Int, day: Int) {
        let noon = Self.utc.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? Date(timeIntervalSince1970: 0)
        ordinal = Int((noon.timeIntervalSince1970 / 86_400).rounded(.down))
    }

    public static func < (lhs: StudyDay, rhs: StudyDay) -> Bool { lhs.ordinal < rhs.ordinal }

    public func adding(_ days: Int) -> StudyDay { StudyDay(ordinal: ordinal + days) }

    /// Days from this day to `other` (negative when it is earlier).
    public func days(to other: StudyDay) -> Int { other.ordinal - ordinal }

    /// Year, month and day, for a wall-clock trigger.
    public var components: DateComponents {
        Self.utc.dateComponents([.year, .month, .day], from: utcNoon)
    }

    /// 1 = Sunday … 7 = Saturday.
    public var weekday: Int { Self.utc.component(.weekday, from: utcNoon) }

    public var isWeekend: Bool { weekday == 1 || weekday == 7 }

    /// The first moment of the day in `calendar`'s time zone (not always
    /// 00:00: some zones start DST at midnight).
    public func start(in calendar: Calendar) -> Date {
        let local = Self.gregorian(calendar.timeZone)
        var parts = components
        parts.hour = 12
        return local.startOfDay(for: local.date(from: parts) ?? utcNoon)
    }

    private var utcNoon: Date { Date(timeIntervalSince1970: Double(ordinal) * 86_400 + 43_200) }

    private static let utc = gregorian(TimeZone(secondsFromGMT: 0)!)

    private static func gregorian(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }
}

/// Saved as "2026-12-22".
extension StudyDay: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let numbers = try container.decode(String.self).split(separator: "-").compactMap { Int($0) }
        guard numbers.count == 3, (1...12).contains(numbers[1]), (1...31).contains(numbers[2]) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a day")
        }
        self.init(year: numbers[0], month: numbers[1], day: numbers[2])
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

extension StudyDay: CustomStringConvertible {
    public var description: String {
        let parts = components
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
