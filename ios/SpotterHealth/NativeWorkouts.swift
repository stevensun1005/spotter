import CryptoKit
import Foundation
import AudioToolbox
import Network
import SwiftUI
import UIKit

private enum NativeHomeHeaderLayout {
    static let scrollSpace = "spotter-home-scroll"
    static let navigationHeight: CGFloat = 46
    static let topPadding: CGFloat = 2
    static let bottomPadding: CGFloat = 4
    static let expandedHeight = navigationHeight + SpotterWeekDateStrip.expandedHeight + topPadding + bottomPadding

    static func compression(at offset: CGFloat, reduceMotion: Bool) -> CGFloat {
        let progress = min(max((offset - 12) / 92, 0), 1)
        return reduceMotion ? (progress >= 0.65 ? 1 : 0) : (progress * 32).rounded() / 32
    }
}

struct NativeHomeWorkoutFocus: Identifiable {
    let id = UUID()
    let planID: String
    let day: String
}

@MainActor
struct NativeWorkoutView: View {
    @ObservedObject var store: NativeWorkoutStore
    var openWorkout: () -> Void
    @Environment(\.spotterAccent) private var accent
    @EnvironmentObject private var remarks: NativeSocialRemarks
    var showsAllPlans = false
    /// 首页现在能不能接着打开上次没保存的编辑。正要打开链接、训练或欢迎页时为 false。
    var canRestoreDraft = true
    var openSettings: (() -> Void)? = nil
    var openNutrition: ((Date) -> Void)? = nil
    var openAllPlans: (() -> Void)? = nil
    var openStats: (() -> Void)? = nil
    var openCoach: (() -> Void)? = nil
    var openImport: (() -> Void)? = nil
    var openPrograms: (() -> Void)? = nil
    var floatingCoachClearance: CGFloat = 0
    var openFriends: (() -> Void)? = nil
    var homeDate: Binding<Date>? = nil
    var homeWorkoutFocus: Binding<NativeHomeWorkoutFocus?>? = nil
    var homeNutrition: ((Date, @escaping () -> Void) -> AnyView)? = nil
    var nutritionRing: ((Date) -> SpotterWeekDateStrip.Day)? = nil
    var refreshNutritionWeek: ((Date, Bool) async -> Void)? = nil
    @Environment(\.spotterInteractionMotion) private var motion
    @Environment(\.spotterGuide) private var guide
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var nutritionCollapsed = false
    @State private var homeHeaderCompression: CGFloat = 0
    @AppStorage(NativePreferenceKey.weeklyCheckins) private var showCheckins = true
    @AppStorage(NativePreferenceKey.planShortcut) private var showPlanShortcut = true
    @AppStorage(NativePreferenceKey.officialTemplates) private var showOfficialTemplates = true
    @State private var planDate = Date()
    @State private var trainingTab = "我的计划"
    @State private var completedPlans = false
    @StateObject private var catalogueBrowsing = NativeCatalogueBrowsingState()
    @State private var earlierHistoryAnchor: String?
    @State private var loadingEarlierHistory = false
    @State private var earlierHistoryFailed = false
    @State private var planEditor: NativePlanDraft?
    @State private var queuedPlanStart: NativePlanDraft?
    @State private var planScheduleAction: PlanScheduleAction?
    @State private var templateAction: NativeTemplateAction?
    @State private var planNotice: String?
    @State private var cataloguePlanMove: NativeCataloguePlanMove?
    @State private var queuedCatalogueDraft: NativePlanDraft?
    @State private var recordSheet: RecordSheet?
    @State private var showsInvitation = false
    @State private var showsCoaching = false
    @State private var draftToDiscard: NativeWorkoutEntry?
    @State private var draftToRestart: NativeWorkoutEntry?
    @State private var cheering = false
    @State private var cheerError: String?

    private enum PlanScheduleAction: Identifiable {
        case move(NativeWorkoutEntry), remove(NativeWorkoutEntry)

        var id: String {
            switch self {
            case .move(let plan): return "move:\(plan.id)"
            case .remove(let plan): return "remove:\(plan.id)"
            }
        }
    }

    private enum RecordSheet: Identifiable {
        case record(NativeWorkoutEntry), share(NativeWorkoutEntry), day(String, [NativeWorkoutEntry])
        case planMoves(NativeWorkoutEntry)
        case templateMoves(NativeJSON)

        var id: String {
            switch self {
            case .record(let entry): return "record:\(entry.owner):\(entry.id)"
            case .share(let entry): return "share:\(entry.owner):\(entry.id)"
            case .day(let day, _): return "day:\(day)"
            case .planMoves(let entry): return "planMoves:" + entry.id
            case .templateMoves(let template): return "templateMoves:" + template["id"].string
            }
        }
    }

    private var dateSelection: Binding<Date> { homeDate ?? $planDate }
    private var selectedDate: Date {
        get { dateSelection.wrappedValue }
        nonmutating set { dateSelection.wrappedValue = newValue }
    }
    private var selectedDay: String { NativeWorkoutSession.day(selectedDate) }
    /// 训练页没有选日期的地方，新建和安排都从今天开始。首页沿用正在看的日期。
    private var newPlanDay: String { showsAllPlans ? NativeWorkoutSession.day() : selectedDay }
    private var partnerDisplayName: String { remarks.name(for: store.partnerID, fallback: store.partnerName) }

