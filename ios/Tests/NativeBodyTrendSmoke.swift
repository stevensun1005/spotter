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
        print("Body trend date ranges, independent averages, empty periods and Monday weeks verified.")
    }
}
