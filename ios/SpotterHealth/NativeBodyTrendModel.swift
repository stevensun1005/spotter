import Foundation

struct NativeBodyTrendSample: Sendable {
    let date: Date
    let value: Double
}

enum NativeBodyTrendGrouping: String, CaseIterable, Identifiable, Sendable {
    case day = "日均"
    case week = "周均"
    case month = "月均"

    var id: Self { self }

    var component: Calendar.Component {
        switch self {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        }
    }
}

struct NativeBodyTrendSnapshot: Sendable {
    struct Point: Identifiable, Sendable {
        let periodStart: Date
        let plotDate: Date
        let value: Double
        let sampleCount: Int
        let segment: Int

        var id: Date { periodStart }
    }

    struct Series: Sendable {
        let points: [Point]
        let latest: NativeBodyTrendSample?

        var count: Int { points.reduce(0) { $0 + $1.sampleCount } }

        func point(in period: Date) -> Point? { points.first { $0.periodStart == period } }
    }

    let firstDay: Date
    let lastDay: Date
    let dateDomain: ClosedRange<Date>
    let grouping: NativeBodyTrendGrouping
    let weight: Series
    let bodyFat: Series
    let calendar: Calendar

    var isEmpty: Bool { weight.points.isEmpty && bodyFat.points.isEmpty }

    static var localCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    init(weight: [NativeBodyTrendSample], bodyFat: [NativeBodyTrendSample], dates: ClosedRange<Date>,
         grouping: NativeBodyTrendGrouping, calendar: Calendar = Self.localCalendar) {
        self.calendar = calendar
        self.grouping = grouping
        firstDay = calendar.startOfDay(for: dates.lowerBound)
        lastDay = calendar.startOfDay(for: dates.upperBound)
        let end = calendar.date(byAdding: .day, value: 1, to: lastDay) ?? dates.upperBound
        let window = DateInterval(start: firstDay, end: end)
        dateDomain = firstDay...end
        self.weight = Self.aggregate(weight, window: window, grouping: grouping, calendar: calendar)
        self.bodyFat = Self.aggregate(bodyFat, window: window, grouping: grouping, calendar: calendar)
    }

    func period(containing date: Date) -> Date? {
        calendar.dateInterval(of: grouping.component, for: min(date, lastDay))?.start
    }

    func periodLabel(at period: Date) -> String {
        switch grouping {
        case .day:
            return spotterBodyTrendDateLabel(period)
        case .week:
            let end = calendar.date(byAdding: .day, value: 6, to: period) ?? period
            return "\(spotterBodyTrendDateLabel(max(period, firstDay))) – \(spotterBodyTrendDateLabel(min(end, lastDay)))"
        case .month:
            let components = calendar.dateComponents([.year, .month], from: period)
            return "\(components.year ?? 0) 年 \(components.month ?? 0) 月"
        }
    }

    private static func aggregate(_ samples: [NativeBodyTrendSample], window: DateInterval,
                                  grouping: NativeBodyTrendGrouping, calendar: Calendar) -> Series {
        var latest: NativeBodyTrendSample?
        var totals: [Date: (sum: Double, count: Int)] = [:]
        for sample in samples where sample.value.isFinite && sample.date >= window.start && sample.date < window.end {
            guard let period = calendar.dateInterval(of: grouping.component, for: sample.date)?.start else { continue }
            if latest.map({ $0.date <= sample.date }) ?? true { latest = sample }
            let accumulated = totals[period, default: (0, 0)]
            totals[period] = (accumulated.sum + sample.value, accumulated.count + 1)
        }

        var previous: Date?
        var segment = 0
        let points = totals.keys.sorted().compactMap { period -> Point? in
            guard let total = totals[period] else { return nil }
            if let previous, calendar.dateInterval(of: grouping.component, for: previous)?.end != period {
                segment += 1
            }
            previous = period
            return Point(periodStart: period, plotDate: max(period, window.start),
                         value: total.sum / Double(total.count), sampleCount: total.count, segment: segment)
        }
        return Series(points: points, latest: latest)
    }
}

func spotterBodyTrendDateLabel(_ date: Date) -> String {
    date.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).locale(Locale(identifier: "zh_CN")))
}