    var body: some View {
        Group {
            if showsAllPlans {
                VStack(alignment: .leading, spacing: 9) {
                    trainingTabs
                        .padding(.horizontal, 14)
                        .padding(.top, 12)
                    if trainingTab == "动作库" {
                        NativeCatalogueBrowser(store: store, browsing: catalogueBrowsing, floatingCoachClearance: floatingCoachClearance) { entry in
                            cataloguePlanMove = NativeCataloguePlanMove(entry: entry)
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 5)
                    } else if showOfficialTemplates && trainingTab == "官方模板" {
                        NativeOfficialTemplates(store: store)
                    } else {
                        trainingOverview
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if trainingTab != "动作库", floatingCoachClearance > 0 {
                        Color.clear.frame(height: floatingCoachClearance).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
            } else {
                homeOverview
            }
        }
        .background(SpotterPalette.background)
        .foregroundStyle(SpotterPalette.ink)
        .tint(accent.tint)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: guide?.step) {
            guard showsAllPlans, guide?.step == .newPlan else { return }
            trainingTab = "我的计划"
            completedPlans = false
        }
        .onChange(of: showOfficialTemplates) { enabled in
            if !enabled && trainingTab == "官方模板" { trainingTab = "我的计划" }
        }
        .sheet(item: $recordSheet) { screen in
            switch screen {
            case .record(let entry):
                NavigationStack { recordDetail(entry, showsClose: true) }
                    .presentationDragIndicator(.visible)
            case .share(let entry):
                if entry.owner == store.owner, let current = store.logs.first(where: { $0.key == entry.key }) {
                    NativeWorkoutShareView(entry: current, logs: store.logs, owner: store.owner, displayName: store.viewerName,
                                           api: store.api, subjectFigure: store.anatomyVariant(for: current.owner),
                                           personalMuscles: store.personalMuscles(for: current.owner))
                }
            case .day(let day, let records):
                NavigationStack { dayDetails(day, records: records) }
                    .presentationDragIndicator(.visible)
            case .planMoves(let entry):
                NavigationStack { plannedDemonstrations(entry) }
                    .presentationDragIndicator(.visible)
            case .templateMoves(let template):
                NavigationStack { NativePersonalTemplatePreview(plan: NativePlan(raw: template["plan"]), store: store) }
                    .presentationDragIndicator(.visible)
            }
        }
        // 挂在整页上：接收完最后一份计划后，首页那一行会消失，教练页不能跟着关掉。
        .sheet(isPresented: $showsCoaching, onDismiss: { Task { await store.load() } }) {
            NavigationStack {
                NativeCoachingView(api: store.api, owner: store.owner)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { showsCoaching = false } } }
            }
        }
        .fullScreenCover(item: $planEditor, onDismiss: {
            guide?.advance(.planFields)
            if let queued = queuedPlanStart {
                queuedPlanStart = nil
                startEditedPlan(queued)
            }
        }) { draft in
            NavigationStack {
                NativePlanEditorPanel(store: store, draft: draft, saved: { day in
                    if draft.isTemplate {
                        if showsAllPlans { trainingTab = "个人模板" }
                        planNotice = "模板已保存"
                    } else {
                        trainingTab = "我的计划"
                        completedPlans = false
                        if let date = nativePlanDate(day) { selectedDate = date }
                    }
                }, start: { queuedPlanStart = $0 })
            }
        }
        .task(id: canRestoreDraft) {
            // 编辑到一半时 App 被系统结束，下次打开首页就接着编辑。
            guard canRestoreDraft, !showsAllPlans, planEditor == nil else { return }
            // 等弹层完全收起再取。取出时会删掉文件，这之前文件一直留在本机。
            repeat {
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            } while UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
                .contains { $0.rootViewController?.presentedViewController != nil }
            guard planEditor == nil, let draft = NativePlanDraftRecovery.take(store) else { return }
            planEditor = draft
        }
        .sheet(item: $planScheduleAction) { action in
            switch action {
            case .move(let plan):
                NativePlanMoveSheet(store: store, entry: plan) { receipt in
                    // 从「待调整训练」移动时留在今天，方便接着处理其他错过的计划。
                    if plan.day == selectedDay, let date = nativePlanDate(receipt.date) { selectedDate = date }
                    planNotice = receipt.moved > 1 ? "已顺延 \(receipt.moved) 节训练" : "训练已移到\(shortDay(receipt.date))"
                }
            case .remove(let plan):
                NativePlanDeleteSheet(store: store, entry: plan) { planNotice = "计划已删除" }
            }
        }
        .sheet(item: $templateAction) { action in
            NativeTemplateActionSheet(store: store, action: action) { planNotice = $0 }
        }
        .task(id: planNotice) {
            guard planNotice != nil else { return }
            do { try await Task.sleep(for: .seconds(4)) }
            catch { return }
            planNotice = nil
        }
        .sheet(item: $cataloguePlanMove, onDismiss: openQueuedCataloguePlan) { pending in
            NativeCataloguePlanPicker(store: store, move: pending) { plan in
                editCataloguePlan(pending.entry, in: plan)
            }
        }
        .alert(draftToDiscard?.key == store.active?.key ? "删除本次训练？" : "删除训练草稿？", isPresented: Binding(
            get: { draftToDiscard != nil },
            set: { if !$0 { draftToDiscard = nil } }
        ), presenting: draftToDiscard) { entry in
            Button(entry.key == store.active?.key ? "删除本次训练" : "删除草稿", role: .destructive) {
                withAnimation(motion) { _ = store.discardDraft(entry) }
            }
            Button("取消", role: .cancel) {}
        } message: { entry in
            Text("「\(entry.title)」的计时、组次和心得将删除。已排的计划会保留，以前的打卡也会保留。")
        }
        .confirmationDialog("重新开始训练？", isPresented: Binding(
            get: { draftToRestart != nil },
            set: { if !$0 { draftToRestart = nil } }
        ), titleVisibility: .visible, presenting: draftToRestart) { entry in
            Button("重新开始", role: .destructive) {
                if store.restartPausedWorkout(entry) { openWorkout() }
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("将清空本次计时、组次和心得，保留训练项目并从零计时。已排的计划会保留。")
        }
        .task(id: (homeWeekDates.first.map { spotterDay($0) } ?? selectedDay) + (store.recentHistoryStart ?? "")) {
            guard !showsAllPlans, let start = homeWeekDates.first, let end = homeWeekDates.last else { return }
            // The check-in history also needs the six days before the earliest selectable day.
            let earliest = Calendar.current.date(byAdding: .day, value: -6, to: start) ?? start
            await store.loadOlderHistoryIfNeeded(from: spotterDay(earliest), through: spotterDay(end))
        }
        .task(id: nutritionRing == nil ? nil : homeWeekDates.first) {
            guard !showsAllPlans else { return }
            await refreshNutritionWeek?(selectedDate, false)
        }
    }

    private var trainingOverview: some View {
        ScrollView { overviewContent(topPadding: 7) }
            .animation(motion, value: planNotice != nil)
            .refreshable { await store.load() }
    }

    private var homeOverview: some View {
        ScrollViewReader { scroll in
            homeScrollSurface
            .overlay(alignment: .top) {
                homeDateHeader(compression: homeHeaderCompression) {
                    setNutritionCollapsed(false)
                    withAnimation(motion) { scroll.scrollTo("spotter-home-top", anchor: .top) }
                }
            }
            .onChange(of: selectedDay) { _ in
                if homeHeaderCompression < 0.65 { scroll.scrollTo("spotter-home-top", anchor: .top) }
            }
            .task(id: focusedHomeWorkout?.id) {
                guard let focus = focusedHomeWorkout else { return }
                await Task.yield()
                guard !Task.isCancelled, focusedHomeWorkout?.id == focus.id else { return }
                withAnimation(motion) { scroll.scrollTo("spotter-home-plan-\(focus.planID)", anchor: .center) }
                homeWorkoutFocus?.wrappedValue = nil
            }
            .animation(motion, value: planNotice != nil)
            .refreshable {
                let date = selectedDate
                async let workout: Void = store.load()
                await refreshNutritionWeek?(date, true)
                await workout
            }
        }
    }

    private var focusedHomeWorkout: NativeHomeWorkoutFocus? {
        guard let focus = homeWorkoutFocus?.wrappedValue, focus.day == selectedDay,
              store.plansByKey[.init(owner: store.owner, id: focus.planID)]?.day == focus.day,
              !store.hasCompletedPlan(id: focus.planID) else { return nil }
        return focus
    }

    @ViewBuilder private var homeScrollSurface: some View {
        let reduceMotion = motion == nil
        let scroll = ScrollView {
            VStack(spacing: 0) {
                let anchor = Color.clear.frame(height: NativeHomeHeaderLayout.expandedHeight)
                    .id("spotter-home-top")
                    .accessibilityHidden(true)
                if #available(iOS 18.0, *) {
                    anchor
                } else {
                    anchor.onGeometryChange(for: CGFloat.self) { geometry in
                        NativeHomeHeaderLayout.compression(at: -geometry.frame(in: .named(NativeHomeHeaderLayout.scrollSpace)).minY,
                                                          reduceMotion: reduceMotion)
                    } action: { homeHeaderCompression = $0 }
                }
                overviewContent(topPadding: 4)
            }
        }
        if #available(iOS 18.0, *) {
            scroll.onScrollGeometryChange(for: CGFloat.self) { geometry in
                NativeHomeHeaderLayout.compression(at: geometry.contentOffset.y + geometry.contentInsets.top,
                                                     reduceMotion: reduceMotion)
            } action: { _, compression in homeHeaderCompression = compression }
        } else {
            scroll.coordinateSpace(name: NativeHomeHeaderLayout.scrollSpace)
        }
    }

    private func overviewContent(topPadding: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if let planNotice {
                Label(planNotice, systemImage: "checkmark.circle")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(SpotterPalette.muted)
                    .accessibilityAddTraits(.updatesFrequently)
                    .transition(.opacity)
            }
            if showsAllPlans { trainingLanding } else { todayLanding }
            if showsAllPlans, !store.pendingCheckins.isEmpty || store.pendingDraftRemovalCount > 0 { pendingCard }
            if let message = store.errorMessage {
                Button { Task { await store.load() } } label: {
                    Label(message, systemImage: "arrow.clockwise").font(.footnote).foregroundStyle(SpotterPalette.muted)
                }.buttonStyle(.spotterTextPress)
            }
        }
        .padding(.horizontal, 14).padding(.top, topPadding).padding(.bottom, 26)
    }

    @ViewBuilder private var todayLanding: some View {
        let today = NativeWorkoutSession.day()
        let schedule = store.scheduleIndex
        let dayPlans = schedule.pendingByDay[selectedDay, default: []]
            .sorted { ($0.owner == store.owner ? 0 : 1) < ($1.owner == store.owner ? 0 : 1) }
        let scheduledCompletions = schedule.plansByDay[selectedDay, default: []].compactMap { plan in
            let matches = schedule.completions[plan.key, default: []]
            return matches.contains { $0.day == selectedDay } ? nil : matches.first
        }
        let dayRecords = (schedule.recordsByDay[selectedDay, default: []] + scheduledCompletions).sorted(by: newestRecord)
        if let openNutrition, !showsCollapsedNutrition { nutritionPanel { openNutrition(selectedDate) } }
        if selectedDay == today, !store.pendingCheckins.isEmpty || store.pendingDraftRemovalCount > 0 { pendingCard }
        HStack {
            Text(selectedDay == today ? "今日训练" : "\(shortDay(selectedDay))的训练")
                .spotterText(18, .bold)
            Spacer()
            Button { openAllPlans?() } label: {
                Label("全部计划", systemImage: "chevron.right")
                    .labelStyle(.titleAndIcon).spotterText(15, .semibold)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }.buttonStyle(.spotterPress).foregroundStyle(accent.tint)
        }
        // The surrounding stack leaves room for the plan button's touch target.
        .padding(.vertical, -6)
        if selectedDay == today {
            if let active = store.active { draftRow(active, current: true) }
            ForEach(store.drafts) { entry in draftRow(entry, current: false) }
        }
        if !dayPlans.isEmpty {
            VStack(spacing: 8) {
                ForEach(dayPlans, id: \.key) { homePlanCard($0) }
            }
        } else if dayRecords.isEmpty && (selectedDay != today || store.active == nil) {
            compactUnscheduledDay
        }
        if !dayRecords.isEmpty { completedRows(dayRecords) }
        if selectedDay == today {
            let overdue = store.plans.filter { $0.day < today && store.canMovePlan($0) }
                .sorted { ($0.day, $0.updated, $0.id) > ($1.day, $1.updated, $1.id) }
            NativeMissedPlansCard(plans: overdue) { planScheduleAction = .move($0) }
            if store.waitingCoachPlans > 0 { coachPlansRow }
        }
        if openFriends != nil { partnerCard }
        if showCheckins { weeklyCheckins }
        if showPlanShortcut {
            Button { openCoach?() } label: {
                HStack(spacing: 12) {
                    tile("sparkles", color: Color(red: 0.57, green: 0.45, blue: 0.78))
                    VStack(alignment: .leading, spacing: 4) { Text("添加计划").spotterText(16, .bold); Text("用 AI 起草训练计划").spotterText(13).foregroundStyle(SpotterPalette.muted) }
                    Spacer(); Image(systemName: "chevron.right").foregroundStyle(SpotterPalette.muted)
                }.padding(15).spotterCard()
            }.buttonStyle(.spotterPress)
        }
    }

    @ViewBuilder private var settingsButton: some View {
        if let openSettings {
            Button(action: openSettings) {
                Image(systemName: "gearshape").font(.body.weight(.semibold))
                    .frame(width: 44, height: 44).contentShape(Circle())
                    .spotterGlass(in: Circle(), tint: accent.selection.opacity(0.5), interactive: motion != nil)
            }.buttonStyle(.spotterGlassPress).accessibilityLabel("设置")
        }
    }

    private var compactUnscheduledDay: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(store.hasReadOverview ? "这天还没有安排" : store.isLoading ? "正在读取训练计划" : "训练计划还没读到", systemImage: "calendar")
                .font(.subheadline).foregroundStyle(SpotterPalette.muted)
            if let next = store.nextPlan(after: selectedDay), let date = nativePlanDate(next.day) {
                Button {
                    selectedDate = date
                } label: {
                    HStack(spacing: 8) {
                        Text("下次 · \(shortDay(next.day))").font(.caption.weight(.semibold)).foregroundStyle(accent.tint)
                        Text(next.displayTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(accent.tint)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.spotterPress).accessibilityLabel("下次训练 \(shortDay(next.day)) \(next.displayTitle)")
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 13).padding(.vertical, 11).spotterCard(radius: 14)
    }

    private var showsCollapsedNutrition: Bool {
        nutritionCollapsed && guide?.step != .mainMeal && guide?.step.presentation != .mealEditor
    }

    private func nutritionPanel(_ open: @escaping () -> Void) -> some View {
        Group {
            if let homeNutrition { homeNutrition(selectedDate) { setNutritionCollapsed(true) } }
            else {
                HStack {
                    Spacer(minLength: 0)
                    NativeHomeNutritionDetailsButton(action: open)
                    NativeHomeNutritionToggleButton { setNutritionCollapsed(true) }
                }.padding(12).spotterCard()
            }
        }
        .transition(.offset(y: -8).combined(with: .opacity))
    }

    private func setNutritionCollapsed(_ collapsed: Bool) {
        withAnimation(motion) { nutritionCollapsed = collapsed }
    }

    /// 搭子发来、还没回复的下一次训练邀约。旧服务端不返回它。
    private var invitationDate: Date? {
        let starts = store.room["invitation"]["startsAt"].number / 1_000
        return starts > Date.now.timeIntervalSince1970 ? Date(timeIntervalSince1970: starts) : nil
    }

    private var coachPlansRow: some View {
        Button { showsCoaching = true } label: {
            HStack(spacing: 9) {
                tile("graduationcap", size: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text("教练发来 \(store.waitingCoachPlans) 份计划").spotterText(15, .bold)
                    Text("预览并接收后加入你的日历").font(.caption).foregroundStyle(SpotterPalette.muted)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").accessibilityHidden(true)
            }.padding(14).contentShape(Rectangle()).spotterCard()
        }.buttonStyle(.spotterPress)
    }

    private var partnerCard: some View {
        let day = selectedDay
        let isToday = day == spotterDay()
        let partnerDay = store.partnerLogs.filter { $0.day == day }
        let latest = store.partnerLogs.filter { $0.day <= day }.sorted(by: newestRecord).first
        let mine = store.logs.contains { $0.day == day }
        let partner = !partnerDay.isEmpty || store.room["partnerCheckins"].array.contains {
            $0["date"].string == day && $0["count"].number > 0
        }
        let lastDay = store.room["partnerCheckins"].array
            .filter { $0["count"].number > 0 }
            .map { $0["date"].string }
            .filter { !$0.isEmpty && $0 <= day }
            .max()
        let sentCheer = store.entries.contains { $0.kind == "cheer" && $0.owner == store.owner && $0.day == day }
        // 先比日期文字，时差最多差一天。加油记录会一直积累，逐条解析时间会拖慢首页滑动。
        let nearby = Set([-1, 0, 1].compactMap { offset in
            Calendar.current.date(byAdding: .day, value: offset, to: selectedDate).map { NativeWorkoutSession.day($0) }
        })
        let receivedCheer = isToday && store.entries.contains { entry in
            guard entry.kind == "cheer", entry.owner == store.partnerID,
                  nearby.contains(String(entry.updated.prefix(10))) else { return false }
            return localRecordDay(entry.updated) == day
        }
        let connected = !store.partnerID.isEmpty
        let canSeePartner = store.room["partnerTrainingShared"] != .bool(false)
        return VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 9) {
                tile("person.2", size: 36)
                Text(isToday ? "今日搭子打卡" : "\(shortDay(day))的搭子打卡").spotterText(17, .bold)
                Spacer()
                if connected && canSeePartner {
                    Text("\((mine ? 1 : 0) + (partner ? 1 : 0)) / 2 已打卡")
                        .spotterText(12, .semibold).foregroundStyle(SpotterPalette.muted)
                }
            }
            HStack(spacing: 12) {
                member("我", avatarName: store.viewerName, id: store.owner, checked: mine, connected: true, purple: false)
                    .accessibilityElement(children: .combine)
                    .accessibilityValue(mine ? "已打卡" : "未打卡")
                    .accessibilityIdentifier("spotter-home-checkin-self")
                member(partnerDisplayName, avatarName: partnerDisplayName, id: connected ? store.partnerID : nil, checked: canSeePartner && partner,
                       connected: connected, purple: true, statusOverride: canSeePartner ? nil : "打卡未公开")
            }
            if isToday, connected, let invited = invitationDate {
                Button { showsInvitation = true } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("搭子约你训练 · 待回复").font(.caption).foregroundStyle(SpotterPalette.muted)
                            Text(invited, format: .dateTime.month().day().weekday().hour().minute()).font(.subheadline.weight(.bold))
                        }
                        Spacer()
                        Image(systemName: "chevron.right").accessibilityHidden(true)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.spotterPress)
                    .accessibilityHint("接受或婉拒这次邀约")
            }
            if canSeePartner, let latest, latest.day >= (lastDay ?? "") {
                let showsDay = latest.day == day && partnerDay.count > 1
                Button { recordSheet = showsDay ? .day(day, partnerDay) : .record(latest) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("搭子最近打卡 · \(shortDay(latest.day))").font(.caption).foregroundStyle(SpotterPalette.muted)
                            Text(latest.displayTitle).font(.subheadline.weight(.bold))
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.spotterPress)
                    .accessibilityHint(showsDay ? "查看当天的全部搭子打卡" : "查看训练记录")
            } else if canSeePartner, let lastDay {
                Text("搭子最近打卡 · \(shortDay(lastDay))").font(.caption).foregroundStyle(SpotterPalette.muted)
            }
            if isToday, receivedCheer {
                Label("搭子今天给你加油了", systemImage: "flame").font(.subheadline).foregroundStyle(SpotterPalette.caution)
            }
            HStack(spacing: 8) {
                Button { openFriends?() } label: {
                    Label(connected ? "看搭子打卡" : "连接训练搭子", systemImage: connected ? "person.2" : "link")
                        .font(.subheadline.weight(.bold)).frame(maxWidth: .infinity)
                }.buttonStyle(SpotterNativeButtonStyle(primary: !connected))
                if isToday, connected {
                    Button {
                        Task {
                            cheering = true; cheerError = nil
                            defer { cheering = false }
                            do { try await store.cheer() }
                            catch { cheerError = error.localizedDescription }
                        }
                    } label: {
                        Label(sentCheer ? "今天已加油" : "给搭子加油", systemImage: sentCheer ? "checkmark" : "flame")
                            .font(.subheadline.weight(.bold)).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(SpotterNativeButtonStyle(primary: true))
                    .disabled(cheering || sentCheer)
                }
            }
            if isToday, let cheerError { Text(cheerError).font(.caption).foregroundStyle(SpotterPalette.muted) }
        }.padding(14).spotterCard()
            .sheet(isPresented: $showsInvitation, onDismiss: { Task { await store.load() } }) {
                SecondaryBuddyAppointments(api: store.api, owner: store.owner, buddyID: store.partnerID, buddyName: partnerDisplayName)
            }
    }

    private func member(_ name: String, avatarName: String, id: String?, checked: Bool, connected: Bool, purple: Bool,
                        statusOverride: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 7) {
                NativePersonAvatar(id: id, name: avatarName, size: 32, appearance: .init(
                    foreground: SpotterPalette.deep, background: purple ? SpotterPalette.color(0xe8def7) : accent.fill,
                    fallbackIcon: connected ? nil : "person", outlined: false
                ))
                Text(name).spotterText(14, .bold).lineLimit(1)
            }
            Label(statusOverride ?? (connected ? (checked ? "已打卡" : store.isLoading ? "同步中" : "未打卡") : "未连接"), systemImage: checked ? "checkmark" : "circle")
                .spotterText(12, .semibold).foregroundStyle(checked ? SpotterPalette.accent : SpotterPalette.muted)
                .lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .topLeading).padding(11)
            .background(purple ? SpotterPalette.adaptive(0xf4effa, 0x372c45) : SpotterPalette.wash.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
    }

    private func homeDateHeader(compression: CGFloat, restoreNutrition: @escaping () -> Void) -> some View {
        let bounds = homeDateBounds
        let calendar = Calendar(identifier: .gregorian)
        let date = calendar.startOfDay(for: selectedDate)
        let schedule = store.scheduleIndex
        let expansion = 1 - compression
        let condensed = compression >= 0.65
        let navigationHeight = NativeHomeHeaderLayout.navigationHeight * expansion
        let showRestore = openNutrition != nil && showsCollapsedNutrition
        return VStack(spacing: 0) {
            if condensed {
                Color.clear.frame(height: navigationHeight)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            } else {
                HStack(spacing: 6) {
                    if showRestore {
                        NativeHomeNutritionToggleButton(isCollapsed: true, action: restoreNutrition)
                            .transition(.scale(scale: 0.8).combined(with: .opacity))
                    } else {
                        Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
                    }
                    Spacer(minLength: 0)
                    SpotterWeekNavigation(selection: selectedDate, calendarLabel: "首页日期",
                                          canGoBack: date > bounds.lowerBound,
                                          canGoForward: date < calendar.startOfDay(for: bounds.upperBound),
                                          compactDays: true, onMove: shiftHomeDay,
                                          onReturnToToday: calendar.isDateInToday(date) ? nil : { selectedDate = .now })
                    Spacer(minLength: 0)
                    settingsButton
                }
                .frame(height: navigationHeight, alignment: .top)
                .mask(alignment: .top) {
                    Rectangle().padding(.horizontal, -14)
                        .padding(.top, -12).padding(.bottom, -5 * expansion)
                }
                .opacity(max(0, 1 - compression * 1.5))
                .contentShape(Rectangle())
            }

            SpotterWeekDateStrip(days: homeWeekDates.map { homeProgressDay($0, schedule: schedule) },
                                 selection: selectedDate, compression: compression) { selectedDate = $0 }
                .padding(.horizontal, 4 * expansion)
                .background {
                    Color.clear.spotterCard(radius: 18)
                        .opacity(expansion)
                        .allowsHitTesting(false)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("spotter-home-week-strip")
        }
        .padding(.horizontal, 14)
        .padding(.top, NativeHomeHeaderLayout.topPadding)
        .padding(.bottom, NativeHomeHeaderLayout.bottomPadding)
        .background {
            SpotterPalette.background.opacity(expansion)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
        }
        .background {
            if compression > 0 { homeHeaderBackdrop(compression: compression) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("spotter-home-date-header")
    }

    private func homeHeaderBackdrop(compression: CGFloat) -> some View {
        let fadeHeight = 48 * compression
        return Rectangle().fill(.regularMaterial)
            .overlay { SpotterPalette.background.opacity(0.40) }
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: fadeHeight)
                }
            }
            .padding(.bottom, -fadeHeight)
            .opacity(compression)
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var homeDateBounds: ClosedRange<Date> {
        let calendar = Calendar(identifier: .gregorian)
        let lower = calendar.date(from: DateComponents(year: 1900, month: 1, day: 1)) ?? .distantPast
        let upper = calendar.date(from: DateComponents(year: 2100, month: 12, day: 31, hour: 23, minute: 59)) ?? .distantFuture
        return lower...upper
    }

    private func homeProgressDay(_ date: Date, schedule: NativeWorkoutScheduleIndex) -> SpotterWeekDateStrip.Day {
        let training = homeTrainingProgress(on: spotterDay(date), schedule: schedule)
        let nutrition = nutritionRing?(date)
        let status = "训练，\(training.status)。" + (nutrition.map { "饮食，\($0.accessibilityStatus)。" } ?? "")
        return .init(date: date, progress: training.progress, accessibilityStatus: status,
                     isEnabled: homeDateBounds.contains(date), secondaryProgress: nutrition?.progress)
    }

    private var homeWeekDates: [Date] {
        SpotterWeekDateStrip.dates(containing: selectedDate)
    }

    private func homeTrainingProgress(on day: String, schedule: NativeWorkoutScheduleIndex) -> (progress: Double, status: String) {
        let planCount = Set(schedule.plansByDay[day, default: []].lazy.filter { $0.owner == store.owner }.map(\.key)).count
        if planCount > 0 {
            let pendingCount = Set(schedule.pendingByDay[day, default: []].lazy.filter { $0.owner == store.owner }.map(\.key)).count
            let completed = planCount - pendingCount
            return (Double(completed) / Double(planCount), "已完成 \(completed)/\(planCount) 项训练")
        }
        let checkedIn = schedule.recordsByDay[day, default: []].contains { $0.owner == store.owner }
        return (checkedIn ? 1 : 0, checkedIn ? "已训练" : "没有安排训练")
    }

    private func shiftHomeDay(_ days: Int) {
        guard let next = Calendar.current.date(byAdding: .day, value: days, to: selectedDate) else { return }
        let bounds = homeDateBounds
        selectedDate = min(max(next, bounds.lowerBound), bounds.upperBound)
    }

    private func homePlanCard(_ entry: NativeWorkoutEntry) -> some View {
        let plan = NativePlan(raw: entry.data)
        let video = entry.data["video"].string.isEmpty ? nil : URL(string: entry.data["video"].string)
        let category = plan.category.isEmpty ? "训练计划" : plan.category
        let meta = [entry.owner == store.owner ? "" : "搭子共享", category,
                    plan.exercises.isEmpty ? "" : "\(plan.exercises.count) 个动作",
                    entry.durationMinutes > 0 ? "\(entry.durationMinutes) 分钟" : ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        let large = dynamicTypeSize.isAccessibilitySize
        let buttons = large ? AnyLayout(VStackLayout(spacing: 7)) : AnyLayout(HStackLayout(spacing: 7))
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                tile(video == nil ? "dumbbell" : "play.rectangle", size: 36)
                VStack(alignment: .leading, spacing: 4) {
                    Text(plan.displayTitle).font(.subheadline.weight(.bold))
                        .lineLimit(large ? 2 : 1).minimumScaleFactor(0.8)
                    Text(meta).font(.caption).foregroundStyle(SpotterPalette.muted)
                        .lineLimit(large ? 3 : 1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
                if entry.owner == store.owner {
                    SpotterMenu { planActions(entry) } label: {
                        Image(systemName: "ellipsis").font(.subheadline.bold())
                    }
                    .accessibilityLabel("训练操作 " + entry.displayTitle)
                }
            }
            .frame(minHeight: 44)
            buttons {
                Button {
                    store.start(plan: plan, id: entry.id)
                    openWorkout()
                } label: {
                    Label("开始训练", systemImage: "play.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(SpotterNativeButtonStyle(primary: true))
                .disabled(store.active != nil || store.isBusy)
                if entry.owner == store.owner, !plan.exercises.isEmpty {
                    Button { recordSheet = .planMoves(entry) } label: {
                        Label("动作演示", systemImage: "play.rectangle").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(SpotterNativeButtonStyle(primary: false))
                    .accessibilityIdentifier("plan-exercise-demonstrations")
                } else if let video {
                    Link(destination: video) {
                        Label("跟练视频", systemImage: "play.rectangle").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(SpotterNativeButtonStyle(primary: false))
                }
            }
            .font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(10).spotterCard(radius: 16)
        .id("spotter-home-plan-\(entry.id)")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("spotter-home-plan-\(entry.id)")
    }

    private func plannedDemonstrations(_ entry: NativeWorkoutEntry) -> some View {
        ScrollView {
            planMovementRows(entry) { index, move in
                NavigationLink {
                    NativeExerciseProgressView(store: store, move: move)
                } label: {
                    planMovementRow(index, move: move, showsDemo: true)
                }
                .buttonStyle(.spotterPress)
                .accessibilityHint("打开动作详情，查看可用演示")
                .accessibilityIdentifier("plan-exercise-demo-\(index)")
            }
            .spotterCard()
            .padding(14)
        }
        .background(SpotterPalette.background)
        .foregroundStyle(SpotterPalette.ink)
        .navigationTitle("动作演示")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("关闭") { recordSheet = nil } }
        }
    }

    private func planMovementRows<Row: View>(_ entry: NativeWorkoutEntry,
                                             @ViewBuilder row: @escaping (Int, NativeJSON) -> Row) -> some View {
        let exercises = entry.data["exercises"].array
        return LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(exercises.enumerated()), id: \.offset) { index, move in
                row(index, move)
                if index < exercises.count - 1 {
                    Divider().overlay(SpotterPalette.line).padding(.horizontal, 14)
                }
            }
        }
    }

    private func planMovementRow(_ index: Int, move: NativeJSON, showsDemo: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(move["sourceSlot"].string.isEmpty ? "\(index + 1)" : move["sourceSlot"].string)
                .spotterText(13, .bold)
                .frame(width: 34, height: 30)
                .background(SpotterPalette.wash, in: RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(move["name"].string).spotterText(15, .bold)
                Text(prescription(move)).spotterText(13).foregroundStyle(SpotterPalette.muted)
                if !move["cue"].string.isEmpty {
                    Text(move["cue"].string).spotterText(12).foregroundStyle(SpotterPalette.muted)
                }
            }
            Spacer(minLength: 0)
            if showsDemo {
                Label("演示", systemImage: "play.rectangle")
                    .spotterText(12, .semibold)
                    .foregroundStyle(accent.tint)
                    .fixedSize()
                    .frame(minHeight: 30)
            }
        }
        .frame(minHeight: 44, alignment: .topLeading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    @ViewBuilder private func draftRow(_ entry: NativeWorkoutEntry, current: Bool) -> some View {
        let running = current && entry.session?.isRunning == true
        let row = HStack(spacing: 10) {
            tile("clock", size: 34)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title).spotterText(14, .bold)
                Text("\(entry.session?.completedSets ?? 0) 组完成 · \(current ? (running ? "进行中" : "计时已暂停") : "训练草稿")")
                    .font(.caption).foregroundStyle(SpotterPalette.muted)
            }
            Spacer(minLength: 0)
            if !running {
                SpotterMenu {
                    if current {
                        Button("重新开始", systemImage: "arrow.counterclockwise") { draftToRestart = entry }
                            .accessibilityIdentifier("workout-draft-restart")
                    }
                    Button(current ? "删除本次训练" : "删除训练草稿", systemImage: "trash", role: .destructive) { draftToDiscard = entry }
                        .accessibilityIdentifier("workout-draft-delete")
                } label: {
                    Image(systemName: "ellipsis").font(.body.weight(.semibold))
                        .frame(width: 22, height: 22)
                }.accessibilityLabel("训练草稿操作 \(entry.title)")
            }
            Button(current && !running ? "打开" : "继续") {
                if !current { store.resume(entry) }
                openWorkout()
            }
                .buttonStyle(SpotterNativeButtonStyle(primary: false)).disabled(!current && store.active != nil)
        }
            .padding(12)
            .spotterCard()
            .contentShape(Rectangle())
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(current ? "workout-current-draft-row" : "workout-draft-row-\(entry.id)")
        if running {
            row
        } else {
            NativeDraftSwipeRow(onDelete: { draftToDiscard = entry }) {
                row
                    .foregroundStyle(SpotterPalette.ink)
                    .tint(accent.tint)
            }
        }
    }

    private func planRows(_ entries: [NativeWorkoutEntry]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(entries, id: \.key) { entry in
                let plan = NativePlan(raw: entry.data)
                HStack(spacing: 9) {
                    tile(isFollowAlong(entry.data) ? "play.rectangle" : "dumbbell", size: 34)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(plan.displayTitle).spotterText(14, .bold).lineLimit(2)
                        Text([entry.owner == store.owner ? "" : "搭子共享", shortDay(entry.day), plan.weekDay, plan.category,
                              entry.durationMinutes > 0 ? "\(entry.durationMinutes) 分钟" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                            .spotterText(12).foregroundStyle(SpotterPalette.muted)
                    }
                    Spacer(minLength: 0)
                    Button("开始") { store.start(plan: plan, id: entry.id); openWorkout() }
                        .buttonStyle(SpotterNativeButtonStyle(primary: false)).disabled(store.active != nil || store.isBusy)
                    if entry.owner == store.owner {
                        SpotterMenu { planActions(entry) } label: { Image(systemName: "ellipsis") }
                            .accessibilityLabel("训练操作 " + entry.displayTitle)
                    }
                }.padding(.vertical, 10)
                if entry.key != entries.last?.key { Divider().overlay(SpotterPalette.line) }
            }
        }.padding(.horizontal, 12).spotterCard()
    }

    @ViewBuilder private func planActions(_ entry: NativeWorkoutEntry) -> some View {
        if entry.owner == store.owner, !entry.data["exercises"].array.isEmpty {
            Button("动作演示", systemImage: "play.rectangle") { recordSheet = .planMoves(entry) }
        }
        if let url = URL(string: entry.data["video"].string), !entry.data["video"].string.isEmpty {
            Link("打开跟练视频", destination: url)
        }
        Button("编辑计划", systemImage: "pencil") { planEditor = NativePlanDraft(entry: entry) }
        if store.canMovePlan(entry) {
            Button(entry.day < NativeWorkoutSession.day() ? "预览调整日期" : "移动或顺延",
                   systemImage: "calendar.badge.clock") { planScheduleAction = .move(entry) }
        }
        Button("另存为模板", systemImage: "bookmark") { planEditor = NativePlanDraft(copying: NativePlan(raw: entry.data)) }
        Button("删除计划", systemImage: "trash", role: .destructive) { planScheduleAction = .remove(entry) }
    }

    private func completedRows(_ records: [NativeWorkoutEntry]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(records, id: \.key) { entry in
                let linkedPlan = entry.planKey.flatMap { store.plansByKey[$0] }
                let plan = NativePlan(raw: linkedPlan?.data ?? entry.data["plan"])
                let templateID = plan.raw["templateId"].string
                let fromTemplate = !templateID.isEmpty && entry.owner == store.owner &&
                    store.libraryRows.contains { $0["kind"].string == "template" && $0["id"].string == templateID }
                let subtitle = [shortDay(entry.day), plan.weekDay, plan.category,
                                entry.durationMinutes > 0 ? "\(entry.durationMinutes) 分钟" : "",
                                fromTemplate ? "模板" : "", entry.owner != store.owner ? partnerDisplayName : "", "已完成"]
                    .filter { !$0.isEmpty }.joined(separator: " · ")
                HStack(spacing: 8) {
                    tile("checkmark", size: 38)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.displayTitle).spotterText(15, .bold).lineLimit(2)
                        Text(subtitle).spotterText(12).foregroundStyle(SpotterPalette.muted)
                    }
                    .layoutPriority(1)
                    Spacer(minLength: 0)
                    if entry.owner == store.owner {
                        SpotterMenu {
                            if let linkedPlan { planActions(linkedPlan) }
                            Button("分享训练", systemImage: "square.and.arrow.up") { recordSheet = .share(entry) }
                        } label: {
                            Image(systemName: "ellipsis").font(.subheadline.bold())
                        }
                        .accessibilityLabel("更多训练选项")
                    }
                    Button { recordSheet = .record(entry) } label: {
                        Text("查看记录").spotterText(13, .bold).lineLimit(1).fixedSize()
                    }
                    .buttonStyle(SpotterNativeButtonStyle(primary: false))
                    .accessibilityHint(entry.displayTitle)
                }.padding(.vertical, 13)
                if entry.key != records.last?.key { Divider().overlay(SpotterPalette.line) }
            }
        }.padding(.horizontal, 12).spotterCard()
    }

    private func recordDetail(_ entry: NativeWorkoutEntry, showsClose: Bool = false) -> some View {
        NativeWorkoutDetailView(store: store, entry: entry, showsClose: showsClose)
    }

    private func dayDetails(_ day: String, records: [NativeWorkoutEntry]) -> some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(records.sorted(by: newestRecord), id: \.key) { entry in
                    NavigationLink {
                        recordDetail(entry)
                    } label: {
                        HStack {
                            Label(entry.displayTitle, systemImage: "checkmark.circle")
                            Spacer()
                            Image(systemName: "chevron.right")
                        }
                        .padding(14).spotterCard()
                    }.buttonStyle(.spotterPress)
                }
            }.padding(14)
        }
        .background(SpotterPalette.background)
        .navigationTitle("\(shortDay(day))的打卡")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { recordSheet = nil } } }
    }

    private var weeklyCheckins: some View {
        let calendar = Calendar(identifier: .gregorian)
        let end = calendar.startOfDay(for: selectedDate)
        let dates = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0 - 6, to: end) }
        let days = dates.map { NativeWorkoutSession.day($0) }
        let own = Dictionary(grouping: store.logs, by: \.day)
        let shared = Dictionary(grouping: store.partnerLogs, by: \.day)
        let partnerDays = Set(store.room["partnerCheckins"].array.filter { $0["count"].number > 0 }.map { $0["date"].string })
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("近 7 天打卡").spotterText(17, .bold)
                Spacer()
                if let openStats {
                    nativeIconButton("chart.bar", label: "查看训练统计", action: openStats)
                }
            }
            HStack(spacing: 4) {
                Color.clear.frame(width: 58, height: 12).accessibilityHidden(true)
                ForEach(dates, id: \.self) { date in
                    Text(["日", "一", "二", "三", "四", "五", "六"][calendar.component(.weekday, from: date) - 1])
                        .font(.caption2).foregroundStyle(SpotterPalette.muted).frame(maxWidth: .infinity)
                }
            }
            checkinRow("我", days: days, records: own)
            if openFriends != nil, !store.partnerID.isEmpty, store.room["partnerTrainingShared"] != .bool(false) {
                checkinRow(partnerDisplayName, days: days, records: shared, partnerDays: partnerDays,
                           visibleFrom: store.room["partnerCheckinsFrom"].string)
            }
        }.padding(14).spotterCard()
    }

    private func checkinRow(_ name: String, days: [String], records: [String: [NativeWorkoutEntry]],
                            partnerDays: Set<String>? = nil, visibleFrom: String = "") -> some View {
        let completed = days.filter { records[$0] != nil || partnerDays?.contains($0) == true }.count
        return HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.caption.weight(.bold)).lineLimit(1)
                Text("\(completed) 天").font(.caption2).foregroundStyle(SpotterPalette.muted)
            }.frame(width: 58, alignment: .leading)
            ForEach(days, id: \.self) { day in
                let sessions = records[day] ?? []
                let checked = !sessions.isEmpty || partnerDays?.contains(day) == true
                let known = visibleFrom.isEmpty || day >= visibleFrom
                let mark = Image(systemName: checked ? "checkmark" : known ? "circle.fill" : "minus")
                    .font(.system(size: checked ? 10 : known ? 3 : 8, weight: .bold))
                    .frame(width: 24, height: 24)
                    .foregroundStyle(checked ? SpotterPalette.deep : SpotterPalette.muted)
                    .background(checked ? (partnerDays == nil ? accent.fill.opacity(0.85) : SpotterPalette.color(0xe5d9f6)) : SpotterPalette.wash, in: Circle())
                Group {
                    if let first = sessions.first {
                        Button { recordSheet = sessions.count == 1 ? .record(first) : .day(day, sessions) } label: {
                            mark.frame(maxWidth: .infinity, minHeight: 36).contentShape(Rectangle())
                        }.buttonStyle(.spotterPress).accessibilityLabel("\(name) \(shortDay(day)) \(sessions.count) 次打卡")
                    } else {
                        mark.frame(minHeight: 36).accessibilityLabel("\(name) \(shortDay(day))" +
                            (checked ? "已打卡" : known ? "未打卡" : "暂无共享信息"))
                    }
                }.frame(maxWidth: .infinity)
            }
        }
    }

    private var trainingTabs: some View {
        let tabs = showOfficialTemplates ? ["我的计划", "个人模板", "官方模板", "动作库"] : ["我的计划", "个人模板", "动作库"]
        return SpotterSegments("训练页面", options: tabs, value: $trainingTab, usesUIKitControl: true,
                               guideTarget: { $0 == "官方模板" ? .officialTemplates : nil }) { $0 }
    }

    private func editCataloguePlan(_ entry: NativeCatalogEntry, in plan: NativeWorkoutEntry?) {
        queuedCatalogueDraft = NativeCataloguePlanMove(entry: entry).draft(addingTo: plan, on: newPlanDay)
        cataloguePlanMove = nil
    }

    private func startEditedPlan(_ draft: NativePlanDraft) {
        guard store.active == nil, !store.isBusy else { return }
        if draft.isTemplate {
            store.startTemplate(plan: NativePlan(raw: draft.plan), id: draft.id)
        } else {
            store.start(plan: NativePlan(raw: draft.plan), id: draft.id)
        }
        if store.active != nil { openWorkout() }
    }

    private func openQueuedCataloguePlan() {
        if let draft = queuedCatalogueDraft {
            // 保存后才切到「我的计划」。取消时留在动作库原来的位置。
            queuedCatalogueDraft = nil
            planEditor = draft
        }
    }

    @ViewBuilder private var trainingLanding: some View {
        if trainingTab == "我的计划" {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("全部计划").spotterText(18, .bold)
                    Spacer()
                    HStack(spacing: 4) {
                        SpotterMenu {
                            if let openCoach { Button("AI 教练起草", systemImage: "sparkles", action: openCoach) }
                            if let openImport { Button("粘贴已有内容", systemImage: "list.bullet.clipboard", action: openImport) }
                            if let openPrograms { Button("训练周期", systemImage: "calendar.badge.plus", action: openPrograms) }
                        } label: {
                            Label("添加计划", systemImage: "plus.square.on.square").spotterText(12, .semibold)
                        }
                        Button {
                            planEditor = NativePlanDraft(day: newPlanDay)
                            guide?.advance(.newPlan)
                        } label: {
                            Label("新建计划", systemImage: "plus").spotterText(12, .semibold)
                        }
                        .buttonStyle(.spotterPrimaryControl)
                        .nativeGuideTarget(.newPlan)
                    }
                }
                SpotterSegments("计划状态", options: [false, true], value: $completedPlans) { $0 ? "已完成" : "待训练" }
            }.padding(12).spotterCard()
            if completedPlans {
                let records = store.scheduleIndex.completedRecords
                if records.isEmpty { emptyList("还没有已完成的训练", unread: "训练记录") }
                else { completedRows(records) }
                if let before = earlierHistoryAnchor ?? store.recentHistoryStart {
                    Button {
                        Task { await showEarlierHistory(before: before) }
                    } label: {
                        Label(loadingEarlierHistory ? "正在加载" : "加载更早的打卡", systemImage: "clock.arrow.circlepath")
                            .frame(maxWidth: .infinity)
                    }.buttonStyle(SpotterNativeButtonStyle(primary: false)).disabled(loadingEarlierHistory)
                    if earlierHistoryFailed { Text("暂时无法读取较早的打卡，请联网重试。").font(.footnote).foregroundStyle(SpotterPalette.muted) }
                }
            } else {
                // 今天和以后的在前。过了日子没练的单独列在下面，最近的在前，与网页相同。
                let today = NativeWorkoutSession.day()
                let plans = store.scheduleIndex.pendingPlans
                let coming = plans.filter { $0.day >= today }
                let late = Array(plans.filter { $0.day < today }.reversed())
                let sessions = coming.filter { !isFollowAlong($0.data) }
                let missed = late.filter { !isFollowAlong($0.data) }
                let videos = (coming + late).filter { isFollowAlong($0.data) }
                if plans.isEmpty { emptyList(store.plans.isEmpty ? "还没有训练计划" : "没有待训练的计划", unread: "训练计划") }
                if !sessions.isEmpty { planRows(sessions) }
                if !missed.isEmpty {
                    Label("之前没练的", systemImage: "clock.arrow.circlepath")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    planRows(missed)
                }
                if !videos.isEmpty {
                    followAlongHeading
                    planRows(videos)
                }
            }
            if let active = store.active { draftRow(active, current: true) }
        } else if trainingTab == "个人模板" {
            personalTemplates
        }
    }

    private func isFollowAlong(_ plan: NativeJSON) -> Bool {
        plan["category"].string == "跟练视频" || !plan["video"].string.isEmpty
    }

    private var followAlongHeading: some View {
        Label("跟练视频", systemImage: "play.rectangle")
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var personalTemplates: some View {
        let templates = store.libraryRows.filter { $0["kind"].string == "template" }
        let workouts = templates.filter { !isFollowAlong($0["plan"]) }
        let videos = templates.filter { isFollowAlong($0["plan"]) }
        Button { planEditor = NativePlanDraft(day: newPlanDay, template: true) } label: { Label("新建模板", systemImage: "plus") }
            .buttonStyle(SpotterNativeButtonStyle(primary: true))
        if templates.isEmpty {
            if store.libraryLoaded {
                emptyCard("还没有个人模板", symbol: "bookmark", detail: "也可以从现有计划或已完成的打卡另存为模板。")
            } else {
                emptyCard("个人模板还没读到", symbol: "bookmark", detail: "联网后会自动读取，也可以下拉刷新。")
            }
        }
        ForEach(workouts, id: \.["id"].string) { personalTemplateCard($0) }
        if !videos.isEmpty {
            followAlongHeading
            ForEach(videos, id: \.["id"].string) { personalTemplateCard($0) }
        }
    }

    private func personalTemplateCard(_ template: NativeJSON) -> some View {
        let plan = NativePlan(raw: template["plan"])
        let moveNames = plan.exercises.prefix(4).map { $0["name"].string }.joined(separator: "、")
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    recordSheet = .templateMoves(template)
                } label: {
                    HStack(spacing: 10) {
                        tile(isFollowAlong(plan.raw) ? "play.rectangle" : "list.clipboard", size: 38)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(plan.title).font(.headline)
                            Text([plan.category, plan.exercises.isEmpty ? "" : "\(plan.exercises.count) 个动作",
                                  plan.raw["minutes"].number > 0 ? "\(Int(plan.raw["minutes"].number)) 分钟" : ""]
                                .filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.subheadline).foregroundStyle(SpotterPalette.muted)
                            if !moveNames.isEmpty { Text(moveNames).font(.subheadline).foregroundStyle(SpotterPalette.muted) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(SpotterPalette.muted)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.spotterPress)
                .accessibilityHint("打开模板详情和完整动作清单")
                .accessibilityIdentifier("personal-template-detail")
                SpotterMenu {
                    Button("改名", systemImage: "character.cursor.ibeam") {
                        templateAction = .init(template: template, operation: .rename)
                    }
                    if let url = URL(string: plan.video), url.scheme?.lowercased() == "https" {
                        Link(destination: url) { Label("打开跟练视频", systemImage: "play.rectangle") }
                    }
                    Button("删除模板", systemImage: "trash", role: .destructive) {
                        templateAction = .init(template: template, operation: .remove)
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.body.weight(.semibold)).frame(width: 22, height: 22)
                }
                .accessibilityLabel("模板操作 \(plan.title)")
            }
            HStack {
                Button {
                    planEditor = NativePlanDraft(template: template, day: newPlanDay, schedule: false)
                } label: {
                    Label(plan.exercises.isEmpty ? "编辑模板" : "编辑动作", systemImage: "pencil")
                }.buttonStyle(SpotterNativeButtonStyle(primary: false))
                Button {
                    planEditor = NativePlanDraft(template: template, day: newPlanDay, schedule: true)
                } label: {
                    Label("安排训练", systemImage: "calendar.badge.plus")
                }.buttonStyle(SpotterNativeButtonStyle(primary: true))
            }
            .font(.subheadline.weight(.semibold))
        }
        .disabled(store.isBusy)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14).spotterCard()
    }

    private func showEarlierHistory(before: String) async {
        guard !loadingEarlierHistory else { return }
        loadingEarlierHistory = true
        defer { loadingEarlierHistory = false }
        if let page = await store.loadEarlierHistory(before: before) {
            earlierHistoryAnchor = page
            earlierHistoryFailed = false
        } else {
            earlierHistoryFailed = true
        }
    }

    private var pendingCard: some View {
        let waiting = store.waitingCheckinCount
        let rejected = store.rejectedCheckinEntries
        let hasQueue = waiting > 0 || store.pendingDraftRemovalCount > 0
        return VStack(alignment: .leading, spacing: 10) {
            if hasQueue {
                Label(store.isSyncing ? "正在同步训练" : (store.networkAvailable == false ? "训练已保存到手机" : "训练待同步"),
                      systemImage: store.networkAvailable == false ? "wifi.slash" : "icloud.and.arrow.up")
                    .font(.subheadline.weight(.semibold))
                if waiting > 0 {
                    Text("\(waiting) 条打卡等待同步，联网后自动上传。").font(.footnote).foregroundStyle(SpotterPalette.muted)
                }
                if store.pendingDraftRemovalCount > 0 {
                    Text("\(store.pendingDraftRemovalCount) 条草稿删除待同步。").font(.footnote).foregroundStyle(SpotterPalette.muted)
                }
                if let problem = store.syncProblem, store.networkAvailable != false { Text(problem).font(.footnote).foregroundStyle(SpotterPalette.muted) }
                Button("重试同步") { Task { await store.syncLocalChanges() } }
                    .buttonStyle(SpotterNativeButtonStyle(primary: false))
                    .disabled(store.isBusy || store.isSyncing || store.networkAvailable == false)
            }
            if !rejected.isEmpty {
                if hasQueue { Divider().overlay(SpotterPalette.line) }
                NativeRejectedCheckins(store: store, entries: rejected)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(14).spotterCard()
    }

    /// 还没读到云端内容时写明，免得像是计划和记录都没了。
    @ViewBuilder private func emptyList(_ title: String, unread name: String) -> some View {
        if store.hasReadOverview { emptyCard(title, symbol: "list.clipboard") }
        else {
            emptyCard(store.isLoading ? "正在读取" + name : name + "还没读到", symbol: "list.clipboard",
                      detail: "联网后会自动读取，也可以下拉刷新。")
        }
    }

    private func emptyCard(_ title: String, symbol: String, detail: String? = nil) -> some View {
        VStack(spacing: 12) {
            tile(symbol, size: 46)
            Text(title).spotterText(17, .bold)
            if let detail { Text(detail).spotterText(13).foregroundStyle(SpotterPalette.muted).multilineTextAlignment(.center) }
        }.frame(maxWidth: .infinity).padding(.vertical, 30).padding(.horizontal, 18).spotterCard()
    }

    static func duration(_ milliseconds: Int) -> String {
        let seconds = max(0, milliseconds / 1000)
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

/// 云端明确拒绝的打卡。它们不再挡住后面的打卡，在这里逐条重试或删除。
struct NativeRejectedCheckins: View {
    @ObservedObject var store: NativeWorkoutStore
    let entries: [NativeWorkoutEntry]
    @State private var checkinToDiscard: NativeWorkoutEntry?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("\(entries.count) 条打卡需要处理", systemImage: "exclamationmark.icloud")
                .font(.subheadline.weight(.semibold))
            Text("云端没有接受这些打卡。记录还在手机上，其他打卡会照常上传。")
                .font(.footnote).foregroundStyle(SpotterPalette.muted)
            ForEach(entries) { entry in
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(shortDay(entry.day)) · \(entry.displayTitle)").font(.footnote.weight(.semibold))
                    if let reason = store.checkinRejection(id: entry.id) {
                        Text(reason).font(.footnote).foregroundStyle(SpotterPalette.danger)
                    }
                    HStack(spacing: 8) {
                        Button("重试上传") { Task { await store.retryRejectedCheckin(id: entry.id) } }
                            .buttonStyle(SpotterNativeButtonStyle(primary: false))
                            .disabled(store.isBusy || store.isSyncing || store.networkAvailable == false)
                        Button("删除这条打卡") { checkinToDiscard = entry }
                            .buttonStyle(SpotterNativeButtonStyle(primary: false))
                            .disabled(store.isBusy || store.isSyncing)
                    }
                }
                .accessibilityElement(children: .contain)
            }
        }
        .accessibilityIdentifier("workout-rejected-checkins")
        .alert("删除这条打卡？", isPresented: Binding(
            get: { checkinToDiscard != nil },
            set: { if !$0 { checkinToDiscard = nil } }
        ), presenting: checkinToDiscard) { entry in
            Button("删除打卡", role: .destructive) { _ = store.discardRejectedCheckin(id: entry.id) }
            Button("取消", role: .cancel) {}
        } message: { entry in
            Text("「\(entry.displayTitle)」这次训练的计时、组次和心得会从手机上删除，云端也没有保存。已排的计划会保留。")
        }
    }
}

