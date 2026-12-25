import Charts
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum SecondaryDate {
    static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.firstWeekday = 2
        return value
    }

    static func shift(_ date: Date, _ value: Int, component: Calendar.Component = .day) -> Date {
        calendar.date(byAdding: component, value: value, to: date) ?? date
    }

    static func parse(_ day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func days(_ start: Date, through end: Date) -> Int {
        (calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1
    }

    static func weekStart(_ date: Date) -> Date {
        shift(date, -((calendar.component(.weekday, from: date) + 5) % 7))
    }

    static func monthStart(_ date: Date) -> Date {
        calendar.dateInterval(of: .month, for: date)?.start ?? date
    }

    static var today: Date { calendar.startOfDay(for: .now) }
}

private enum SecondaryMetric: String, CaseIterable, Hashable {
    case volume = "训练容量", sessions = "训练次数", minutes = "训练时长", sets = "完成组数"

    var unit: String {
        switch self { case .volume: return "kg"; case .sessions: return "次"; case .minutes: return "分钟"; case .sets: return "组" }
    }

    var icon: String {
        switch self { case .volume: return "chart.bar.xaxis"; case .sessions: return "calendar"; case .minutes: return "clock"; case .sets: return "checkmark" }
    }

    func value(in entries: [NativeWorkoutEntry]) -> Double {
        entries.reduce(0) { total, entry in
            switch self {
            case .volume: return total + (entry.session?.volumeKg ?? 0)
            case .sessions: return total + 1
            case .minutes: return total + Double(entry.durationMinutes)
            case .sets: return total + Double(entry.session?.completedSets ?? 0)
            }
        }
    }
}

private struct SecondaryStatistics: Sendable {
    struct Audience: Equatable, Sendable {
        let account: String
        let subject: String
        let sharedFrom: String
    }

    struct Selection: Equatable, Sendable {
        let audience: Audience
        let period: ClosedRange<Date>
        let current: ClosedRange<Date>
        let comparison: ClosedRange<Date>?
    }

    struct Request: Equatable, Sendable {
        let selection: Selection
        let revision: Int
    }

    struct Totals: Sendable {
        var volume = 0.0
        var sessions = 0.0
        var minutes = 0.0
        var sets = 0.0

        mutating func add(_ entry: NativeWorkoutEntry) {
            let session = entry.session
            volume += session?.volumeKg ?? 0
            sessions += 1
            minutes += Double(entry.durationMinutes)
            sets += Double(session?.completedSets ?? 0)
        }

        mutating func add(_ totals: Self) {
            volume += totals.volume
            sessions += totals.sessions
            minutes += totals.minutes
            sets += totals.sets
        }

        func value(for metric: SecondaryMetric) -> Double {
            switch metric {
            case .volume: return volume
            case .sessions: return sessions
            case .minutes: return minutes
            case .sets: return sets
            }
        }
    }

    struct Slice: Sendable {
        let entries: [NativeWorkoutEntry]
        let totals: Totals
        let daily: [(day: String, totals: Totals)]

        init(_ entries: [NativeWorkoutEntry], interval: ClosedRange<Date>) {
            let days = spotterDay(interval.lowerBound)...spotterDay(interval.upperBound)
            self.entries = entries.filter { days.contains($0.day) }
            var byDay: [String: Totals] = [:]
            for entry in self.entries {
                if Task.isCancelled { break }
                byDay[entry.day, default: .init()].add(entry)
            }
            daily = byDay.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
            var combined = Totals()
            for day in daily { combined.add(day.totals) }
            totals = combined
        }
    }

    let request: Request
    let logs: [NativeWorkoutEntry]
    let current: Slice
    let comparison: Slice?

    init(request: Request, entries: [NativeWorkoutEntry]) {
        self.request = request
        let audience = request.selection.audience
        let logs = entries.filter { $0.kind == "log" && $0.owner == audience.subject && $0.day >= audience.sharedFrom }
        self.logs = logs
        current = Slice(logs, interval: request.selection.current)
        comparison = request.selection.comparison.map { Slice(logs, interval: $0) }
    }
}

@MainActor
private final class SecondaryHistoryCache: ObservableObject {
    struct Request: Equatable {
        let days: ClosedRange<String>
        let account: String
        let partner: String
        let sharedFrom: String
        let trainingShared: Bool

        @MainActor init(from: String, through: String, store: NativeWorkoutStore) {
            days = from...through
            account = store.owner
            partner = store.partnerID
            sharedFrom = store.room["partnerCheckinsFrom"].string
            trainingShared = store.room["partnerTrainingShared"] != .bool(false)
        }

        func covers(_ other: Self) -> Bool {
            account == other.account && partner == other.partner && sharedFrom == other.sharedFrom &&
                trainingShared == other.trainingShared &&
                days.lowerBound <= other.days.lowerBound && days.upperBound >= other.days.upperBound
        }
    }

    enum Status: Equatable { case loading(Request), failed(Request) }

    @Published private(set) var status: Status?
    private var loaded: [(request: Request, expires: Date)] = []
    private var loadID: UUID?

    func load(_ request: Request, store: NativeWorkoutStore, force: Bool = false) async {
        guard !Task.isCancelled else { return }
        loaded.removeAll { $0.expires <= .now }
        if !force, loaded.contains(where: { $0.request.covers(request) }) {
            if status == .failed(request) { status = nil }
            return
        }
        if force { loaded.removeAll { $0.request.covers(request) } }
        let id = UUID()
        loadID = id
        status = .loading(request)
        let success = await store.loadHistory(from: request.days.lowerBound, through: request.days.upperBound)
        if loadID == id {
            loadID = nil
            status = success || Task.isCancelled ? nil : .failed(request)
        }
        guard success, !Task.isCancelled else { return }
        loaded.removeAll { request.covers($0.request) }
        loaded.append((request, .now.addingTimeInterval(30)))
    }
}

@MainActor
private struct SecondaryHistoryStatus: View {
    @ObservedObject var cache: SecondaryHistoryCache
    let request: SecondaryHistoryCache.Request
    let store: NativeWorkoutStore

    var body: some View {
        let needsOlderRecords = store.recentHistoryStart.map { request.days.lowerBound < $0 } ?? true
        if cache.status == .loading(request), needsOlderRecords {
            ProgressView("正在读取较早的训练记录…")
                .font(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
        } else if cache.status == .failed(request) {
            HStack(spacing: 8) {
                Label("训练历史读取失败", systemImage: "exclamationmark.circle")
                    .font(.caption)
                Spacer(minLength: 0)
                Button("重试") { Task { await cache.load(request, store: store, force: true) } }
                    .buttonStyle(.spotterControl)
                    .accessibilityLabel("重新读取训练历史")
            }
        }
    }
}

enum NativeWidgetStatsRequest: Equatable {
    case history, weekly, year
}

@MainActor
struct NativeSpotterStats: View {
    @Environment(\.spotterInteractionMotion) private var motion
    @Environment(\.spotterAccent) private var accent
    @Environment(\.dynamicTypeSize) private var textSize
    @EnvironmentObject private var remarks: NativeSocialRemarks
    @ObservedObject var store: NativeWorkoutStore
    let api: NativeAPI
    let owner: String
    var widgetStatsRequest: Binding<NativeWidgetStatsRequest?>? = nil

    private enum Page: String, CaseIterable { case overview = "训练统计", history = "打卡历史", body = "体重体脂" }
    private enum Period: String, CaseIterable { case week = "周", month = "月", quarter = "季", year = "年", recent = "最近", custom = "自定义" }
    private enum Compare: String, CaseIterable { case previous = "上一周期", year = "上年同期", off = "关闭对比" }

    @StateObject private var historyCache = SecondaryHistoryCache()
    @State private var statistics: SecondaryStatistics?
    @State private var page = Page.overview
    @State private var period = Period.week
    @State private var step = 0
    @State private var recent = 30
    @State private var customStart = SecondaryDate.shift(SecondaryDate.today, -29)
    @State private var customEnd = SecondaryDate.today
    @State private var comparison = Compare.previous
    @State private var metric = SecondaryMetric.volume
    @State private var trend = SecondaryMetric.volume
    @State private var performanceMetric = SecondaryPerformance.Metric.maximum
    @State private var partner: SecondaryFriend?
    @State private var partnerSelected = false
    @State private var editingDates = false
    @State private var showsWeek = false
    @State private var selectedWorkout: NativeWorkoutEntry?
    @State private var historyMonth = SecondaryDate.monthStart(SecondaryDate.today)
    @State private var historyScope = SecondaryHistory.Scope.all

    private var sharedPartnerID: String? {
        let id = store.partnerID
        return !id.isEmpty && id != store.owner && store.room["partnerTrainingShared"] != .bool(false) ? id : nil
    }

    private var statisticsAudience: SecondaryStatistics.Audience {
        if partnerSelected, let partnerID = sharedPartnerID, partner?.id == partnerID {
            return .init(account: store.owner, subject: partnerID, sharedFrom: store.room["partnerCheckinsFrom"].string)
        }
        return .init(account: store.owner, subject: store.owner, sharedFrom: "")
    }

    private var range: ClosedRange<Date> { range(at: step) }
    private var completeComparison: ClosedRange<Date> {
        if comparison == .year {
            return SecondaryDate.shift(range.lowerBound, -1, component: .year)...SecondaryDate.shift(range.upperBound, -1, component: .year)
        }
        if period == .custom {
            return SecondaryDate.shift(range.lowerBound, -rangeCount(range))...SecondaryDate.shift(range.lowerBound, -1)
        }
        return self.range(at: step - 1)
    }

    private var elapsedRange: ClosedRange<Date> {
        range.lowerBound...max(range.lowerBound, min(range.upperBound, SecondaryDate.today))
    }

    private var comparedRange: ClosedRange<Date> {
        let previous = completeComparison
        guard elapsedRange.upperBound < range.upperBound else { return previous }
        let end = SecondaryDate.shift(previous.lowerBound, rangeCount(elapsedRange) - 1)
        return previous.lowerBound...min(previous.upperBound, end)
    }

    private func range(at offset: Int) -> ClosedRange<Date> {
        let today = SecondaryDate.today
        switch period {
        case .custom: return customStart...max(customEnd, customStart)
        case .week:
            let start = SecondaryDate.shift(SecondaryDate.weekStart(today), offset * 7)
            return start...SecondaryDate.shift(start, 6)
        case .recent:
            let end = SecondaryDate.shift(today, offset * recent)
            return SecondaryDate.shift(end, 1 - recent)...end
        default:
            let calendar = SecondaryDate.calendar
            let year = calendar.component(.year, from: today)
            let month = calendar.component(.month, from: today)
            let width = period == .year ? 12 : period == .quarter ? 3 : 1
            guard let base = calendar.date(from: DateComponents(year: year, month: (month - 1) / width * width + 1, day: 1)) else { return today...today }
            let start = SecondaryDate.shift(base, offset * width, component: .month)
            return start...SecondaryDate.shift(SecondaryDate.shift(start, width, component: .month), -1)
        }
    }

    private func rangeCount(_ interval: ClosedRange<Date>) -> Int { max(1, SecondaryDate.days(interval.lowerBound, through: interval.upperBound)) }

    private var statisticsRequest: SecondaryStatistics.Request? {
        guard rangeCount(range) <= 3_660 else { return nil }
        return .init(selection: .init(audience: statisticsAudience, period: range, current: elapsedRange,
                                      comparison: comparison == .off ? nil : comparedRange), revision: store.widgetRevision)
    }

    private func prepareStatistics(_ request: SecondaryStatistics.Request) async {
        guard !Task.isCancelled, statistics?.request != request else { return }
        let entries = request.selection.audience.subject == store.owner ? store.logs : store.partnerLogs
        let worker = Task.detached(priority: .userInitiated) {
            SecondaryStatistics(request: request, entries: entries)
        }
        let result = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        if !Task.isCancelled, statisticsRequest == request {
            statistics = result
        }
    }

    private func label(_ interval: ClosedRange<Date>, short: Bool = false) -> String {
        let from = spotterDay(interval.lowerBound)
        let to = spotterDay(interval.upperBound)
        return short ? "\(from.suffix(5)) 至 \(to.suffix(5))" : "\(from) — \(to)"
    }

    private var periodTitle: String {
        let calendar = SecondaryDate.calendar
        let year = calendar.component(.year, from: range.lowerBound)
        let month = calendar.component(.month, from: range.lowerBound)
        switch period {
        case .year: return "\(year) 年"
        case .quarter: return "\(year) 年第 \((month - 1) / 3 + 1) 季度"
        case .month: return "\(year) 年 \(month) 月"
        default:
            // One line: drop the years inside the current year, keep the end year when the range crosses one.
            let current = calendar.component(.year, from: SecondaryDate.today)
            let endYear = calendar.component(.year, from: range.upperBound)
            guard year != current || endYear != current else { return label(range, short: true) }
            let end = spotterDay(range.upperBound)
            return "\(spotterDay(range.lowerBound)) 至 \(year == endYear ? String(end.suffix(5)) : end)"
        }
    }

    var body: some View {
        let request = page == .overview ? statisticsRequest : nil
        return VStack(spacing: 6) {
            SpotterSegments("统计页面", options: Page.allCases, value: $page, usesUIKitControl: true, title: \.rawValue)
                .padding(.horizontal, 14)
            if page == .overview {
                ScrollView {
                    overview(request)
                        .frame(maxWidth: 620)
                        .padding(.horizontal, 14).padding(.bottom, 16)
                        .frame(maxWidth: .infinity)
                }
                .refreshable {
                    await store.load()
                    await loadStatsHistory(force: true)
                    await loadPartner()
                }
            } else if page == .history {
                SecondaryHistory(store: store, historyCache: historyCache, partnerID: sharedPartnerID,
                                 month: $historyMonth, scope: $historyScope)
                    .frame(maxWidth: 680)
                    .padding(.horizontal, 14).padding(.bottom, 5)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                NativeBodyTrendScreen(api: api, owner: owner, embedded: true)
                    .id(api.origin + "\n" + owner)
            }
        }
        .padding(.top, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(SpotterPalette.ink)
        .background(SpotterPalette.background)
        .onAppear(perform: openWidgetStats)
        .onChange(of: widgetStatsRequest?.wrappedValue) { _ in openWidgetStats() }
        .onChange(of: sharedPartnerID) { id in
            historyScope = .all
            if partner?.id != id { partnerSelected = false }
        }
        .task { await loadPartner() }
        .task(id: request) {
            if let request { await prepareStatistics(request) }
        }
        .task(id: page == .overview ? historyKey : nil) {
            if page == .overview { await loadStatsHistory() }
        }
        .sheet(isPresented: $editingDates) {
            SecondaryDateRangeSheet(start: customStart, end: customEnd) { start, end in
                customStart = start
                customEnd = end
            }
        }
        .sheet(isPresented: $showsWeek) { weekDetails }
        .sheet(item: $selectedWorkout) { entry in
            NavigationStack { NativeWorkoutDetailView(store: store, entry: entry, showsClose: true) }
                .presentationDragIndicator(.visible)
        }
    }

    private func openWidgetStats() {
        guard let request = widgetStatsRequest, let destination = request.wrappedValue else { return }
        request.wrappedValue = nil
        editingDates = false
        switch destination {
        case .history:
            page = .history
        case .weekly:
            partnerSelected = false
            period = .week
            step = -1
            metric = .sessions
            page = .overview
        case .year:
            partnerSelected = false
            period = .custom
            customEnd = SecondaryDate.today
            customStart = SecondaryDate.shift(customEnd, -364)
            step = 0
            metric = .minutes
            page = .overview
        }
    }

    private var historyKey: SecondaryHistoryCache.Request? {
        guard rangeCount(range) <= 3_660 else { return nil }
        let recentYear = SecondaryDate.shift(elapsedRange.upperBound, -364)
        var first = min(elapsedRange.lowerBound, recentYear)
        var last = elapsedRange.upperBound
        if comparison != .off {
            first = min(first, comparedRange.lowerBound)
            last = max(last, comparedRange.upperBound)
        }
        return .init(from: spotterDay(first), through: spotterDay(last), store: store)
    }

    private func loadStatsHistory(force: Bool = false) async {
        guard let historyKey else { return }
        await historyCache.load(historyKey, store: store, force: force)
    }

    private var canStepForward: Bool {
        period == .custom ? SecondaryDate.shift(customEnd, rangeCount(range)) <= SecondaryDate.today : step < 0
    }

    private var canStepBack: Bool {
        let first = period == .custom ? SecondaryDate.shift(customStart, -rangeCount(range)) : self.range(at: step - 1).lowerBound
        return spotterDay(first) >= "1900-01-01" && rangeCount(range) <= 3_660
    }

    private func shiftPeriod(_ delta: Int) {
        if period == .custom {
            let distance = rangeCount(range) * delta
            customStart = SecondaryDate.shift(customStart, distance)
            customEnd = SecondaryDate.shift(customEnd, distance)
        } else { step += delta }
    }

    private func overview(_ request: SecondaryStatistics.Request?) -> some View {
        LazyVStack(spacing: 9) {
            rangePicker
            if let request {
                if let historyKey { SecondaryHistoryStatus(cache: historyCache, request: historyKey, store: store) }
                if !request.selection.audience.sharedFrom.isEmpty {
                    SecondaryNotice(message: "你或搭子开启了「仅显示最近 3 天」，这里只统计 \(request.selection.audience.sharedFrom) 起的训练。")
                }
                if period == .week, request.selection.audience.subject == store.owner { weekProgress }
                if let statistics, statistics.request.selection.audience == request.selection.audience {
                    statisticsCards(statistics, updating: statistics.request.selection != request.selection)
                } else {
                    ProgressView("正在计算训练统计…")
                        .frame(maxWidth: .infinity, minHeight: 80)
                }
            } else {
                SecondaryNotice(message: "请选择有效日期，范围最长 10 年。", warning: true)
            }
        }
    }

    @ViewBuilder private func statisticsCards(_ statistics: SecondaryStatistics, updating: Bool) -> some View {
        let selection = statistics.request.selection
        let current = statistics.current
        let former = statistics.comparison
        if updating {
            Label("正在更新 · 显示 \(label(selection.current, short: true)) 的统计", systemImage: "arrow.clockwise")
                .font(.caption).foregroundStyle(SpotterPalette.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: textSize.isAccessibilitySize ? 1 : 2), spacing: 7) {
            ForEach(SecondaryMetric.allCases, id: \.self) { tile($0, current: current, former: former) }
        }
        comparisonCard(statistics)
        trendCard(statistics)
        SecondaryActivityCalendar(entries: statistics.logs, end: selection.current.upperBound)
        SecondaryMusclePanel(entries: current.entries, subjectFigure: store.anatomyVariant(for: selection.audience.subject),
                             personalMuscles: store.personalMuscles(for: selection.audience.subject))
            .id(selection.audience.subject)
        SecondaryPerformance(request: statistics.request, entries: current.entries, compared: former?.entries, metric: $performanceMetric) { selectedWorkout = $0 }
    }

    private var periodChoice: Binding<Period> {
        Binding(get: { period }, set: { choice in
            guard period != choice else { return }
            period = choice
            step = 0
            if choice == .custom { editingDates = true }
        })
    }

    /// Period, date and subject controls share one compact card: the period row on top, then the
    /// date stepper with the 我 / 搭子 switch beside it. The switch keeps a fixed width so the title
    /// gets at least its full width in the side-by-side row; otherwise it moves under the stepper.
    /// Accessibility text sizes stack everything at 44 pt.
    private var rangePicker: some View {
        let large = textSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 5) {
            SpotterSegments("统计周期", options: Period.allCases, value: periodChoice, title: \.rawValue)
            if period == .recent {
                SpotterMenuPicker("最近天数", selection: $recent, options: [7, 30, 90, 365].map { ($0, "\($0) 天") })
                    .onChange(of: recent) { _ in step = 0 }
                    .transition(.opacity)
            }
            if large {
                if showsPartner { partnerSwitch }
                rangeStepper(compact: false)
            } else if showsPartner {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        rangeStepper(compact: true)
                        partnerSwitch.frame(width: 132)
                    }
                    VStack(spacing: 5) {
                        rangeStepper(compact: true)
                        partnerSwitch
                    }
                }
            } else {
                rangeStepper(compact: true)
            }
        }.padding(6).secondaryCard()
    }

    private var showsPartner: Bool {
        guard let id = sharedPartnerID, partner?.id == id else { return false }
        return !store.partnerLogs.isEmpty
    }

    @ViewBuilder private var partnerSwitch: some View {
        if let partner {
            let name = remarks.name(for: partner.id, fallback: partner.name)
            SpotterSegments("统计对象", options: [false, true], value: $partnerSelected) {
                $0 ? name : "我"
            }
        }
    }

    private func rangeStepper(compact: Bool) -> some View {
        HStack(spacing: compact ? 0 : 5) {
            stepButton("上一周期", symbol: "chevron.left", compact: compact) { withAnimation(motion) { shiftPeriod(-1) } }
                .disabled(!canStepBack)
            if period == .custom {
                Button { editingDates = true } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "calendar").font(.caption.weight(.semibold)).foregroundStyle(accent.tint)
                        rangeTitle
                    }
                    .frame(maxWidth: .infinity, minHeight: compact ? 30 : 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.spotterPress)
                .accessibilityLabel("编辑自定义日期")
                .accessibilityValue(label(range))
            } else {
                rangeTitle.frame(maxWidth: .infinity)
            }
            stepButton("下一周期", symbol: "chevron.right", compact: compact) { withAnimation(motion) { shiftPeriod(1) } }
                .disabled(!canStepForward)
        }
        .background(compact ? SpotterPalette.background : .clear, in: RoundedRectangle(cornerRadius: 10))
    }

    private var rangeTitle: some View {
        Text(periodTitle)
            .font(.subheadline.weight(.bold).monospacedDigit())
            .foregroundStyle(SpotterPalette.ink)
            .lineLimit(1).minimumScaleFactor(0.70)
            .accessibilityValue(label(range))
    }

    private var weekPlans: [NativeWorkoutEntry] {
        let from = spotterDay(range.lowerBound)
        let through = spotterDay(range.upperBound)
        return store.plans.filter { $0.owner == owner && $0.day >= from && $0.day <= through }
            .sorted { $0.day == $1.day ? $0.displayTitle < $1.displayTitle : $0.day < $1.day }
    }

    private var weekReceipts: [NativeWorkoutEntry.Key: NativeWorkoutEntry] {
        var result: [NativeWorkoutEntry.Key: NativeWorkoutEntry] = [:]
        for entry in store.logs {
            if let key = entry.planKey, result[key] == nil { result[key] = entry }
        }
        return result
    }

    private var weekProgressTitle: String {
        switch step {
        case 0: return "本周计划进度"
        case -1: return "上周计划进度"
        default: return "该周计划进度"
        }
    }

    private var weekProgress: some View {
        let plans = weekPlans
        let receipts = weekReceipts
        let finished = plans.filter { receipts[$0.key] != nil }.count
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(weekProgressTitle, systemImage: "checklist").font(.headline)
                Spacer(minLength: 4)
                if !plans.isEmpty {
                    Button { showsWeek = true } label: {
                        Label("查看明细", systemImage: "chevron.right").font(.caption.weight(.semibold))
                    }.buttonStyle(.spotterControl)
                }
            }
            if plans.isEmpty {
                Text("这周还没有安排训练计划。").font(.footnote).foregroundStyle(SpotterPalette.muted)
            } else {
                Text("已完成 \(finished) / \(plans.count) 堂").font(.subheadline.weight(.semibold)).monospacedDigit()
                ProgressView(value: Double(finished), total: Double(plans.count)).tint(accent.tint)
                    .accessibilityLabel("计划完成进度")
                    .accessibilityValue("\(finished) 堂，共 \(plans.count) 堂")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12).secondaryCard()
    }

    private var weekDetails: some View {
        let receipts = weekReceipts
        return NavigationStack {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(weekPlans, id: \.key) { plan in
                        if let receipt = receipts[plan.key] {
                            NavigationLink {
                                NativeWorkoutDetailView(store: store, entry: receipt)
                            } label: {
                                SecondaryRow(title: plan.displayTitle, detail: "\(plan.day) · 已完成", icon: "checkmark.circle")
                                    .secondaryCard()
                            }.buttonStyle(.spotterPress)
                        } else {
                            SecondaryRow(title: plan.displayTitle, detail: "\(plan.day) · 待完成", icon: "calendar", accessory: nil)
                                .secondaryCard()
                        }
                    }
                }.secondaryPage()
            }
            .background(SpotterPalette.background)
            .navigationTitle(weekProgressTitle).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showsWeek = false }.buttonStyle(.spotterPress)
                }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func tile(_ key: SecondaryMetric, current: SecondaryStatistics.Slice, former: SecondaryStatistics.Slice?) -> some View {
        let lead = key == .volume
        let value = current.totals.value(for: key)
        let difference = former.map { value - $0.totals.value(for: key) } ?? 0
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(key == .sessions ? "训练次数 / 天数" : key.rawValue).font(.caption.weight(.semibold))
                    .lineLimit(textSize.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.75)
                Spacer(minLength: 2)
                SecondaryTile(icon: key.icon, color: lead ? accent.fill : SpotterPalette.wash, size: 25, onBrightFill: lead)
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(statNumber(value)).font(.title2.weight(.heavy)).monospacedDigit().minimumScaleFactor(0.65).lineLimit(1)
                    .foregroundStyle(lead ? Color.white : SpotterPalette.ink)
                Text(key.unit + (key == .sessions ? " · \(current.daily.count) 天" : "")).font(.caption.weight(.medium))
                    .lineLimit(textSize.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.75)
            }
            if let former {
                Text(former.entries.isEmpty ? "对比期暂无记录" : "较对比期 \(difference > 0 ? "+" : "")\(statNumber(difference)) \(key.unit)")
                    .font(.caption2).lineLimit(textSize.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.75)
            }
        }
        .foregroundStyle(lead ? Color.white.opacity(0.82) : SpotterPalette.muted)
        .padding(10)
        .background(lead ? SpotterPalette.color(0x21442f) : SpotterPalette.card, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(SpotterPalette.line, lineWidth: lead ? 0 : 1).allowsHitTesting(false))
    }

    private func comparisonCard(_ statistics: SecondaryStatistics) -> some View {
        let selection = statistics.request.selection
        let current = statistics.current
        let former = statistics.comparison
        let value = current.totals.value(for: metric) / Double(metric == .volume ? rangeCount(selection.current) : 1)
        let prior = former.flatMap { slice in
            selection.comparison.map { slice.totals.value(for: metric) / Double(metric == .volume ? rangeCount($0) : 1) }
        } ?? 0
        let scale = max(1, value, prior)
        return VStack(alignment: .leading, spacing: 9) {
            SecondaryActionHeader(title: "周期对比") {
                metricSelect("对比指标", value: $metric)
                SecondarySelectionMenu(label: "比较范围", options: Compare.allCases, selection: $comparison, title: \.rawValue)
            }
            if selection.current.upperBound < selection.period.upperBound, former != nil {
                Label("按本期已过去的天数对比", systemImage: "calendar.badge.clock")
                    .font(.caption2.weight(.medium)).foregroundStyle(SpotterPalette.muted)
            }
            comparisonRow("本期", value: value, scale: scale, period: selection.current, empty: current.entries.isEmpty)
            if let former, let comparison = selection.comparison {
                comparisonRow("对比期", value: prior, scale: scale, period: comparison, empty: former.entries.isEmpty)
            }
        }.padding(12).secondaryCard()
    }

    private func comparisonRow(_ title: String, value: Double, scale: Double, period: ClosedRange<Date>, empty: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).font(.caption)
                Spacer()
                Text(empty ? "—" : statNumber(value)).font(.title3.weight(.heavy)).foregroundStyle(SpotterPalette.ink).monospacedDigit()
                Text(metric.unit + (metric == .volume ? "/天" : "")).font(.caption2)
            }
            ProgressView(value: max(0, value), total: scale).tint(SpotterPalette.accent)
            Text(label(period) + (empty ? " · 暂无记录" : "")).font(.caption2)
        }.foregroundStyle(SpotterPalette.muted).padding(10).background(SpotterPalette.wash.opacity(0.58), in: RoundedRectangle(cornerRadius: 10))
    }

    private func metricSelect(_ title: String, value: Binding<SecondaryMetric>) -> some View {
        SecondarySelectionMenu(label: title, options: SecondaryMetric.allCases, selection: value, title: \.rawValue)
    }

    private func trendCard(_ statistics: SecondaryStatistics) -> some View {
        let selected = statistics.request.selection
        let current = statistics.current
        let former = statistics.comparison
        let currentDays = rangeCount(selected.current)
        let points = max(2, min(120, max(currentDays, selected.comparison.map(rangeCount) ?? 0)))
        let here = cumulative(current, in: selected.current, points: points)
        let before = former.flatMap { slice in selected.comparison.map { cumulative(slice, in: $0, points: points) } }
        return VStack(alignment: .leading, spacing: 9) {
            SecondaryActionHeader(title: "累计趋势") { metricSelect("趋势指标", value: $trend) }
            HStack(spacing: 23) {
                trendTotal("本期累计", value: current.totals.value(for: trend))
                if let former { trendTotal("对比期累计", value: former.totals.value(for: trend)) }
            }
            if current.entries.isEmpty && (former?.entries.isEmpty ?? true) {
                SecondaryNotice(message: "这个周期打卡后，这里会显示累计曲线。")
            } else {
                Chart(0..<points, id: \.self) { index in
                    if let before {
                        LineMark(x: .value("进度", index), y: .value("对比期", before[index]), series: .value("时间", "对比期"))
                            .foregroundStyle(SpotterPalette.muted).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4])).interpolationMethod(.stepEnd)
                    }
                    AreaMark(x: .value("进度", index), y: .value("本期", here[index]))
                        .foregroundStyle(LinearGradient(colors: [SpotterPalette.accent.opacity(0.35), SpotterPalette.accent.opacity(0.04)], startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.stepEnd)
                    LineMark(x: .value("进度", index), y: .value("本期", here[index]), series: .value("时间", "本期"))
                        .foregroundStyle(SpotterPalette.accent).interpolationMethod(.stepEnd)
                }
                .chartXAxis {
                    AxisMarks(values: Set([0, (points - 1) / 2, points - 1]).sorted()) { value in
                        if let index = value.as(Int.self) {
                            AxisValueLabel { Text(spotterDay(SecondaryDate.shift(selected.current.lowerBound, (currentDays - 1) * index / (points - 1))).suffix(5)) }
                        }
                    }
                }
                .frame(height: 218).accessibilityLabel("\(trend.rawValue)累计趋势")
            }
        }.padding(12).secondaryCard()
    }

    private func trendTotal(_ title: String, value: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption)
            Text("\(statNumber(value)) \(trend.unit)").font(.subheadline.weight(.bold)).monospacedDigit()
        }.foregroundStyle(SpotterPalette.accent)
    }

    private func cumulative(_ slice: SecondaryStatistics.Slice, in interval: ClosedRange<Date>, points: Int) -> [Double] {
        let daily = slice.daily
        var cursor = 0
        var total = 0.0
        return (0..<points).map { index in
            let day = spotterDay(SecondaryDate.shift(interval.lowerBound, (rangeCount(interval) - 1) * index / (points - 1)))
            while cursor < daily.count, daily[cursor].day <= day {
                total += daily[cursor].totals.value(for: trend)
                cursor += 1
            }
            return total
        }
    }

    private func loadPartner() async {
        if let data = try? await api.spotterRead("/api/friends", as: SecondaryFriendList.self) {
            partner = data.friends.first(where: \.buddy)
            if partner == nil { partnerSelected = false }
        }
    }
}

