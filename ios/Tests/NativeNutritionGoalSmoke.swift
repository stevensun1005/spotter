import Foundation

// Runs the cases the web tests use (cloudflare/tests/nutrition-goal-estimate.test.mjs) against the iPhone port,
// so both sides return the same numbers for the same inputs.
@main
struct NativeNutritionGoalSmoke {
    static func main() throws {
        func expect(_ value: @autoclosure () -> Bool, _ description: String) { precondition(value(), description) }
        func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }
        func text(_ value: Any?) -> String { value as? String ?? "" }

        let plan = Data("""
          {"days":["高碳","低碳","中碳","中碳","高碳","低碳","中碳"],"grams":{"低碳":180,"中碳":230,"高碳":300}}
          """.utf8)
        let fixedCycle = try JSONDecoder().decode(NativeNutritionCarbCycle.self, from: plan)
        let monday = "2026-11-23"
        let tuesday = "2026-11-24"
        expect(fixedCycle.tier(on: monday, training: nil, goal: nil, activity: nil) == .high, "Legacy weekday selection")
        expect(fixedCycle.effectiveGrams(tier: .high, targetCarbs: 285, targetCalories: 2000) == 300, "Legacy cycle preserves saved grams")
        let linkedCycle = NativeNutritionCarbCycle(days: fixedCycle.days, grams: fixedCycle.grams, basis: .target)
        expect(linkedCycle.effectiveGrams(tier: .high, targetCarbs: 285, targetCalories: 2000) == 342, "Linked cycle uses 120% of the current target")
        expect(linkedCycle.effectiveGrams(tier: .low, targetCarbs: 300, targetCalories: 2000) == 240, "Linked cycle follows a revised target")
        expect(linkedCycle.effectiveGrams(tier: .high, targetCarbs: 1_499, targetCalories: 2000) == 1_500, "Linked cycle respects persisted gram range")
        expect(linkedCycle.tier(on: "invalid-date", training: nil, goal: nil, activity: nil) == nil, "Invalid dates have no tier")

        let automatic = NativeNutritionCarbCycle(days: Array(repeating: "中碳", count: 7), grams: fixedCycle.grams,
                                                 basis: .target, auto: .init(overrides: [tuesday: "低碳"]))
        let carbTraining = NativeCarbTrainingWeek(start: monday, minutes: [55, 0, 10, 45, 0, 75, 0])
        expect(carbTraining.tiers(goal: .maintain, activity: .light) == [.high, .low, .medium, .medium, .low, .high, .medium], "Automatic week pairs the heaviest and lightest days")
        expect(carbTraining.tiers(goal: .gain, activity: .moderate) == [.high, .low, .medium, .high, .low, .high, .low], "Goal and usual activity both affect the number of paired days")
        expect(carbTraining.tiers(goal: .lose, activity: .light) == [.medium, .low, .medium, .medium, .medium, .high, .medium], "Weight-loss mode uses the higher training threshold")
        expect(automatic.tier(on: tuesday, training: nil, goal: nil, activity: nil) == .low, "An exact-date override survives missing calendar input")
        expect(automatic.tier(on: "2026-12-01", training: carbTraining, goal: nil, activity: nil) == .medium, "Overrides and calendar inputs never carry into another week")
        let settledWeek = try JSONDecoder().decode(NativeCarbTrainingWeek.self, from: Data("""
          {"start":"2026-11-23","minutes":[0,0,60,0,60,120,60],"fixed":["高碳","高碳",null,null,null,null,null]}
          """.utf8))
        expect(settledWeek.tiers(goal: .maintain, activity: .light) == [.low, .low, .high, .low, .high, .high, .medium], "The ranking itself ignores settled days")
        expect(automatic.tier(on: monday, training: settledWeek, goal: nil, activity: nil) == .high, "A day that has ended keeps its settled tier after the week is re-ranked")
        expect(automatic.tier(on: tuesday, training: settledWeek, goal: nil, activity: nil) == .low, "A manual change for a settled date still wins")
        expect(automatic.tier(on: "2026-11-25", training: settledWeek, goal: nil, activity: nil) == .high, "Open days follow the current ranking")
        expect(NativeCarbTrainingWeek(start: monday, minutes: [0, 0, 60, 0, 60, 120, 60], fixed: ["高碳"]).settledTier(at: 0) == nil, "A malformed settled list is ignored")
        let autoGrams = automatic.effectiveGrams(tier: .low, targetCarbs: 250.5, targetCalories: 1_600)
        expect(autoGrams == 230.5, "The calorie cap bounds how far an automatic low day may fall")
        expect(automatic.effectiveGrams(tier: .medium, targetCarbs: 250.5, targetCalories: 1_600) == 250.5, "Middle preserves fractional targets")
        expect(automatic.effectiveGrams(tier: .high, targetCarbs: 1_501, targetCalories: 2_000) == 1_501, "Automatic mode leaves an out-of-range baseline intact")