private struct NativePersonalTemplatePreview: View {
    let plan: NativePlan
    let store: NativeWorkoutStore
    @Environment(\.dismiss) private var dismiss
    @State private var exercisePreview: NativeTemplateExercisePreview?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                Text(plan.title).font(.title2.weight(.heavy)).accessibilityAddTraits(.isHeader)
                Text(plan.category).font(.subheadline).foregroundStyle(SpotterPalette.muted)
                if let url = URL(string: plan.video), url.scheme?.lowercased() == "https" {
                    Link(destination: url) { Label("打开跟练视频", systemImage: "play.rectangle") }
                }
                if plan.exercises.isEmpty {
                    Text("此模板尚未添加动作。").font(.subheadline).foregroundStyle(SpotterPalette.muted)
                } else {
                    Text("动作清单").font(.headline).accessibilityAddTraits(.isHeader)
                    ForEach(Array(plan.exercises.enumerated()), id: \.offset) { index, move in
                        let rowID = "personal-template-exercise-\(index)"
                        NativeTemplateExerciseButton(name: move["name"].string, prescription: prescription(move),
                                                     cue: move["cue"].string) {
                            exercisePreview = .init(id: rowID, move: move)
                        }
                        .accessibilityIdentifier(rowID)
                    }
                }
            }
            .padding(14)
        }
        .background(SpotterPalette.background)
        .foregroundStyle(SpotterPalette.ink)
        .navigationTitle("模板详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
        }
        .sheet(item: $exercisePreview) { preview in
            NativeTemplateExerciseSheet(store: store, move: preview.move)
        }
    }
}

