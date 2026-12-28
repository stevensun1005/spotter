import SwiftUI

@MainActor
struct NativeBodyTrendScreen: View {
    private enum Range: String, CaseIterable {
        case all = "全部数据"
        case threeMonths = "近三个月"
        case sixMonths = "近半年"
        case year = "近一年"
        case custom = "自定日期"

        var months: Int? {
            switch self {
            case .threeMonths: 3
            case .sixMonths: 6
            case .year: 12
            case .all, .custom: nil
            }
        }
    }

    private struct Review: Identifiable {
        let id = UUID()
        let result: NativeAppleBodyHistoryImport.Preview
    }

    let api: NativeAPI
    let owner: String
    var embedded = false

    @State private var weight: [NativeBodyTrendSample] = []
    @State private var fat: [NativeBodyTrendSample] = []
    @State private var snapshot: NativeBodyTrendSnapshot?
    @State private var range = Range.all
    @State private var grouping = NativeBodyTrendGrouping.month
    /// Until the person picks a grouping, it follows how many days the records cover.
    @State private var choseGrouping = false
    @State private var weightChange: NativeBodyTrendChange?
    @State private var fatChange: NativeBodyTrendChange?
    @State private var plannedWeeklyKg: Double?
    @State private var customStart = Date.now
    @State private var customEnd = Date.now
    @State private var draftStart = Date.now
    @State private var draftEnd = Date.now
    @State private var inspectedDate: Date?
    @State private var editingDates = false
    @State private var showsShare = false
    @State private var loading = false
    @State private var loadRequest = UUID()
    @State private var loadError: String?
    @State private var checkingHealth = false
    @State private var importing = false
    @State private var completed = 0
    @State private var importCount = 0
    @State private var review: Review?
    @State private var importMessage: String?

    private let weightColor = SpotterPalette.adaptive(0x236d59, 0x7edcba)
    private let fatColor = SpotterPalette.adaptive(0x6654ab, 0xc0aeff)

    private var calendar: Calendar { NativeBodyTrendSnapshot.localCalendar }
    private var today: Date { calendar.startOfDay(for: .now) }
    private var earliest: Date {
        [weight.first?.date, fat.first?.date].compactMap { $0 }.min() ?? today
    }

