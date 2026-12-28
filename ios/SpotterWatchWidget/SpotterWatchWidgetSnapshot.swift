import Foundation
import WidgetKit

struct SpotterWatchWidgetSnapshot: Codable, Equatable {
    struct Active: Codable, Equatable {
        let completedSets: Int
        let totalSets: Int
        let isRunning: Bool
    }

    struct Next: Codable, Equatable {
        let title: String
        /// yyyy-MM-dd。存日期而不是时刻，换了时区仍是同一天。
        let day: String

        var scheduledDate: Date {
            let parts = day.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3 else { return .distantPast }
            return Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) ?? .distantPast
        }
    }

    var generatedAt: Date = .now
    var active: Active? = nil
    var next: Next? = nil
    /// 再下一堂。第一堂那天过去后还没连上 iPhone 时，表盘接着显示这一堂。
    var later: Next? = nil

    var activeExpiration: Date { generatedAt.addingTimeInterval(8 * 60 * 60) }

    func active(at date: Date) -> Active? {
        date < activeExpiration ? active : nil
    }

    func next(at date: Date, calendar: Calendar = .current) -> Next? {
        [next, later].compactMap { $0 }.first {
            calendar.startOfDay(for: $0.scheduledDate) >= calendar.startOfDay(for: date)
        }
    }

    func refreshDates(after date: Date, calendar: Calendar = .current) -> [Date] {
        var dates = Set<Date>()
        if active != nil, activeExpiration > date { dates.insert(activeExpiration) }
        for plan in [next, later].compactMap({ $0 }) {
            let day = calendar.startOfDay(for: plan.scheduledDate)
            for offset in -1...1 {
                if let boundary = calendar.date(byAdding: .day, value: offset, to: day), boundary > date {
                    dates.insert(boundary)
                }
            }
        }
        return dates.sorted()
    }
}

enum SpotterWatchWidgetStore {
    private static let group = "group.app.spotter.health"
    private static let filename = "spotter-watch-widget-v1.json"

    static let circularKind = "app.spotter.health.watch.training"
    static let nextKind = "app.spotter.health.watch.next"

    private static var file: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent(filename)
    }

    static func read() -> SpotterWatchWidgetSnapshot? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(SpotterWatchWidgetSnapshot.self, from: data)
    }

    static func write(_ snapshot: SpotterWatchWidgetSnapshot?) {
        guard let file else { return }
        let previous = read()
        if let snapshot {
            if let previous, previous.active == snapshot.active, previous.next == snapshot.next, previous.later == snapshot.later,
               (previous.active == nil || previous.activeExpiration > snapshot.generatedAt) { return }
            guard let data = try? JSONEncoder().encode(snapshot),
                  (try? data.write(to: file, options: .atomic)) != nil else { return }
        } else {
            guard FileManager.default.fileExists(atPath: file.path),
                  (try? FileManager.default.removeItem(at: file)) != nil else { return }
        }
        WidgetCenter.shared.reloadTimelines(ofKind: circularKind)
        WidgetCenter.shared.reloadTimelines(ofKind: nextKind)
    }
}

extension SpotterWatchWidgetSnapshot.Next {
    private enum LegacyKeys: String, CodingKey { case title, day, scheduledDate }

    /// 旧版本存的是时刻。更新后手表 App 还没运行时，表盘仍能读出下一堂。
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: LegacyKeys.self)
        title = try values.decode(String.self, forKey: .title)
        if let saved = try values.decodeIfPresent(String.self, forKey: .day) { day = saved; return }
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day],
                                                                    from: try values.decode(Date.self, forKey: .scheduledDate))
        day = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
