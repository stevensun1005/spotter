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

    /// The grouping that still leaves several points on the chart when records cover this many days.
    static func suggested(forRecordedDays days: Int) -> Self {
        if days < 21 { return .day }
        if days < 92 { return .week }
        return .month
    }
}

/// How a measurement moved over the last four weeks: a least-squares line through one average per day.
struct NativeBodyTrendChange: Equatable, Sendable {
    static let windowDays = 28
    /// Fewer days or a shorter stretch shows water and scale noise more than a trend.
    static let minimumDays = 3
    static let staleDays = 7
    static let minimumSpanDays = 7
    /// A weigh-in further from the window's median than both limits is treated as a typing mistake.
    /// The same limits as the weigh-ins used for calorie calibration.
    static let weightOutlier = (absolute: 3.0, share: 0.04)

    /// Days from the first to the last day with a reading inside the window.
    let spanDays: Int
    /// Change per week along the line, negative when falling.
    let weekly: Double

    /// Change along the line from the first to the last day with a reading.
    var total: Double { weekly * Double(spanDays) / 7 }

    var periodLabel: String { spanDays >= 25 ? "近 4 周" : "近 \(spanDays) 天" }

    static func recent(_ samples: [NativeBodyTrendSample], through today: Date,
                       calendar: Calendar = NativeBodyTrendSnapshot.localCalendar,
                       outlier: (absolute: Double, share: Double)? = nil) -> Self? {
        let end = calendar.startOfDay(for: today)
        guard let start = calendar.date(byAdding: .day, value: 1 - windowDays, to: end),
              let after = calendar.date(byAdding: .day, value: 1, to: end) else { return nil }
        var days: [Int: (sum: Double, count: Double)] = [:]
        for sample in samples where sample.value.isFinite && sample.date >= start && sample.date < after {
            guard let day = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: sample.date)).day else { continue }
            let entry = days[day] ?? (sum: 0, count: 0)
            days[day] = (sum: entry.sum + sample.value, count: entry.count + 1)
        }
        var daily = days.map { (day: Double($0.key), value: $0.value.sum / $0.value.count) }.sorted { $0.day < $1.day }
        if let outlier, !daily.isEmpty {
            let sorted = daily.map { $0.value }.sorted()
            let median = (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
            daily = daily.filter { abs($0.value - median) <= max(outlier.absolute, abs(median) * outlier.share) }
        }
        guard daily.count >= minimumDays, let first = daily.first, let last = daily.last else { return nil }
        // 最近一周没有新读数时，「近 N 天」已经不是现在的变化。
        guard Double(windowDays - 1) - last.day <= Double(staleDays) else { return nil }
        let span = Int(last.day - first.day)
        guard span >= minimumSpanDays else { return nil }
        let count = Double(daily.count)
        let meanDay = daily.reduce(0) { $0 + $1.day } / count
        let meanValue = daily.reduce(0) { $0 + $1.value } / count
        let spread = daily.reduce(0) { $0 + ($1.day - meanDay) * ($1.day - meanDay) }
        let slope = daily.reduce(0) { $0 + ($1.day - meanDay) * ($1.value - meanValue) } / spread
        guard spread > 0, slope.isFinite else { return nil }
        return Self(spanDays: span, weekly: slope * 7)
    }

    /// "+0.3" or "−1.2" with the true minus sign, or nil when the change rounds to nothing.
    static func signed(_ value: Double, fractionDigits: Int = 1) -> String? {
        let scale = pow(10, Double(fractionDigits))
        let rounded = (value * scale).rounded() / scale
        guard rounded != 0, rounded.isFinite else { return nil }
        var text = String(format: "%.\(fractionDigits)f", abs(rounded))
        if fractionDigits > 1, text.hasSuffix("0") { text.removeLast() }
        return (rounded > 0 ? "+" : "−") + text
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

/// The weekly change a saved loss or gain pace plans for, to show beside the measured change.
/// It is the formula estimate from NativeNutritionGoalModel.swift without record calibration, so it can differ
/// slightly from the figure the estimator showed when records were used.
enum NativeBodyTrendTarget {
    static func weeklyChange(goal: String, activity: String, trainingDays: Double?, pace: String, age: Int, male: Bool,
                             heightCm: Double, weightKg: Double, bodyFatPercent: Double?) -> Double? {
        guard let goal = NativeNutritionGoal(rawValue: goal), goal == .lose || goal == .gain,
              let activity = NativeNutritionActivity(rawValue: activity),
              let trainingDays, let days = Int(exactly: trainingDays), (0...7).contains(days) else { return nil }
        let input = NativeNutritionGoalInput(age: age, male: male, heightCm: heightCm, weightKg: weightKg, activity: activity,
                                             trainingDays: days, goal: goal,
                                             pace: NativeNutritionPace(rawValue: pace) ?? .standard,
                                             bodyFatPercent: bodyFatPercent)
        guard let weekly = input.estimate()?.weeklyChangeKg, weekly != 0 else { return nil }
        return weekly
    }
}

func spotterBodyTrendDateLabel(_ date: Date) -> String {
    // 手机用佛历或日本历时，这里仍写公历，和其他页面一致。
    date.formatted(Date.FormatStyle(locale: Locale(identifier: "zh_CN"), calendar: NativeBodyTrendSnapshot.localCalendar)
        .year().month(.twoDigits).day(.twoDigits))
}
