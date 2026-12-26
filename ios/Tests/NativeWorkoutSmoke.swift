import Foundation

@main
struct NativeWorkoutSmoke {
    static func main() throws {
        performedPlans()
        try backupParts()
        func expect(_ value: @autoclosure () -> Bool, _ description: String) { precondition(value(), description) }
        let started: Int64 = 1_795_536_000_000
        var plan = NativePlan(raw: .object([
            "title": .string("Synthetic native strength"), "date": .string("2026-11-24"), "category": .string("力量训练"),
            "minutes": .number(30), "shared": .bool(false), "video": .string(""),
            "futurePlanField": .object(["kept": .bool(true)]),
            "exercises": .array([.object([
                "name": .string("单臂划船"), "sets": .number(2), "reps": .number(10), "weight": .number(12), "unit": .string("kg"),
                "seconds": .number(0), "catalogueId": .string("12345"), "cue": .string("每手重量"), "tempo": .string("2-1-2"), "block": .string("A"),
            ])]),
        ]))
        var session = NativeWorkoutSession.start(plan: plan, planId: UUID().uuidString.lowercased(), now: started)
        expect(session.elapsedMilliseconds(at: started + 61_000) == 61_000, "Clock survives lock without timer ticks")
        session.pause(at: started + 61_000)
        expect(session.elapsedMilliseconds(at: started + 120_000) == 61_000, "Paused time stays frozen")
        session.resume(at: started + 120_000)
        expect(session.elapsedMilliseconds(at: started + 125_000) == 66_000, "Resuming adds wall-clock delta")
        session.setLine(move: 0, row: 0, key: "done", value: .bool(true))
        expect(session.hasCheckinContent(at: started + 125_000), "A completed set can be checked in")
        var trial = session
        trial.raw["defaultRestOverride"] = .number(75)
        trial.raw["note"] = .string("trial note")
        trial.raw["proteinShake"] = .bool(true)
        trial.raw["rest"] = .object(["until": .number(96_000), "kind": .string("组间休息")])
        trial.setLine(move: 0, row: 0, key: "weight", value: .number(30))
        trial.pause(at: started + 125_000)
        let restarted = trial.restarting(at: started + 160_000)
        expect(restarted.isRunning && restarted.started == started + 160_000 &&
               restarted.elapsedMilliseconds(at: started + 160_000) == 0, "Restart starts a fresh clock")
        expect(restarted.plan.raw == trial.plan.raw && restarted.raw["planId"] == trial.raw["planId"] &&
               restarted.raw["defaultRestOverride"].number == 75, "Restart preserves the prescribed workout and rest preference")
        expect(!restarted.hasCheckinContent(at: started + 160_000) && restarted.rows[0][0]["weight"].number == 12 &&
               restarted.raw["note"].string.isEmpty && restarted.raw["proteinShake"] == .null &&
               restarted.restStatus(at: started + 160_000) == nil, "Restart clears measurements, completed sets, notes and rest")
        session.raw["futureSessionField"] = .string("preserved")
        expect(session.volumeKg == 240, "Per-side loads match Cloudflare capacity")
        session.setLine(move: 0, row: 0, key: "right", value: .object(["weight": .number(14), "reps": .number(8)]))
        expect(session.volumeKg == 232, "Explicit right side is not doubled again")
        var held = session
        held.setLine(move: 0, row: 0, key: "seconds", value: .number(30))
        expect(held.volumeKg == 0, "A timed set with leftover repetitions adds no volume")
        for pounds in [2.5, 45, 135, 137.5, 225] {
            expect(NativeExerciseHistory.convert(NativeExerciseHistory.convert(pounds, from: "lb", to: "kg"), from: "kg", to: "lb") == pounds,
                   "Plate weights survive a unit round trip")
        }
        expect(NativeExerciseHistory.convert(20, from: "kg", to: "lb") == 44.09, "Kilogram plates keep their exact pound value")
        var marked = session
        marked.setLine(move: 0, row: 1, key: "kind", value: .string("drop"))
        marked.setLine(move: 0, row: 1, key: "rpe", value: .number(9))
        marked.addSet(move: 0)
        expect(marked.rows[0][2]["kind"] == .null && marked.rows[0][2]["rpe"] == .null &&
               marked.rows[0][2]["weight"] == marked.rows[0][1]["weight"] && marked.rows[0][2]["reps"] == marked.rows[0][1]["reps"],
               "A new set keeps the load but not the previous set's marks or effort")
        expect(marked.canRemoveLastSet(move: 0), "An unfinished extra set can be removed")
        marked.removeLastSet(move: 0)
        expect(marked.rows[0].count == 2 && marked.plan.exercises[0]["sets"].number == 2, "Removing the last set keeps the set count in step")
        marked.setLine(move: 0, row: 1, key: "done", value: .bool(true))
        marked.removeLastSet(move: 0)
        expect(marked.rows[0].count == 2, "A finished set is never removed by mistake")
        func typed(_ keys: [String], from text: String, field: String) -> String? {
            keys.reduce((text: text, pristine: true)) { state, key in
                NativeSetNumberText.pressing(key, text: state.text, pristine: state.pristine, field: field).map { ($0, false) } ?? state
            }.text
        }
        expect(typed(["⌫", "⌫"], from: "20", field: "weight") == "" && NativeSetNumberText.number(in: "") == nil,
               "Clearing the keypad leaves no hidden digits")
        expect(typed(["1", "0", "0", "0"], from: "10", field: "reps") == "100", "A digit past the limit is not shown as if it were saved")
        expect(typed(["1", "2", ".", "5", "5", "5"], from: "0", field: "weight") == "12.55", "Weights keep two decimals")
        expect(typed([".", "5"], from: "20", field: "weight") == ".5" && NativeSetNumberText.number(in: ".5") == 0.5 &&
               NativeSetNumberText.number(in: "7.") == 7 && NativeSetNumberText.number(in: ".") == nil, "Partial decimals read as numbers")
        expect(typed([".", "8"], from: "10", field: "reps") == "8" && typed(["0", "5"], from: "10", field: "reps") == "5",
               "Counts take whole numbers without leading zeros")
        expect(NativeSetNumberText.pressing("1", text: "10", pristine: false, field: "rpe") == nil &&
               typed(["8", ".", "5"], from: "", field: "rpe") == "8.5", "Effort stays within ten")
        expect(NativeSetNumberText.pressing("0", text: "8", pristine: true, field: "rpe") == nil &&
               NativeSetNumberText.pressing("3", text: "7.", pristine: false, field: "rpe") == nil &&
               NativeSetNumberText.pressing("⌫", text: "8", pristine: true, field: "rpe") == "" &&
               typed(["1", "0"], from: "", field: "rpe") == "10", "Effort only shows values that can be recorded")
        session.addSet(move: 0)
        expect(session.rows[0].count == 3 && session.plan.exercises[0]["sets"].number == 3, "Rows and prescription stay aligned")
        expect(!session.rows[0][2]["done"].bool, "New set is unfinished")
        let result = try session.finalizing(at: started + 180_000)
        expect(result.raw["ended"].number == Double(started + 180_000), "Actual end is saved for HealthKit matching")
        expect(result.raw["clock"]["runningSince"] == .null, "A completed check-in stops the clock")
        expect(result.raw["futureSessionField"].string == "preserved", "Future session metadata survives editing")
        expect(result.plan.raw["futurePlanField"]["kept"].bool, "Future plan metadata survives editing")
        expect(result.plan.exercises[0]["catalogueId"].string == "12345" &&
               result.plan.exercises[0]["tempo"].string == "2-1-2", "Catalogue and prescription fields survive")
        let id = UUID().uuidString.lowercased()
        let entry = NativeWorkoutEntry(id: id, owner: "synthetic-owner", kind: "log", updated: "2026-11-24T00:00:00Z", data: result.raw)
        let encoded = try JSONEncoder().encode(entry)
        let restored = try JSONDecoder().decode(NativeWorkoutEntry.self, from: encoded)
        expect(restored == entry && restored.id == id, "Recovery reuses the same check-in ID")
        expect(restored.workoutWindow?.from == started && restored.workoutWindow?.to == started + 180_000, "History keeps the exact time window")
        let noon = { (year: Int, month: Int, day: Int) in
            Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? .distantPast
        }
        expect(NativeWorkoutSession.day(noon(2026, 1, 5)) == "2026-01-05" && NativeWorkoutSession.day(noon(2026, 12, 25)) == "2026-12-25" &&
               NativeWorkoutSession.day(noon(987, 3, 9)) == "0987-03-09", "Day keys keep their fixed width")
        // 练完忘了结束：三小时内不打扰，之后能查到最后一次操作的时间，停表后仍能按那时结束。
        let lastSet = Date(timeIntervalSince1970: Double(started) / 1_000).addingTimeInterval(3_600)
        let lastSetAt = started + 3_600_000
        let morning = lastSetAt + 10 * 3_600_000
        var forgotten = NativeWorkoutEntry(id: id, owner: "synthetic-owner", kind: "draft", updated: lastSet.formatted(.iso8601), data: session.raw)
        forgotten.data["clock"] = .object(["elapsed": .number(0), "runningSince": .number(Double(started))])
        forgotten.data["rest"] = .null
        expect(forgotten.idleSince(now: lastSetAt + 60_000) == nil, "A short pause is still training")
        let idle = forgotten.idleSince(now: morning) ?? 0
        expect(abs(idle - lastSetAt) < 1_000, "The last action is kept as the possible end time")
        expect(forgotten.settleIdleClock(now: morning) && !forgotten.settleIdleClock(now: morning), "An idle clock stops once")
        expect(forgotten.session?.isRunning == false && abs((forgotten.session?.elapsedMilliseconds(at: morning) ?? 0) - 3_600_000) < 1_000 &&
               forgotten.idleSince(now: morning) == idle, "Idle hours are not training time")
        let recovered = try NativeWorkoutSession(raw: forgotten.data).finalizing(at: idle)
        expect(recovered.raw["minutes"].number == 60 && recovered.raw["ended"].number == Double(idle) &&
               recovered.raw["date"].string == NativeWorkoutSession.day(lastSet), "A forgotten workout is saved on the day it was done")
        var cardioDraft = forgotten
        cardioDraft.data = NativeWorkoutSession.free(cardio: .running, now: started).raw
        expect(cardioDraft.idleSince(now: morning) == nil && cardioDraft.idleSince(now: morning, needsSet: false) == nil,
               "Long cardio is never treated as forgotten")
        // 开练后没做就放下：计时停在开始时，结束时的提醒仍只看完成过组的训练。
        let fresh = trial.restarting(at: started)
        var untouched = NativeWorkoutEntry(id: id, owner: "synthetic-owner", kind: "draft",
                                           updated: Date(timeIntervalSince1970: Double(started) / 1_000).formatted(.iso8601), data: fresh.raw)
        expect(untouched.idleSince(now: morning) == nil && untouched.settleIdleClock(now: morning) &&
               (untouched.session?.elapsedMilliseconds(at: morning) ?? -1) < 1_000, "A workout left before its first set does not count the hours away")
        // 上传的草稿带着已走的时间，另一台设备只认 `elapsed`。
        var synced = forgotten
        synced.data["clock"] = .object(["elapsed": .number(60_000), "runningSince": .number(Double(started + 60_000))])
        let uploaded = synced.checkpointedData(at: lastSetAt)["clock"]
        expect(uploaded["elapsed"].number == 3_600_000 && uploaded["runningSince"].number == Double(lastSetAt) &&
               NativeWorkoutSession(raw: synced.checkpointedData(at: lastSetAt)).elapsedMilliseconds(at: lastSetAt + 5_000) == synced.session?.elapsedMilliseconds(at: lastSetAt + 5_000),
               "An uploaded draft holds the time trained so far")
        expect(entry.checkpointedData(at: morning) == entry.data, "A finished workout is uploaded as it is")
        // 中途停了很久：心率只读结束前的一段。普通停顿不裁剪。
        var split = entry
        split.data["ended"] = .number(Double(started + 12 * 3_600_000))
        split.data["clock"] = .object(["elapsed": .number(4_200_000), "runningSince": .null])
        expect(split.heartWindow?.to == started + 12 * 3_600_000 &&
               split.heartWindow?.from == started + 12 * 3_600_000 - 4_200_000 - 1_800_000, "A long break is left out of the heart window")
        expect(entry.heartWindow?.from == started && entry.heartWindow?.to == started + 180_000, "Short pauses keep the whole window")
        var second = entry
        second.id = UUID().uuidString.lowercased()
        second.data["started"] = .number(Double(started + 210_000))
        var otherOwner = second
        otherOwner.id = UUID().uuidString.lowercased()
        otherOwner.owner = "another-synthetic-owner"
        var otherDay = second
        otherDay.id = UUID().uuidString.lowercased()
        otherDay.data["date"] = .string("2000-01-01")
        var draft = second
        draft.id = UUID().uuidString.lowercased()
        draft.kind = "draft"
        let candidates = [second, entry, otherOwner, otherDay, draft, second]
        let shared = NativeWorkoutShareSummary.entries(for: entry, among: candidates, owner: entry.owner, merge: true)
        expect(shared == [entry, second], "Share merge keeps own completed records from the same day once, in time order")
        expect(NativeWorkoutShareSummary.entries(for: otherOwner, among: candidates, owner: entry.owner, merge: true).isEmpty,
               "A friend or partner record cannot generate an own-account poster")
        expect(NativeWorkoutShareSummary.entries(for: entry, among: candidates, owner: entry.owner, merge: false) == [entry],
               "The default poster includes just the selected workout")
        let poster = NativeWorkoutShareSummary(entry: entry, logs: shared)
        expect(poster.workouts[0].moves.first?.sets == ["左 12 kg × 10 · 右 14 kg × 8"] && poster.workouts[0].moves.first?.slot == "A1",
               "Poster rows preserve grouping and completed side loads without displaying unfinished sets")
        expect(poster.minutes == 2 * entry.durationMinutes && poster.sets == 2 && poster.volume == 464,
               "Poster totals use actual elapsed workout minutes, sets, and combined sides")
        expect(poster.tiles.map(\.label) == ["分钟 · 时长", "组 · 已完成", "kg · 容量"] && !poster.isCardio, "Strength posters keep sets and volume")
        var run = entry
        run.data = NativeWorkoutSession.free(cardio: .running, now: started).raw
        run.data["cardio"] = .object(["activity": .string("running"), "durationSeconds": .number(1_820), "distanceKm": .number(5.2),
                                      "speedKmh": .number(10.3), "incline": .object(["kind": .string("percent"), "value": .number(1)])])
        run.data["ended"] = .number(Double(started + 60_000))
        run.data["clock"] = .object(["elapsed": .number(60_000), "runningSince": .null])
        expect(run.workoutWindow?.from == started + 60_000 - 1_820_000 && run.workoutWindow?.to == started + 60_000,
               "Cardio typed in afterwards looks for heart rate over the whole run")
        run.data["cardio"]["durationSeconds"] = .number(10_800)
        expect(run.heartWindow?.from == started + 60_000 - 10_800_000, "A long run typed in afterwards keeps its whole window")
        run.data["cardio"]["durationSeconds"] = .number(1_820)
        let runPoster = NativeWorkoutShareSummary(entry: run, logs: [run])
        expect(runPoster.isCardio && Array(runPoster.tiles.map(\.label).dropFirst()) == ["km · 距离", "km/h · 速度"] &&
               runPoster.tiles[1].value == "5.2", "A cardio poster shows its readings instead of empty sets and volume")
        expect(runPoster.workouts[0].moves.first?.sets == ["30 分钟 20 秒", "距离 5.2 km", "速度 10.3 km/h", "坡度 1%"], "A cardio poster lists the recorded readings")
        expect(!NativeWorkoutShareSummary(entry: run, logs: [run, entry]).isCardio, "A day with sets keeps sets and volume")
        do { _ = try NativeWorkoutSession.free(now: started).finalizing(at: started + 60_000); preconditionFailure("Empty check-in rejected") }
        catch NativeWorkoutProblem.noCompletedSet { }
        plan.raw["exercises"] = .array([])
        var free = NativeWorkoutSession.free(now: started)
        free.addExercise(name: " 新动作 ")
        expect(free.plan.exercises[0]["name"].string == "新动作" && free.rows[0].count == 3, "Free training uses an actual named move")
        let recentMove: NativeJSON = .object(["name": .string("划船"), "catalogueId": .string("12345"),
                                               "sets": .number(2), "reps": .number(9), "weight": .number(18),
                                               "seconds": .number(0), "unit": .string("lb")])
        free.addExercise(recentMove, previousSet: .object(["weight": .number(18), "reps": .number(9), "seconds": .number(0),
                                                           "done": .bool(true), "rpe": .number(7),
                                                           "right": .object(["weight": .number(16), "reps": .number(8)])]))
        expect(free.rows[1][0]["right"]["weight"].number == 16 && free.rows[1][0]["right"]["reps"].number == 8,
               "Reuse copies actual left/right weights and reps")
        expect(!free.rows[1][0]["done"].bool && free.rows[1][0]["rpe"] == .null &&
               free.plan.exercises[1]["catalogueId"].string == "12345", "Reused sets remain unfinished and retain the stable catalogue ID")

        var bench = NativePreferenceKey.newMove(name: "卧推", sets: 2, reps: 6, unit: "kg")
        bench["catalogueId"] = .string("bench")
        bench["repsMax"] = .number(10)
        func benchLog(_ day: String, load: Double, first: Double, second: Double) -> NativeWorkoutEntry {
            let prescription = NativePlan(raw: .object([
                "title": .string("Synthetic push"), "category": .string("力量训练"), "exercises": .array([bench]),
            ]))
            var recorded = NativeWorkoutSession.start(plan: prescription, planId: "", now: started)
            recorded.raw["date"] = .string(day)
            for (row, reps) in [first, second].enumerated() {
                recorded.setLine(move: 0, row: row, key: "weight", value: .number(load))
                recorded.setLine(move: 0, row: row, key: "reps", value: .number(reps))
                recorded.setLine(move: 0, row: row, key: "done", value: .bool(true))
            }
            return NativeWorkoutEntry(id: UUID().uuidString, owner: entry.owner, kind: "log", updated: day, data: recorded.raw)
        }
        let mostRecentBench = benchLog("2026-11-21", load: 50, first: 10, second: 10)
        let priorBench = benchLog("2026-11-18", load: 50, first: 10, second: 10)
        let olderBench = benchLog("2026-11-15", load: 50, first: 6, second: 6)
        var friendBench = benchLog("2026-11-22", load: 80, first: 10, second: 10)
        friendBench.owner = "not-the-signed-in-account"
        var otherVariation = benchLog("2026-11-22", load: 70, first: 10, second: 10)
        otherVariation.data["plan"]["exercises"] = .array([.object(["name": .string("卧推"), "catalogueId": .string("other")])])
        let exerciseHistory = NativeExerciseHistory(logs: [olderBench, mostRecentBench, priorBench, friendBench, otherVariation, mostRecentBench], owner: entry.owner)
        let benchProgress = exerciseHistory.matching(.init(bench))
        expect(benchProgress.map(\.day) == ["2026-11-21", "2026-11-18", "2026-11-15"],
               "Exercise history excludes other accounts, variants and duplicate logs")
        expect(benchProgress.first?.bestReps(at: 50) == 10 && benchProgress.last?.bestReps(at: 50) == 6,
               "Same-weight history tracks increases in reps separately from load")
        if let record = benchProgress.last, let work = record.rows.first {
            var warmup = work
            warmup["kind"] = .string("warmup")
            var drop = work
            drop["kind"] = .string("drop")
            var uncompleted = work
            uncompleted["done"] = .bool(false)
            expect(record.completedRows.count == 2 && record.volumeKg == 600,
                   "Exercise charts count the logged repetitions and use the existing training volume formula")
            expect(record.estimatedMaxKg(work, formula: "epley") == 60 &&
                   abs((record.estimatedMaxKg(work, formula: "brzycki") ?? 0) - 50 * 36 / 31) < 0.001 &&
                   record.estimatedMaxKg(warmup, formula: "epley") == nil && record.estimatedMaxKg(drop, formula: "epley") == 60 &&
                   record.estimatedMaxKg(uncompleted, formula: "epley") == nil,
                   "1RM uses the selected formula and valid completed working sets only")
        } else { preconditionFailure("Exercise data is available") }
        var unnamedVariant = mostRecentBench
        unnamedVariant.data["plan"]["exercises"] = .array([.object(["name": .string("A1 卧推（反握）")])])
        let variantProgress = NativeExerciseHistory(logs: [unnamedVariant, priorBench], owner: entry.owner)
        expect(variantProgress.matching(.init(bench)).map(\.workoutID) == [priorBench.id] &&
               variantProgress.matching(.init(.object(["name": .string("卧推（反握）")]), personalOnly: true))
                   .map(\.workoutID) == [unnamedVariant.id],
               "Old qualified variant names remain separate from the base exercise")
        let increase = exerciseHistory.increase(for: bench)
        expect(increase?.weight == 52.5 && increase?.rightWeight == nil,
               "Two successful sessions at the target produce a modest, opt-in increase")
        let incompleteHistory = NativeExerciseHistory(logs: [mostRecentBench, olderBench], owner: entry.owner)
        expect(incompleteHistory.increase(for: bench) == nil, "A session under the target blocks the increase")
        var lightWeek = mostRecentBench
        lightWeek.data["plan"]["title"] = .string("推（减量）")
        let deloadHistory = NativeExerciseHistory(logs: [lightWeek, priorBench, olderBench], owner: entry.owner)
        expect(deloadHistory.increase(for: bench) == NativeExerciseHistory(logs: [priorBench, olderBench], owner: entry.owner).increase(for: bench),
               "A deload week neither raises the next weight nor blocks it")
        var fixed = bench
        fixed["loadPercent"] = .object(["percent": .number(75), "reference": .number(100), "unit": .string("kg")])
        expect(exerciseHistory.increase(for: fixed) == nil, "Progression respects a prescribed percent")

        let splitHistory = NativeExerciseHistory(logs: [entry], owner: entry.owner)
        let splitMove = result.plan.exercises[0]
        if let previous = splitHistory.matching(.init(splitMove)).first,
           let source = previous.rows.first {
            var inPounds = splitMove
            inPounds["unit"] = .string("lb")
            let currentRow: NativeJSON = .object(["weight": .number(0), "reps": .number(6), "done": .bool(false), "rpe": .number(7)])
            let matchedRows = NativeExerciseHistory.previousRows(for: [currentRow, currentRow], from: previous, move: inPounds)
            expect(matchedRows.count == 2 && matchedRows[0] != nil && matchedRows[1] == nil,
                   "Set positions preserve skipped rows")
            let copied = NativeExerciseHistory.copied(currentRow, from: source, record: previous, move: inPounds)
            expect(copied["weight"].number == 26.46 && copied["right"]["weight"].number == 30.86 &&
                   copied["right"]["reps"].number == 8 && copied["rpe"].number == 7 && !copied["done"].bool,
                   "Only recorded quantities copy into unfinished sets, converting both weights without changing today's RPE")
            var completed = currentRow
            completed["done"] = .bool(true)
            expect(NativeExerciseHistory.copied(completed, from: source, record: previous, move: inPounds) == completed,
                   "A completed set is protected")
        } else { preconditionFailure("Personal split-set history is available") }
        for activity in NativeWorkoutSession.CardioActivity.allCases {
            var scheduled = NativeWorkoutSession.free(cardio: activity, now: started)
            if activity.tracksDistance {
                scheduled.raw["cardio"]["distanceKm"] = .number(1.8)
                scheduled.raw["cardio"]["speedKmh"] = .number(activity.maximumSpeedKmh > 50 ? 56 : 7)
            }
            let log = try scheduled.finalizing(at: started + 97_000)
            expect(log.cardioActivity == activity && log.watchCardioActivity == activity &&
                   log.raw["cardio"]["durationSeconds"].number == 97 && log.rows.isEmpty,
                   "Every cardio activity retains its Watch family and completes with elapsed time and no strength sets")
            expect(log.raw["cardio"]["distanceKm"] == scheduled.raw["cardio"]["distanceKm"] &&
                   log.raw["cardio"]["speedKmh"] == scheduled.raw["cardio"]["speedKmh"], "Optional cardio metrics survive completion")
            let restarted = log.restarting(at: started + 100_000)
            expect(restarted.cardioActivity == activity && restarted.raw["cardio"]["distanceKm"] == .null &&
                   !restarted.hasCheckinContent(at: started + 100_999) &&
                   restarted.hasCheckinContent(at: started + 101_000), "Restart keeps the cardio activity and clears recorded metrics")
            do { _ = try scheduled.finalizing(at: started); preconditionFailure("Zero-duration cardio check-in rejected") }
            catch NativeWorkoutProblem.invalidCardioDuration { }
        }
        let cardioPresets = NativeWorkoutSession.CardioActivity.planPresets
        let presetPlan = NativePlan(raw: .object([
            "category": .string("有氧训练"),
            "exercises": .array([NativeWorkoutSession.CardioActivity.rowing.planMove!]),
        ]))
        let plannedRow = NativeWorkoutSession.start(plan: presetPlan, planId: "rower-plan", now: started)
        expect(plannedRow.cardioActivity == nil && plannedRow.watchCardioActivity == .rowing && plannedRow.rows.count == 1,
               "A planned row keeps its timed set and starts the corresponding Watch workout")
        var mixedPlan = presetPlan
        mixedPlan.raw["exercises"] = .array([presetPlan.exercises[0], NativeWorkoutSession.CardioActivity.running.planMove!])
        expect(NativeWorkoutSession.start(plan: mixedPlan, planId: "mixed-cardio", now: started).watchCardioActivity == .cardio,
               "A multi-activity cardio plan uses a mixed Watch workout")
        expect(cardioPresets.allSatisfy { preset in
            guard let move = preset.planMove else { return false }
            return move["sets"].number == 1 && move["reps"].number == 0 && move["seconds"].number > 0 &&
                NativeWorkoutSession.CardioActivity.fromPlannedMove(move) == preset
        }, "Cardio plan presets are timed catalogue moves with stable activity identities")
        var firstMove = recentMove
        firstMove["block"] = .string("A")
        var secondMove = firstMove
        secondMove["name"] = .string("哑铃推举")
        secondMove["restSeconds"] = .number(50)
        plan.raw["defaultRestSeconds"] = .number(25)
        plan.raw["exercises"] = .array([firstMove, secondMove])
        var superset = NativeWorkoutSession.start(plan: plan, planId: "", now: started)
        let a1 = NativeWorkoutSession.SetPosition(move: 0, row: 0)
        let b1 = NativeWorkoutSession.SetPosition(move: 1, row: 0)
        let a2 = NativeWorkoutSession.SetPosition(move: 0, row: 1)
        superset.setLine(move: 0, row: 0, key: "done", value: .bool(true))
        expect(superset.nextSet(after: a1) == b1 && superset.restBetween(a1, and: b1).kind == "换动作",
               "A superset advances to its second exercise before the next round")
        superset.setLine(move: 1, row: 0, key: "done", value: .bool(true))
        expect(superset.nextSet(after: b1) == a2 && superset.restBetween(b1, and: a2).seconds == 50 &&
               superset.restBetween(b1, and: a2).kind == "轮间休息", "Round rest uses the longest movement rest")

        var numberedPlan = plan
        var a1Move = firstMove
        a1Move["sourceSlot"] = .string("A1")
        a1Move["station"] = .string("哑铃区")
        a1Move["sets"] = .number(2)
        var a2Move = secondMove
        a2Move["name"] = .string("A2 哑铃划船")
        a2Move["block"] = .null
        a2Move["station"] = a1Move["station"]
        a2Move["sets"] = .number(3)
        var a3Move = a1Move
        a3Move["sourceSlot"] = .string("A3")
        a3Move["block"] = .null
        a3Move["sets"] = .number(1)
        var warmupMove = a1Move
        warmupMove["sourceSlot"] = .string("A-warmup")
        warmupMove["sets"] = .number(1)
        numberedPlan.raw["exercises"] = .array([warmupMove, a1Move, a3Move, a2Move])
        var numbered = NativeWorkoutSession.start(plan: numberedPlan, planId: "numbered", now: started)
        let numberedOrder = [NativeWorkoutSession.SetPosition(move: 0, row: 0), .init(move: 1, row: 0),
                             .init(move: 3, row: 0), .init(move: 2, row: 0), .init(move: 1, row: 1),
                             .init(move: 3, row: 1), .init(move: 3, row: 2)]
        expect(!numbered.isInSameGroup(0, 1) && numbered.isInSameGroup(1, 3),
               "Numbered slots can fill missing block metadata while keeping the phase warmup separate")
        var previousPosition: NativeWorkoutSession.SetPosition?
        for position in numberedOrder {
            let encoded = try JSONEncoder().encode(numbered.raw)
            numbered = try NativeWorkoutSession(raw: JSONDecoder().decode(NativeJSON.self, from: encoded))
            expect(numbered.nextSet(after: previousPosition) == position,
                   "Restored circuits alternate in numbered order and skip exhausted exercises")
            expect(numbered.completeSet(at: position, after: previousPosition, now: started) != nil,
                   "Numbered circuit completion records the expected row")
            previousPosition = position
        }
        expect(numbered.nextSet(after: previousPosition) == nil, "A finished circuit does not loop to a completed set")

        var timedWorkout = NativeWorkoutSession.start(plan: plan, planId: "", now: started)
        expect(timedWorkout.restStatus(at: started) == nil && timedWorkout.runningRestDeadlineMilliseconds == nil,
               "A workout without a rest has no countdown or deadline")
        let firstCompletion = timedWorkout.completeSet(at: a1, now: started + 10_000)!
        expect(timedWorkout.restStatus(at: started + 10_000) == .init(kind: "换动作", remainingSeconds: 25, totalSeconds: 25) &&
               timedWorkout.runningRestDeadlineMilliseconds == started + 35_000,
               "Marking the first set schedules the superset transition using the current workout clock")
        expect(timedWorkout.completeSet(at: a1, now: started + 12_000) == nil &&
               timedWorkout.runningRestDeadlineMilliseconds == started + 35_000,
               "A duplicate completion cannot overwrite the rest deadline")
        let secondCompletion = timedWorkout.completeSet(at: b1, after: firstCompletion.position, now: started + 15_000)!
        timedWorkout.setLine(move: 1, row: 0, key: "weight", value: .number(20))
        timedWorkout.raw["note"] = .string("Keep later edits")
        expect(timedWorkout.undoSetCompletion(secondCompletion, at: started + 20_000) &&
               timedWorkout.line(at: a1)?["done"].bool == true && timedWorkout.line(at: b1)?["done"].bool == false &&
               timedWorkout.line(at: b1)?["weight"].number == 20 && timedWorkout.raw["note"].string == "Keep later edits",
               "Undo reopens the exact last set and keeps other sets and later edits")
        expect(timedWorkout.restStatus(at: started + 20_000) == .init(kind: "换动作", remainingSeconds: 15, totalSeconds: 25) &&
               !timedWorkout.undoSetCompletion(secondCompletion, at: started + 21_000),
               "Undo restores only the still-running prior rest and cannot be repeated with a stale receipt")
        let repeatCompletion = timedWorkout.completeSet(at: b1, after: a1, now: started + 22_000)!
        expect(timedWorkout.undoSetCompletion(repeatCompletion, at: started + 36_000) &&
               timedWorkout.restStatus(at: started + 36_000) == nil,
               "Undo cannot restart an expired prior rest")
        let timerCompletion = timedWorkout.completeSet(at: b1, after: a1, now: started + 40_000)!
        expect(timedWorkout.adjustRest(by: 15, at: started + 42_000) &&
               timedWorkout.runningRestDeadlineMilliseconds == started + 105_000 &&
               timedWorkout.restStatus(at: started + 42_000)?.totalSeconds == 65,
               "Adding rest extends the deadline rather than restarting the countdown")
        timedWorkout.pause(at: started + 44_000)
        expect(timedWorkout.runningRestDeadlineMilliseconds == nil &&
               timedWorkout.restStatus(at: started + 100_000)?.remainingSeconds == 61,
               "Pausing freezes remaining rest and cancels the wall-clock deadline")
        expect(timedWorkout.adjustRest(by: -15, at: started + 100_000) &&
               timedWorkout.restStatus(at: started + 120_000)?.remainingSeconds == 46,
               "Adjustment during pause changes the frozen remaining time")
        timedWorkout.resume(at: started + 120_000)
        expect(timedWorkout.runningRestDeadlineMilliseconds == started + 166_000 &&
               timedWorkout.restStatus(at: started + 165_500)?.remainingSeconds == 1,
               "Resuming shifts the exact deadline by the time spent paused")
        expect(timedWorkout.adjustRest(by: -15, at: started + 165_500) &&
               timedWorkout.restStatus(at: started + 165_500)?.remainingSeconds == 0,
               "Adjusting near zero clamps to now and never displays a negative rest")
        expect(timedWorkout.adjustRest(by: 15, at: started + 200_000) &&
               timedWorkout.restStatus(at: started + 200_000)?.remainingSeconds == 15,
               "Extending an expired rest starts the extra time from now")
        expect(timedWorkout.adjustRest(by: 1_000, at: started + 200_000) &&
               timedWorkout.restStatus(at: started + 200_000)?.remainingSeconds == 600,
               "Rest adjustments respect the supported ten-minute maximum")
        timedWorkout.clearRest()
        expect(timedWorkout.restStatus(at: started + 200_000) == nil &&
               timedWorkout.runningRestDeadlineMilliseconds == nil &&
               !timedWorkout.adjustRest(by: 15, at: started + 200_000) &&
               timedWorkout.line(at: timerCompletion.position)?["done"].bool == true,
               "Skipping rest removes its deadline and keeps the completed set")

        var hold = NativeWorkoutSession.start(plan: plan, planId: "", now: started)
        hold.setLine(move: a1.move, row: a1.row, key: "seconds", value: .number(10))
        let holdTimer = NativeWorkoutSession.SetCountdown(workoutID: "timed", position: a1, startedAtElapsed: 4_000, targetSeconds: 10)
        let restoredTimer = try JSONDecoder().decode(NativeWorkoutSession.SetCountdown.self, from: JSONEncoder().encode(holdTimer))
        expect(restoredTimer.matches(hold) && restoredTimer.remaining(at: hold.elapsedMilliseconds(at: started + 7_100)) == 7,
               "The recovered set countdown tracks elapsed time after starting mid-workout")
        hold.pause(at: started + 8_000)
        expect(holdTimer.remaining(at: hold.elapsedMilliseconds(at: started + 60_000)) == 6,
               "Pausing the workout freezes the set countdown")
        hold.resume(at: started + 60_000)
        expect(holdTimer.remaining(at: hold.elapsedMilliseconds(at: started + 66_500)) == 0 &&
               holdTimer.recordedSeconds(at: hold.elapsedMilliseconds(at: started + 66_500)) == 10 && hold.completedSets == 0,
               "Expiry caps both timers at the target without logging a set")
        let earlySeconds = holdTimer.recordedSeconds(at: hold.elapsedMilliseconds(at: started + 60_100))
        let holdCompletion = hold.completeSet(at: a1, measuredSeconds: earlySeconds, now: started + 60_100)!
        expect(earlySeconds == 5 && !holdTimer.matches(hold) && hold.line(at: a1)?["seconds"].number == 5,
               "Early confirmation records the active seconds and closes the countdown")
        expect(hold.undoSetCompletion(holdCompletion, at: started + 60_500) && hold.countdownTarget(at: a1) == 10,
               "Undo restores the prescribed target for a fresh countdown")

        try exerciseSettings(started: started)
        twoDevices(started: started)

        let imported = try NativePlanImport.parse("""
        ## Synthetic lower body
        - 单侧低台下踩 3×8–10次，12.5 lb，休息 90 秒，节奏 30X0
        - 平板支撑 2组每组30秒
        - 哑铃卧推 2组×5次，10 lb，节奏 2-1-2
        https://youtu.be/synthetic
        """, today: "2026-11-24")
        let training = NativePlan(raw: imported[0])
        expect(imported.count == 1 && training.title == "Synthetic lower body" && training.date == "2026-11-24", "Pasted text creates a plan on the local day")
        expect(training.video == "https://youtu.be/synthetic" && !training.raw["shared"].bool, "A link is preserved and imports start private")
        expect(training.exercises[0]["unit"].string == "lb" && training.exercises[0]["weight"].number == 12.5, "Original weight and unit survive import")
        expect(training.exercises[0]["repsMax"].number == 10 && training.exercises[0]["restSeconds"].number == 90 && training.exercises[0]["tempo"].string == "3-0-X-0", "Rep ranges, rest and tempo survive import")
        expect(training.exercises[1]["seconds"].number == 30 && training.exercises[1]["reps"].number == 0, "Timed moves use seconds")
        expect(training.exercises[2]["tempo"].string == "2-1-2" &&
               NativeExerciseTempo.display(training.exercises[2])?.value == "2-1-2",
               "Native text import preserves and displays three-phase tempo")
        let legacyTempo = NativeExerciseTempo.display(training.exercises[0])
        expect(legacyTempo?.value == "3-0-0" && legacyTempo?.prescribed == true &&
               legacyTempo?.accessibilityDescription.contains("向心快速发力") == true,
               "Legacy explosive tempo has a three-number presentation and retains its meaning")
        expect(NativeExerciseTempo.fromCue("节拍：12 / 1 / 2") == "12-1-2" &&
               NativeExerciseTempo.fromCue("节拍：2-0-1-0-5") == nil,
               "Tempo accepts multi-digit legacy separators without reading only part of an invalid value")
        var cueTempo = NativePreferenceKey.newMove(name: "哑铃卧推")
        cueTempo["cue"] = .string("节奏：4–1–2–1，专注离心")
        expect(NativeExerciseTempo.display(cueTempo)?.value == "4-1-2", "A prescribed cadence in imported cues survives")
        cueTempo["cue"] = .null
        expect(NativeExerciseTempo.display(cueTempo, category: training.category)?.prescribed == false &&
               NativeExerciseTempo.display(cueTempo, category: training.category)?.value == "2-0-1" &&
               NativeExerciseTempo.display(training.exercises[1], category: training.category) == nil,
               "Repeated strength exercises can use a suggestion and timed holds keep their time prescription")
        let written = NativePlan(raw: try NativePlanImport.parse("""
        周五练腿
        深蹲 100kg 5x5
        臀推，80.5 公斤 4×8–10次
        平板支撑 3×1分钟
        侧平板 2x45s
        农夫行走 3×2 min，休息 60 秒
        """, today: "2026-11-24")[0])
        expect(written.title == "周五练腿" && written.exercises.map { $0["name"].string } == ["深蹲", "臀推", "平板支撑", "侧平板", "农夫行走"],
               "A weight written before the sets is not part of the exercise name")
        expect(written.exercises[0]["weight"].number == 100 && written.exercises[0]["sets"].number == 5 && written.exercises[0]["reps"].number == 5 &&
               written.exercises[1]["weight"].number == 80.5 && written.exercises[1]["repsMax"].number == 10,
               "A weight written before the sets is imported")
        expect(written.exercises[2]["seconds"].number == 60 && written.exercises[2]["reps"].number == 0 &&
               written.exercises[3]["seconds"].number == 45 && written.exercises[4]["seconds"].number == 120 && written.exercises[4]["restSeconds"].number == 60 &&
               written.raw["minutes"].number == 0,
               "Minutes and seconds per set become timed sets, not reps or the length of the workout")
        let comma = NativePlan(raw: try NativePlanImport.parse("12 月 25 日 推日\n卧推 4 组，每组 8 次 60kg\n深蹲 100kg 五组 5 次", today: "2026-11-24")[0])
        expect(comma.exercises.count == 1 && comma.exercises[0]["name"].string == "卧推" &&
               comma.exercises[0]["sets"].number == 4 && comma.exercises[0]["reps"].number == 8, "A comma before 每组 still reads as one exercise")
        expect(NativePlanImport.unreadLines("12 月 25 日 推日\n卧推 4 组，每组 8 次 60kg\n深蹲 100kg 五组 5 次\n总时长 60 分钟") == ["深蹲 100kg 五组 5 次"],
               "Lines that look like exercises but were not read are listed")
        expect(NativePlanImport.unreadLines("[{\"title\":\"5x5 组\"}]").isEmpty, "A JSON plan has no unread lines")
        let decimals = NativePlan(raw: try NativePlanImport.parse("推日\n哑铃卧推 3×10，12,5 kg\n侧平举 7,5kg 3×12\n深蹲 ３×１０，１００kg\n硬拉 5x5 @8,60kg", today: "2026-11-24")[0])
        expect(decimals.exercises.map { $0["name"].string } == ["哑铃卧推", "侧平举", "深蹲", "硬拉"] &&
               decimals.exercises.map { $0["weight"].number } == [12.5, 7.5, 100, 60] && decimals.exercises[2]["sets"].number == 3,
               "A decimal comma and full-width digits are read as numbers")
        func pasted(_ text: String) throws -> NativePlan { NativePlan(raw: try NativePlanImport.parse(text, today: "2026-11-24")[0]) }
        let compact = try pasted("推日\n卧推4×8 60kg\n上斜哑铃卧推3组10次\n深蹲5×5\n1.划船4组8次\n硬拉 4组，8次，60kg\n弯举 4组/8次\n推举 100公斤，5组×5次")
        expect(compact.title == "推日" && compact.exercises.map { $0["name"].string } == ["卧推", "上斜哑铃卧推", "深蹲", "划船", "硬拉", "弯举", "推举"] &&
               compact.exercises.map { $0["sets"].number } == [4, 3, 5, 4, 4, 4, 5] && compact.exercises.map { $0["reps"].number } == [8, 10, 5, 8, 8, 8, 5] &&
               compact.exercises.map { $0["weight"].number } == [60, 0, 0, 0, 60, 0, 100], "Chinese names directly followed by the sets are read")
        expect(NativePlanImport.unreadLines("卧推 4×8\n卧推60×8×4\n划船 4组，60kg，8次\n深蹲第1组8次") == ["卧推60×8×4", "划船 4组，60kg，8次", "深蹲第1组8次"],
               "Lines with the weight in the middle are reported instead of misread")
        let holds = try pasted("平板支撑 3×1分30秒\n平板 3×1.5分钟\n侧平板 3x1min30s\n跑步 1×20分钟\n弓步 3×10 分左右做")
        expect(holds.exercises.map { $0["seconds"].number } == [90, 90, 90, 1_200, 0] && holds.exercises[4]["reps"].number == 10, "Minutes with seconds and decimal minutes become timed sets")
        let rests = try pasted("卧推 4×8 60kg 休息2分钟\n深蹲 5×5 休息 90–120 秒\n划船 3×10 休息1分30秒\n弯举 3×12 间歇60秒\n热身：跑步机 10分钟\n总时长 60 分钟（含热身 10 分钟）")
        expect(rests.exercises.map { $0["restSeconds"].number } == [120, 90, 90, 60] && rests.raw["minutes"].number == 60, "Rest in minutes and ranges is kept, and a warm-up is not the length of the workout")
        let restOnly = try pasted("卧推 4×8\n组间休息2分钟")
        expect(restOnly.raw["minutes"].number == 0, "A rest line is not the length of the workout")
        let loads = try pasted("卧推 4×8 60千克\n12.5kg 哑铃弯举 3×12\n100kg 深蹲 5×5\n哑铃卧推 3×10 每手20kg\n弓步蹲 3×10 每侧，20kg")
        expect(loads.exercises.map { $0["name"].string } == ["卧推", "哑铃弯举", "深蹲", "哑铃卧推", "弓步蹲"] &&
               loads.exercises.map { $0["weight"].number } == [60, 12.5, 100, 20, 20] &&
               loads.exercises.map(NativeWorkoutSession.isPerSideLoad) == [false, false, false, true, false], "千克, leading weights and 每手 are kept")
        let styles = try pasted("卧推 8次×4组 60kg\n划船 每组10次 3组\n平板支撑 1分30秒×3组\n弓步蹲 3组 每侧10次\n单腿臀推 3×10/侧\n深蹲 5×5 100kg @8\n硬拉 3×5 @80%\n推举 3×8 RPE 7.5\n腿举 3×10 @60kg")
        expect(styles.exercises.map { $0["name"].string } == ["卧推", "划船", "平板支撑", "弓步蹲", "单腿臀推", "深蹲", "硬拉", "推举", "腿举"] &&
               styles.exercises.map { $0["sets"].number } == [4, 3, 3, 3, 3, 5, 3, 3, 3] && styles.exercises[2]["seconds"].number == 90 &&
               styles.exercises.map { $0["reps"].number } == [8, 10, 0, 10, 10, 5, 5, 8, 10], "Repetitions may come before the sets or per side")
        expect(styles.exercises.map { $0["targetRpe"].number } == [0, 0, 0, 0, 0, 8, 0, 7.5, 0] && styles.exercises[8]["weight"].number == 60 &&
               styles.exercises[3]["cue"].string == "每侧分别做" && !NativeWorkoutSession.isPerSideLoad(styles.exercises[3]), "An RPE target is kept, and reps per side do not double the load")
        expect(NativePlanImport.videoLink(in: "【15分钟全身燃脂-哔哩哔哩】 https://b23.tv/abC123") == "https://b23.tv/abC123" &&
               NativePlanImport.videoLink(in: " b23.tv/abc ") == "b23.tv/abc", "The shared text of a video keeps only its link")
        let partly = "卧推4×8，60kg；飞鸟3×12，10kg\n深蹲5×5"
        let descending = try pasted("卧推4×12-10-8-6\n深蹲 5×5")
        let misread = "深蹲 5×5\n卧推12×4组\n划船 4组，60秒休息\n每个动作3组12次\n热身2组15次\n弯举前2组12次，后2组8次\n胸部训练 60分钟，20组"
        expect(NativePlanImport.unreadLines(partly).count == 1 && descending.exercises.map { $0["reps"].number } == [12, 5] &&
               descending.exercises[0]["repsMax"] == .null && NativePlanImport.unreadLines("卧推4×12-10-8-6").count == 1, "A line that was only partly read is listed")
        let kept = try pasted(misread)
        let inFront = try pasted("高位下拉颈前 4×12\n平板支撑 3×60秒 组间休息30秒")
        expect(kept.exercises.map { $0["name"].string } == ["深蹲"] && NativePlanImport.unreadLines(misread).count >= 5 &&
               inFront.exercises.count == 2 && inFront.exercises[1]["seconds"].number == 60, "Rest notes and instructions are not exercises")
        let bracket = try pasted("卧推（60kg）4×8\n哑铃卧推（每手20kg）4×10\n卧推（宽握）4×8")
        expect(bracket.exercises.map { $0["name"].string } == ["卧推", "哑铃卧推", "卧推（宽握）"] && bracket.exercises.map { $0["weight"].number } == [60, 20, 0] &&
               bracket.exercises[1]["cue"].string == "每手", "A weight in brackets is read as the weight")
        let intervals = "卧推 4×8\n卧推 60kg 10次，休息90秒，4组\n波比跳 40秒，休息20秒，4组\n冲刺30秒，慢跑90秒，8组\n每组间隔60秒，4组\n胸肌 每周2次 16组"
        let intervalPlan = try pasted(intervals)
        expect(intervalPlan.exercises.count == 1 && NativePlanImport.unreadLines(intervals).count == 5,
               "A rest or a recovery next to the sets is not the exercise")
        let qualified = try pasted("哑铃卧推（上斜，20kg）4×10\n弓步蹲 左右各10次 3组\n弓步蹲 每腿10次×3组\n侧平板 每侧30秒×3组\n腿举 4×10 每侧40kg\n前平举/侧平举 3×12\n杠铃卧推（每侧20kg）4×8")
        expect(qualified.exercises.map { $0["name"].string } == ["哑铃卧推（上斜）", "弓步蹲", "弓步蹲", "侧平板", "腿举", "前平举/侧平举", "杠铃卧推"] &&
               qualified.exercises.map { $0["cue"].string } == ["", "每侧分别做", "每侧分别做", "每侧分别做", "每侧重量", "", "每侧重量"] &&
               qualified.exercises[0]["weight"].number == 20 && qualified.exercises[3]["seconds"].number == 30,
               "Other words in the bracket stay in the name, and plates per side are not one-sided work")
        let toFailure = "俯卧撑 3×力竭\n卧推 4×8 最后一组力竭\n双杠臂屈伸 3xAMRAP\n引体向上 3×做到力竭"
        expect(NativePlanImport.unreadLines(toFailure) == ["俯卧撑 3×力竭", "双杠臂屈伸 3xAMRAP", "引体向上 3×做到力竭"] &&
               (try? pasted(toFailure))?.title == "导入的力量训练", "Sets to failure without a number are listed")
        let efforts = try pasted("卧推 3×8 @2RIR\n卧推 3×8 @2-3 RIR\n卧推 4×6 @6RM\n卧推 4×6 @3-1-1-0\n卧推 4×6 @8-9\n卧推 4×6 @8")
        expect(efforts.exercises.map { $0["targetRpe"].number } == [0, 0, 0, 0, 8, 8], "Reps in reserve, a rep maximum and a tempo are not an RPE")
        let heading = try pasted("胸部训练 60分钟（组间休息90秒）\n卧推 4×8")
        expect(heading.title == "胸部训练 60分钟（组间休息90秒）" && heading.raw["minutes"].number == 60, "A rest note in brackets keeps the heading")
        let titles = try ["深蹲日\n深蹲 5×5 100kg\n最后拉伸10分钟", "5×5 力量计划\n深蹲 5×5", "深蹲 5×5\n最后拉伸10分钟"].map { try pasted($0).title }
        expect(titles == ["深蹲日", "5×5 力量计划", "导入的力量训练"], "The heading above the first exercise is the title")
        let dashed = try pasted("卧推 4×8 - 60kg\nSquat – 5 x 5 – 100kg\n深蹲 4×8-60kg\n划船 4×8-10 60kg")
        expect(dashed.exercises.map { $0["name"].string } == ["卧推", "Squat", "深蹲", "划船"] && dashed.exercises.map { $0["weight"].number } == [60, 100, 60, 60] &&
               dashed.exercises.map { $0["repsMax"].number } == [0, 0, 0, 10], "A weight after a dash is not the end of a repetition range")
        let perHand = try pasted("哑铃卧推 4×10 每只20kg\n哑铃卧推 4×10 20kg一只\nDB press 4x10 20kg/hand\nDB press 4x10 20kg each\n哑铃卧推（每只20kg）4×10\n哑铃卧推 4×10 20kg/只\n杠铃深蹲 4×10 每侧重量20kg\n卧推 3×10/侧 16kg")
        expect(perHand.exercises.map(NativeWorkoutSession.isPerSideLoad) == [true, true, true, true, true, false, true, false] &&
               perHand.exercises[7]["cue"].string == "每侧分别做", "The load of one hand is recognised in every common spelling")
        let english = try pasted("Overhead Press 3 sets of 10\nGoblet Squat: 3 sets x 12 reps @ 20kg rest 60s\nRow 3 sets of 8-12 reps, 90 sec rest\n卧推 60kg×10×4\n弓步蹲 3×每侧10次")
        expect(english.exercises.map { $0["sets"].number } == [3, 3, 3, 4, 3] && english.exercises.map { $0["reps"].number } == [10, 12, 8, 10, 10] &&
               english.exercises.map { $0["restSeconds"].number } == [0, 60, 90, 0, 0] && english.exercises[3]["weight"].number == 60, "English sets and a weight-first line are read")
        let table = "腿日\n深蹲 5×5 100kg\n| 组别 | 动作 | 组数 | 次数 | 重量(kg) | 休息 | RPE |\n|---|:--:|---|---|---|---|---|\n| A1 | **腿举** | 3 | 8–12 | 80 | 90 | 8 |\n| A2 | 腿弯举 | 3组 | 15次 | | 2分钟 | |\n| | 平板支撑 | 3 | 60秒 | - | 60s | |\n| | 引体向上 | 4 | 力竭 | | | |"
        let tabled = try pasted(table)
        expect(tabled.title == "腿日" && tabled.exercises.map { $0["name"].string } == ["深蹲", "A1 腿举", "A2 腿弯举", "平板支撑"] &&
               tabled.exercises.map { $0["weight"].number } == [100, 80, 0, 0] && tabled.exercises.map { $0["restSeconds"].number } == [0, 90, 120, 60] &&
               tabled.exercises[1]["repsMax"].number == 12 && tabled.exercises[1]["targetRpe"].number == 8 && tabled.exercises[3]["seconds"].number == 60 &&
               NativePlanImport.unreadLines(table) == ["引体向上 4组×力竭"], "A Markdown table is read by its header")
        let sharedColumn = try pasted("| 动作 | 组数×次数 | 重量(kg) |\n|---|---|---|\n| 卧推 | 4×8 | 60 |")
        expect(sharedColumn.exercises[0]["weight"].number == 60, "Sets and repetitions may share a column")
        let days = "Day 1 Push\nA1. Bench 4x8\n热身 10分钟\nDay 2 Pull\nb2) Row 4x10"
        let twoDays = try pasted(days)
        expect(twoDays.exercises.map { $0["name"].string } == ["A1 Bench", "B2 Row"] && NativePlanImport.unreadLines(days) == ["热身 10分钟", "Day 2 Pull"],
               "A warm-up without sets and a second day are listed")
        let afterDash = try pasted("Bench Press – 4×8 – 90s\n卧推 4×8-10 - 90秒\nSquat 5x5 – 2 min rest\n悬垂举腿 4×12 – 60s\n平板支撑 3×20 - 40秒\n深蹲 4×6 节奏30X1\n推举 4组 8到12次 休息90到120秒")
        expect(afterDash.exercises.map { $0["reps"].number } == [8, 8, 5, 12, 0, 6, 8] && afterDash.exercises.map { $0["restSeconds"].number } == [90, 90, 120, 60, 0, 0, 90] &&
               afterDash.exercises[4]["seconds"].number == 20 && afterDash.exercises[5]["tempo"].string == "3-0-X-1" && afterDash.exercises[6]["repsMax"].number == 12,
               "A time after a dash is the rest, except for a hold")
        let cut = "农夫行走 3×40米\n跑步 5×400m\n深蹲 60kg×10×2，80kg×8×2\n卧推 4×8,3×12\n卧推 4×12,10,8,6"
        expect(NativePlanImport.unreadLines(cut + "\n划船 3×8, 8 RPE\n下拉 4×8，60 kg\n推胸 4×8, 3 min rest") == cut.components(separatedBy: "\n"),
               "Distances and further sets on the line are listed")
        let week = try pasted("| 日期 | 动作 | 组数 | 次数 | 重量(kg) |\n|---|---|---|---|---|\n| 周一 | 卧推 | 4 | 8 | 60 |\n| 周二 | 休息 | - | - | - |\n| 周三 | 深蹲 | 5 | 5 | 100 |")
        expect(week.exercises.map { $0["name"].string } == ["卧推", "深蹲"] && week.exercises.map { $0["weight"].number } == [60, 100], "A rest day in a table is not a new header")
        let englishTable = try pasted("| Exercise | Warm-up Sets | Working Sets | Reps | Weight (lb) | Rest (min) |\n|-|-|-|-|-|-|\n| Bench | 2 | 4 | 6-8 | 225 | 2-3 |")
        expect(englishTable.exercises[0]["sets"].number == 4 && englishTable.exercises[0]["weight"].number == 225 && englishTable.exercises[0]["unit"].string == "lb" &&
               englishTable.exercises[0]["restSeconds"].number == 120, "The working sets and the unit of the rest come from the header")
        let percent = try pasted("| 动作 | 组×次 | 重量(%1RM) |\n|-|-|-|\n| 深蹲 | 5×5 | 75 |\n\n| 动作 | 组×次 | 重量 |\n|-|-|-|\n| 卧推 | 4×8 | 60 |")
        expect(percent.exercises.map { $0["weight"].number } == [0, 60], "A percentage is not a weight, and a plain weight has the default unit")
        let hands = try pasted("哑铃卧推 每只20kg 4×10\n哑铃卧推 每手20kg 4×10\n哑铃卧推 20kg/手 4×10\n哑铃卧推 20kg（每手） 4×10\n哑铃划船 单手 20kg 4×10")
        expect(hands.exercises.prefix(4).allSatisfy { $0["name"].string == "哑铃卧推" && $0["weight"].number == 20 && NativeWorkoutSession.isPerSideLoad($0) } &&
               hands.exercises[4]["name"].string == "哑铃划船 单手", "The load of one hand may stand before the sets")
        let listed = try pasted("1）卧推 4×8\n②划船 4×10\n3️⃣ 飞鸟 4组×8-12次\n✅高位下拉 4×12\n**5. 深蹲** 5×5\n### 6. 硬拉 3×5\n（上斜）推胸 4×8\n2.5kg 侧平举 3×15")
        expect(listed.exercises.map { $0["name"].string } == ["卧推", "划船", "飞鸟", "高位下拉", "深蹲", "硬拉", "（上斜）推胸", "侧平举"], "List markers are not part of the name")
        let twoDaysMore = "推日\n卧推 4×8\n拉日\n划船 4×10\n跳绳 10分钟\nWednesday: Legs"
        let cardioDay = try pasted("推日+有氧 60分钟\n卧推 4×8"), stretched = try pasted("动态拉伸 5分钟\n卧推 4×8\n跳绳 10分钟")
        expect(NativePlanImport.unreadLines(twoDaysMore) == ["拉日", "跳绳 10分钟", "Wednesday: Legs"] && cardioDay.title == "推日+有氧 60分钟" && cardioDay.raw["minutes"].number == 60 &&
               stretched.title == "导入的力量训练" && stretched.raw["minutes"].number == 0, "A second day and timed parts are listed, and do not set the title or the length")
        for (header, row) in [("周次 | 动作 | 组数 | 次数", "1 | 深蹲 | 4 | 8"), ("次序 | 动作 | 组数 | 次数", "1 | 深蹲 | 4 | 8"), ("动作类型 | 动作名称 | 组数 | 次数", "复合 | 深蹲 | 4 | 8"),
                              ("训练项目 | 动作 | 组数 | 次数", "腿 | 深蹲 | 4 | 8"), ("Exercise type | Exercise | Sets | Reps", "Compound | 深蹲 | 4 | 8"),
                              ("动作 | 组次 | 每周次数", "深蹲 | 4×8 | 2"), ("动作 | 每周次数 | 组数 | 次数", "深蹲 | 2 | 4 | 8")] {
            let move = try pasted("| \(header) |\n|-|-|-|-|\n| \(row) |").exercises[0]
            expect(move["name"].string == "深蹲" && move["sets"].number == 4 && move["reps"].number == 8, "The exact columns are used for \(header)")
        }
        let inWords = "卧推四组八次\n上斜卧推 4x8\n划船 三组，每组十二次\nLeg press: three sets of 12\n飞鸟 3×(8~10)"
        expect(NativePlanImport.unreadLines(inWords) == inWords.components(separatedBy: "\n").filter { !$0.hasPrefix("上斜") }, "Sets written in words are listed")
        for second in ["Week 1 - Day 2", "第一周第二天", "Workout B", "训练B", "Day Two: Back"] {
            expect(NativePlanImport.unreadLines("卧推 4x8\n\(second)\n划船 4x10") == [second], "A second day is listed: \(second)")
        }
        let ranges = try pasted("深蹲 4x8 60-80kg\n深蹲 60-80kg 4x8\n深蹲 4x8 RPE8 - 60kg\n深蹲 4x8 @8 - 60kg\n深蹲 4x8 休息 90 - 60kg\n深蹲 4x8 60kg-80kg\n深蹲 4x8 60kg 休息60-90秒")
        expect(ranges.exercises.allSatisfy { $0["name"].string == "深蹲" && $0["weight"].number == 60 }, "The lower end of a load range is used")
        let workingLoads = try pasted("卧推 4×8 每周加2.5kg，起始60kg\n卧推 4×8 60kg 热身20kg\n卧推 4×8 热身20kg，正式60kg\n卧推 4×8 上次57.5kg 今天60kg\n卧推 4×8（热身后）60kg\n卧推（60-80kg）4×8\n卧推 60-70kg×8×4\n卧推 60kg-70kg 4×8\n卧推 RPE8 - 60kg 4×8\n卧推 @8 60kg 4×8")
        expect(workingLoads.exercises.allSatisfy { $0["name"].string == "卧推" && $0["weight"].number == 60 && $0["sets"].number == 4 }, "The load of the working sets is used")
        expect(workingLoads.exercises.suffix(2).allSatisfy { $0["targetRpe"].number == 8 }, "An effort before the load is kept")
        let notLoads = try pasted("卧推 4×8 每周加2.5kg\n卧推（最大120kg）4×8\n引体向上（体重70kg）4×8\n卧推 最大120kg 4×8")
        expect(notLoads.exercises.allSatisfy { $0["weight"].number == 0 } && notLoads.exercises[1]["name"].string == "卧推（最大120kg）", "A maximum or a step is not today's load")
        let earlyEfforts = try pasted("深蹲 RPE8 4×8\n深蹲（RPE 8）4×8\n深蹲 4×8 60kg 8 RPE\n深蹲 RPE8-9 4×8")
        expect(earlyEfforts.exercises.allSatisfy { $0["name"].string == "深蹲" && $0["targetRpe"].number == 8 }, "An effort is not part of the name")
        let added = try pasted("引体向上（+10kg）4×8\n引体向上 +10kg 4×8\n（二）引体向上 4×8 10kg")
        expect(added.exercises.allSatisfy { $0["name"].string == "引体向上" && $0["weight"].number == 10 }, "Added weight and list marks are not part of the name")
        let plates = try pasted("腿举 每侧40kg 4×10\n腿举 4×10 单侧40kg\n腿举（每侧40kg）4×10")
        expect(plates.exercises.allSatisfy { $0["name"].string == "腿举" && $0["cue"].string == "每侧重量" && NativeWorkoutSession.isPerSideLoad($0) }, "Plates on each side both count")
        let plainSeconds = try pasted("深蹲 4×8 休息 90\n深蹲 4×8 休息时间：90秒\n深蹲 4×8 组间休息时间90秒\n深蹲 4×8 休息大约90秒\n深蹲 4×8 组间歇息90秒")
        expect(plainSeconds.exercises.allSatisfy { $0["restSeconds"].number == 90 }, "Rest is read with or without its unit")
        let notMoves = "推日\n第1周：4×8\n备注：卧推 4×8 不要锁死\n深蹲 4×8"
        expect(NativePlanImport.unreadLines(notMoves) == ["第1周：4×8", "备注：卧推 4×8 不要锁死"] && (try? pasted(notMoves))?.title == "推日", "A week or a note is not an exercise")
        let itemised = try pasted("推日\n杠铃卧推\n组数：4\n次数：8-12次\n重量：60kg\n休息：90秒\n哑铃飞鸟\n重量：每手 16kg\n组数：3-4组\n次数：每侧10次\n平板支撑\n组数：3\n时间：45秒\nBench Press\nSets: 4\nReps: 8-12\nRest: 90s")
        func readings(_ key: String) -> [Int] { itemised.exercises.map { Int($0[key].number) } }
        expect(itemised.title == "推日" && itemised.exercises.map { $0["name"].string } == ["杠铃卧推", "哑铃飞鸟", "平板支撑", "Bench Press"], "Each name above its details is one exercise")
        expect(readings("sets") == [4, 3, 3, 4] && readings("reps") == [8, 10, 0, 8] && readings("weight") == [60, 16, 0, 0], "Sets, reps and weight on their own lines join the name above")
        expect(readings("restSeconds") == [90, 0, 0, 90] && readings("seconds") == [0, 0, 45, 0], "Rest and hold times on their own lines are read")
        expect(NativePlanImport.unreadLines("卧推\n组数：4\n飞鸟 3×12") == ["组数：4"], "A lone set count stays in the unread list")
        for text in ["深蹲 3-4组×8-12次", "深蹲 3-5×8", "深蹲 组数：3-4 次数：8", "深蹲 8-12次×3-4组"] {
            let move = try pasted(text).exercises[0]
            expect(move["name"].string == "深蹲" && move["sets"].number == 3 && move["reps"].number == 8, "A range of sets reads its low end: \(text)")
        }
        let stacked = try pasted("胸腿日\n1. **杠铃深蹲**\n- 目标肌群：股四头肌\n- 组数：4组 × 8次\n- 休息：90秒\n2. **卧推**\n- 4×10 60kg\nA1. 高位下拉\n组数：3组×12次")
        expect(stacked.title == "胸腿日" && stacked.exercises.map { $0["name"].string } == ["杠铃深蹲", "卧推", "A1 高位下拉"] &&
               stacked.exercises[0]["restSeconds"].number == 90 && stacked.exercises[1]["weight"].number == 60, "A name above its sets is one exercise")
        let halfMinutes = try pasted("平板支撑 3×1-1.5分钟\n平板支撑 3×60秒 休息时间90秒")
        expect(halfMinutes.exercises.allSatisfy { $0["seconds"].number == 60 } && halfMinutes.exercises[1]["restSeconds"].number == 90, "Half minutes of a hold are read")
        let workingSets = try pasted("| 动作（中文） | 英文名称 | 热身组数 | 正式组数 | 次数 |\n|-|-|-|-|-|\n| 1. 卧推 | Bench Press | 2 | 4 | 6 |\n| 1.5倍宽握卧推 | Wide Bench | 2 | 4 | 6 |")
        expect(workingSets.exercises.map { $0["name"].string } == ["卧推", "1.5倍宽握卧推"] && workingSets.exercises.allSatisfy { $0["sets"].number == 4 && $0["reps"].number == 6 }, "The movement and its working sets are used")
        let boxes = try pasted("[ ] 深蹲 4x8 60kg\n[x] 卧推 4x8 50kg")
        expect(boxes.exercises.map { $0["name"].string } == ["深蹲", "卧推"], "A list that starts with a check box is not JSON")
        let eachHand = try pasted("哑铃卧推 每只手10kg 4x10\n哑铃卧推 单只10kg 4x10\n哑铃卧推 4x10 每只手10kg\n哑铃卧推 10kg单只 4x10\n哑铃卧推 10kg每只手 4x10\n哑铃卧推（10kg/手）4x10\n哑铃卧推 10-12kg/手 4x10")
        expect(eachHand.exercises.allSatisfy { $0["name"].string == "哑铃卧推" && $0["weight"].number == 10 && NativeWorkoutSession.isPerSideLoad($0) }, "One hand can be written in several ways")
        let eachLeg = try pasted("Lunge 3x10 each leg\nPallof press 3x12 per side\nSide plank 3x30s (each side)\nBench 3x8 60 per side\nBench 3x8 60kg per side")
        expect(eachLeg.exercises.map { $0["cue"].string == "每侧分别做" } == [true, true, true, false, false], "English sides stay in the note, plates per side do not")
        let restForms = try pasted("深蹲 4x8 组间120秒\n深蹲 4x8，每组间隔2分钟\n深蹲 4x8 休120秒\n深蹲 4x8 组间 2-3分钟\n深蹲 4x8 每次间隔3秒，组间休息120秒\n深蹲 4x8 组间30秒拉伸 休息2分钟")
        expect(restForms.exercises.allSatisfy { $0["restSeconds"].number == 120 }, "Rest between sets is read in several forms")
        let odd = try pasted("深蹲 4x8 休息1-1.5分钟\n深蹲 4x8 底部休2秒\n| 动作 | 组数 | 次数 | 休息(分钟) |\n|-|-|-|-|\n| 深蹲 | 4 | 8 | 2.5 |\n| 深蹲 | 4 | 8 | 1.5-2 |")
        let plainRest = try pasted("深蹲 4x8").exercises[0]["restSeconds"]
        expect(odd.exercises[0]["restSeconds"].number == 60 && odd.exercises[1]["restSeconds"] == plainRest &&
               odd.exercises.suffix(2).map { $0["restSeconds"].number } == [150, 90], "Half minutes of rest are read")
        let checklist = try pasted("- [ ] 深蹲 4x8 60kg\n- [x] 卧推 4x8 50kg\n一、划船 4x10\n动作1：推举 3x10\n1. [ ] 下拉 4x8\n1. 2.5kg 弯举 3x10")
        expect(checklist.exercises.map { $0["name"].string } == ["深蹲", "卧推", "划船", "推举", "下拉", "弯举"], "Check boxes and Chinese numbering are not part of the name")
        expect(NativePlan(raw: .object(["category": .string("力量训练"), "title": .string("推日")])).adaptsLoads &&
               !["第 4 周 推日（减量）", "Deload push"].contains { NativePlan(raw: .object(["category": .string("力量训练"), "title": .string($0)])).adaptsLoads },
               "A lighter session gets no advice to add weight")
        let warmedUp = try pasted("热身 10分钟\n卧推 4×8")
        expect(warmedUp.title == "导入的力量训练", "A warm-up is not the title")
        let videos = try NativePlanImport.parse("https://b23.tv/test\nhttps://b23.tv/test", today: "2026-11-24")
        expect(videos.count == 1 && videos[0]["exercises"].array.isEmpty, "A unique video creates an exercise-free plan")
        let json = String(decoding: try JSONEncoder().encode(training.raw), as: UTF8.self)
        let fenced = try NativePlanImport.parse("```json\n\(json)\n```", today: "2026-12-01")
        expect(fenced == imported, "Fenced single JSON plans retain their original dates")
        for invalid in ["{\"format\":\"spotter-backup\"}", "{\"format\":\"spotter-program\"}", "https://youtube.com.example.org/watch/1", json.replacingOccurrences(of: "2026-11-24", with: "2026-11-31")] {
            do { _ = try NativePlanImport.parse(invalid, today: "2026-11-24"); preconditionFailure("Invalid plan import should fail") }
            catch is NativePlanImport.Problem { }
        }
        let byAssistant = try NativePlanImport.parse(#"[{"title":"推日","date":"2026-11-24","category":"力量训练","minutes":45,"video":"","week":0,"exercises":[{"name":"卧推","sets":3,"reps":8,"repsMax":null,"weight":0,"unit":"kg","seconds":0,"restSeconds":null,"cue":"","block":"a1","sourceSlot":"","fixedLoad":false}]}]"#, today: "2026-11-24")[0]
        let writtenMove = byAssistant["exercises"].array[0]
        expect(writtenMove["block"].string == "A" && writtenMove["sourceSlot"].string == "A1", "A slot written as a block is split")
        expect(["repsMax", "restSeconds", "cue", "fixedLoad"].allSatisfy { writtenMove.object[$0] == nil } && byAssistant.object["week"] == nil,
               "Blank optional plan fields are dropped")
        do {
            _ = try NativePlanImport.parse(json.replacingOccurrences(of: "\"sets\"", with: "\"cue\":\"\(String(repeating: "长", count: 221))\",\"sets\""), today: "2026-11-24")
            preconditionFailure("A cue over the server limit should fail in the preview")
        } catch is NativePlanImport.Problem { }
        expect(String(repeating: "练", count: 1499).appending("💪").limited(toUTF16: 1500).utf16.count == 1499 && "练💪".limited(toUTF16: 3) == "练💪",
               "Text limits count UTF-16 units like the server")
        expect(["辅助引体向上", "助力引体机", "Assisted Pull-Up", "assisted triceps dips"].allSatisfy(NativeExerciseHistory.recordsAssistance(named:)) &&
               !["引体向上", "辅助引体机站姿单腿下踩", "assisted hamstring stretch", "负重臂屈伸"].contains(where: NativeExerciseHistory.recordsAssistance(named:)),
               "Assistance is not a load to beat")
        func perSide(_ name: String, _ cue: String = "") -> Bool {
            NativeWorkoutSession.isPerSideLoad(.object(["name": .string(name), "cue": .string(cue)]))
        }
        expect(perSide("哑铃卧推（每手）") && perSide("单臂哑铃划船") && perSide("哑铃卧推", "每手 20 kg") &&
               perSide("A1 哑铃推举（单臂）") && !perSide("A1 哑铃推举 · 单臂扶稳") && !perSide("哑铃划船", "单臂支撑，背部放平") && !perSide("哑铃卧推", "两侧总重"), "A supporting arm in the cue is not a per-side load")
        if CommandLine.arguments.contains("--contract-fixture") {
            struct Upload: Encodable { let action = "log"; let expectedOwner = "synthetic-owner"; let id: String; let data: NativeJSON }
            let data = try JSONEncoder().encode(Upload(id: id, data: result.raw))
            print(String(decoding: data, as: UTF8.self))
        } else { print("PASS native workout: clock, rest adjustment, exercise settings, set undo, side volume, set reuse, supersets, cardio/HIIT, check-in ID, time window, sharing and imports") }
    }

    private static func twoDevices(started: Int64) {
        let squat = NativePreferenceKey.newMove(name: "深蹲", sets: 3, reps: 5, unit: "kg")
        let plan = NativePlan(raw: .object(["title": .string("两台设备"), "date": .string("2026-11-24"), "category": .string("力量训练"),
                                            "minutes": .number(30), "exercises": .array([squat, NativePreferenceKey.newMove(name: "卧推", sets: 2, reps: 5, unit: "kg")])]))
        var phone = NativeWorkoutSession.start(plan: plan, planId: "", now: started)
        var web = phone
        phone.setLine(move: 0, row: 0, key: "done", value: .bool(true))
        phone.setLine(move: 0, row: 2, key: "weight", value: .number(90))
        web.setLine(move: 0, row: 1, key: "done", value: .bool(true))
        web.setLine(move: 0, row: 1, key: "weight", value: .number(100))
        web.addSet(move: 1)
        web.raw["note"] = .string("网页写的心得")
        web.pause(at: started + 50_000)
        let merged = phone.merged(with: web, at: started + 60_000)
        precondition(merged.completedSets == 2 && merged.rows[0][1]["weight"].number == 100 && merged.rows[0][2]["weight"].number == 90,
               "Sets finished on either device stay finished and an unfinished set keeps this device's value")
        precondition(merged.rows[1].count == 3 && merged.plan.exercises[1]["sets"].number == 3 && merged.raw["note"].string == "网页写的心得",
               "A set added on the other device and its note are kept")
        precondition(merged.isRunning && merged.elapsedMilliseconds(at: started + 60_000) == 60_000 && merged.elapsedMilliseconds(at: started + 61_000) == 61_000,
               "Merging keeps this device's running clock")

        var paused = phone
        paused.pause(at: started + 10_000)
        let adopted = paused.adopting(web, at: started + 90_000)
        precondition(!adopted.isRunning && adopted.elapsedMilliseconds(at: started + 90_000) == 50_000 && adopted.completedSets == 1 && adopted.rows[0][1]["done"].bool,
               "A paused workout follows the other device without starting its clock")

        var swapped = web
        var moves = swapped.plan.exercises
        moves[1]["name"] = .string("推举")
        swapped.raw["plan"]["exercises"] = .array(moves)
        precondition(phone.merged(with: swapped, at: started + 60_000).plan.exercises[1]["name"].string == "卧推",
               "With different exercises and as many finished sets, this device's workout is kept whole")
        var longer = swapped
        longer.raw["plan"]["exercises"] = .array(moves + [squat])
        longer.raw["rows"] = .array((swapped.rows + [swapped.rows[1]]).map(NativeJSON.array))
        precondition(phone.merged(with: longer, at: started + 60_000).rows.count == 3,
               "With as many finished sets, the copy with more exercises is kept whole")
        swapped.setLine(move: 0, row: 2, key: "done", value: .bool(true))
        precondition(phone.merged(with: swapped, at: started + 60_000).plan.exercises[1]["name"].string == "推举",
               "With different exercises, the copy with more finished sets is kept whole")
    }

    private static func exerciseSettings(started: Int64) throws {
        typealias Session = NativeWorkoutSession
        var a1 = NativePreferenceKey.newMove(name: "哑铃卧推", sets: 2)
        a1["block"] = .string("A")
        a1["sourceSlot"] = .string("A1")
        a1["station"] = .string("哑铃区")
        var a2Fields = a1.object
        a2Fields["name"] = .string("A2 哑铃划船")
        a2Fields["sourceSlot"] = nil
        a2Fields["block"] = nil
        a2Fields["restSeconds"] = .number(40)
        let a2 = NativeJSON.object(a2Fields)
        let other = NativePreferenceKey.newMove(name: "哑铃弯举")
        let plan = NativePlan(raw: .object(["exercises": .array([a1, a2, other]), "defaultRestSeconds": .number(25)]))
        var session = Session.start(plan: plan, planId: "scheduled-exercise-settings", now: started)
        session.raw["defaultRestOverride"] = .number(35)
        let first = Session.SetPosition(move: 0, row: 0)
        let second = Session.SetPosition(move: 1, row: 0)
        precondition(session.restBetween(first, and: second).seconds == 35,
               "Workout default fills missing rest on the next action of the same round")
        precondition(!session.setExerciseRest(-1, at: 0) && session.setExerciseRest(0, at: 0) &&
               session.restBetween(first, and: second).seconds == 0,
               "Explicit zero overrides the workout default for the selected exercise")
        precondition(session.setExerciseRest(90, at: 0) && session.restBetween(first, and: second).seconds == 35,
               "A longer round rest does not apply while switching inside a superset round")
        precondition(session.setExerciseRest(nil, at: 0) && session.plan.exercises[0].object["restSeconds"] == nil &&
               session.restBetween(first, and: second).seconds == 35,
               "Clearing a prescription omits the optional key and restores the workout default")
        precondition(session.setExerciseRest(20, at: 0) &&
               session.restBetween(second, and: .init(move: 0, row: 1)).seconds == 40,
               "An existing longer per-exercise prescription wins across a superset round")

        let completion = session.completeSet(at: first, now: started + 1_000)!
        let timer = Session.SetCountdown(workoutID: "test", position: second, startedAtElapsed: 8_000, targetSeconds: 20)
        precondition(session.reorderExercise(from: 0, to: 1) == nil,
               "An exercise cannot reorder the numbered turns inside its group")
        let orderEdit = session.reorderExercise(from: 1, to: 2)!
        let movedFirst = Session.SetPosition(move: 1, row: 0)
        let movedSecond = Session.SetPosition(move: 2, row: 0)
        precondition(orderEdit.selectedMove == 2 && orderEdit.move(2) == 0 &&
               completion.remapped(by: orderEdit)?.position == movedFirst && timer.remapped(by: orderEdit)?.position == movedSecond &&
               session.completedSets == 1 && session.nextSet(after: movedFirst) == movedSecond,
               "Reordering moves a whole superset, keeping completed sets, countdowns and numbered order")
        precondition(session.replaceExercise(at: movedFirst.move, with: other) == nil,
               "Replacement cannot relabel a completed group")

        var replacement = NativePreferenceKey.newMove(name: "平板支撑", sets: 9, reps: 0)
        replacement["catalogueId"] = .string("2560")
        replacement["seconds"] = .number(30)
        let replaceEdit = session.replaceExercise(at: movedSecond.move, with: replacement)!
        let freshMove = session.plan.exercises[movedSecond.move]
        precondition(replaceEdit.selectedMove == movedSecond.move && replaceEdit.position(movedSecond) == nil &&
               freshMove["name"].string == "平板支撑" && freshMove["catalogueId"].string == "2560" &&
               freshMove["sourceSlot"].string == "A2" && freshMove["station"].string == "哑铃区" &&
               freshMove["restSeconds"].number == 40 && session.isInSameGroup(movedFirst.move, movedSecond.move) &&
               session.rows[movedSecond.move].count == 2 && session.countdownTarget(at: movedSecond) == 30,
               "Replacement keeps its slot, station, rest and groups, while seeding the new exercise")

        let saved = try JSONEncoder().encode(session.raw)
        session = Session(raw: try JSONDecoder().decode(NativeJSON.self, from: saved))
        let removeEdit = session.removeExercise(at: movedFirst.move)!
        precondition(session.completedSets == 0 && removeEdit.position(movedFirst) == nil &&
               removeEdit.position(movedSecond) == .init(move: 1, row: 0) && session.raw["planId"].string == "scheduled-exercise-settings",
               "Confirmed removal drops only the selected move and remaps remaining set positions")
        precondition(session.removeExercise(at: 0) != nil && session.removeExercise(at: 0) == nil,
               "A linked draft cannot be reduced to an empty workout")
        var free = Session.free(now: started)
        free.addExercise(other)
        precondition(free.removeExercise(at: 0)?.selectedMove == nil && free.plan.exercises.isEmpty,
               "An unlinked workout can remove its last exercise and stay an editable draft")
    }

    private static func performedPlans() {
        func move(_ name: String, _ extra: [String: NativeJSON] = [:]) -> NativeJSON {
            .object(["name": .string(name), "sets": .number(3), "reps": .number(10), "weight": .number(0), "unit": .string("kg"), "seconds": .number(0)].merging(extra) { $1 })
        }
        func line(_ weight: Double, _ reps: Double, _ extra: [String: NativeJSON] = [:]) -> NativeJSON {
            .object(["weight": .number(weight), "reps": .number(reps), "seconds": .number(0), "done": .bool(true)].merging(extra) { $1 })
        }
        func session(_ moves: [NativeJSON], _ rows: [[NativeJSON]], planID: String = "") -> NativeWorkoutSession {
            NativeWorkoutSession(raw: .object(["plan": .object(["title": .string("合成训练"), "exercises": .array(moves)]), "planId": .string(planID), "rows": .array(rows.map(NativeJSON.array))]))
        }
        // 例子与 cloudflare/tests/workout-follow-up.test.mjs 相同。
        let free = session([move("杠铃深蹲"), move("误加的动作"), move("平板支撑", ["reps": .number(0), "seconds": .number(30)]), move("哑铃卧推")], [
            [line(60, 8, ["kind": .string("warmup")])] + Array(repeating: line(102.5, 5), count: 5) + [line(80, 12, ["kind": .string("drop")])],
            [line(0, 10, ["done": .bool(false)])], [line(0, 0, ["seconds": .number(60)]), line(0, 0, ["seconds": .number(60)])], [line(20, 10), line(22.5, 8), line(25, 6)],
        ]).performedPlan.exercises
        precondition(free.map { $0["name"].string } == ["杠铃深蹲", "平板支撑", "哑铃卧推"] && free.map { $0["sets"].number } == [5, 2, 3] && free.map { $0["weight"].number } == [102.5, 0, 25] &&
                     free.map { $0["reps"].number } == [5, 0, 6] && free.map { $0["seconds"].number } == [0, 60, 0], "A template holds the sets that were done")
        let planned = session([move("卧推", ["reps": .number(8), "repsMax": .number(12), "weight": .number(60)]), move("划船", ["loadPercent": .object(["percent": .number(80)])]), move("未做的动作", ["weight": .number(10)])],
                              [[line(62.5, 10), line(62.5, 10)], [line(85, 5)], [line(10, 10, ["done": .bool(false)])]], planID: "plan").performedPlan.exercises
        precondition(planned.map { $0["weight"].number } == [62.5, 85, 10] && planned[0]["reps"].number == 8 && planned[0]["repsMax"].number == 12 && planned[1]["loadPercent"] == .null,
                     "A planned move that was skipped stays, and a range that was met stays")
        precondition(NativeExerciseHistory.recordsAssistance(named: "助力引体向上") && !NativeExerciseHistory.recordsAssistance(named: "引体向上（助力带）") &&
                     !NativeExerciseHistory.recordsAssistance(named: "负重辅助绳引体向上"), "Lifting straps are not assistance")
    }

    private static func backupParts() throws {
        let training = (0..<40).map { index -> [String: Any] in
            ["kind": index % 4 == 0 ? "plan" : "log", "id": "t\(index)", "data": ["note": String(repeating: "重", count: 20), "weight": 72.3]]
        }
        let library = (0..<10).map { ["kind": "food", "id": "l\($0)", "name": "燕麦\"奶\""] as [String: Any] }
        let heart = [1, 2, 38, 39].map { ["id": "t\($0)", "data": ["samples": [120, 121]]] as [String: Any] } + [["id": "other", "data": [:]]]
        let whole = try JSONSerialization.data(withJSONObject: ["format": "spotter-backup", "version": 1, "training": training,
                                                                "library": library, "heart": heart] as [String: Any])
        let small = try NativeBackupFile(whole)
        precondition(small.parts == [whole] && small.training == 40 && small.library == 10 && small.heart == 5, "A small backup is sent as it is")

        let many = (0..<1_200).map { ["kind": "food", "id": "m\($0)", "name": String(repeating: "燕麦", count: 60)] as [String: Any] }
        let large = try NativeBackupFile(try JSONSerialization.data(withJSONObject: ["format": "spotter-backup", "version": 1, "training": [[String: Any]](), "library": many, "heart": [[String: Any]]()] as [String: Any]))
        precondition(large.parts.count > 3 && large.parts.allSatisfy { $0.count < 101_000 }, "A large backup is sent in parts of about 100 KB")

        let split = try NativeBackupFile(whole, partLimit: 1_000)
        var seen: [String: [String]] = [:]
        for part in split.parts {
            let file = try JSONSerialization.jsonObject(with: part) as! [String: Any]
            precondition(file["format"] as? String == "spotter-backup" && file["version"] as? Int == 1 && part.count < 1_200, "Each part is a backup of its own")
            for name in ["training", "library", "heart"] {
                seen[name, default: []] += (file[name] as! [[String: Any]]).map { $0["id"] as! String }
            }
            let logs = Set((file["training"] as! [[String: Any]]).map { $0["id"] as! String })
            precondition((file["heart"] as! [[String: Any]]).allSatisfy { $0["id"] as! String == "other" || logs.contains($0["id"] as! String) },
                         "Heart rate travels with its workout")
        }
        precondition(split.parts.count > 3 && seen["training"] == training.map { $0["id"] as! String } &&
                     seen["library"] == library.map { $0["id"] as! String } && Set(seen["heart"]!) == ["t1", "t2", "t38", "t39", "other"] &&
                     seen["heart"]!.count == 5, "Splitting keeps every record once")
        precondition((try? NativeBackupFile(Data(#"{"format":"other"}"#.utf8))) == nil, "Another file is refused")
    }
}
