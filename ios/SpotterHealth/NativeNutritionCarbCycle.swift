import SwiftUI

@MainActor
struct NativeNutritionCarbCycleSettings: View {
    private typealias CarbDay = NativeNutritionCarbCycle.Day

    private enum Mode: String, CaseIterable {
        case target = "跟随营养目标"
        case fixed = "固定克数"
    }

    private enum Schedule: String, CaseIterable {
        case automatic = "自动安排"
        case manual = "手动安排"
    }

    private struct TierSelection: Identifiable {
        let index: Int
        let day: String
        let weekday: String
        let tier: CarbDay
        let canRestore: Bool
        var id: String { day }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.spotterAccent) private var accent
    @Environment(\.dynamicTypeSize) private var textSize
    let api: NativeAPI
    let owner: String
    let date: Date
    let payload: NutritionPayload
    let goals: () -> AnyView
    @State private var mode: Mode
    @State private var schedule: Schedule
    @State private var days: [CarbDay]
    @State private var overrides: [String: String]
    @State private var fixedGrams: [String: String]
    @State private var tierSelection: TierSelection?
    @State private var confirmsStop = false
    @State private var showsGoals = false
    @State private var busy = false
    @State private var error: String?

    private static let weekdayTitles = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
    private let week: [Date]

    init(api: NativeAPI, owner: String, date: Date, payload: NutritionPayload, goals: @escaping () -> AnyView) {
        self.api = api
        self.owner = owner
        self.date = date
        self.payload = payload
        self.goals = goals
        week = SpotterWeekDateStrip.dates(containing: date)
        let saved = payload.rows.first { $0.kind == "nutrition-plan" }?.carbCycle
        let base = payload.plannedTargets(on: spotterDay(date), carbCycle: nil)
        let followsTarget = saved == nil || saved?.basis == .target
        let grams = followsTarget ? NativeNutritionCarbCycle.grams(from: base.carbs) : saved?.grams ?? [:]
        let schedule = saved?.days.compactMap(CarbDay.init(rawValue:)) ?? []
        _mode = State(initialValue: followsTarget ? .target : .fixed)
        _schedule = State(initialValue: saved == nil || saved?.auto != nil ? .automatic : .manual)
        _overrides = State(initialValue: saved?.auto?.overrides ?? [:])
        _fixedGrams = State(initialValue: grams.mapValues(nutritionInput))
        _days = State(initialValue: schedule.count == 7 ? schedule : Array(repeating: .medium, count: 7))
    }

    private var savedPlan: NutritionPayload.Row? { payload.rows.first { $0.kind == "nutrition-plan" } }
    private var base: NutritionPayload.Values { payload.plannedTargets(on: spotterDay(date), carbCycle: nil) }
    private var trainingMinutes: [Int]? {
        guard let training = payload.carbTraining, let monday = week.first,
              training.start == spotterDay(monday), training.minutes.count == Self.weekdayTitles.count,
              training.minutes.allSatisfy({ (0...360).contains($0) }) else { return nil }
        return training.minutes
    }

    private var draft: NativeNutritionCarbCycle? {
        let grams: [String: Double]
        if mode == .target {
            grams = NativeNutritionCarbCycle.grams(from: base.carbs)
        } else {
            let amounts = CarbDay.allCases.compactMap { fixedGrams[$0.rawValue].flatMap(nutritionValue) }
            let limit = NativeNutritionCarbCycle.maximumGrams
            guard amounts.count == 3, amounts.allSatisfy({ (0...limit).contains($0) }),
                  amounts[0] <= amounts[1], amounts[1] <= amounts[2] else { return nil }
            grams = Dictionary(uniqueKeysWithValues: zip(CarbDay.allCases.map(\.rawValue), amounts))
        }
        let kinds = days.map(\.rawValue)
        let basis: NativeNutritionCarbCycle.Basis? = mode == .target ? .target : nil
        guard schedule == .automatic else { return .init(days: kinds, grams: grams, basis: basis) }

        let unmodified = NativeNutritionCarbCycle(days: kinds, grams: grams, basis: basis, auto: .init(overrides: [:]))
        let fallbackDays = week.enumerated().map { index, date in
            payload.carbTier(on: spotterDay(date), cycle: unmodified)?.rawValue ?? kinds[index]
        }
        return .init(days: fallbackDays.count == kinds.count ? fallbackDays : kinds, grams: grams, basis: basis,
                     auto: .init(overrides: overrides))
    }

