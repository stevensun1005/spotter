import Foundation

@main
struct NativeAppleHealthSyncSmoke {
    static func main() throws {
        typealias Plan = NativeHealthExportPlan
        typealias Kind = NativeHealthExportSample.Kind
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Toronto")!
        func time(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
        }
        let now = time(12, 14, 20)
        let window = Plan.window(today: now, calendar: calendar)
        precondition(window.from == "2026-12-05" && window.to == "2026-12-12")
        precondition(Plan.day(time(1, 0), calendar: calendar) == "2026-12-01")

        // The export shape of /api/data: nutrition and body rows next to rows of other kinds.
        let meal = "11111111-1111-4111-8111-111111111111"
        let dinner = "22222222-2222-4222-8222-222222222222"
        let water = "33333333-3333-4333-8333-333333333333"
        let manualWeight = "44444444-4444-4444-8444-444444444444"
        let importedWeight = "55555555-5555-4555-8555-555555555555"
        let legacyWeight = "66666666-6666-4666-8666-666666666666"
        let old = "77777777-7777-4777-8777-777777777777"
        let json = """
        {"format":"spotter-backup","version":1,"training":[],"heart":[],"library":[
          {"kind":"targets","values":{"calories":2200,"protein":150,"carbs":230,"fat":70,"water":2500}},
          {"kind":"food","id":"88888888-8888-4888-8888-888888888888","name":"燕麦","per100g":{"calories":380,"protein":13,"carbs":67,"fat":7}},
          {"kind":"nutrition-energy","id":"2026-12-12","workouts":[{"id":"\(old)","calories":300}]},
          {"kind":"body-profile","values":{"heightCm":178,"age":30,"sex":"male"}},
          {"kind":"nutrition","id":"\(meal.uppercased())","date":"2026-12-11","entry":{"type":"meal","meal":"早餐","name":"燕麦粥","calories":320.5,"protein":14,"carbs":52,"fat":0}},
          {"kind":"nutrition","id":"\(dinner)","date":"2026-12-12","entry":{"type":"meal","meal":"晚餐","name":"牛肉饭","calories":650,"protein":38,"carbs":70,"fat":22,"grams":420,"foodId":"beef-rice"}},
          {"kind":"nutrition","id":"\(water)","date":"2026-12-12","entry":{"type":"water","ml":500}},
          {"kind":"nutrition","id":"\(manualWeight)","date":"2026-12-12","entry":{"type":"weight","kg":71.4}},
          {"kind":"nutrition","id":"\(importedWeight)","date":"2026-12-12","appleHealth":{"measuredAt":"2026-12-12T12:10:00.000Z"},"entry":{"type":"weight","kg":71.2}},
          {"kind":"nutrition","id":"\(legacyWeight)","date":"2026-12-10","entry":{"type":"weight","kg":71.9}},
          {"kind":"nutrition","id":"99999999-9999-4999-8999-999999999999","date":"2026-12-10","entry":{"type":"measurement","metric":"fat","value":18.2}},
          {"kind":"nutrition","id":"\(old)","date":"2026-12-04","entry":{"type":"water","ml":300}},
          {"kind":"nutrition","id":"\(water)","date":"2026-12-12","entry":{"type":"water","ml":900}},
          {"kind":"nutrition","date":"2026-12-12","entry":{"type":"water","ml":250}},
          {"kind":"nutrition","id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","date":"2026-12-12","entry":{"type":"water","ml":"多"}},
          {"kind":"nutrition","id":"bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb","date":"2026-13-40","entry":{"type":"water","ml":200}},
          "unexpected", 7, null
        ]}
        """
        let rows = try JSONDecoder().decode(NativeHealthExportLibrary.self, from: Data(json.utf8)).library
        precondition(rows.count == 19 && rows[4].id == meal && rows[8].fromAppleHealth && !rows[7].fromAppleHealth)

        let all = Set(Kind.allCases)
        let wanted = Plan.samples(rows: rows, kinds: all, from: window.from, to: window.to, importedIDs: [legacyWeight],
                                  now: now, calendar: calendar)
        // Breakfast without fat gives three quantities, dinner four, one water and the hand-entered weight.
        precondition(wanted.map(\.key) == [
            meal + "#energy", meal + "#protein", meal + "#carbs",
            dinner + "#energy", dinner + "#protein", dinner + "#carbs", dinner + "#fat",
            water + "#water", manualWeight + "#bodyMass",
        ])
        precondition(wanted[0].value == 320.5 && wanted[0].start == time(11, 8) && wanted[0].name == "燕麦粥" && wanted[0].day == "2026-12-11")
        // Dinner's usual hour is still ahead today, so the sample is stamped now.
        precondition(wanted[3].start == now && wanted[6].value == 22)
        precondition(wanted[7].value == 500 && wanted[7].start == time(12, 12) && wanted[7].name == nil)
        precondition(wanted[8].value == 71.4 && wanted[8].start == time(12, 8))
        // Without the Apple Health ids the older imported row cannot be told apart from a hand-entered one.
        precondition(Plan.samples(rows: rows, kinds: all, from: window.from, to: window.to, now: now, calendar: calendar)
            .contains { $0.record == legacyWeight })
        let waterOnly = Plan.samples(rows: rows, kinds: [.water], from: window.from, to: window.to, now: now, calendar: calendar)
        precondition(waterOnly.map(\.key) == [water + "#water"])
        precondition(Plan.startTime(day: "2026-02-30", hour: 8, minute: 0, now: now, calendar: calendar) == nil)

        // First run saves everything and deletes nothing.
        let first = Plan.changes(wanted: wanted, stored: [], kinds: all, from: window.from, to: window.to)
        precondition(first.remove.isEmpty && first.save == wanted)

        func stored(_ key: String, _ day: String, _ value: Double) -> NativeHealthExportStored {
            NativeHealthExportStored(uuid: UUID(), key: key, day: day, value: value)
        }
        let saved = wanted.map { stored($0.key, $0.day, $0.value) }
        let settled = Plan.changes(wanted: wanted, stored: saved, kinds: all, from: window.from, to: window.to)
        precondition(settled.remove.isEmpty && settled.save.isEmpty)

        // Moving a meal to another meal slot or renaming it replaces its samples. Samples without a meal keep the old rule.
        let slot = wanted.filter { $0.record == dinner }
        precondition(slot.allSatisfy { $0.meal == "晚餐" } && wanted[7].meal == nil)
        let sameMeal = slot.map { NativeHealthExportStored(uuid: UUID(), key: $0.key, day: $0.day, value: $0.value, name: $0.name, meal: $0.meal) }
        let otherSlot = slot.map { NativeHealthExportStored(uuid: UUID(), key: $0.key, day: $0.day, value: $0.value, name: $0.name, meal: "早餐") }
        let otherName = slot.map { NativeHealthExportStored(uuid: UUID(), key: $0.key, day: $0.day, value: $0.value, name: "米饭", meal: $0.meal) }
        let settledMeal = Plan.changes(wanted: slot, stored: sameMeal, kinds: all, from: window.from, to: window.to)
        precondition(settledMeal.remove.isEmpty && settledMeal.save.isEmpty)
        for stale in [otherSlot, otherName] {
            let replaced = Plan.changes(wanted: slot, stored: stale, kinds: all, from: window.from, to: window.to)
            precondition(replaced.save == slot && Set(replaced.remove) == Set(stale.map(\.uuid)))
        }

        // An edited value, a moved day, a duplicate, a deleted record and an out-of-window sample.
        let edited = stored(dinner + "#energy", "2026-12-12", 600)
        let moved = stored(water + "#water", "2026-12-11", 500)
        let duplicate = stored(meal + "#energy", "2026-12-11", 320.5)
        let deleted = stored("cccccccc-cccc-4ccc-8ccc-cccccccccccc#water", "2026-12-09", 250)
        let outside = stored(old + "#water", "2026-12-04", 300)
        let unknown = stored("dddddddd-dddd-4ddd-8ddd-dddddddddddd#steps", "2026-12-09", 1)
        var mixed = saved.filter { $0.key != dinner + "#energy" && $0.key != water + "#water" }
        mixed += [edited, moved, duplicate, deleted, outside, unknown]
        let repaired = Plan.changes(wanted: wanted, stored: mixed, kinds: all, from: window.from, to: window.to)
        precondition(Set(repaired.remove) == Set([edited.uuid, moved.uuid, duplicate.uuid, deleted.uuid]))
        precondition(Set(repaired.save.map(\.key)) == Set([dinner + "#energy", water + "#water"]))

        // A quantity the person no longer lets Spotter write is neither saved nor deleted.
        let limited = Plan.changes(wanted: waterOnly, stored: saved + [deleted], kinds: [.water], from: window.from, to: window.to)
        precondition(limited.save.isEmpty && limited.remove == [deleted.uuid])

        // Sent ids keep the newest mention and drop the oldest past the limit.
        precondition(NativeHealthSentSamples.merged(["a", "b", "c"], adding: ["b", "d"]) == ["a", "c", "b", "d"])
        let many = (0..<(NativeHealthSentSamples.limit + 5)).map(String.init)
        let kept = NativeHealthSentSamples.merged(many, adding: ["0"])
        precondition(kept.count == NativeHealthSentSamples.limit && kept.last == "0" && kept.first == "6")
        print("Apple Health export samples, usual meal times, imported weights, reconcile changes and sent ids verified.")
    }
}