private struct NativeTemplateAction: Identifiable {
    enum Operation: String { case rename, remove }

    let template: NativeJSON
    let operation: Operation

    var id: String { "\(operation.rawValue):\(template["id"].string)" }
}

private struct NativeTemplateActionSheet: View {
    @ObservedObject var store: NativeWorkoutStore
    let action: NativeTemplateAction
    let didFinish: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var busy = false
    @State private var problem: String?
    @State private var needsReview = false

    init(store: NativeWorkoutStore, action: NativeTemplateAction, didFinish: @escaping (String) -> Void) {
        self.store = store
        self.action = action
        self.didFinish = didFinish
        self._name = State(initialValue: action.template["plan"]["title"].string)
    }

    private var isRename: Bool { action.operation == .rename }
    private var nameToSave: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var validName: Bool { (1...100).contains(nameToSave.utf16.count) }
    private var canSubmit: Bool { !busy && !store.isBusy && !needsReview && (!isRename || validName) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    if isRename {
                        TextField("模板名称", text: $name)
                            .textFieldStyle(.roundedBorder)
                            .submitLabel(.done)
                            .onSubmit { if canSubmit { Task { await submit() } } }
                        if nameToSave.utf16.count > 100 {
                            Text("模板名称最多 100 字。")
                                .font(.footnote).foregroundStyle(SpotterPalette.muted)
                        }
                    } else {
                        Text("删除「\(action.template["plan"]["title"].string)」？")
                            .font(.headline)
                        Text("已安排的训练和已完成的打卡都会保留。")
                            .font(.subheadline).foregroundStyle(SpotterPalette.muted)
                    }
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.circle")
                            .font(.footnote).foregroundStyle(SpotterPalette.danger)
                    }
                    if !isRename {
                        Button(role: .destructive) { Task { await submit() } } label: {
                            Label(busy ? "正在删除…" : "确认删除", systemImage: "trash")
                        }.buttonStyle(.spotterControl).disabled(!canSubmit)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(14).spotterCard().padding(14)
            }
            .background(SpotterPalette.background.ignoresSafeArea())
            .navigationTitle(isRename ? "模板改名" : "删除模板")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(busy) }
                if isRename {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(busy ? "保存中" : "保存") { Task { await submit() } }.disabled(!canSubmit)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(busy)
    }

    private func submit() async {
        guard canSubmit else { return }
        busy = true
        problem = nil
        defer { busy = false }
        do {
            let id = action.template["id"].string
            let revision = action.template["updated"].string
            if isRename {
                var plan = action.template["plan"]
                plan["title"] = .string(nameToSave)
                try await store.saveTemplate(id: id, data: plan, revision: revision)
            } else {
                try await store.removeTemplate(id: id, revision: revision)
            }
            didFinish(isRename ? "模板已改名" : "模板已删除")
            dismiss()
        } catch {
            problem = error.localizedDescription
            if (error as? NativeAPIError)?.statusCode == 409 {
                needsReview = true
                await store.load()
            }
        }
    }
}