func statNumber(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...1)).rounded(rule: .toNearestOrAwayFromZero)) }

@ViewBuilder
private func stepButton(_ name: String, symbol: String, compact: Bool = false, action: @escaping () -> Void) -> some View {
    if compact {
        Button(action: action) {
            Image(systemName: symbol).font(.footnote.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }.buttonStyle(.spotterPress).accessibilityLabel(name)
    } else {
        Button(action: action) {
            Image(systemName: symbol).font(.subheadline.weight(.semibold)).frame(width: 22)
        }.buttonStyle(.spotterControl).accessibilityLabel(name)
    }
}

private struct SecondaryDateRangeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.spotterAccent) private var accent
    @Environment(\.spotterInteractionMotion) private var motion
    @State var start: Date
    @State var end: Date
    let apply: (Date, Date) -> Void
    @State private var edge = Edge.start

    private enum Edge: String, CaseIterable {
        case start = "开始", end = "结束"
    }

    private var valid: Bool { (1...3_660).contains(SecondaryDate.days(start, through: end)) }
    private var firstDate: Date { SecondaryDate.parse("1900-01-01") ?? start }
    private var selectedDate: Binding<Date> {
        Binding(get: { edge == .start ? start : end }, set: { selected in
            let day = SecondaryDate.calendar.startOfDay(for: selected)
            if edge == .start {
                start = day
                if end < start { end = start }
            } else {
                end = day
                if start > end { start = end }
            }
        })
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 9) {
                        edgeButton(.start, date: start)
                        Image(systemName: "arrow.right").font(.caption.weight(.semibold)).foregroundStyle(SpotterPalette.muted)
                            .accessibilityHidden(true)
                        edgeButton(.end, date: end)
                    }

                    DatePicker(edge == .start ? "开始日期" : "结束日期", selection: selectedDate,
                               in: firstDate...SecondaryDate.today, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .labelsHidden()
                        .environment(\.locale, Locale(identifier: "zh_CN"))
                        .tint(accent.tint)
                        .padding(7).secondaryCard(radius: 20)
                    HStack(spacing: 7) {
                        ForEach([7, 30, 90], id: \.self) { count in
                            Button("近 \(count) 天") {
                                withAnimation(motion) {
                                    end = SecondaryDate.today
                                    start = SecondaryDate.shift(end, 1 - count)
                                }
                            }.buttonStyle(.spotterControl)
                        }
                    }

                    if !valid {
                        Label("日期范围最长 10 年", systemImage: "exclamationmark.circle")
                            .font(.footnote).foregroundStyle(SpotterPalette.danger)
                    }
                }.secondaryPage()
            }
            .background(SpotterPalette.background)
            .navigationTitle("选择日期范围").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.buttonStyle(.spotterPress) }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button {
                    apply(start, end)
                    dismiss()
                } label: {
                    Text("应用范围 · \(SecondaryDate.days(start, through: end)) 天").frame(maxWidth: .infinity)
                }
                .buttonStyle(SpotterNativeButtonStyle(primary: true))
                .disabled(!valid)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(SpotterPalette.background)
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func edgeButton(_ value: Edge, date: Date) -> some View {
        Button { withAnimation(motion) { edge = value } } label: {
            VStack(alignment: .leading, spacing: 4) {
                Label(value.rawValue, systemImage: "calendar").font(.caption2.weight(.semibold))
                    .foregroundStyle(edge == value ? accent.tint : SpotterPalette.muted)
                Text(spotterDay(date)).font(.subheadline.weight(.bold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.72)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(10)
            .background(edge == value ? accent.selection : SpotterPalette.background, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.spotterPress)
        .accessibilityAddTraits(edge == value ? .isSelected : [])
    }
}

private struct SecondaryActivityCalendar: View {
    let entries: [NativeWorkoutEntry]
    let end: Date
    @State private var selected: String?
    @Environment(\.spotterInteractionMotion) private var motion

    private static let colors = [
        Color(red: 0.90, green: 0.93, blue: 0.90), Color(red: 0.77, green: 0.89, blue: 0.76),
        Color(red: 0.55, green: 0.78, blue: 0.57), Color(red: 0.33, green: 0.64, blue: 0.45),
        Color(red: 0.15, green: 0.45, blue: 0.30)
    ]

    var body: some View {
        let first = SecondaryDate.shift(end, -364)
        let from = spotterDay(first)
        let to = spotterDay(end)
        let daily = Dictionary(grouping: entries.filter { $0.day >= from && $0.day <= to }, by: \.day)
        let start = SecondaryDate.shift(first, 1 - SecondaryDate.calendar.component(.weekday, from: first))
        let weeks = (SecondaryDate.days(start, through: end) + 6) / 7
        let recorded = daily.keys.sorted()
        let spoken: String
        if let day = selected, day >= from, day <= to { spoken = day + "，" + description(daily[day, default: []]) }
        else { spoken = "过去一年 \(recorded.count) 天有训练" }
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text("训练活跃日历").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Text("过去一年 \(daily.values.reduce(0) { $0 + $1.count }) 次打卡").font(.caption).foregroundStyle(SpotterPalette.muted)
            }
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .bottom, spacing: 5) {
                    VStack(spacing: 3) {
                        ForEach(Array(["", "一", "", "三", "", "五", ""].enumerated()), id: \.offset) { _, label in
                            Text(label).font(.caption2).frame(width: 13, height: 14)
                        }
                    }.foregroundStyle(SpotterPalette.muted).accessibilityHidden(true)
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal) {
                            LazyHStack(spacing: 3) {
                                ForEach(0..<weeks, id: \.self) { week in
                                    VStack(spacing: 3) {
                                        Text(monthTitle(SecondaryDate.shift(start, 7 * week)))
                                            .font(.system(size: 8)).fixedSize().frame(width: 14, height: 12)
                                        ForEach(0..<7, id: \.self) { day in
                                            let date = SecondaryDate.shift(start, 7 * week + day)
                                            let key = spotterDay(date)
                                            if date >= first && date <= end {
                                                cell(key, entries: daily[key, default: []])
                                            } else { Color.clear.frame(width: 14, height: 14) }
                                        }
                                    }.id(week)
                                }
                            }.padding(.horizontal, 2)
                        }
                        .onAppear { proxy.scrollTo(weeks - 1, anchor: .trailing) }
                        .onChange(of: end) { _ in selected = nil; proxy.scrollTo(weeks - 1, anchor: .trailing) }
                    }
                }
                HStack(spacing: 4) {
                    Text("\(from) — \(to)").lineLimit(1).minimumScaleFactor(0.65)
                    Spacer(minLength: 2)
                    Text("少")
                    ForEach(Self.colors.indices, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 2).fill(Self.colors[index]).frame(width: 10, height: 10)
                    }
                    Text("多")
                }.font(.caption2).foregroundStyle(SpotterPalette.muted)
                if let selected, selected >= from, selected <= to {
                    Text("\(selected) · \(description(daily[selected, default: []]))").font(.caption).foregroundStyle(SpotterPalette.muted)
                }
            }
            // 旁白不用逐个经过一年里的每一天，上下轻扫在有训练的日子之间切换。
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("训练活跃日历")
            .accessibilityValue(spoken)
            .accessibilityAdjustableAction { direction in
                guard !recorded.isEmpty else { return }
                let last = recorded.count - 1
                let current = selected.flatMap { recorded.firstIndex(of: $0) }
                switch direction {
                case .increment: selected = recorded[min(last, (current ?? last - 1) + 1)]
                case .decrement: selected = recorded[max(0, (current ?? last + 1) - 1)]
                @unknown default: break
                }
            }
            .padding(9).secondaryCard(radius: 10)
        }.padding(12).secondaryCard()
    }

    private func monthTitle(_ day: Date) -> String {
        let calendar = SecondaryDate.calendar
        return calendar.component(.day, from: day) <= 7 ? "\(calendar.component(.month, from: day))月" : ""
    }

    private func description(_ entries: [NativeWorkoutEntry]) -> String {
        if entries.isEmpty { return "当天无训练记录" }
        let values = [SecondaryMetric.volume, .sets, .minutes].compactMap { metric -> String? in
            let value = metric.value(in: entries)
            return value > 0 ? "\(statNumber(value)) \(metric.unit)" : nil
        }
        return values.isEmpty ? "已打卡，训练量未记录" : values.joined(separator: " · ")
    }

    private func cell(_ key: String, entries: [NativeWorkoutEntry]) -> some View {
        let volume = SecondaryMetric.volume.value(in: entries)
        let sets = SecondaryMetric.sets.value(in: entries)
        let minutes = SecondaryMetric.minutes.value(in: entries)
        let (amount, thresholds) = volume > 0 ? (volume, [500.0, 1_500, 3_000]) : sets > 0 ? (sets, [5, 10, 18]) : (minutes, [15, 30, 60])
        let level = amount > 0 ? 1 + thresholds.filter { amount >= $0 }.count : 0
        return Button { withAnimation(motion) { selected = key } } label: {
            RoundedRectangle(cornerRadius: 2).fill(Self.colors[level])
                .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(selected == key ? SpotterPalette.ink : SpotterPalette.line, lineWidth: 1))
                .frame(width: 14, height: 14)
        }.buttonStyle(.spotterPress).accessibilityLabel("\(key) · \(description(entries))")
    }
}