    var body: some View {
        if embedded { content }
        else { content.navigationTitle("体重与体脂").navigationBarTitleDisplayMode(.inline) }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                trendCard
                importCard
            }
            .frame(maxWidth: 620)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(SpotterPalette.ink)
        .background(SpotterPalette.background)
        .task {
            await load()
            // Readings saved by this run come back through the notification below.
            await NativeAutomaticBodySync.shared.run(api: api, owner: owner)
        }
        .refreshable { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .spotterNativeNutritionUpdated)) { _ in
            Task { await load() }
        }
        .onChange(of: range) { _ in makeSnapshot() }
        .onChange(of: grouping) { _ in makeSnapshot() }
        .sheet(isPresented: $editingDates) { dateSheet }
        .sheet(item: $review) { item in importSheet(item.result) }
        .sheet(isPresented: $showsShare) {
            if let snapshot, !snapshot.isEmpty {
                NativeBodyTrendShareView(rangeLabel: rangeLabel(snapshot), groupingLabel: snapshot.grouping.rawValue,
                                         latestWeight: snapshot.weight.latest?.value, latestBodyFat: snapshot.bodyFat.latest?.value) { weight, fat in
                    NativeBodyTrendChart(snapshot: snapshot, weightColor: weight, fatColor: fat)
                }
            }
        }
    }

    private var trendCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                Text("体重与体脂").font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { showsShare = true } label: {
                    Label("分享图表", systemImage: "square.and.arrow.up")
                        .labelStyle(.iconOnly).frame(width: 40, height: 40).spotterCard(radius: 14)
                }
                .buttonStyle(.spotterPress)
                .disabled(snapshot?.isEmpty != false)
                .accessibilityIdentifier("spotter-body-trend-share")
            }

            if let snapshot, !snapshot.isEmpty {
                // The change covers the four weeks up to today, so it is shown when the range ends today.
                let recent = snapshot.lastDay == today
                let weightDetail = recent ? weightNotes : []
                let fatDetail = recent ? fatNotes : []
                let detailed = !weightDetail.isEmpty || !fatDetail.isEmpty
                HStack(alignment: .top, spacing: 9) {
                    reading(title: "范围内最新体重", value: snapshot.weight.latest?.value, unit: "kg", color: weightColor,
                            notes: weightDetail, topAligned: detailed)
                    reading(title: "范围内最新体脂率", value: snapshot.bodyFat.latest?.value, unit: "%", color: fatColor,
                            notes: fatDetail, topAligned: detailed)
                }
                .fixedSize(horizontal: false, vertical: true)
            }

            rangeMenu
            SpotterSegments("数据分组", options: NativeBodyTrendGrouping.allCases,
                            value: Binding(get: { grouping }, set: { choice in
                                choseGrouping = true
                                grouping = choice
                            }), title: \.rawValue)
                .accessibilityIdentifier("spotter-body-trend-grouping")

            if let snapshot, !snapshot.isEmpty {
                NativeBodyTrendChart(snapshot: snapshot, weightColor: weightColor, fatColor: fatColor, selection: $inspectedDate)
                    .frame(height: 290)
                    .padding(.top, 4)
                NativeBodyTrendDetail(snapshot: snapshot, inspectedDate: $inspectedDate)
            } else if loading || (snapshot == nil && loadError == nil) {
                ProgressView("正在读取身体记录…").frame(maxWidth: .infinity, minHeight: 110)
            } else if loadError == nil {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "chart.xyaxis.line")
                    VStack(alignment: .leading, spacing: 4) {
                        Text("这段日期没有测量记录").font(.subheadline.weight(.semibold))
                        Text("可以切换日期范围，或从 Apple 健康导入记录。").font(.footnote)
                    }
                }
                .foregroundStyle(SpotterPalette.muted)
                .frame(maxWidth: .infinity, minHeight: 100, alignment: .leading)
            }

            if let loadError {
                Text(loadError).font(.footnote).foregroundStyle(SpotterPalette.muted)
                Button("重新读取") { Task { await load() } }.buttonStyle(.spotterControl)
            }
        }
        .padding(14).spotterCard()
    }

    private var rangeMenu: some View {
        Menu {
            ForEach(Range.allCases, id: \.self) { item in
                Button {
                    if item == .custom {
                        draftStart = range == .custom ? customStart : snapshot?.firstDay ?? min(earliest, today)
                        draftEnd = range == .custom ? customEnd : snapshot?.lastDay ?? today
                        editingDates = true
                    } else {
                        range = item
                    }
                } label: {
                    if item == range { Label(item.rawValue, systemImage: "checkmark") }
                    else { Text(item.rawValue) }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "calendar")
                VStack(alignment: .leading, spacing: 3) {
                    Text(range.rawValue).font(.subheadline.weight(.semibold))
                    if let snapshot {
                        Text(rangeLabel(snapshot)).font(.caption).foregroundStyle(SpotterPalette.muted)
                    }
                }
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 11).padding(.vertical, 8)
            .frame(minHeight: 44)
            .background(SpotterPalette.background, in: RoundedRectangle(cornerRadius: 14))
        }
        .tint(SpotterPalette.ink)
        .accessibilityIdentifier("spotter-body-trend-dates")
    }

    private var dateSheet: some View {
        NavigationStack {
            Form {
                DatePicker("开始日期", selection: $draftStart, in: ...draftEnd, displayedComponents: .date)
                DatePicker("结束日期", selection: $draftEnd, in: draftStart...max(today, draftStart), displayedComponents: .date)
            }
            .navigationTitle("选择日期范围")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { editingDates = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
                        customStart = draftStart
                        customEnd = draftEnd
                        range = .custom
                        makeSnapshot()
                        editingDates = false
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var weightNotes: [String] {
        guard let change = weightChange else { return [] }
        guard let total = NativeBodyTrendChange.signed(change.total) else { return [change.periodLabel + "基本持平"] }
        var notes = [change.periodLabel + " " + total + " kg"]
        if let weekly = NativeBodyTrendChange.signed(change.weekly, fractionDigits: 2) { notes.append("每周 " + weekly + " kg") }
        if let plannedWeeklyKg, let planned = NativeBodyTrendChange.signed(plannedWeeklyKg, fractionDigits: 2) {
            notes.append("目标每周约 " + planned + " kg")
        }
        return notes
    }

    private var fatNotes: [String] {
        guard let change = fatChange else { return [] }
        guard let total = NativeBodyTrendChange.signed(change.total) else { return [change.periodLabel + "基本持平"] }
        return [change.periodLabel + " " + total + " 个百分点"]
    }

    /// Both cards share the taller one's height. With notes in either, their content starts at the top.
    private func reading(title: String, value: Double?, unit: String, color: Color, notes: [String],
                         topAligned: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption2.weight(.semibold)).foregroundStyle(SpotterPalette.muted)
            if let value {
                (Text(value.formatted(.number.precision(.fractionLength(0...1)).rounded(rule: .toNearestOrAwayFromZero))).font(.title2.weight(.bold))
                 + Text(" \(unit)").font(.caption.weight(.semibold)))
                    .foregroundStyle(color).monospacedDigit()
            } else {
                Text("暂无记录").font(.subheadline).foregroundStyle(SpotterPalette.muted)
            }
            if !notes.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(notes, id: \.self) { note in
                        Text(note).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(.caption2).foregroundStyle(SpotterPalette.muted).monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity, minHeight: 60, maxHeight: .infinity, alignment: topAligned ? .topLeading : .leading)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    private var importCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Apple 健康", systemImage: "heart.text.square").font(.headline)
            Text("导入 Apple 健康中可读取的历年体重和体脂率。")
                .font(.footnote).foregroundStyle(SpotterPalette.muted)
            if importing {
                ProgressView("已处理 \(completed) / \(importCount) 条", value: Double(completed), total: Double(max(importCount, 1)))
            } else if checkingHealth {
                ProgressView("正在读取 Apple 健康历史…")
            } else if HealthKitReader.nativeDataAvailable {
                Button { Task { await checkHealth() } } label: {
                    Label("导入 Apple 健康历史", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.spotterControl)
                .accessibilityIdentifier("spotter-body-history-import")
            } else {
                Text("此设备暂时无法读取 Apple 健康。")
                    .font(.footnote).foregroundStyle(SpotterPalette.muted)
            }
            if let importMessage {
                Text(importMessage).font(.footnote).foregroundStyle(SpotterPalette.muted)
            }
            if HealthKitReader.nativeDataAvailable {
                Divider()
                NativeBodyAutoSyncOption(api: api, owner: owner)
            }
        }
        .padding(14).spotterCard()
    }

    private func importSheet(_ result: NativeAppleBodyHistoryImport.Preview) -> some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("体重", value: "\(result.samples.filter { $0.metric == .bodyMass }.count) 条")
                    LabeledContent("体脂率", value: "\(result.samples.filter { $0.metric == .bodyFat }.count) 条")
                    if let first = result.samples.first?.date, let last = result.samples.last?.date {
                        LabeledContent("记录日期", value: "\(spotterBodyTrendDateLabel(first)) – \(spotterBodyTrendDateLabel(last))")
                    }
                }
                Section {
                    Text("确认后将记录保存到当前 Spotter 账号的私人身体数据。重复导入会跳过已存在的 Apple 健康样本。")
                    if !result.failed.isEmpty { Text("部分数据读取失败，本次仅导入已读到的记录。") }
                    if result.excluded > 0 { Text("另有 \(result.excluded) 条超出支持的测量范围，已跳过。") }
                }
                .font(.footnote).foregroundStyle(SpotterPalette.muted)
            }
            .navigationTitle("确认导入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { review = nil } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入") {
                        review = nil
                        Task { await importSamples(result.samples) }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func load() async {
        let request = UUID()
        loadRequest = request
        loading = true
        defer { if loadRequest == request { loading = false } }
        do {
            let data = try await api.request("/api/library?section=body", method: "GET", json: nil, for: owner)
            let library = try await Task.detached(priority: .userInitiated) {
                try JSONDecoder().decode(NativeBodyLibrary.self, from: data)
            }.value
            try Task.checkCancellation()
            guard loadRequest == request else { return }
            weight = samples(library.measurements["weight"])
            fat = samples(library.measurements["fat"])
            loadError = nil
            if !choseGrouping {
                let recorded = calendar.dateComponents([.day], from: calendar.startOfDay(for: earliest), to: today).day ?? 0
                grouping = .suggested(forRecordedDays: max(0, recorded))
            }
            weightChange = NativeBodyTrendChange.recent(weight, through: .now, calendar: calendar,
                                                        outlier: NativeBodyTrendChange.weightOutlier)
            fatChange = NativeBodyTrendChange.recent(fat, through: .now, calendar: calendar)
            makeSnapshot()
            var planned: Double?
            if weightChange != nil { planned = await plannedPace(library) }
            if loadRequest == request { plannedWeeklyKg = planned }
        } catch is CancellationError {
        } catch {
            if loadRequest == request { loadError = error.localizedDescription }
        }
    }

    /// The weekly change the saved loss or gain pace plans for, or nil without such a goal or a complete body profile.
    /// It is optional detail, so a failed read leaves it out.
    private func plannedPace(_ library: NativeBodyLibrary) async -> Double? {
        let day = spotterDay()
        guard let profile = library.profile?["values"],
              let latest = library.measurements["weight"]?.last(where: { $0.day <= day }) else { return nil }
        let bodyFat = (library.measurements["fat"] ?? []).map {
            NativeNutritionGoalReading(day: $0.day, updated: $0.updated, value: $0.value)
        }
        guard let body = NativeNutritionGoalBody.snapshot(
                  profile: profile, weightKg: latest.value,
                  bodyFatPercent: NativeNutritionGoalRules.latestBodyFat(bodyFat, through: day)?.value, on: day),
              let data = try? await api.request("/api/library?date=" + day, method: "GET", json: nil, for: owner),
              let payload = try? JSONDecoder().decode(NutritionPayload.self, from: data) else { return nil }
        let saved = payload.rows.first { $0.kind == "targets" }?.preference ?? .null
        var trainingDays: Double?
        if case .number(let days) = saved["trainingDays"] { trainingDays = days }
        return NativeBodyTrendTarget.weeklyChange(
            goal: saved["goal"].string, activity: saved["activity"].string, trainingDays: trainingDays,
            pace: saved["pace"].string, age: body.age, male: body.male, heightCm: body.heightCm,
            weightKg: body.weightKg, bodyFatPercent: body.bodyFatPercent)
    }

    private func samples(_ records: [NativeBodyLibrary.Record]?) -> [NativeBodyTrendSample] {
        (records ?? []).map { NativeBodyTrendSample(date: $0.date, value: $0.value) }
    }

    private func makeSnapshot() {
        inspectedDate = nil
        let dates: ClosedRange<Date>
        if range == .custom {
            dates = customStart...max(customStart, customEnd)
        } else if let months = range.months {
            dates = (calendar.date(byAdding: .month, value: -months, to: today) ?? today)...today
        } else {
            dates = min(earliest, today)...today
        }
        snapshot = NativeBodyTrendSnapshot(weight: weight, bodyFat: fat, dates: dates, grouping: grouping, calendar: calendar)
    }

    private func checkHealth() async {
        guard !checkingHealth, !importing else { return }
        checkingHealth = true
        importMessage = nil
        defer { checkingHealth = false }
        do {
            let result = try await NativeAppleBodyHistoryImport.read()
            if !result.samples.isEmpty {
                review = Review(result: result)
            } else if result.excluded > 0 {
                importMessage = "读到了 \(result.excluded) 条记录，均超出 Spotter 支持的测量范围。"
            } else if !result.failed.isEmpty {
                importMessage = "部分 Apple 健康数据暂时无法读取。请解锁 iPhone 后重试，并检查 Spotter 的读取权限。"
            } else {
                importMessage = "没有读到体重或体脂率记录。可在 Apple 健康里查看是否有记录，并检查 Spotter 的读取权限。"
            }
        } catch is CancellationError {
        } catch {
            importMessage = error.localizedDescription
        }
    }

    private func importSamples(_ samples: [NativeHealthBodySample]) async {
        guard !importing, !samples.isEmpty else { return }
        importing = true
        completed = 0
        importCount = samples.count
        defer { importing = false }
        do {
            let receipt = try await NativeAppleBodyHistoryImport.save(samples, api: api, owner: owner) { done, _ in completed = done }
            importMessage = "已导入 \(receipt.saved) 条，跳过已有的 \(receipt.skipped) 条。"
            range = .all
        } catch is CancellationError {
        } catch {
            importMessage = "导入未完成。已保存的记录会保留，可以再次导入剩余记录。\(error.localizedDescription)"
        }
        await load()
    }

    private func rangeLabel(_ data: NativeBodyTrendSnapshot) -> String {
        "\(spotterBodyTrendDateLabel(data.firstDay)) – \(spotterBodyTrendDateLabel(data.lastDay))"
    }
}

/// 单独成一块：手指在图上划动时只更新这段文字。
private struct NativeBodyTrendDetail: View {
    let snapshot: NativeBodyTrendSnapshot
    @Binding var inspectedDate: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let inspectedDate, let period = snapshot.period(containing: inspectedDate) {
                Text(snapshot.periodLabel(at: period)).fontWeight(.semibold)
                Text("体重 \(valueLabel(snapshot.weight.point(in: period), unit: "kg")) · 体脂率 \(valueLabel(snapshot.bodyFat.point(in: period), unit: "%"))")
            } else {
                Text("体重 \(snapshot.weight.count) 条 · 体脂率 \(snapshot.bodyFat.count) 条")
                Text("每个时间点是该时段内记录的平均值。")
            }
        }
        .font(.footnote).foregroundStyle(SpotterPalette.muted)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func valueLabel(_ point: NativeBodyTrendSnapshot.Point?, unit: String) -> String {
        guard let point else { return "—" }
        return point.value.formatted(.number.precision(.fractionLength(0...1)).rounded(rule: .toNearestOrAwayFromZero)) + " " + unit
    }
}