struct SpotterNativeButtonStyle: ButtonStyle {
    @Environment(\.spotterAccent) private var accent
    @Environment(\.isEnabled) private var enabled
    var primary: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.padding(.horizontal, 13).padding(.vertical, 11)
            .foregroundStyle(primary ? SpotterPalette.deep : SpotterPalette.ink)
            .background(primary ? accent.fill : SpotterPalette.card, in: RoundedRectangle(cornerRadius: 11))
            .overlay {
                RoundedRectangle(cornerRadius: 11)
                    .strokeBorder(primary ? .clear : SpotterPalette.line).allowsHitTesting(false)
            }
            .spotterPressFeedback(configuration.isPressed)
            .opacity(enabled ? 1 : 0.54)
    }
}

func tile(_ symbol: String, size: CGFloat = 40, color: Color? = nil) -> some View {
    Image(systemName: symbol).font(.system(size: size * 0.45, weight: .semibold)).frame(width: size, height: size)
        .foregroundStyle(color ?? SpotterPalette.accent).background((color ?? SpotterPalette.accent).opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityHidden(true)
}

private func nativeIconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Image(systemName: symbol).font(.system(size: 19)).frame(width: 44, height: 44)
            .background(SpotterPalette.card, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
    }
    .buttonStyle(.spotterPress).foregroundStyle(SpotterPalette.ink).accessibilityLabel(label)
}