private struct SecondaryPerformance: View {
    let request: SecondaryStatistics.Request
    let entries: [NativeWorkoutEntry]
    let compared: [NativeWorkoutEntry]?
    @Binding var metric: Metric
    let onRecord: (NativeWorkoutEntry) -> Void
    @AppStorage(NativePreferenceKey.oneRepMax) private var oneRepMax = "epley"

    enum Metric: String, CaseIterable { case maximum = "1RM 估算", weight = "最大重量" }
    private struct Result: Identifiable {
        let id: String
        let title: String
        let day: String
        let value: Double
        let weight: Double
        let reps: Double
        let entry: NativeWorkoutEntry
    }

    private struct Key: Equatable {
        let request: SecondaryStatistics.Request
        let metric: Metric
        let formula: String
    }
    private final class Ranking {
        var key: Key?
        var current: [Result] = []
        var prior: [String: Result]?
    }
    @State private var saved = Ranking()

    /// 一年几百次训练算一遍要几十毫秒。统计、指标和 1RM 公式都没变时用上次算好的。
    private func ranking() -> Ranking {
        let key = Key(request: request, metric: metric, formula: oneRepMax)
        if saved.key != key {
            let linked = linkedIDs
            saved.prior = compared.map { results($0, linked: linked) }
            saved.current = results(entries, linked: linked).values.sorted { $0.value > $1.value }
            saved.key = key
        }
        return saved
    }