    var body: some View {
        let draft = self.draft
        NativeNutritionSheet(title: "碳循环设置", busy: busy) {
            Section {
                baseTarget
                SpotterSegments("碳水计算方式", options: Mode.allCases, value: $mode, usesUIKitControl: true) { $0.rawValue }
            } header: {
                Text("目标基准")
            } footer: {
                Text(mode == .target ? "营养目标或减脂阶段变化时，各档碳水会自动重新计算。" : "调整营养目标后，各档碳水仍按这里填写的克数计算。")
            }
            Section {
                ForEach(CarbDay.allCases, id: \.self) { tierRow($0, draft: draft) }
            } header: {
                Text("碳水档位")
            } footer: {
                if mode == .fixed && draft == nil {
                    Text("请输入 0–1500 克，低碳 ≤ 中碳 ≤ 高碳。")
                } else {
                    Text("碳水每增减 1 克，热量相应增减 4 千卡。蛋白质和脂肪沿用当日目标。")
                }
            }
            Section {
                SpotterSegments("排档方式", options: Schedule.allCases, value: $schedule, usesUIKitControl: true) { $0.rawValue }
                if schedule == .automatic, trainingMinutes == nil {
                    Label("暂时无法读取训练日历。同步后即可保存自动安排。", systemImage: "calendar.badge.exclamationmark")
                        .font(.footnote).foregroundStyle(SpotterPalette.muted)
                }
                ForEach(week.indices, id: \.self) { index in
                    scheduleRow(index: index, date: week[index], draft: draft)
                }
                if let draft, base.calories > 0 {
                    weeklyEnergy(draft)
                }
            } header: {
                Text("每周安排与预览")
            } footer: {
                Text(schedule == .automatic
                     ? "按已保存的营养目标、活动量、训练日历和已打卡的训练排档。已过去的日期保持当天的档位。可单独调整指定日期。预览不含单独计入的运动消耗。"
                     : "按周重复。预览为所选日期所在的一周，不含单独计入的运动消耗。")
            }
            Section {
                if let error { Text(error).font(.footnote).foregroundStyle(SpotterPalette.danger) }
                Button(busy ? "保存中…" : "保存碳循环") {
                    if let draft { Task { await save(draft) } }
                }
                    .buttonStyle(.spotterPrimaryControl)
                    .disabled(busy || draft == nil || (schedule == .automatic && trainingMinutes == nil))
                    .accessibilityIdentifier("nutrition-cycle-save")
                if savedPlan?.carbCycle != nil {
                    Button("停用碳循环", role: .destructive) { confirmsStop = true }
                        .disabled(busy)
                }
            }
        }
        .disabled(busy)
        .confirmationDialog("停用碳循环？", isPresented: $confirmsStop, titleVisibility: .visible) {
            Button("停用", role: .destructive) { Task { await save(nil) } }
        } message: {
            Text("已填的克数、每周安排和单日调整会删除。")
        }
        .sheet(item: $tierSelection) { selection in
            tierPicker(selection)
        }
        // 叠在上面打开，关掉后回到这里，已经填的克数和排档还在。
        .sheet(isPresented: $showsGoals) { goals() }
    }