func shortDay(_ day: String) -> String {
    let parts = day.split(separator: "-")
    guard parts.count == 3 else { return day }
    return "\(Int(parts[1]) ?? 0)月\(Int(parts[2]) ?? 0)日"
}

func newestRecord(_ left: NativeWorkoutEntry, _ right: NativeWorkoutEntry) -> Bool {
    if left.day != right.day { return left.day > right.day }
    let leftTime = max(left.data["started"].number, left.data["ended"].number)
    let rightTime = max(right.data["started"].number, right.data["ended"].number)
    if leftTime != rightTime { return leftTime > rightTime }
    return (left.updated, left.id) > (right.updated, right.id)
}

private func localRecordDay(_ timestamp: String) -> String? {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = formatter.date(from: timestamp) { return NativeWorkoutSession.day(date) }
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: timestamp).map { NativeWorkoutSession.day($0) }
}

func prescription(_ move: NativeJSON) -> String {
    let reps = Int(move["reps"].number), maximum = Int(move["repsMax"].number)
    let repetitions = move["seconds"].number > 0 ? "\(Int(move["seconds"].number)) 秒" : (maximum > reps ? "\(reps)–\(maximum)" : "\(reps)") + " 次"
    return "\(Int(move["sets"].number)) 组 × \(repetitions)" + (move["weight"].number > 0 ? " · \(move["weight"].number.formatted()) \(move["unit"].string)" : "")
}