    var body: some View {
        let lifts = ranking()
        let prior = lifts.prior
        let current = lifts.current
        let gain = mostImproved(current, compared: prior)
        return VStack(alignment: .leading, spacing: 10) {
            Text("动作表现").font(.headline)
            SpotterSegments("动作表现指标", options: Metric.allCases, value: $metric, title: \.rawValue)
            if let gain {
                Button { onRecord(gain.lift.entry) } label: {
                    HStack(spacing: 7) {
                        Label(gain.lift.title, systemImage: "arrow.up.right").font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                        Spacer(minLength: 4)
                        Text("+\(statNumber(gain.delta)) kg").font(.subheadline.weight(.bold)).monospacedDigit().lineLimit(1)
                    }
                    .foregroundStyle(SpotterPalette.ink)
                    .padding(10).background(SpotterPalette.wash, in: RoundedRectangle(cornerRadius: 12))
                }.buttonStyle(.spotterPress)
                    .accessibilityHint("对比期进步最多，打开训练记录")
            }
            if current.isEmpty { SecondaryNotice(message: "此周期没有可计算的负重纪录。") }
            else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(Array(current.prefix(8))) { lift in
                        Button { onRecord(lift.entry) } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Label(lift.title, systemImage: "dumbbell").font(.caption.weight(.semibold)).lineLimit(2)
                                    Spacer(minLength: 1)
                                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).accessibilityHidden(true)
                                }
                                Text("\(statNumber(lift.value)) kg").font(.title3.weight(.heavy)).foregroundStyle(SpotterPalette.accent).monospacedDigit()
                                Text("\(statNumber(lift.weight)) kg × \(Int(lift.reps)) 次 · \(lift.day.suffix(5))").font(.caption2)
                                if let prior {
                                    Text(prior[lift.id].map { "对比期 \(statNumber($0.value)) kg" } ?? "对比期暂无记录").font(.caption2)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(9)
                            .background(SpotterPalette.wash.opacity(0.54), in: RoundedRectangle(cornerRadius: 11))
                        }
                        .buttonStyle(.spotterPress)
                        .accessibilityHint("查看这条训练记录")
                    }
                }
            }
            Text("重量统一换算为 kg。分侧记录按较重一侧统计个人纪录。").font(.caption2).foregroundStyle(SpotterPalette.muted)
        }.padding(12).secondaryCard()
    }

    private func mostImproved(_ current: [Result], compared: [String: Result]?) -> (lift: Result, delta: Double)? {
        guard let compared else { return nil }
        var best: (lift: Result, delta: Double)?
        for lift in current {
            guard let previous = compared[lift.id] else { continue }
            let difference = lift.value - previous.value
            if difference >= 0.1 && difference > (best?.delta ?? 0) {
                best = (lift, difference)
            }
        }
        return best
    }

    /// 同一个动作有的记录带动作库编号，有的只有名称（例如粘贴的计划）。名称只对应一个编号时算同一个动作，与训练历史一致。
    private var linkedIDs: [String: String] {
        var ids = [String: Set<String>]()
        for entry in entries + (compared ?? []) {
            for move in entry.session?.plan.exercises ?? [] where !move["catalogueId"].string.isEmpty {
                ids[NativeExerciseLabel(move, preservingNameQualifiers: true).name.lowercased(), default: []].insert(move["catalogueId"].string)
            }
        }
        return ids.compactMapValues { $0.count == 1 ? $0.first : nil }
    }

    private func results(_ records: [NativeWorkoutEntry], linked: [String: String]) -> [String: Result] {
        var result = [String: Result]()
        for entry in records {
            guard let session = entry.session else { continue }
            for (index, move) in session.plan.exercises.enumerated() where session.rows.indices.contains(index) {
                // 去掉「A1」这类编号再比较，同一个动作不会分成两张卡片。热身动作不计入。
                // 「（宽握）」这类说明保留，和训练历史一样分开比较。
                let label = NativeExerciseLabel(move, preservingNameQualifiers: true)
                guard !label.warmup, !NativeExerciseHistory.recordsAssistance(move) else { continue }
                let title = label.name
                let identifier = move["catalogueId"].string
                let key = identifier.isEmpty ? linked[title.lowercased()] ?? title.lowercased() : identifier
                let factor = move["unit"].string == "lb" ? 0.45359237 : 1
                for row in session.rows[index] where row["done"].bool && row["kind"].string != "warmup" && row["seconds"].number <= 0 {
                    for side in [row, row["right"]] {
                        let weight = side["weight"].number * factor
                        let reps = side["reps"].number
                        guard weight > 0, reps > 0, metric == .weight || reps <= 10 else { continue }
                        let value = metric == .weight || reps == 1 ? weight :
                            oneRepMax == "brzycki" ? weight * 36 / (37 - reps) : weight * (1 + reps / 30)
                        if value > (result[key]?.value ?? 0) {
                            result[key] = Result(id: key, title: title, day: entry.day, value: value, weight: weight, reps: reps, entry: entry)
                        }
                    }
                }
            }
        }
        return result
    }
}

