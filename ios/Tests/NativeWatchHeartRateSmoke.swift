import Foundation

@main
struct NativeWatchHeartRateSmoke {
    static func main() {
        let now = Date(timeIntervalSince1970: 1_795_623_500)
        let started = now.addingTimeInterval(-20)

        func sample(_ bpm: Double = 138.2, offset: TimeInterval = -1, version: Int = 1,
                    after: Date? = nil, requestedAt: Date? = nil) -> NativeWatchHeartRatePacket? {
            let time = Int64(now.addingTimeInterval(offset).timeIntervalSince1970 * 1_000)
            let data = Data("{\"kind\":\"heartRate\",\"version\":\(version),\"bpm\":\(bpm),\"measuredAtMilliseconds\":\(time)}".utf8)
            return .init(data, requestedAt: requestedAt ?? started, after: after, now: now)
        }

        guard case .reading(let reading) = sample() else { fatalError("A current Watch measurement should be accepted") }
        precondition(reading.bpm == 138 && reading.isFresh(at: now))
        precondition(!reading.isFresh(at: now.addingTimeInterval(30)))
        precondition(sample(offset: -32, requestedAt: now.addingTimeInterval(-40)) == nil)
        precondition(sample(offset: -21) == nil)
        precondition(sample(offset: 6) == nil)
        precondition(sample(after: reading.measuredAt) == nil)
        precondition(sample(offset: -2, after: reading.measuredAt) == nil)
        precondition(sample(19) == nil && sample(261) == nil && sample(version: 2) == nil)
        precondition(NativeWatchHeartRatePacket(Data(count: 513), requestedAt: started, after: nil, now: now) == nil)

        let paused = Data(#"{"kind":"status","version":1,"status":"paused"}"#.utf8)
        guard case .status(.paused) = NativeWatchHeartRatePacket(paused, requestedAt: started, after: nil, now: now)
        else { fatalError("Watch pause state was lost") }

        let context = NativeWatchWorkoutContext(owner: "test-one", workoutID: "workout-one", isRunning: true)
        precondition(context.matches(.init(owner: "test-one", workoutID: "workout-one", isRunning: false)))
        precondition(!context.matches(.init(owner: "test-one", workoutID: "workout-two", isRunning: true)))
        precondition(!context.matches(.init(owner: "test-two", workoutID: "workout-one", isRunning: true)))

        testWorkoutMirror(at: now)
        testWorkoutSummary(at: now)
        try! testOfflineWorkout(at: now)
        print("Watch heart rate, workout mirror, and calorie summary smoke checks passed")
    }

    static func testWorkoutSummary(at now: Date) {
        let start = now.addingTimeInterval(-2_700)
        let token = UUID()
        let request = NativeWatchWorkoutFinishRequest(token: token, end: now)
        guard let encoded = request.encoded(), let decoded = NativeWatchWorkoutFinishRequest.decode(encoded, now: now) else {
            fatalError("Matching Watch finish request should round trip")
        }
        precondition(decoded.token == token && decoded.end == now)
        precondition(NativeWatchWorkoutFinishRequest.decode(encoded, now: now.addingTimeInterval(121)) == nil)

        let sample = NativeWorkoutHealthSummary(start: start, end: now, active: 305.5, basal: 54.5, average: 138.4)
        precondition(sample.isValid && sample.totalKilocalories == 360)
        let packet = NativeWatchWorkoutSummaryPacket(token: token, data: sample)
        guard let bytes = packet.encoded(), let restored = NativeWatchWorkoutSummaryPacket.decode(bytes) else {
            fatalError("HealthKit averages and energy must travel as one authenticated-session summary")
        }
        precondition(restored.token == token && restored.data == sample && restored.data.metricCount == 3)
        precondition(restored.data.fits(start: sample.startedAtMilliseconds, end: sample.endedAtMilliseconds))
        precondition(restored.data.fits(start: sample.startedAtMilliseconds - 600_000, end: sample.endedAtMilliseconds))
        precondition(!restored.data.fits(start: sample.startedAtMilliseconds + 31_000, end: sample.endedAtMilliseconds))
        precondition(!restored.data.fits(start: sample.startedAtMilliseconds + 2_800_000, end: sample.endedAtMilliseconds + 5_400_000))
        let partial = NativeWorkoutHealthSummary(start: start, end: now, active: 67, basal: nil, average: nil)
        precondition(partial.isValid && partial.metricCount == 1 && partial.totalKilocalories == nil)
        let invalid = NativeWorkoutHealthSummary(start: start, end: now, active: .nan, basal: 143, average: 500)
        precondition(!invalid.isValid && invalid.totalKilocalories == nil)
        let fakeTotal = NativeWorkoutHealthSummary(start: start, end: now, active: nil, basal: 40, average: 139)
        precondition(fakeTotal.isValid && fakeTotal.totalKilocalories == nil)
        precondition(NativeWatchWorkoutSummaryPacket.decode(Data(count: 1_025)) == nil)
    }

    static func testWorkoutMirror(at now: Date) {
        typealias Snapshot = NativeWatchWorkoutSnapshot
        typealias Command = NativeWatchWorkoutCommand
        let nowMilliseconds = Int64(now.timeIntervalSince1970 * 1_000)
        let position = Snapshot.Position(move: 0, row: 0)
        let reps = Snapshot.Exercise(index: 0, name: "锤式弯举", unit: "lb", isTimed: false,
                                     sets: [.init(index: 0, weight: 20, reps: 8, seconds: 0, done: false)])
        let snapshot = Snapshot(title: "力量训练", elapsedMilliseconds: 1_500, runningSinceMilliseconds: nowMilliseconds - 2_000,
                                restElapsedDeadlineMilliseconds: 5_001, restLabel: "组间休息", next: position, exercises: [reps])
        let token = UUID()
        let message = NativeWatchWorkoutStatePacket(token: token, revision: 3, snapshot: snapshot)
        let encoded = message.encoded()!
        let watchCopy = NativeWatchWorkoutStatePacket.decode(encoded)!
        precondition(watchCopy.token == token && watchCopy.revision == 3 && watchCopy.snapshot == snapshot)
        precondition(snapshot.elapsed(at: now) == 3_500 && snapshot.restRemainingSeconds(at: now) == 2)

        let complete = Command(token: token, revision: 3, action: .completeSet, position: position, weight: 22.5, reps: 8)
        let phoneCopy = Command.decode(complete.encoded()!)!
        precondition(phoneCopy.id == complete.id && phoneCopy.weight == 22.5 && watchCopy.allows(phoneCopy))
        precondition(!watchCopy.allows(Command(token: UUID(), revision: 3, action: .completeSet, position: position)))
        precondition(!watchCopy.allows(Command(token: token, revision: 2, action: .completeSet, position: position)))
        precondition(!watchCopy.allows(Command(token: token, revision: 3, action: .completeSet, position: .init(move: 0, row: 1))))
        precondition(!watchCopy.allows(Command(token: token, revision: 3, action: .completeSet, position: position, seconds: 15)))
        precondition(Command(token: token, revision: 3, action: .completeSet, position: position, weight: -1).encoded() == nil)
        precondition(Command(token: token, revision: 3, action: .adjustRest, adjustment: 300).encoded() == nil)
        precondition(Command(token: token, revision: 3, action: .setRunning).encoded() == nil)
        precondition(watchCopy.allows(Command(token: token, revision: 3, action: .adjustRest, adjustment: -15)))
        let edit = Command.decode(Command(token: token, revision: 3, action: .editSet, position: position, weight: 22.5).encoded()!)!
        precondition(watchCopy.allows(edit) && edit.action == .editSet)
        precondition(!watchCopy.allows(Command(token: token, revision: 3, action: .editSet, position: .init(move: 0, row: 1), weight: 22.5)))

        let done = Snapshot.Exercise(index: 0, name: "锤式弯举", unit: "lb", isTimed: false,
                                     sets: [.init(index: 0, weight: 22.5, reps: 8, seconds: 0, done: true)])
        let saved = Snapshot(title: "力量训练", elapsedMilliseconds: 3_500, runningSinceMilliseconds: nil,
                             restElapsedDeadlineMilliseconds: nil, restLabel: nil, next: nil, exercises: [done])
        let acknowledgement = NativeWatchWorkoutAcknowledgement(id: complete.id, applied: true)
        let newMessage = NativeWatchWorkoutStatePacket(token: token, revision: 4, snapshot: saved, acknowledgement: acknowledgement)
        precondition(!newMessage.allows(complete))
        precondition(NativeWatchWorkoutStatePacket.decode(newMessage.encoded()!)?.acknowledgement == acknowledgement)
        precondition(saved.elapsed(at: now.addingTimeInterval(60)) == 3_500)
        precondition(!newMessage.allows(Command(token: token, revision: 4, action: .skipRest)))

        let timed = Snapshot.Exercise(index: 0, name: "平板支撑", unit: "kg", isTimed: true,
                                      sets: [.init(index: 0, weight: 0, reps: 0, seconds: 0, done: false)])
        let timedSnapshot = Snapshot(title: "核心训练", elapsedMilliseconds: 0, runningSinceMilliseconds: nowMilliseconds,
                                      restElapsedDeadlineMilliseconds: nil, restLabel: nil, next: position, exercises: [timed])
        precondition(timedSnapshot.allows(Command(token: token, revision: 0, action: .completeSet, position: position, seconds: 30)))
        precondition(!timedSnapshot.allows(Command(token: token, revision: 0, action: .completeSet, position: position, reps: 1)))

        let fullWorkout = (0..<30).map { move in
            Snapshot.Exercise(index: move, name: String(repeating: "深", count: 100), unit: "lb", isTimed: false,
                              sets: (0..<30).map { .init(index: $0, weight: 1_999.123, reps: 989, seconds: 16_999,
                                                         done: false, right: .init(weight: 1_900.456, reps: 977)) })
        }
        let full = Snapshot(title: "完整计划", elapsedMilliseconds: 0, runningSinceMilliseconds: nowMilliseconds,
                             restElapsedDeadlineMilliseconds: nil, restLabel: nil, next: position, exercises: fullWorkout)
        let fullPacket = NativeWatchWorkoutStatePacket(token: token, revision: 0, snapshot: full).encoded()
        precondition(fullPacket.flatMap(NativeWatchWorkoutStatePacket.decode)?.snapshot.exercises.last?.sets.count == 30)
    }

    static func testOfflineWorkout(at date: Date) throws {
        let now = NativeWorkoutHealthSummary.milliseconds(date)
        let binding = String(repeating: "a", count: 64)
        func exercise(_ name: String, slot: String, seconds: Int = 0) -> NativeJSON {
            var move = NativePreferenceKey.newMove(name: name, sets: 2, reps: seconds > 0 ? 0 : 8)
            move["sourceSlot"] = .string(slot)
            move["seconds"] = .number(Double(seconds))
            return move
        }
        let day = NativeWorkoutSession.day(date)
        let plan: NativeJSON = .object([
            "title": .string("配对组"), "date": .string(day), "category": .string("力量训练"),
            "defaultRestSeconds": .number(10),
            "exercises": .array([exercise("单臂弯举", slot: "A1"), exercise("平板支撑", slot: "A2", seconds: 30)]),
        ])
        let option = NativeWatchLaunchOption(id: "plan-day", title: "配对组", day: day, isResume: false, plan: plan)
        let catalog = NativeWatchTrainingCatalog(binding: binding, options: [option])
        precondition(catalog.encoded().flatMap(NativeWatchTrainingCatalog.decode) == catalog)
        var draft = NativeWatchOfflineWorkout(option: option, binding: binding, now: now)!
        let a1 = NativeWatchWorkoutSnapshot.Position(move: 0, row: 0)
        let a2 = NativeWatchWorkoutSnapshot.Position(move: 1, row: 0)
        let secondA1 = NativeWatchWorkoutSnapshot.Position(move: 0, row: 1)
        // 改数值不算完成这一组，也不改没动过的项目。旧版本存下的安排没有 phoneOnly，照常读取。
        var adjusted = draft
        precondition(adjusted.apply(.init(token: draft.id, revision: 0, action: .editSet, position: a1, weight: 17.5), now: now + 1_000))
        precondition(adjusted.state.snapshot.next == a1 && adjusted.state.snapshot.exercises[0].sets[0].weight == 17.5)
        precondition(adjusted.state.snapshot.exercises[0].sets[0].reps == 8 && !adjusted.state.snapshot.exercises[0].sets[0].done)
        precondition(adjusted.state.snapshot.exercises[0].sets[0].right == nil && adjusted.state.revision == 1)
        precondition(option.phoneOnly == nil)
        let first = NativeWatchWorkoutCommand(token: draft.id, revision: 0, action: .completeSet,
                                              position: a1, weight: 15, reps: 8, rightWeight: 12, rightReps: 7)
        precondition(draft.state.snapshot.exercises[0].block == "A1" && draft.state.snapshot.runningSinceMilliseconds == now)
        precondition(!draft.state.snapshot.canFinish && draft.state.allows(first))
        precondition(draft.apply(first, now: now + 5_000))
        precondition(!draft.apply(first, now: now + 5_000))
        precondition(draft.state.snapshot.next == a2)
        precondition(draft.state.snapshot.exercises[0].sets[0].right == .init(weight: 12, reps: 7))
        let timer = NativeWatchWorkoutCommand(token: draft.id, revision: 1, action: .startSetTimer, position: a2, seconds: 25)
        precondition(draft.apply(timer, now: now + 20_000))
        let recovery = try JSONDecoder().decode(NativeWatchOfflineWorkout.self, from: JSONEncoder().encode(draft))
        precondition(recovery.id == draft.id && recovery.state.snapshot.activeSetTimer?.position == a2)
        draft = recovery
        // 计时组开着就忘了结束：从倒数走完算起，不把整夜算进时长。
        let forgottenTimer = try draft.finalizing(now: now + 10 * 3_600_000)
        precondition(forgottenTimer.finished["ended"].number == Double(now + 45_000) && forgottenTimer.finished["minutes"].number == 1)
        let pause = NativeWatchWorkoutCommand(token: draft.id, revision: 2, action: .setRunning, running: false)
        precondition(draft.apply(pause, now: now + 24_000))
        precondition(draft.state.snapshot.setRemainingSeconds(at: date.addingTimeInterval(75)) == 21)
        let resume = NativeWatchWorkoutCommand(token: draft.id, revision: 3, action: .setRunning, running: true)
        precondition(draft.apply(resume, now: now + 75_000))
        let complete = NativeWatchWorkoutCommand(token: draft.id, revision: 4, action: .completeSet, position: a2)
        precondition(draft.apply(complete, now: now + 83_000))
        precondition(draft.state.snapshot.exercises[1].sets[0].seconds == 12)
        precondition(draft.state.snapshot.next == secondA1)
        let final = try draft.finalizing(now: now + 90_000)
        precondition(final.id == recovery.id && final.binding == binding)
        precondition(final.finished["planId"].string == option.id && final.finished["clock"]["runningSince"] == .null)
        precondition(final.encoded().flatMap(NativeWatchOfflineCheckin.decode) == final)
        // 第二天才在表上结束：按最后一次操作的时间保存。接着练时中间的几个小时不算。
        let forgotten = try draft.finalizing(now: now + 10 * 3_600_000)
        precondition(forgotten.finished["ended"].number == Double(now + 83_000) && forgotten.finished["minutes"].number == 1)
        // 先按暂停再结束也一样：暂停只是停表。
        var paused = draft
        precondition(paused.apply(.init(token: draft.id, revision: 5, action: .setRunning, running: false), now: now + 10 * 3_600_000))
        let pausedFirst = try paused.finalizing(now: now + 10 * 3_600_000 + 60_000)
        precondition(pausedFirst.finished["ended"].number == Double(now + 83_000) && pausedFirst.finished["minutes"].number == 1)
        let another = NativeWatchWorkoutCommand(token: draft.id, revision: 5, action: .completeSet, position: secondA1, weight: 15, reps: 8)
        precondition(draft.apply(another, now: now + 10 * 3_600_000))
        precondition(draft.workout.elapsedMilliseconds(at: now + 10 * 3_600_000) == 32_000)
    }

}