private extension NativeJSON {
    var templateLaunchID: String { self["id"].string }
}

struct NativeTrainingLaunch: View {
    let start: (String) -> Void
    var rest: (() -> Void)?
    var bodyAction: (() -> Void)?
    var scheduled: [NativeWorkoutEntry] = []
    var startPlan: ((NativeWorkoutEntry) -> Void)?
    var recordNutrition: (() -> Void)?
    var templates: [NativeJSON] = []
    var templatesLoaded = true
    var startTemplate: ((NativeJSON) -> Void)?
    var guidePreview = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.spotterInteractionMotion) private var motion
    @State private var page = Page.options

    private enum Page: Hashable {
        case options, cardio, templates

        var title: String {
            switch self {
            case .options: return "开始训练"
            case .cardio: return "选择有氧项目"
            case .templates: return "选择个人模板"
            }
        }
    }
    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                HStack {
                    if page != .options {
                        Button {
                            withAnimation(motion) { page = .options }
                        } label: {
                            Image(systemName: "chevron.left").font(.subheadline.weight(.semibold))
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.spotterPress)
                        .accessibilityLabel(page == .templates ? "返回开练选项" : "返回训练类型")
                    }
                    Text(page.title)
                        .font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.subheadline.weight(.semibold))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                            .spotterGlass(cornerRadius: 22, tint: .white.opacity(0.16))
                    }
                    .buttonStyle(.spotterGlassPress).accessibilityLabel("关闭开始训练")
                }
                if guidePreview {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("开练预览").font(.headline)
                        Text("训练入口都在这里。你可以先看一眼，然后继续引导。")
                            .font(.subheadline).foregroundStyle(.white.opacity(0.8))
                        Button("继续引导") { dismiss() }
                            .buttonStyle(.spotterPrimaryControl)
                            .accessibilityIdentifier("spotter-guide-launch-continue")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Group {
                    switch page {
                    case .options: startChoices
                    case .templates: templateChoices
                    case .cardio:
                        LazyVGrid(columns: gridColumns, spacing: 15) {
                            ForEach(NativeWorkoutSession.CardioActivity.allCases) { activity in
                                launchButton(activity.title, symbol: activity.symbol, color: cardioColor, size: 52) { start(activity.rawValue) }
                                    .accessibilityIdentifier("start-cardio-" + activity.rawValue)
                            }
                        }
                    }
                }
                .disabled(guidePreview)
            }
            .frame(maxWidth: 620)
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity)
        }
        .id(page)
        .foregroundStyle(.white)
        .background(SpotterPalette.deep.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }
    private var gridColumns: [GridItem] { Array(repeating: GridItem(.flexible(), alignment: .top), count: 3) }

    private let cardioColor = Color(red: 0.65, green: 0.89, blue: 0.79)

    private var startChoices: some View {
        VStack(spacing: 18) {
            if let startPlan, !scheduled.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("今天的计划").font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.7))
                    ForEach(scheduled, id: \.key) { plan in
                        Button { startPlan(plan) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "play.circle.fill").font(.title3).foregroundStyle(SpotterAccent.lime.fill)
                                Text(plan.displayTitle).font(.subheadline.weight(.semibold))
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").font(.footnote.weight(.bold))
                            }.padding(.horizontal, 13).frame(minHeight: 46)
                        }.buttonStyle(.spotterPress)
                            .background(SpotterPalette.color(0x294333), in: RoundedRectangle(cornerRadius: 13))
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            LazyVGrid(columns: gridColumns, spacing: 19) {
                launchButton("力量训练", symbol: "dumbbell", color: Color(red: 0.82, green: 0.93, blue: 0.64)) { start("strength") }
                launchButton("有氧训练", symbol: "waveform.path.ecg", color: cardioColor) {
                    withAnimation(motion) { page = .cardio }
                }
                if startTemplate != nil {
                    launchButton("选择模板开练", symbol: "bookmark", color: Color(red: 0.73, green: 0.83, blue: 0.95)) {
                        withAnimation(motion) { page = .templates }
                    }
                    .accessibilityIdentifier("spotter-launch-select-template")
                }
                launchButton("爬坡走", symbol: "figure.walk", color: Color(red: 0.67, green: 0.85, blue: 0.94)) { start("incline") }
                launchButton("HIIT 训练", symbol: "bolt", color: Color(red: 1, green: 0.86, blue: 0.59)) { start("hiit") }
                if let recordNutrition {
                    launchButton("记录饮食", symbol: "fork.knife", color: Color(red: 0.96, green: 0.78, blue: 0.66), action: recordNutrition)
                        .accessibilityIdentifier("spotter-launch-record-nutrition")
                }
                launchButton("安排休息", symbol: "cup.and.saucer", color: Color(red: 0.79, green: 0.75, blue: 0.93)) { rest?() }.disabled(rest == nil)
                launchButton("身体数据", symbol: "ruler", color: Color(red: 0.95, green: 0.76, blue: 0.67)) { bodyAction?() }.disabled(bodyAction == nil)
            }
        }
    }

    @ViewBuilder private var templateChoices: some View {
        if templates.isEmpty {
            Text(templatesLoaded ? "还没有个人模板。可在「训练 → 个人模板」创建。" : "个人模板还没读到。联网后会自动读取。")
                .font(.subheadline).foregroundStyle(.white.opacity(0.75))
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            LazyVStack(spacing: 8) {
                ForEach(templates, id: \.templateLaunchID) { template in
                    let plan = NativePlan(raw: template["plan"])
                    Button { startTemplate?(template) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "bookmark").foregroundStyle(SpotterAccent.lime.fill)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(plan.displayTitle).font(.subheadline.weight(.semibold))
                                if !plan.exercises.isEmpty {
                                    Text("\(plan.exercises.count) 个动作")
                                        .font(.caption).foregroundStyle(.white.opacity(0.72))
                                }
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "play.fill").font(.footnote.weight(.semibold))
                                .foregroundStyle(SpotterAccent.lime.fill)
                        }
                        .frame(minHeight: 48)
                        .padding(.horizontal, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.spotterPress)
                    .background(SpotterPalette.color(0x294333), in: RoundedRectangle(cornerRadius: 13))
                    .accessibilityIdentifier("spotter-launch-template-\(template.templateLaunchID)")
                }
            }
        }
    }

    private func launchButton(_ title: String, symbol: String, color: Color, size: CGFloat = 70, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: size * 0.44, weight: .medium)).frame(width: size, height: size)
                    .background(color, in: RoundedRectangle(cornerRadius: 15)).foregroundStyle(SpotterPalette.deep)
                    .accessibilityHidden(true)
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: size + 30)
            .contentShape(Rectangle())
        }.buttonStyle(.spotterPress)
    }
}