@MainActor
private struct SecondaryHistory: View {
    @ObservedObject var store: NativeWorkoutStore
    let historyCache: SecondaryHistoryCache
    let partnerID: String?
    @Binding var month: Date
    @Binding var scope: Scope
    @Environment(\.spotterInteractionMotion) private var motion
    @EnvironmentObject private var remarks: NativeSocialRemarks
    @ScaledMetric(relativeTo: .caption) private var dateHeight: CGFloat = 29
    @ScaledMetric(relativeTo: .caption2) private var chipHeight: CGFloat = 25
    @State private var selection: Selection?
    @State private var draftOrder: [String]?
    @State private var savingOrder = false
    @State private var orderError: String?

    enum Scope: String, CaseIterable, Identifiable {
        case all = "全部", mine = "我的记录", partner = "搭子记录"
        var id: Self { self }
    }
    private enum Selection: Identifiable {
        case monthPicker, day(String), workout(NativeWorkoutEntry)
        enum Identity: Hashable {
            case monthPicker, day(String), workout(NativeWorkoutEntry.Key)
        }
        var id: Identity {
            switch self {
            case .monthPicker: return .monthPicker
            case .day(let day): return .day(day)
            case .workout(let entry): return .workout(entry.key)
            }
        }
    }

    private static let ownTone = SpotterPalette.color(0x476a42)
    private static let partnerTone = SpotterPalette.color(0x694b99)
    private let cardInset: CGFloat = 10
    private let sectionSpacing: CGFloat = 7
    private let navigationButtonSize: CGFloat = 44
    private let weekdayHeight: CGFloat = 19
    private let legendHeight: CGFloat = 44
    private let weekSpacing: CGFloat = 2

