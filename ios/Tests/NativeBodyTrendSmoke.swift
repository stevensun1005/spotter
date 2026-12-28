import Foundation

@main
struct NativeBodyTrendSmoke {
    static func main() {
        var calendar = NativeBodyTrendSnapshot.localCalendar
        calendar.timeZone = TimeZone(identifier: "America/Toronto")!

        func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
        }

        let weight: [NativeBodyTrendSample] = [
            .init(date: date(2019, 1, 2), value: 80),
            .init(date: date(2019, 1, 28), value: 78),
            .init(date: date(2019, 3, 5), value: 76),
            .init(date: date(2026, 11, 20), value: 72),
        ]
        let fat: [NativeBodyTrendSample] = [
            .init(date: date(2019, 2, 1), value: 23),
            .init(date: date(2019, 2, 2), value: 21),
            .init(date: date(2026, 12, 5, hour: 23), value: 19),
            .init(date: date(2026, 12, 6), value: 22),
        ]
        let all = NativeBodyTrendSnapshot(weight: weight, bodyFat: fat,
            dates: date(2019, 1, 2)...date(2026, 12, 5), grouping: .month, calendar: calendar)
        precondition(all.weight.points.map(\.value) == [79, 76, 72])
        precondition(all.weight.points.map(\.sampleCount) == [2, 1, 1])
        precondition(all.weight.points.map(\.segment) == [0, 1, 2])
        precondition(all.weight.points.first?.periodStart == date(2019, 1, 1))
        precondition(all.weight.points.first?.plotDate == date(2019, 1, 2))
        precondition(all.bodyFat.points.map(\.value) == [22, 19])
        precondition(all.bodyFat.count == 3)
        precondition(all.bodyFat.latest?.value == 19)

        let custom = NativeBodyTrendSnapshot(weight: weight, bodyFat: fat,
            dates: date(2019, 1, 28)...date(2019, 2, 1), grouping: .month, calendar: calendar)
        precondition(custom.weight.points.map(\.value) == [78])
        precondition(custom.bodyFat.points.map(\.value) == [23])
        precondition(custom.period(containing: date(2019, 2, 2)) == date(2019, 2, 1))

        let week = NativeBodyTrendSnapshot(weight: [], bodyFat: fat,
            dates: date(2019, 1, 30)...date(2019, 2, 5), grouping: .week, calendar: calendar)
        precondition(week.weight.points.isEmpty)
        precondition(week.bodyFat.points.first?.periodStart == date(2019, 1, 28))
        precondition(week.bodyFat.points.first?.plotDate == date(2019, 1, 30))

        let noData = NativeBodyTrendSnapshot(weight: [], bodyFat: [],
            dates: date(2024, 3, 10)...date(2024, 3, 10), grouping: .day, calendar: calendar)
        precondition(noData.isEmpty && noData.dateDomain.upperBound == date(2024, 3, 11))

        // Recent change: a least-squares line through daily averages over the 28 days up to today.
        let today = date(2026, 12, 12, hour: 15)
        func reading(_ daysAgo: Int, _ value: Double, hour: Int = 7) -> NativeBodyTrendSample {
            .init(date: calendar.date(byAdding: .day, value: -daysAgo, to: date(2026, 12, 12, hour: hour))!, value: value)
        }
        // 0.05 kg a day down across the whole window, two readings on one day averaged first.
        var steady = (0..<28).map { reading($0, 70 + 0.05 * Double($0)) }
        steady.append(reading(27, 71.75, hour: 21))
        steady.append(reading(27, 70.95, hour: 22))
        steady.append(reading(40, 90))
        let fall = NativeBodyTrendChange.recent(steady, through: today, calendar: calendar)!
        precondition(fall.spanDays == 27 && abs(fall.weekly + 0.35) < 1e-9 && abs(fall.total + 1.35) < 1e-9)
        precondition(fall.periodLabel == "近 4 周")
        precondition(NativeBodyTrendChange.signed(fall.total) == "−1.4" && NativeBodyTrendChange.signed(fall.weekly, fractionDigits: 2) == "−0.35")
        precondition(NativeBodyTrendChange.signed(0.3, fractionDigits: 2) == "+0.3" && NativeBodyTrendChange.signed(0.04) == nil)

        // A typing mistake far from the median is dropped for weight and kept when no limit is given.
        let typo = [reading(20, 70), reading(12, 70.4), reading(6, 170), reading(1, 70.8)]
        let cleaned = NativeBodyTrendChange.recent(typo, through: today, calendar: calendar, outlier: NativeBodyTrendChange.weightOutlier)!
        precondition(cleaned.spanDays == 19 && abs(cleaned.weekly - 0.8 * 7 / 19) < 0.01)
        precondition(cleaned.periodLabel == "近 19 天")
        precondition(NativeBodyTrendChange.recent(typo, through: today, calendar: calendar)!.weekly > 5)

        // Too few days, too short a stretch, old readings and readings after today give no rate.
        precondition(NativeBodyTrendChange.recent([reading(20, 70), reading(2, 69)], through: today, calendar: calendar) == nil)
        precondition(NativeBodyTrendChange.recent([reading(6, 70), reading(3, 69.8), reading(0, 69.5)], through: today, calendar: calendar) == nil)
        precondition(NativeBodyTrendChange.recent([reading(60, 72), reading(45, 71), reading(30, 70)], through: today, calendar: calendar) == nil)
        precondition(NativeBodyTrendChange.recent([reading(-1, 70), reading(-5, 70), reading(-9, 70)], through: today, calendar: calendar) == nil)
        precondition(NativeBodyTrendChange.recent([reading(27, 71), reading(23, 70.5), reading(18, 70)], through: today, calendar: calendar) == nil)
        precondition(NativeBodyTrendChange.recent([reading(9, 70), reading(5, 70), reading(1, 70)], through: today, calendar: calendar)?.weekly == 0)

        // Default grouping follows how many days the records cover.
        precondition(NativeBodyTrendGrouping.suggested(forRecordedDays: 0) == .day)
        precondition(NativeBodyTrendGrouping.suggested(forRecordedDays: 20) == .day)
        precondition(NativeBodyTrendGrouping.suggested(forRecordedDays: 21) == .week)
        precondition(NativeBodyTrendGrouping.suggested(forRecordedDays: 91) == .week)
        precondition(NativeBodyTrendGrouping.suggested(forRecordedDays: 92) == .month)

        // The planned pace comes from the saved loss or gain preference and the formula estimate.
        func target(_ goal: String, activity: String = "light", days: Double? = 3, pace: String = "standard") -> Double? {
            NativeBodyTrendTarget.weeklyChange(goal: goal, activity: activity, trainingDays: days, pace: pace, age: 30, male: true,
                                               heightCm: 178, weightKg: 82, bodyFatPercent: nil)
        }
        let planned = NativeNutritionGoalInput(age: 30, male: true, heightCm: 178, weightKg: 82, activity: .light,
                                               trainingDays: 3, goal: .lose, pace: .standard).estimate()!
        precondition(planned.weeklyChangeKg < 0 && target("lose") == planned.weeklyChangeKg)
        precondition((target("gain") ?? 0) > 0)
        precondition((target("lose", pace: "slow") ?? 0) > (target("lose") ?? 0) && target("lose", pace: "") == target("lose"))
        precondition(target("maintain") == nil && target("recompose") == nil && target("") == nil)
        precondition(target("lose", activity: "") == nil && target("lose", days: nil) == nil && target("lose", days: 2.5) == nil)
        print("Body trend date ranges, independent averages, empty periods, Monday weeks, recent change, default grouping and planned pace verified.")
    }
}