struct NativeCardioPlanPresets: View {
    let add: (NativeJSON) -> Void

    var body: some View {
        SpotterMenu {
            ForEach(NativeWorkoutSession.CardioActivity.planPresets) { activity in
                if let move = activity.planMove {
                    Button(activity.title, systemImage: activity.symbol) { add(move) }
                }
            }
        } label: {
            Label("添加常见有氧动作", systemImage: "figure.run")
        }
    }
}

struct NativeCataloguePlanMove: Identifiable {
    let entry: NativeCatalogEntry
    var id: String { entry.id }

    func draft(addingTo plan: NativeWorkoutEntry?, on day: String) -> NativePlanDraft {
        var draft = plan.map(NativePlanDraft.init(entry:)) ?? NativePlanDraft(day: day)
        if plan == nil { draft.plan["title"] = .string(entry.name) }
        var fields = draft.plan.object
        fields.removeValue(forKey: "templateId")
        fields.removeValue(forKey: "ownExercises")
        fields["exercises"] = .array(draft.plan["exercises"].array + [Self.planMove(entry)])
        draft.plan = .object(fields)
        return draft
    }

    static func planMove(_ entry: NativeCatalogEntry) -> NativeJSON {
        let timed = entry.hold || entry.type == "isometric" || entry.type == "cardio"
        let repetitions = entry.distance ? 1.0 : Double(NativePreferenceKey.newMoveReps)
        var move: NativeJSON = .object([
            "name": .string(entry.name.limited(toUTF16: 100)),
            "sets": .number(Double(NativePreferenceKey.newMoveSets)),
            "reps": .number(timed ? 0 : repetitions),
            "weight": .number(0),
            "unit": .string(NativePreferenceKey.newMoveUnit),
            "seconds": .number(timed ? 30 : 0),
        ])
        if !entry.isPersonal { move["catalogueId"] = .string(entry.id) }
        return move
    }
}

struct NativeCataloguePlanPicker: View {
    @ObservedObject var store: NativeWorkoutStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected = ""
    @State private var warning: String?
    let move: NativeCataloguePlanMove
    var selectPlan: (NativeWorkoutEntry?) -> Void

    private var plans: [NativeWorkoutEntry] {
        // 今天和以后的排在前面，过期没练的在后面。练完的计划再加动作不会出现在打卡里，不列出。
        let today = spotterDay()
        let open = store.plans.filter {
            $0.owner == store.owner && $0.data["exercises"].array.count < 30 && !store.hasCompletedPlan(id: $0.id)
        }
        return open.filter { $0.day >= today }.sorted { $0.day < $1.day }
            + open.filter { $0.day < today }.sorted { $0.day > $1.day }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(move.entry.name).font(.headline)
                    SpotterMenuPicker("选择训练计划", selection: $selected,
                                      options: [("", "新建训练计划")] + plans.map { ($0.id, "\($0.day) · \($0.title)") })
                }
                if let plan = plans.first(where: { $0.id == selected }), !plan.data["templateId"].string.isEmpty {
                    Text("保存这次的动作改动后，这一节会成为独立计划。")
                        .font(.footnote).foregroundStyle(SpotterPalette.muted)
                }
                if let warning { Text(warning).font(.footnote).foregroundStyle(SpotterPalette.danger) }
                Button {
                    let plan = plans.first { $0.id == selected }
                    guard selected.isEmpty || plan != nil else {
                        warning = "这个计划已更新，请重新选择。"
                        return
                    }
                    selectPlan(plan)
                } label: {
                    Label("加入并编辑", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SpotterNativeButtonStyle(primary: true))
            }
            .navigationTitle("加入训练计划")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }
}