    private var owner: String { store.owner }
    private var partnerName: String { remarks.name(for: partnerID, fallback: store.partnerName) }
    private var visibleScope: Scope { partnerID == nil ? .mine : scope }

    private var grouped: [String: [NativeWorkoutEntry]] {
        var entries = visibleScope == .partner ? [] : store.logs
        if visibleScope != .mine { entries += store.partnerLogs }
        let first = spotterDay(gridStart)
        let last = spotterDay(gridEnd)
        var byDay = Dictionary(grouping: entries.filter { $0.day >= first && $0.day <= last }, by: \.day)
        for row in store.libraryRows where row["kind"].string == "history-order" {
            let day = row["id"].string
            if let entries = byDay[day] {
                byDay[day] = ordered(entries, by: row["entries"].array.map(\.string))
            }
        }
        return byDay
    }

    private var gridStart: Date { SecondaryDate.weekStart(month) }
    private var nextMonth: Date { SecondaryDate.shift(month, 1, component: .month) }
    private var gridEnd: Date { SecondaryDate.shift(gridStart, weeks * 7 - 1) }
    private var weeks: Int {
        (SecondaryDate.days(gridStart, through: SecondaryDate.shift(nextMonth, -1)) + 6) / 7
    }
    private var columns: [GridItem] { Array(repeating: GridItem(.flexible(minimum: 0), spacing: 3), count: 7) }

