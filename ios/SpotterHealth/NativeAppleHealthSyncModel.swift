import Foundation

// What Spotter saves to Apple Health for the account's food, water and weight records, and how saved samples are
// kept in step when records change. HealthKit calls live in NativeAppleHealthSync.swift.
// ios/Tests/NativeAppleHealthSyncSmoke.swift checks this file.

/// One quantity to save to Apple Health for an account record.
struct NativeHealthExportSample: Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case energy, protein, carbs, fat, water, bodyMass

        var title: String {
            switch self {
            case .energy: return "摄入能量"
            case .protein: return "蛋白质"
            case .carbs: return "碳水化合物"
            case .fat: return "脂肪"
            case .water: return "饮水"
            case .bodyMass: return "体重"
            }
        }
    }

    /// Account record id.
    let record: String
    let kind: Kind
    /// Kilocalories, grams, millilitres or kilograms.
    let value: Double
    /// The record's civil day, `yyyy-MM-dd`.
    let day: String
    let start: Date
    /// Food name of a meal.
    let name: String?
    /// 餐次。只有饮食有，改了餐次就换成新的时间。
    var meal: String? = nil

    /// Identifies the sample across runs. One record can produce several quantities.
    var key: String { record + "#" + kind.rawValue }
}

/// A sample Spotter saved earlier, read back from Apple Health with the key and day kept in its metadata.
struct NativeHealthExportStored: Equatable, Sendable {
    let uuid: UUID
    let key: String
    let day: String
    let value: Double
    var name: String? = nil
    /// 旧版本写入的样本没有餐次，只按日期和数值比对。
    var meal: String? = nil

    var kind: NativeHealthExportSample.Kind? {
        key.split(separator: "#").last.flatMap { NativeHealthExportSample.Kind(rawValue: String($0)) }
    }
}

/// Rows of `/api/data?scope=nutrition` or `scope=body`. Rows of other kinds decode with empty fields and are ignored.
struct NativeHealthExportLibrary: Decodable, Sendable {
    struct Row: Sendable {
        var kind = ""
        var id = ""
        var day = ""
        var type = ""
        var meal = ""
        var name = ""
        var calories = 0.0
        var protein = 0.0
        var carbs = 0.0
        var fat = 0.0
        var ml = 0.0
        var kg = 0.0
        /// The reading came from Apple Health, so it is never written back.
        var fromAppleHealth = false
    }

    let library: [Row]
}

extension NativeHealthExportLibrary.Row: Decodable {
    private enum Keys: String, CodingKey { case kind, id, date, entry, appleHealth }
    private enum EntryKeys: String, CodingKey { case type, meal, name, calories, protein, carbs, fat, ml, kg }

    init(from decoder: Decoder) throws {
        self.init()
        guard let row = try? decoder.container(keyedBy: Keys.self) else { return }
        kind = (try? row.decode(String.self, forKey: .kind)) ?? ""
        id = ((try? row.decode(String.self, forKey: .id)) ?? "").lowercased()
        day = (try? row.decode(String.self, forKey: .date)) ?? ""
        fromAppleHealth = (try? row.decodeNil(forKey: .appleHealth)) == false
        guard let entry = try? row.nestedContainer(keyedBy: EntryKeys.self, forKey: .entry) else { return }
        func number(_ key: EntryKeys) -> Double {
            let value = (try? entry.decode(Double.self, forKey: key)) ?? 0
            return value.isFinite ? value : 0
        }
        type = (try? entry.decode(String.self, forKey: .type)) ?? ""
        meal = (try? entry.decode(String.self, forKey: .meal)) ?? ""
        name = (try? entry.decode(String.self, forKey: .name)) ?? ""
        calories = number(.calories)
        protein = number(.protein)
        carbs = number(.carbs)
        fat = number(.fat)
        ml = number(.ml)
        kg = number(.kg)
    }
}

enum NativeHealthExportPlan {
    typealias Kind = NativeHealthExportSample.Kind
    typealias Row = NativeHealthExportLibrary.Row

    /// Records from this many days before today, and today, are kept in step with Apple Health.
    static let lookbackDays = 7
    /// Values closer than this are the same reading.
    static let tolerance = 0.005