        let data = try Data(contentsOf: URL(fileURLWithPath: "cloudflare/tests/nutrition-goal-cases.json"))
        guard let cases = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            preconditionFailure("The cases file is a JSON object")
        }
        func list(_ key: String) -> [[String: Any]] { cases[key] as? [[String: Any]] ?? [] }

        func goalInput(_ raw: [String: Any]) -> NativeNutritionGoalInput? {
            guard let age = number(raw["age"]), let heightCm = number(raw["heightCm"]), let weightKg = number(raw["weightKg"]),
                  let activity = NativeNutritionActivity(rawValue: text(raw["activity"])),
                  let goal = NativeNutritionGoal(rawValue: text(raw["goal"])) else { return nil }
            return NativeNutritionGoalInput(
                age: Int(age), male: text(raw["sex"]) == "male", heightCm: heightCm, weightKg: weightKg, activity: activity,
                trainingDays: Int(number(raw["trainingDays"]) ?? 0), goal: goal,
                pace: NativeNutritionPace(rawValue: text(raw["pace"])) ?? .standard,
                bodyFatPercent: number(raw["bodyFatPercent"]), measuredMaintenance: number(raw["measuredMaintenance"]))
        }

        let estimates = list("estimates")
        expect(estimates.count >= 20, "Estimate cases are present")
        for item in estimates {
            let name = text(item["name"])
            let actual = goalInput(item["input"] as? [String: Any] ?? [:])?.estimate()
            guard let expected = item["expected"] as? [String: Any] else {
                expect(actual == nil, "\(name): no estimate is expected")
                continue
            }
            guard let actual else { preconditionFailure("\(name): an estimate is expected") }
            let values = expected["values"] as? [String: Any] ?? [:]
            let method = actual.usesLeanMass ? "leanMass" : "mifflin"
            let source = actual.usesRecords ? "records" : "activity"
            let notes = actual.notes.map(\.rawValue)
            expect(actual.restingCalories == number(expected["restingCalories"]), "\(name): resting energy")
            expect(method == text(expected["restingMethod"]), "\(name): resting method")
            expect(actual.maintenanceCalories == number(expected["maintenanceCalories"]), "\(name): maintenance")
            expect(source == text(expected["maintenanceSource"]), "\(name): maintenance source")
            expect(actual.adjustmentCalories == number(expected["adjustmentCalories"]), "\(name): adjustment")
            expect(actual.weeklyChangeKg == number(expected["weeklyChangeKg"]), "\(name): weekly change")
            expect(actual.calories == number(values["calories"]), "\(name): calories")
            expect(actual.protein == number(values["protein"]), "\(name): protein")
            expect(actual.carbs == number(values["carbs"]), "\(name): carbohydrate")
            expect(actual.fat == number(values["fat"]), "\(name): fat")
            expect(notes == (expected["notes"] as? [String] ?? []), "\(name): notes")
        }

        let calibrations = list("calibrations")
        expect(calibrations.count >= 10, "Calibration cases are present")
        for item in calibrations {
            let name = text(item["name"])
            var intake: [(day: String, calories: Double)] = []
            for entry in (item["intake"] as? [[String: Any]] ?? []) {
                intake.append((day: text(entry["date"]), calories: number(entry["calories"]) ?? 0))
            }
            var weights: [(day: String, kg: Double)] = []
            for entry in (item["weights"] as? [[String: Any]] ?? []) {
                weights.append((day: text(entry["date"]), kg: number(entry["kg"]) ?? 0))
            }
            let actual = NativeEnergyCalibration.measure(
                through: text(item["through"]), intake: intake, weights: weights,
                formulaCalories: number(item["formulaCalories"]) ?? 0, restingCalories: number(item["restingCalories"]) ?? 0)
            let expected = item["expected"] as? [String: Any] ?? [:]
            let ready = expected["ready"] as? Bool ?? false
            expect(Double(actual.loggedDays) == number(expected["loggedDays"]), "\(name): logged days")
            expect(Double(actual.weighIns) == number(expected["weighIns"]), "\(name): weigh-ins")
            expect(Double(actual.spanDays) == number(expected["spanDays"]), "\(name): span")
            expect(Double(actual.skippedDays) == number(expected["skippedDays"]), "\(name): days left out at the start of a food log")
            expect(Double(actual.lowDays) == number(expected["lowDays"]), "\(name): days logged far under the usual amount")
            expect((actual.result != nil) == ready, "\(name): readiness")
            expect((actual.missing?.rawValue ?? "") == text(expected["reason"]), "\(name): reason for no result")
            guard let result = actual.result else { continue }
            expect(result.averageIntake == number(expected["averageIntake"]), "\(name): average intake")
            expect(result.weeklyChangeKg == number(expected["weeklyChangeKg"]), "\(name): weekly change")
            expect(result.measuredCalories == number(expected["measuredCalories"]), "\(name): measured maintenance")
            expect(result.measuredError == number(expected["measuredError"]), "\(name): error of the measured value")
            expect(result.limit.rawValue == text(expected["limit"]), "\(name): limit")
            expect(result.intakeShift == (expected["intakeShift"] as? Bool ?? false), "\(name): change of diet")
            // A flat trend is zero, not negative zero, so the text never shows a minus sign for it.
            expect(result.weeklyChangeKg != 0 || result.weeklyChangeKg.sign == .plus, "\(name): sign of a flat trend")
            expect(result.calories == number(expected["calories"]), "\(name): planning maintenance")
            expect(result.confidence.rawValue == text(expected["confidence"]), "\(name): confidence")
        }

        let training = list("trainingDays")
        expect(!training.isEmpty, "Training-day cases are present")
        for item in training {
            let actual = NativeNutritionGoalInput.weeklyTrainingDays(item["dates"] as? [String] ?? [], today: text(item["today"]))
            expect(Double(actual) == number(item["expected"]), "\(text(item["name"])): weekly training days")
        }

        let ages = list("ages")
        expect(!ages.isEmpty, "Age cases are present")
        for item in ages {
            let actual = NativeNutritionGoalInput.age(Int(number(item["age"]) ?? 0), recordedOn: text(item["ageAsOf"]), on: text(item["day"]))
            expect(Double(actual) == number(item["expected"]), "\(text(item["name"])): age")
        }

        expect(NativeEnergyCalibration.dayNumber("1970-01-01") == 0 && NativeEnergyCalibration.dayNumber("2026-11-27") == 20784,
               "Day numbers count from 1970-01-01")
        expect(NativeEnergyCalibration.dayNumber("2026-13-01") == nil && NativeEnergyCalibration.dayNumber("20261127") == nil
               && NativeEnergyCalibration.dayNumber("+026-11-27") == nil && NativeEnergyCalibration.dayNumber("2026-11-+7") == nil,
               "Text that is not a calendar day has no day number")
        let dates = list("dates")
        expect(!dates.isEmpty, "Date cases are present")
        for item in dates {
            let actual = NativeEnergyCalibration.dayNumber(text(item["date"])).map { Double($0) }
            expect(actual == number(item["expected"]), "\(text(item["date"])): day number")
        }

        let bodyFat = list("bodyFat")
        expect(!bodyFat.isEmpty, "Body-fat selection cases are present")
        for item in bodyFat {
            let readings = (item["readings"] as? [[String: Any]] ?? []).compactMap { row -> NativeNutritionGoalReading? in
                guard let value = number(row["percent"]) else { return nil }
                let day = text(row["date"])
                return NativeNutritionGoalReading(day: day, updated: row["updated"] as? String ?? day + "T08:00:00Z", value: value)
            }
            let latest = NativeNutritionGoalRules.latestBodyFat(readings, through: text(item["through"]))
            let expected = item["expected"] as? [String: Any]
            expect(latest?.day == expected?["date"] as? String, "\(text(item["name"])): body-fat day")
            expect(latest?.value == number(expected?["percent"]), "\(text(item["name"])): body-fat percentage")
        }
        let today = "2026-11-29"
        var dailySteps = Dictionary(uniqueKeysWithValues: (1...14).map { day in
            (String(format: "2026-11-%02d", day), 7500.0)
        })
        dailySteps["2026-10-31"] = 100_000
        dailySteps[today] = 0
        dailySteps["2026-12-01"] = 0
        dailySteps["2026-11-15"] = .nan
        let workouts = ["2026-10-31", "2026-11-04", "2026-11-04", "2026-11-06", "2026-11-08", "2026-11-09", today]
        let evidence = NativeNutritionActivityEvidence.health(
            NativeNutritionHealthActivity(stepsByDay: dailySteps, workoutDays: workouts), today: today
        )
        expect(evidence?.observedDays == 14 && evidence?.averageSteps == 7500 && evidence?.activity == .moderate
               && evidence?.trainingDays == 1, "Health evidence counts only complete days and unique in-window workouts")
        dailySteps.removeValue(forKey: "2026-11-01")
        expect(NativeNutritionActivityEvidence.health(
            NativeNutritionHealthActivity(stepsByDay: dailySteps, workoutDays: []), today: today
        ) == nil, "Missing days do not lower the average or pass the coverage requirement")

        let calendar = NativeNutritionCalendarActivity.upcoming([
            (id: "old", day: "2026-11-28", minutes: 90),
            (id: "a", day: today, minutes: 45),
            (id: "a", day: today, minutes: 45),
            (id: "b", day: today, minutes: 0),
            (id: "last", day: "2026-12-05", minutes: 30),
            (id: "next", day: "2026-12-06", minutes: 50)
        ], today: today)
        expect(calendar?.trainingDays == 2 && calendar?.sessionCount == 3 && calendar?.trainingMinutes == 135,
               "Calendar counts all distinct sessions in seven days and defaults only missing durations")
        expect(NativeNutritionCalendarActivity.upcoming([], today: today)?.trainingMinutes == 0,
               "A loaded but empty week is a valid rest week")
        var input = NativeNutritionGoalInput(age: 30, male: true, heightCm: 175, weightKg: 75, activity: .sedentary,
                                             trainingDays: 2, goal: .maintain)
        let manual = input.estimate()
        input.plannedTrainingMinutes = 120
        expect(input.estimate() == manual, "The originally assumed duration preserves the existing result")
        input.plannedTrainingMinutes = 300
        expect((input.estimate()?.calories ?? 0) > (manual?.calories ?? 0),
               "A longer calendar schedule can raise estimated calories without also counting training days")
        input.bodyFatPercent = 10
        input.restingTrainingDays = 2
        let restingBeforeReschedule = input.estimate()?.restingCalories
        input.trainingDays = 5
        expect(input.estimate()?.restingCalories == restingBeforeReschedule,
               "Future plans do not change resting energy given the same recent training")
        input.bodyFatPercent = nil
        input.trainingDays = 2
        input.averageNonWorkoutSteps = 4999
        let justBelow = input.estimate()?.calories
        input.averageNonWorkoutSteps = 5001
        expect(input.estimate()?.calories == justBelow, "Measured activity is continuous through manual band boundaries")
        input.averageNonWorkoutSteps = 12_000
        expect((input.estimate()?.calories ?? 0) > (justBelow ?? 0), "More measured everyday activity can raise the estimated intake")
        input.plannedTrainingMinutes = .infinity
        expect(input.estimate() == nil, "Invalid schedule duration does not produce an estimate")
        print("PASS native nutrition goal: \(estimates.count) estimates, \(calibrations.count) calibrations, training days, ages and body-fat selection match the web cases. Health and calendar cases passed.")
    }
}