    var body: some View {
        let records = grouped
        let request = SecondaryHistoryCache.Request(from: spotterDay(gridStart), through: spotterDay(gridEnd), store: store)
        return VStack(spacing: 4) {
            SecondaryHistoryStatus(cache: historyCache, request: request, store: store)
            GeometryReader { size in
                let chrome = navigationButtonSize + weekdayHeight + legendHeight + cardInset * 2
                    + sectionSpacing * 3 + CGFloat(weeks - 1) * weekSpacing
                let minimumRowHeight = min(dateHeight, 38) + 4
                let minimumHeight = chrome + minimumRowHeight * CGFloat(weeks)
                let rowHeight = floor((max(size.size.height, minimumHeight) - chrome) / CGFloat(weeks))
                if size.size.height < minimumHeight {
                    ScrollView {
                        calendarCard(records, rowHeight: rowHeight)
                            .frame(minHeight: minimumHeight)
                    }
                } else {
                    calendarCard(records, rowHeight: rowHeight)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("训练月历")
        .task(id: request) { await historyCache.load(request, store: store) }
        .sheet(item: $selection, onDismiss: endOrdering) { selection in
            NavigationStack {
                switch selection {
                case .monthPicker:
                    SecondaryHistoryMonthPicker(month: month) {
                        goToMonth($0)
                        self.selection = nil
                    }
                case .day(let day): dayDetail(day)
                case .workout(let record): recordDetail(record).toolbar { closeAction }
                }
            }
            .presentationDragIndicator(.visible)
            .presentationDetents(selection.id == .monthPicker ? [.medium, .large] : [.large])
            .interactiveDismissDisabled(savingOrder)
        }
    }

    private func calendarCard(_ records: [String: [NativeWorkoutEntry]], rowHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: sectionSpacing) {
            monthHeader.frame(height: navigationButtonSize)
            LazyVGrid(columns: columns, spacing: 0) {
                ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) {
                    Text($0).font(.caption.weight(.semibold)).foregroundStyle(SpotterPalette.muted)
                        .lineLimit(1).minimumScaleFactor(0.65)
                        .frame(height: weekdayHeight)
                        .accessibilityLabel("星期\($0)")
                }
            }
            LazyVGrid(columns: columns, spacing: weekSpacing) {
                ForEach(0..<(weeks * 7), id: \.self) { index in
                    let date = SecondaryDate.shift(gridStart, index)
                    calendarCell(date, records: records[spotterDay(date), default: []],
                                 inside: date >= month && date < nextMonth, rowHeight: rowHeight)
                }
            }
            monthFooter(records)
        }
        .padding(cardInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .secondaryCard(radius: 20)
    }

    private var monthHeader: some View {
        let calendar = SecondaryDate.calendar
        let year = calendar.component(.year, from: month).formatted(.number.grouping(.never))
        let monthNumber = calendar.component(.month, from: month)
        return HStack(alignment: .center, spacing: 5) {
            Button { selection = .monthPicker } label: {
                HStack(spacing: 5) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text("\(year) 年").font(.subheadline.weight(.semibold)).foregroundStyle(SpotterPalette.muted)
                            Text("\(monthNumber) 月").font(.title2.weight(.heavy))
                        }.fixedSize(horizontal: true, vertical: false)
                        Text("\(year)/\(monthNumber)").font(.headline).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(SpotterPalette.muted)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: navigationButtonSize)
                .contentShape(Rectangle())
            }
            .buttonStyle(.spotterPress)
            .accessibilityLabel("选择月份")
            .accessibilityValue("\(year) 年 \(monthNumber) 月")
            .accessibilityIdentifier("history-month-selector")
            Spacer(minLength: 0)
            if partnerID != nil {
                SpotterMenuPicker("记录筛选", selection: $scope, options: Scope.allCases.map { ($0, $0.rawValue) }) {
                    Image(systemName: "line.3.horizontal.decrease")
                        .foregroundStyle(scope != .all ? SpotterPalette.accent : SpotterPalette.ink)
                }
            }
            monthStep("上个月", symbol: "chevron.left", direction: -1)
            monthStep("下个月", symbol: "chevron.right", direction: 1)
        }

    }

    private func goToMonth(_ date: Date) {
        withAnimation(motion) { month = SecondaryDate.monthStart(date) }
    }