    /// `yyyy-MM-dd` for a date in the calendar's time zone.
    static func day(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The first and last civil day kept in step, ending today.
    static func window(today: Date, calendar: Calendar) -> (from: String, to: String) {
        let first = calendar.date(byAdding: .day, value: -lookbackDays, to: calendar.startOfDay(for: today)) ?? today
        return (day(first, calendar: calendar), day(today, calendar: calendar))
    }

    /// Records carry a day and no time. A meal gets its usual hour, and never a time after now.
    static func startTime(day: String, hour: Int, minute: Int, now: Date, calendar: Calendar) -> Date? {
        let parts = day.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let date = Int(parts[2]),
              let time = calendar.date(from: DateComponents(year: year, month: month, day: date, hour: hour, minute: minute)),
              NativeHealthExportPlan.day(time, calendar: calendar) == day else { return nil }
        return min(time, now)
    }

    private static func mealTime(_ meal: String) -> (hour: Int, minute: Int) {
        switch meal {
        case "早餐": return (8, 0)
        case "午餐": return (12, 30)
        case "晚餐": return (18, 30)
        default: return (15, 30)
        }
    }

    /// The samples Apple Health should hold for these account rows.
    /// - Parameters:
    ///   - kinds: quantities the person lets Spotter write.
    ///   - importedIDs: ids of Apple Health weight samples from other sources. An account row with one of these ids
    ///     was read from Apple Health before imports were marked, so it is not written back.
    static func samples(rows: [Row], kinds: Set<Kind>, from: String, to: String, importedIDs: Set<String> = [],
                        now: Date, calendar: Calendar) -> [NativeHealthExportSample] {
        var seen = Set<String>()
        var result: [NativeHealthExportSample] = []
        for row in rows where row.kind == "nutrition" && !row.id.isEmpty && row.day >= from && row.day <= to {
            guard seen.insert(row.id).inserted else { continue }
            func add(_ kind: Kind, _ value: Double, at time: (hour: Int, minute: Int), name: String? = nil, meal: String? = nil) {
                guard kinds.contains(kind), value.isFinite, value > 0,
                      let time = startTime(day: row.day, hour: time.hour, minute: time.minute, now: now, calendar: calendar) else { return }
                result.append(NativeHealthExportSample(record: row.id, kind: kind, value: value, day: row.day, start: time, name: name, meal: meal))
            }
            switch row.type {
            case "meal":
                let time = mealTime(row.meal)
                let name = row.name.isEmpty ? nil : row.name
                add(.energy, row.calories, at: time, name: name, meal: row.meal)
                add(.protein, row.protein, at: time, name: name, meal: row.meal)
                add(.carbs, row.carbs, at: time, name: name, meal: row.meal)
                add(.fat, row.fat, at: time, name: name, meal: row.meal)
            case "water":
                add(.water, row.ml, at: (12, 0))
            case "weight":
                guard !row.fromAppleHealth, !importedIDs.contains(row.id), (10...700).contains(row.kg) else { continue }
                add(.bodyMass, row.kg, at: (8, 0))
            default:
                continue
            }
        }
        return result
    }

    /// What to delete from and add to Apple Health so that the stored samples of these days match `wanted`.
    /// Stored samples of other days, and of quantities outside `kinds`, are left alone.
    static func changes(wanted: [NativeHealthExportSample], stored: [NativeHealthExportStored], kinds: Set<Kind>,
                        from: String, to: String) -> (remove: [UUID], save: [NativeHealthExportSample]) {
        let managed = stored.filter { sample in sample.kind.map { kinds.contains($0) } == true }
        var remaining = Dictionary(grouping: managed, by: \.key)
        var save: [NativeHealthExportSample] = []
        var remove: [UUID] = []
        for sample in wanted {
            var copies = remaining.removeValue(forKey: sample.key) ?? []
            if let match = copies.firstIndex(where: {
                $0.day == sample.day && abs($0.value - sample.value) < tolerance &&
                    ($0.meal == nil || ($0.meal == sample.meal && $0.name == sample.name))
            }) {
                copies.remove(at: match)
            } else {
                save.append(sample)
            }
            // Anything else under the same key is an older value or a duplicate.
            remove.append(contentsOf: copies.map(\.uuid))
        }
        for copies in remaining.values {
            remove.append(contentsOf: copies.filter { $0.day >= from && $0.day <= to }.map(\.uuid))
        }
        return (remove, save)
    }
}

/// Ids of Apple Health samples already sent to the account, newest last, so that they are sent once
/// and a record the person deleted from the account does not come back on the next sync.
enum NativeHealthSentSamples {
    static let limit = 1_500

    static func merged(_ sent: [String], adding ids: [String]) -> [String] {
        var seen = Set<String>()
        // Keep the most recent mention of each id.
        let newestFirst = (sent + ids).reversed().filter { seen.insert($0).inserted }
        return Array(newestFirst.prefix(limit).reversed())
    }
}