    private var baseTarget: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "target")
                .font(.body.weight(.semibold))
                .foregroundStyle(accent.tint)
                .frame(width: 36, height: 36)
                .background(accent.selection, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("当日营养目标").font(.subheadline.weight(.semibold))
                Text(base.calories > 0
                     ? "\(nutritionNumber(base.calories)) 千卡 · 碳水 \(nutritionNumber(base.carbs)) g"
                     : "设置热量目标后，碳循环会应用到饮食记录。")
                    .font(.footnote).foregroundStyle(SpotterPalette.muted).monospacedDigit()
            }
            Spacer(minLength: 0)
            Button { showsGoals = true } label: {
                Text("编辑").font(.footnote.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
                .buttonStyle(.borderless)
                .accessibilityLabel("编辑营养目标")
        }
    }

    private func tierRow(_ tier: CarbDay, draft: NativeNutritionCarbCycle?) -> some View {
        let name = tier.rawValue
        return LabeledContent {
            if mode == .target {
                let target = base
                if target.calories > 0,
                   let grams = draft?.effectiveGrams(tier: tier, targetCarbs: target.carbs, targetCalories: target.calories) {
                    Text("\(nutritionNumber(grams)) g")
                        .font(.subheadline.weight(.semibold))
                } else {
                    Text("—")
                }
            } else {
                HStack(spacing: 6) {
                    TextField("0", text: Binding(get: { fixedGrams[name, default: ""] }, set: { fixedGrams[name] = $0 }))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .accessibilityLabel("\(name)碳水，单位克")
                        .accessibilityIdentifier("nutrition-cycle-grams-\(name)")
                    Text("g").foregroundStyle(SpotterPalette.muted).accessibilityHidden(true)
                }
            }
        } label: {
            HStack(spacing: 8) {
                Circle().fill(tint(tier)).frame(width: 7, height: 7).accessibilityHidden(true)
                Text(name).font(.subheadline.weight(.semibold))
                if mode == .target && schedule == .manual {
                    Text(tier.share, format: .percent).font(.caption).foregroundStyle(SpotterPalette.muted)
                }
            }
        }
        .monospacedDigit()
    }

    private func scheduleRow(index: Int, date: Date, draft: NativeNutritionCarbCycle?) -> some View {
        let weekday = Self.weekdayTitles[index]
        let day = spotterDay(date)
        let selected = draft.flatMap { payload.carbTier(on: day, cycle: $0) }
            ?? (schedule == .automatic ? overrides[day].flatMap(CarbDay.init(rawValue:)) : nil) ?? days[index]
        let target = draft.map { payload.plannedTargets(on: day, carbCycle: $0) }
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                Text(weekday + " · " + date.formatted(.dateTime.month().day()))
                    .font(.subheadline.weight(.semibold))
                if let target, target.calories > 0 {
                    Text("碳水 \(nutritionNumber(target.carbs)) g · \(nutritionNumber(target.calories)) 千卡")
                        .font(.caption).foregroundStyle(SpotterPalette.muted).monospacedDigit()
                        .accessibilityIdentifier("nutrition-cycle-target-\(index)")
                } else if mode == .fixed, let grams = draft?.grams[selected.rawValue] {
                    Text("碳水 \(nutritionNumber(grams)) g").font(.caption).foregroundStyle(SpotterPalette.muted).monospacedDigit()
                }
                if schedule == .automatic, let minutes = trainingMinutes?[index] {
                    let planned = minutes > 0 ? "训练 \(minutes) 分钟" : "无训练"
                    Text(overrides[day] == nil ? planned : planned + " · 已手动调整")
                        .font(.caption).foregroundStyle(SpotterPalette.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            tierButton(index: index, day: day, weekday: weekday, selected: selected)
        }
    }

    private func tierButton(index: Int, day: String, weekday: String, selected: CarbDay) -> some View {
        let color = tint(selected)
        return Button {
            tierSelection = .init(index: index, day: day, weekday: weekday, tier: selected,
                                  canRestore: schedule == .automatic && overrides[day] != nil)
        } label: {
            HStack(spacing: 5) {
                Text(selected.rawValue).font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.down").font(.caption2.weight(.bold)).accessibilityHidden(true)
            }
            .foregroundStyle(color)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(color.opacity(0.13), in: Capsule())
            .frame(minWidth: 74, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel(weekday + "碳水档位")
        .accessibilityValue(selected.rawValue)
        .accessibilityIdentifier("nutrition-cycle-weekday-\(index)")
    }

    private func tierPicker(_ selection: TierSelection) -> some View {
        NativeNutritionSheet(title: selection.weekday + "碳水档位") {
            Section {
                ForEach(CarbDay.allCases, id: \.self) { tier in
                    Button {
                        select(tier, index: selection.index, day: selection.day)
                        tierSelection = nil
                    } label: {
                        HStack(spacing: 10) {
                            Circle().fill(tint(tier)).frame(width: 8, height: 8).accessibilityHidden(true)
                            Text(tier.rawValue).foregroundStyle(SpotterPalette.ink)
                            if tier == selection.tier {
                                Image(systemName: "checkmark").foregroundStyle(accent.tint).accessibilityHidden(true)
                            }
                            Spacer()
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(tier == selection.tier ? .isSelected : [])
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                }
                if selection.canRestore {
                    Button {
                        overrides.removeValue(forKey: selection.day)
                        tierSelection = nil
                    } label: {
                        Label("恢复自动安排", systemImage: "arrow.counterclockwise")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("恢复自动安排")
                    .accessibilityIdentifier("nutrition-cycle-restore")
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                }
            }
        }
        .presentationDetents(textSize.isAccessibilitySize ? [.large] : [.height(selection.canRestore ? 340 : 260), .large])
    }

    private func select(_ tier: CarbDay, index: Int, day: String) {
        if schedule == .manual {
            days[index] = tier
        } else {
            overrides[day] = tier.rawValue
            if overrides.count > 84, let oldest = overrides.keys.filter({ $0 != day }).min() {
                overrides.removeValue(forKey: oldest)
            }
        }
    }

    private func weeklyEnergy(_ draft: NativeNutritionCarbCycle) -> some View {
        let totals = week.map(spotterDay).reduce(into: (planned: 0.0, base: 0.0)) { totals, day in
            totals.planned += payload.plannedTargets(on: day, carbCycle: draft).calories
            totals.base += payload.plannedTargets(on: day, carbCycle: nil).calories
        }
        let average = totals.planned / Double(week.count)
        let difference = (totals.planned - totals.base).rounded()
        return VStack(alignment: .leading, spacing: 5) {
            Text("本周日均热量").font(.subheadline.weight(.semibold))
            Text("\(nutritionNumber(average)) 千卡 · 全周 \(nutritionNumber(totals.planned)) 千卡")
                .font(.caption).foregroundStyle(SpotterPalette.muted).monospacedDigit()
                .accessibilityIdentifier("nutrition-cycle-week-energy")
            if difference != 0 {
                let adjustment = difference > 0 ? "多" : "少"
                Text("全周比基础目标\(adjustment) \(nutritionNumber(abs(difference))) 千卡")
                    .font(.caption).foregroundStyle(SpotterPalette.muted).monospacedDigit()
            }
        }
    }

    private func tint(_ tier: CarbDay) -> Color {
        switch tier {
        case .low: SpotterAccent.blue.tint
        case .medium: accent.tint
        case .high: SpotterPalette.adaptive(0x80461f, 0xf2b995)
        }
    }

    private func save(_ cycle: NativeNutritionCarbCycle?) async {
        guard !busy, cycle?.auto == nil || trainingMinutes != nil else { return }
        busy = true
        error = nil
        defer { busy = false }
        var record: [String: Any] = ["kind": "nutrition-plan"]
        if let stages = savedPlan?.cut {
            record["cut"] = stages.map { ["date": $0.date, "calories": $0.calories] }
        }
        if let cycle { record["carbCycle"] = cycle.record }
        var body: [String: Any] = ["action": "save", "expectedOwner": owner, "data": record]
        // 减脂规划存在同一条里，带上版本，免得盖掉网页刚改的内容。
        if let revision = savedPlan?.updated { body["revision"] = revision }
        do {
            try await api.spotterSend("/api/library", body: body)
            NotificationCenter.default.post(name: .spotterNativeNutritionUpdated, object: nil)
            dismiss()
        } catch {
            self.error = error.localizedDescription
            if (error as? NativeAPIError)?.statusCode == 409 {
                NotificationCenter.default.post(name: .spotterNativeNutritionUpdated, object: nil)
            }
        }
    }
}