    private func headerIcon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.subheadline.weight(.semibold))
            .foregroundStyle(SpotterPalette.ink)
            .frame(width: 22)
    }

    private func monthStep(_ label: String, symbol: String, direction: Int) -> some View {
        Button {
            goToMonth(SecondaryDate.shift(month, direction, component: .month))
        } label: {
            headerIcon(symbol)
        }
        .buttonStyle(.spotterControl)
        .accessibilityLabel(label)
    }

    private func monthFooter(_ records: [String: [NativeWorkoutEntry]]) -> some View {
        let start = spotterDay(month)
        let end = spotterDay(nextMonth)
        let monthlyRecords = records.filter { $0.key >= start && $0.key < end }.values
        let ownDays = monthlyRecords.filter { $0.contains { $0.owner == owner } }.count
        let partnerDays = monthlyRecords.filter { $0.contains { $0.owner != owner } }.count
        return HStack(spacing: 10) {
            if visibleScope != .partner { legend("我", days: ownDays, tone: Self.ownTone) }
            if partnerID != nil, visibleScope != .mine { legend(partnerName, days: partnerDays, tone: Self.partnerTone) }
            Spacer(minLength: 0)
            if month != SecondaryDate.monthStart(SecondaryDate.today) {
                Button { goToMonth(SecondaryDate.today) } label: {
                    Text("本月").font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                }
                .buttonStyle(.spotterControl)
                .accessibilityLabel("回到本月")
                .accessibilityIdentifier("history-current-month")
            }
        }
        .frame(height: legendHeight)
    }

    private func legend(_ name: String, days: Int, tone: Color) -> some View {
        HStack(spacing: 4) {
            Capsule().fill(tone).frame(width: 12, height: 7).accessibilityHidden(true)
            Text(name).font(.caption).foregroundStyle(SpotterPalette.muted)
                .lineLimit(1).minimumScaleFactor(0.65)
            if days > 0 {
                Text("\(days) 天").font(.caption2.weight(.semibold)).foregroundStyle(SpotterPalette.ink)
                    .lineLimit(1).minimumScaleFactor(0.65).layoutPriority(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name)本月有 \(days) 个打卡日")
    }

    private func calendarCell(_ date: Date, records: [NativeWorkoutEntry], inside: Bool, rowHeight: CGFloat) -> some View {
        let key = spotterDay(date)
        let isToday = key == spotterDay(SecondaryDate.today)
        let mine = records.filter { $0.owner == owner }
        let other = records.first { $0.owner != owner }
        let headerSize = min(dateHeight, max(18, rowHeight - 3))
        let chipSize = min(chipHeight, 25)
        let capacity = min(2, max(0, Int((rowHeight - headerSize - 4) / (chipSize + 2))))
        let previewOrder = if let own = mine.first, let other { [own, other] } else { Array(records.prefix(2)) }
        let previews = Array(previewOrder.prefix(capacity))
        let extra = records.count - previews.count
        let badgeSize = min(headerSize - 2, 28)
        let hasAbbreviatedChips = !records.isEmpty && previews.isEmpty
        let counts = [isToday ? "今天" : "", key, "\(records.count) 次打卡",
                      mine.isEmpty ? "" : "我 \(mine.count) 次",
                      other == nil ? "" : "\(partnerName) \(records.count - mine.count) 次"]
            .filter { !$0.isEmpty }.joined(separator: "，")
        return VStack(alignment: .leading, spacing: 2) {
            Rectangle().fill(SpotterPalette.line).frame(height: 1).accessibilityHidden(true)
            Button { selection = .day(key) } label: {
                VStack(spacing: 1) {
                    HStack(spacing: 1) {
                        Text(SecondaryDate.calendar.component(.day, from: date).formatted())
                            .font(.subheadline.weight(.bold)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.55)
                            .foregroundStyle(isToday ? .white : (inside ? SpotterPalette.ink : SpotterPalette.muted))
                            .frame(width: badgeSize, height: badgeSize)
                            .background(isToday ? SpotterPalette.color(0x375b3b) : .clear, in: Circle())
                        if extra > 0 {
                            Text(previews.isEmpty ? "\(extra)" : "+\(extra)")
                                .font(.caption2.weight(.bold)).monospacedDigit().minimumScaleFactor(0.50)
                                .foregroundStyle(Self.ownTone).lineLimit(1)
                        }
                    }
                    if hasAbbreviatedChips && rowHeight >= headerSize + 10 {
                        HStack(spacing: 3) {
                            if !mine.isEmpty { Circle().fill(Self.ownTone).frame(width: 5, height: 5) }
                            if other != nil { Circle().fill(Self.partnerTone).frame(width: 5, height: 5) }
                        }.accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: previews.isEmpty ? max(0, rowHeight - 3) : headerSize, alignment: .top)
                .contentShape(Rectangle())
            }
            .buttonStyle(.spotterPress)
            .accessibilityLabel(counts)
            ForEach(previews, id: \.key) { record in
                Button { selection = .workout(record) } label: {
                    Text(record.title).font(.caption2.weight(.bold)).lineLimit(2).minimumScaleFactor(0.85)
                        .padding(.horizontal, 3).frame(maxWidth: .infinity, alignment: .leading).frame(height: chipSize)
                        .foregroundStyle(.white)
                        .background(record.owner == owner ? Self.ownTone : Self.partnerTone, in: RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.spotterPress)
                .accessibilityLabel("\(record.title)，\(record.owner == owner ? "我" : partnerName)，\(key)")
            }
        }
        .frame(maxWidth: .infinity).frame(height: rowHeight, alignment: .topLeading)
    }

    @ToolbarContentBuilder
    private var closeAction: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("关闭") { selection = nil }
                .disabled(savingOrder)
        }
    }

    private func dayDetail(_ day: String) -> some View {
        let daily = grouped[day, default: []]
        let ownIDs = daily.filter { $0.owner == owner }.map(\.id)
        let shown = draftOrder.map { ordered(daily, by: $0) } ?? daily
        return ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if draftOrder != nil || (2...150).contains(ownIDs.count) {
                    HStack(spacing: 8) {
                        if let draftOrder {
                            Button(savingOrder ? "保存中…" : "保存排序") {
                                Task { await saveOrder(day, ids: draftOrder) }
                            }.buttonStyle(.spotterControl).disabled(savingOrder)
                            Button("取消排序", action: endOrdering)
                                .buttonStyle(.spotterControl).disabled(savingOrder)
                        } else {
                            Button("排序我的训练") { withAnimation(motion) { draftOrder = ownIDs } }.buttonStyle(.spotterControl)
                        }
                    }

                }
                if let orderError { SecondaryNotice(message: orderError, warning: true) }
                if daily.isEmpty {
                    if visibleScope != .mine, day < store.room["partnerCheckinsFrom"].string {
                        SecondaryNotice(message: visibleScope == .partner ? "搭子这一天的训练未公开。"
                                        : "你这一天没有训练记录，搭子的训练未公开。")
                    } else {
                        SecondaryNotice(message: visibleScope == .partner ? "搭子这一天还没有训练记录。" : "这一天还没有训练记录。")
                    }
                }
                ForEach(shown, id: \.key) { record in
                    HStack(spacing: 5) {
                        NavigationLink { recordDetail(record) } label: {
                            let mine = record.owner == owner
                            let category = record.data["plan"]["category"].string
                            SecondaryRow(title: record.title, detail: [mine ? "我" : partnerName, category, "\(record.durationMinutes) 分钟"]
                                .filter { !$0.isEmpty }.joined(separator: " · "), icon: "dumbbell", color: mine ? SpotterPalette.wash : secondaryLilac)
                                .secondaryCard()
                        }
                        .buttonStyle(.spotterPress)
                        .disabled(draftOrder != nil)
                        if record.owner == owner, let ids = draftOrder, let index = ids.firstIndex(of: record.id) {
                            orderButton(record, index: index, direction: -1, ids: ids)
                            orderButton(record, index: index, direction: 1, ids: ids)
                        }
                    }
                }
            }.secondaryPage()
        }
        .background(SpotterPalette.background)
        .navigationTitle("\(day.suffix(5)) 的打卡").navigationBarTitleDisplayMode(.inline)
        .toolbar { closeAction }
    }

    @ViewBuilder
    private func recordDetail(_ record: NativeWorkoutEntry) -> some View {
        let candidates = record.owner == owner ? store.logs : store.partnerLogs
        if let current = candidates.first(where: { $0.key == record.key }) {
            NativeWorkoutDetailView(store: store, entry: current)
        } else {
            SecondaryNotice(message: "这条训练记录已不可用。").padding()
        }
    }

    private func orderButton(_ record: NativeWorkoutEntry, index: Int, direction: Int, ids: [String]) -> some View {
        let target = index + direction
        let name = direction < 0 ? "上移" : "下移"
        return Button {
            guard ids.indices.contains(target) else { return }
            var updated = ids
            updated.swapAt(index, target)
            withAnimation(motion) { draftOrder = updated }
        } label: {
            headerIcon(direction < 0 ? "arrow.up" : "arrow.down")
        }
        .buttonStyle(.spotterControl)
        .accessibilityLabel("\(name) \(record.title)")
        .disabled(savingOrder || !ids.indices.contains(target))
    }

    private func ordered(_ entries: [NativeWorkoutEntry], by ids: [String]) -> [NativeWorkoutEntry] {
        guard !ids.isEmpty else { return entries }
        var ranks: [String: Int] = [:]
        for (index, id) in ids.enumerated() { ranks[id] = index }
        let own = entries.filter { $0.owner == owner }.sorted {
            ranks[$0.id, default: ids.count] < ranks[$1.id, default: ids.count]
        }
        var next = own.makeIterator()
        return entries.map { $0.owner == owner ? (next.next() ?? $0) : $0 }
    }

    private func saveOrder(_ day: String, ids: [String]) async {
        guard !savingOrder else { return }
        savingOrder = true
        orderError = nil
        defer { savingOrder = false }
        do {
            try await store.saveHistoryOrder(day: day, entryIDs: ids)
            endOrdering()
        } catch { orderError = error.localizedDescription }
    }

    private func endOrdering() {
        draftOrder = nil
        orderError = nil
    }
}

private struct SecondaryHistoryMonthPicker: View {
    @Environment(\.dismiss) private var dismiss
    @State private var year: Int
    @State private var monthNumber: Int
    private let years: ClosedRange<Int>
    let select: (Date) -> Void

    init(month: Date, select: @escaping (Date) -> Void) {
        let calendar = SecondaryDate.calendar
        let selectedYear = calendar.component(.year, from: month)
        let currentYear = calendar.component(.year, from: SecondaryDate.today)
        _year = State(initialValue: selectedYear)
        _monthNumber = State(initialValue: calendar.component(.month, from: month))
        years = min(1900, selectedYear)...max(currentYear + 1, selectedYear)
        self.select = select
    }

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 0) {
                Picker("年份", selection: $year) {
                    ForEach(years, id: \.self) {
                        Text("\($0, format: .number.grouping(.never)) 年").tag($0)
                    }
                }
                .frame(maxWidth: .infinity)
                .clipped()
                Picker("月份", selection: $monthNumber) {
                    ForEach(1...12, id: \.self) { Text("\($0) 月").tag($0) }
                }
                .frame(maxWidth: .infinity)
                .clipped()
            }
            .pickerStyle(.wheel)
            .frame(height: 180)
            .secondaryCard()

            Button("回到本月") { select(SecondaryDate.today) }
                .buttonStyle(.spotterControl)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SpotterPalette.background)
        .navigationTitle("跳转到月份")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("查看") {
                    if let month = SecondaryDate.calendar.date(from: DateComponents(year: year, month: monthNumber, day: 1)) {
                        select(month)
                    }
                }
                .accessibilityIdentifier("history-apply-month")
            }
        }
    }
}
