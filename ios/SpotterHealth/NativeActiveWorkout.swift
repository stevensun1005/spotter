import CryptoKit
import Foundation
import AudioToolbox
import Network
import SwiftUI
import UIKit

private struct NativeSetTarget: Equatable {
    var move: Int
    var row: Int
    var key: String
    var right = false
}

private enum NativeEditorPanel: String, Identifiable {
    case settings, watch, sync, add, finish, demonstration, exerciseSettings

    var id: String { rawValue }
    var detents: Set<PresentationDetent> {
        switch self {
        case .demonstration, .exerciseSettings: return [.large]
        default: return [.medium, .large]
        }
    }
}

struct NativeActiveWorkoutView: View {
    private struct ExerciseTarget {
        let workoutID: String
        let index: Int
        let move: NativeJSON

        var title: String { NativeExerciseLabel(move, preservingNameQualifiers: true).name }

        func matches(_ active: NativeWorkoutEntry?) -> Bool {
            guard let active, active.id == workoutID, let moves = active.session?.plan.exercises,
                  moves.indices.contains(index) else { return false }
            return moves[index] == move
        }
    }

    private struct ExerciseSettingsRequest {
        let action: NativeWorkoutExerciseAction
        let target: ExerciseTarget
    }

    private enum WorkoutPrompt {
        case empty
        /// 还有没做完的组，数字是剩余组数。
        case unfinished(Int)
        /// 刚开始就结束的有氧。打卡保存后不能删除，先问一次。
        case brief
        /// 组都记过，但很久没有操作，多半是忘了结束。带着最后一次操作的时间和剩余组数。
        case idle(Int64, remaining: Int)
        /// 有氧或跟练的计时走了很久，数字是分钟。
        case long(Int)

        var title: String {
            switch self {
            case .empty: return "这次还没有可打卡的内容"
            case .unfinished: return "结束这次训练？"
            case .brief: return "这次有氧不到 1 分钟"
            case .idle(let last, _): return "这次训练停在\(Self.moment(last))"
            case .long(let minutes): return "计时已经走了 \(minutes / 60) 小时 \(minutes % 60) 分钟"
            }
        }

        static func clock(_ milliseconds: Int64) -> String {
            Date(timeIntervalSince1970: Double(milliseconds) / 1_000).formatted(date: .omitted, time: .shortened)
        }

        static func moment(_ milliseconds: Int64) -> String {
            let date = Date(timeIntervalSince1970: Double(milliseconds) / 1_000)
            let calendar = Calendar.current
            let day = calendar.isDateInToday(date) ? "今天" : calendar.isDateInYesterday(date) ? "昨天"
                : "\(calendar.component(.month, from: date)) 月 \(calendar.component(.day, from: date)) 日"
            return day + " " + clock(milliseconds)
        }
    }

    @Environment(\.spotterAccent) private var accent
    @ObservedObject var store: NativeWorkoutStore
    let completed: (NativeWorkoutEntry) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.spotterInteractionMotion) private var motion
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @AppStorage(NativePreferenceKey.showNext) private var showNext = true
    @AppStorage(NativePreferenceKey.showTempo) private var showTempo = true
    @AppStorage(NativePreferenceKey.showEffort) private var showEffort = true
    @AppStorage(NativePreferenceKey.autoAdvance) private var autoAdvance = false
    @AppStorage(NativePreferenceKey.workoutPresentation) private var workoutPresentation: NativeWorkoutPresentation = .classic
    @AppStorage(NativePreferenceKey.restSound) private var restSound = false
    @AppStorage(NativePreferenceKey.restHaptics) private var restHaptics = false
    @AppStorage(NativePreferenceKey.keepAwake) private var keepAwake = false
    @State private var openedMove = 0
    @State private var focusedSet: NativeWorkoutSession.SetPosition?
    @State private var edit: NativeSetTarget?
    @State private var editText = ""
    @State private var pristine = true
    @State private var panel: NativeEditorPanel?
    @State private var workoutPrompt: (kind: WorkoutPrompt, draft: NativeWorkoutEntry)?
    @State private var panelMove: NativeJSON?
    @State private var exerciseSettingsRequest: ExerciseSettingsRequest?
    @State private var deletingExercise: ExerciseTarget?
    @State private var exerciseHistory = NativeExerciseHistory()
    @State private var hasIndexedExerciseHistory = false
    @State private var lookedUpOlderHistory = false
    @State private var dismissAfterPanel = false
    /// 打开「完成训练」前计时在走。没保存就返回训练时接着计时，否则组间休息会停在原处。
    @State private var resumeAfterPanel = false
    /// 选了按最后一次操作的时间结束时，保存用这个时间。
    @State private var finishAt: Int64?
    @State private var changedIdleTimer = false
    @State private var lastRestRemaining: Int?
    @State private var undoneSet: NativeWorkoutSession.SetPosition?
    @State private var setToReveal: NativeWorkoutSession.SetPosition?
    @State private var setFeedback = UIImpactFeedbackGenerator(style: .light)
    @AccessibilityFocusState private var readsKeypad: Bool

    private var needsIdleTimer: Bool {
        keepAwake && phase == .active && store.active?.session?.isRunning == true
    }

    /// 悬浮星星盖在弹窗右下角。留出它的位置，卡片右侧的「连接」才点得到。专注训练里星星更高。
    private var watchPanelHeight: CGFloat {
        guard let session = store.active?.session, workoutPresentation.usesFocusedLayout(for: session) else { return 288 }
        return 348
    }

    private var earlierExerciseHistoryCutoff: String? {
        hasIndexedExerciseHistory ? store.recentHistoryStart : nil
    }

    var body: some View {
        Group {
            if let entry = store.active, let session = entry.session { workout(entry, session: session) }
            else {
                VStack(spacing: 15) {
                    Text(store.status).font(.subheadline.weight(.semibold))
                    Button("返回") { dismiss() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(SpotterPalette.background)
            }
        }
        .foregroundStyle(SpotterPalette.ink).tint(accent.tint)
        .task { await store.loadProteinPreferences() }
        .task(id: store.logs) {
            let logs = store.logs
            let owner = store.owner
            let indexed = await Task.detached(priority: .userInitiated) {
                NativeExerciseHistory(logs: logs, owner: owner)
            }.value
            guard !Task.isCancelled else { return }
            exerciseHistory = indexed
            hasIndexedExerciseHistory = true
        }
        .task(id: earlierExerciseHistoryCutoff) {
            if let cutoff = earlierExerciseHistoryCutoff { await readOlderExerciseHistoryIfNeeded(before: cutoff) }
        }
        .onAppear { updateIdleTimer(needsIdleTimer) }
        .onChange(of: needsIdleTimer) { enabled in updateIdleTimer(enabled) }
        // 数字键盘打开时收起右下角的星星，不然它盖住「向下填」。
        .onChange(of: edit != nil) { open in NotificationCenter.default.post(name: .spotterWorkoutKeypad, object: open) }
        .onChange(of: store.errorMessage) { message in
            if let message { spotterAnnounce(message) }
        }
        .onDisappear {
            updateIdleTimer(false)
            NotificationCenter.default.post(name: .spotterWorkoutKeypad, object: false)
        }
        .alert(workoutPrompt?.kind.title ?? "", isPresented: Binding(
            get: { workoutPrompt != nil },
            set: { if !$0 { workoutPrompt = nil } }
        ), presenting: workoutPrompt) { prompt in
            switch prompt.kind {
            case .empty:
                Button("删除本次训练", role: .destructive) {
                    guard store.active?.key == prompt.draft.key, store.discardDraft(prompt.draft) else { return }
                    dismiss()
                }
                Button("返回记录", role: .cancel) {}
            case .unfinished:
                Button("结束并保存") { saveCheckin(prompt.draft) }
                Button("继续训练", role: .cancel) {}
            case .brief:
                Button("保存打卡") { saveCheckin(prompt.draft) }
                Button("删除本次训练", role: .destructive) {
                    store.pauseClock()
                    guard store.active?.key == prompt.draft.key, store.discardDraft(prompt.draft) else { return }
                    dismiss()
                }
                Button("继续训练", role: .cancel) {}
            case .idle(let last, _):
                Button("按 \(WorkoutPrompt.clock(last)) 结束并保存") { saveCheckin(prompt.draft, at: last) }
                Button("按现在的时间结束") { saveCheckin(prompt.draft) }
                Button("继续训练", role: .cancel) {}
            case .long:
                Button("按计时保存") { saveCheckin(prompt.draft) }
                Button("返回修改时长", role: .cancel) {}
            }
        } message: { prompt in
            switch prompt.kind {
            case .empty:
                Text("计时已暂停。可以返回补记完成组、跟练或有氧时长，也可以删除这次试练。已排的训练计划会保留。")
            case .unfinished(let remaining):
                Text("还有 \(remaining) 组没做完。结束后会保存打卡，这次训练不能再接着练。")
            case .brief:
                Text("保存后会成为一条打卡记录，之后不能删除。点错了可以直接删除本次训练。")
            case .idle(_, let remaining):
                Text("之后一直没有新的记录，计时也停在那时。" + (remaining > 0 ? "还有 \(remaining) 组没做完。" : "") + "结束后会保存打卡，这次训练不能再接着练。")
            case .long:
                Text(store.active?.session?.cardioActivity == nil
                     ? "如果是忘了结束，请先返回，在「训练设置」里填写「实际时长」。"
                     : "如果是忘了结束，请先返回填写「实际时长」。")
            }
        }
        .alert("删除动作？", isPresented: Binding(
            get: { deletingExercise != nil },
            set: { if !$0 { deletingExercise = nil } }
        ), presenting: deletingExercise) { target in
            Button("删除动作", role: .destructive) { deleteExercise(target) }
            Button("取消", role: .cancel) {}
        } message: { target in
            let groups = store.active?.session?.rows ?? []
            let completed = groups.indices.contains(target.index) ? groups[target.index].filter { $0["done"].bool }.count : 0
            if completed > 0 {
                Text("删除「\(target.title)」也会删除本次已记录的 \(completed) 组。原训练计划会保留。")
            } else {
                Text("从本次训练删除「\(target.title)」。原训练计划会保留。")
            }
        }
        .sheet(item: $panel, onDismiss: finishPanelDismissal) { item in
            NavigationStack {
                switch item {
                case .settings: NativeWorkoutSettingsPanel(store: store)
                case .watch:
                    if #available(iOS 17.0, *), let entry = store.active, let session = entry.session {
                        NativeWorkoutWatchPanel(context: watchContext(entry, session: session), cardio: session.watchCardioActivity)
                    }
                case .sync: syncPanel
                case .add: NativeWorkoutAddPanel(store: store) {
                    openedMove = max(0, (store.active?.session?.plan.exercises.count ?? 1) - 1)
                    focusedSet = .init(move: openedMove, row: 0)
                }
                case .demonstration:
                    if let panelMove {
                        NativeExerciseProgressView(store: store, move: panelMove, showsClose: true)
                    }
                case .exerciseSettings:
                    if let request = exerciseSettingsRequest { exerciseSettingsPanel(request) }
                case .finish:
                    NativeWorkoutFinishPanel(store: store, finishAt: finishAt) { record in
                        completed(record)
                        dismissAfterPanel = true
                        panel = nil
                    }
                }
            }
            .presentationDetents(item == .watch ? [.height(watchPanelHeight), .large] : item.detents)
            .presentationDragIndicator(.visible)
        }
    }

    private func exerciseSettingsMenu(_ index: Int, move: NativeJSON, session: NativeWorkoutSession, canReorder: Bool) -> some View {
        let title = NativeExerciseLabel(move, preservingNameQualifiers: true).name
        return NativeWorkoutExerciseMenu(title: title, index: index, canReplace: session.canReplaceExercise(at: index),
                                         canReorder: canReorder, canDelete: session.canRemoveExercise(at: index),
                                         canRemoveSet: session.canRemoveLastSet(move: index)) { action in
            guard let active = store.active else { return }
            let target = ExerciseTarget(workoutID: active.id, index: index, move: move)
            guard target.matches(active) else { return }
            edit = nil
            switch action {
            case .detail:
                panelMove = move
                panel = .demonstration
            case .delete:
                deletingExercise = target
            case .removeSet:
                edit = nil
                withAnimation(motion) { store.mutate { $0.removeLastSet(move: index) } }
            case .rest, .reorder, .replace:
                exerciseSettingsRequest = .init(action: action, target: target)
                panel = .exerciseSettings
            }
        }
    }

    @ViewBuilder private func exerciseSettingsPanel(_ request: ExerciseSettingsRequest) -> some View {
        let target = request.target
        if let active = store.active, active.id == target.workoutID, let session = active.session {
            switch request.action {
            case .rest:
                let seconds: Int? = if case .number(let value) = target.move["restSeconds"] { Int(exactly: value) } else { nil }
                let fallback = session.raw["defaultRestOverride"] == .null
                    ? session.plan.raw["defaultRestSeconds"] : session.raw["defaultRestOverride"]
                let defaultSeconds = fallback == .null ? NativePreferenceKey.restSeconds : (Int(exactly: fallback.number) ?? NativePreferenceKey.restSeconds)
                NativeWorkoutExerciseRestEditor(title: target.title, seconds: seconds, defaultSeconds: defaultSeconds) { newSeconds in
                    guard target.matches(store.active) else {
                        store.errorMessage = "这次训练里的动作已更新，请重新打开设置。"
                        return
                    }
                    store.mutate { _ = $0.setExerciseRest(newSeconds, at: target.index) }
                }
            case .reorder:
                NativeWorkoutExerciseOrderPanel(store: store, workoutID: target.workoutID) { from, to in
                    guard let result = store.editExercises(workoutID: target.workoutID, {
                        $0.reorderExercise(from: from, to: to)
                    }) else { return false }
                    updateExerciseSelection(result)
                    return true
                }
            case .replace:
                NativeWorkoutAddPanel(store: store, pick: .init(title: "替换动作", action: "替换") { replacement in
                    guard target.matches(store.active) else { return "动作已更新，请重新打开设置。" }
                    guard let result = store.editExercises(workoutID: target.workoutID, {
                        $0.replaceExercise(at: target.index, with: replacement)
                    }) else { return "请选择不同的动作。已经记录组次的动作不能替换。" }
                    updateExerciseSelection(result)
                    return nil
                }, didAdd: {})
            case .detail, .delete, .removeSet:
                EmptyView()
            }
        } else {
            Label("训练已结束", systemImage: "checkmark.circle").padding(20)
        }
    }

    private func deleteExercise(_ target: ExerciseTarget) {
        guard target.matches(store.active), let result = store.editExercises(workoutID: target.workoutID, {
            $0.removeExercise(at: target.index)
        }) else {
            store.errorMessage = "这次训练里的动作已更新，请重新打开设置。"
            return
        }
        updateExerciseSelection(result)
    }

    private func updateExerciseSelection(_ result: NativeWorkoutSession.ExerciseEdit) {
        withAnimation(motion) {
            openedMove = result.move(openedMove) ?? result.selectedMove ?? -1
            focusedSet = focusedSet.flatMap { result.position($0) }
            undoneSet = undoneSet.flatMap { result.position($0) }
            setToReveal = setToReveal.flatMap { result.position($0) }
            edit = nil
        }
    }

    private func finishPanelDismissal() {
        let resumes = resumeAfterPanel
        resumeAfterPanel = false
        guard dismissAfterPanel else {
            if resumes, store.active?.session?.isRunning == false { store.toggleClock() }
            return
        }
        dismissAfterPanel = false
        dismiss()
    }

    private func readOlderExerciseHistoryIfNeeded(before cutoff: String) async {
        guard !lookedUpOlderHistory, let moves = store.active?.session?.plan.exercises,
              moves.contains(where: { exerciseHistory.matching(.init($0)).isEmpty }),
              let cutoffDate = nativePlanDate(cutoff),
              let before = Calendar.current.date(byAdding: .day, value: -1, to: cutoffDate),
              let searchStart = Calendar.current.date(byAdding: .year, value: -1, to: .now) else { return }
        lookedUpOlderHistory = true
        await store.loadHistory(from: spotterDay(searchStart), through: spotterDay(before))
    }

    private func workout(_ entry: NativeWorkoutEntry, session: NativeWorkoutSession) -> some View {
        let compactHeight = verticalSizeClass == .compact
        let focused = workoutPresentation.usesFocusedLayout(for: session)
        let next = nextSet(session)
        let nextPosition = next.map { NativeWorkoutSession.SetPosition(move: $0.move, row: $0.row) }
        let focusedRest = focused && session.raw["rest"] != .null && store.activeSetCountdown == nil
        let position = focused ? focusedPosition(in: session, next: nextPosition) : nil
        return VStack(spacing: 0) {
            if !compactHeight { workoutHeader(entry, session: session, focused: focused) }
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if compactHeight { workoutHeader(entry, session: session, focused: focused) }
                        if let cardio = session.cardioActivity { NativeWorkoutCardioFields(store: store, activity: cardio) }
                        if let video = URL(string: session.plan.video), !session.plan.video.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                Link(destination: video) { Label("打开跟练视频", systemImage: "play.circle") }
                                Toggle("已完成跟练", isOn: Binding(get: { session.raw["finishedVideo"].bool }, set: { value in store.mutate { $0.raw["finishedVideo"] = .bool(value) } }))
                            }.spotterText(14).padding(13).spotterCard()
                        }
                        if focused {
                            focusedWorkout(session, position: position, next: nextPosition, resting: focusedRest)
                                .id("focused-workout-top")
                        } else {
                            let canReorder = session.exerciseOrderGroups.count > 1
                            ForEach(Array(session.plan.exercises.enumerated()), id: \.offset) { index, move in
                                exerciseCard(index, move: move, session: session, nextRow: showNext && next?.move == index ? next?.row : nil,
                                             canReorder: canReorder)
                            }
                        }
                        if session.plan.exercises.isEmpty && session.raw["cardio"] == .null {
                            VStack(spacing: 12) { tile("dumbbell", size: 44); Text("添加动作，开始记录训练").spotterText(15, .semibold); Button("添加动作") { panel = .add }.buttonStyle(SpotterNativeButtonStyle(primary: true)) }
                                .frame(maxWidth: .infinity).padding(30).spotterCard()
                        }
                        if let error = store.errorMessage { Text(error).spotterText(13).foregroundStyle(SpotterPalette.danger) }
                    }.padding(14)
                }
                .task(id: entry.key) {
                    if let timer = store.activeSetCountdown, !focused { revealSet(timer.position); return }
                    guard !focused, session.completedSets > 0, let next else { return }
                    revealSet(.init(move: next.move, row: next.row))
                }
                .onChange(of: store.latestSetCompletionID) { _ in
                    guard let completed = store.undoableSet, let session = store.active?.session else { return }
                    undoneSet = nil
                    if focused {
                        focusedSet = nil
                        edit = nil
                        withAnimation(motion) { scroll.scrollTo("focused-workout-top", anchor: .top) }
                        return
                    }
                    guard let target = session.nextSet(after: completed),
                          completed.move != target.move,
                          autoAdvance || session.isInSameGroup(completed.move, target.move) else { return }
                    revealSet(target)
                }
                .onChange(of: focusedRest) { _ in
                    if focused { withAnimation(motion) { scroll.scrollTo("focused-workout-top", anchor: .top) } }
                }
                .task(id: setToReveal) {
                    guard let target = setToReveal, !focused else { return }
                    await Task.yield()
                    guard !Task.isCancelled, target == setToReveal, target.move == openedMove else { return }
                    withAnimation(motion) { scroll.scrollTo(target, anchor: .center) }
                    setToReveal = nil
                }
            }
            .background(SpotterPalette.background).clipShape(UnevenTopRoundedShape(radius: 23))
            ZStack(alignment: .bottom) {
                if let edit { keypad(edit, session: session).transition(.move(edge: .bottom).combined(with: .opacity)) }
                else {
                    VStack(spacing: 0) {
                        if focused { focusedAction(session, position: position, hasNext: nextPosition != nil, resting: focusedRest) }
                        actionBar(session)
                    }
                    .transition(.opacity)
                }
            }
            .animation(motion, value: edit != nil)
        }.background(focused ? SpotterPalette.background : SpotterPalette.wash).toolbar(.hidden, for: .navigationBar)
    }

    @ViewBuilder private func workoutHeader(_ entry: NativeWorkoutEntry, session: NativeWorkoutSession, focused: Bool) -> some View {
        if focused { focusedHeader(entry, session: session) }
        else { editorHeader(entry, session: session) }
    }

    private func focusedHeader(_ entry: NativeWorkoutEntry, session: NativeWorkoutSession) -> some View {
        let volume = session.volumeKg
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                VStack(alignment: .leading, spacing: 1) {
                    if session.raw["planId"].string.isEmpty {
                        TextField("输入训练标题", text: workoutTitleBinding(session))
                            .font(.subheadline.bold())
                    } else {
                        Text(entry.title).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    HStack(spacing: 4) {
                        workoutElapsed(session).font(.subheadline.weight(.semibold)).foregroundStyle(accent.tint)
                        syncIndicator
                        if #available(iOS 17.0, *) {
                            NativeWatchWorkoutBPM(context: watchContext(entry, session: session))
                        }
                        Text(session.plan.category).font(.caption2).foregroundStyle(SpotterPalette.muted).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                focusedHeaderIcon(session.isRunning ? "暂停计时" : "继续计时", symbol: session.isRunning ? "pause.fill" : "play.fill") { store.toggleClock() }
                    .accessibilityIdentifier("workout-clock-toggle")
                focusedHeaderIcon("撤销上一组", symbol: "arrow.uturn.backward", action: undoLatestSet)
                    .disabled(store.undoableSet == nil || edit != nil)
                    .accessibilityIdentifier("workout-undo-set")
                Button { finish(entry) } label: {
                    Text("结束训练")
                        .font(.caption.weight(.bold)).lineLimit(1)
                        .padding(.horizontal, 9).frame(minHeight: 44)
                        .foregroundStyle(accent.tint)
                        .background(accent.selection, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.spotterPress)
                .disabled(edit != nil)
                .accessibilityIdentifier("workout-finish")
            }
            HStack(spacing: 10) {
                ProgressView(value: Double(session.completedSets), total: Double(max(1, session.totalSets)))
                    .tint(accent.tint).accessibilityHidden(true)
                    .animation(motion, value: session.completedSets)
                Text("\(session.completedSets)/\(session.totalSets) 组")
                    .font(.caption.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(SpotterPalette.muted)
                    .fixedSize()
                    .accessibilityIdentifier("workout-sets-progress")
                if volume > 0 {
                    let total = volume.formatted(.number.precision(.fractionLength(0...1)).rounded(rule: .toNearestOrAwayFromZero))
                    Text("\(total) kg")
                        .font(.caption2).monospacedDigit().foregroundStyle(SpotterPalette.muted)
                        .fixedSize().accessibilityLabel("训练容量 \(total) 千克")
                }
            }
        }
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 4)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func focusedHeaderIcon(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.subheadline.weight(.semibold))
                .frame(width: 44, height: 44)
                .background(SpotterPalette.card, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.spotterPress)
        .accessibilityLabel(title)
    }

    private func workoutElapsed(_ session: NativeWorkoutSession) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(NativeWorkoutView.duration(session.elapsedMilliseconds(at: Int64(context.date.timeIntervalSince1970 * 1_000))))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
        }
        .accessibilityIdentifier("workout-elapsed")
    }

    private func workoutTitleBinding(_ session: NativeWorkoutSession) -> Binding<String> {
        Binding(get: { session.plan.title == "自由训练" ? "" : session.plan.title }, set: { value in
            let title = value.trimmingCharacters(in: .whitespaces)
            store.mutate { $0.raw["plan"]["title"] = .string(title.isEmpty ? "自由训练" : value.limited(toUTF16: 100)) }
        })
    }

    private func editorHeader(_ entry: NativeWorkoutEntry, session: NativeWorkoutSession) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                HStack(spacing: 7) {
                    workoutElapsed(session).font(.system(size: 43, weight: .heavy)).tracking(-2)
                    Button { store.toggleClock() } label: {
                        Image(systemName: session.isRunning ? "pause.fill" : "play.fill").font(.system(size: 16))
                            .frame(width: 44, height: 44)
                            .background(SpotterPalette.card, in: Circle())
                            .contentShape(Rectangle())
                    }
                        .buttonStyle(.spotterPress)
                        .accessibilityLabel(session.isRunning ? "暂停计时" : "继续计时")
                        .accessibilityIdentifier("workout-clock-toggle")
                }
                Spacer(minLength: 5)
                Button(action: undoLatestSet) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .background(SpotterPalette.card.opacity(0.8), in: Circle())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.spotterPress)
                .opacity(store.undoableSet == nil ? 0.4 : 1)
                .disabled(store.undoableSet == nil || edit != nil)
                .accessibilityLabel("撤销上一组")
                .accessibilityIdentifier("workout-undo-set")
                Button("结束训练") { finish(entry) }
                    .spotterText(14, .bold, limit: 1.15).buttonStyle(SpotterNativeButtonStyle(primary: true))
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(edit != nil)
                    .accessibilityIdentifier("workout-finish")
            }
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(session.plan.category).spotterText(11).foregroundStyle(SpotterPalette.muted)
                        syncIndicator
                        if #available(iOS 17.0, *) {
                            NativeWatchWorkoutBPM(context: watchContext(entry, session: session))
                        }
                    }
                    if session.raw["planId"].string.isEmpty {
                        HStack(spacing: 5) {
                            Image(systemName: "pencil.line").font(.system(size: 15)).foregroundStyle(SpotterPalette.muted)
                            TextField("输入训练标题", text: workoutTitleBinding(session))
                                .spotterText(16, .bold)
                        }.padding(.horizontal, 9).padding(.vertical, 7).background(SpotterPalette.card.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                    } else {
                        Text(entry.title).spotterText(18, .bold)
                    }
                }
                Spacer(minLength: 0)
                if let cardio = session.cardioActivity {
                    Image(systemName: cardio.symbol).font(.title3).foregroundStyle(SpotterPalette.muted)
                        .accessibilityHidden(true)
                } else {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text("\(session.completedSets)/\(session.totalSets) 组").spotterText(14, .bold)
                            .accessibilityIdentifier("workout-sets-progress")
                        Text("\(session.volumeKg.formatted(.number.precision(.fractionLength(0...1)).rounded(rule: .toNearestOrAwayFromZero))) kg 容量").spotterText(11).foregroundStyle(SpotterPalette.muted)
                    }
                }
            }
            if session.raw["rest"] != .null { restTimer(session) }
        }.padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)
    }

    private func watchContext(_ entry: NativeWorkoutEntry, session: NativeWorkoutSession) -> NativeWatchWorkoutContext {
        .init(owner: store.owner, workoutID: entry.id, isRunning: session.isRunning)
    }

    private var syncIndicator: some View {
        let status = store.draftSyncStatus
        return Button { panel = .sync } label: {
            Image(systemName: status.icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(store.syncProblem != nil || status == .localSaveFailed ? SpotterPalette.danger : SpotterPalette.muted)
                .frame(minWidth: 30, minHeight: 26)
                // 图标旁只有文字，向外扩大点按区，不改变顶栏高度。
                .padding(9)
                .contentShape(Rectangle())
                .padding(-9)
        }
        .buttonStyle(.spotterPress)
        .accessibilityLabel(status.title)
        .accessibilityHint("查看训练同步状态")
        .accessibilityIdentifier("workout-sync-status")
    }

    private var syncPanel: some View {
        Form {
            NativeWorkoutSyncLabel(status: store.draftSyncStatus)
            if let problem = store.syncProblem { Text(problem).font(.footnote) }
            if store.draftSyncStatus != .synced, store.networkAvailable != false {
                Button("重试") { Task { await store.syncLocalChanges() } }
                    .disabled(store.isSyncing)
            }
        }
        .navigationTitle("训练同步").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { panel = nil } } }
    }

    @ViewBuilder private func focusedWorkout(_ session: NativeWorkoutSession, position: NativeWorkoutSession.SetPosition?,
                                             next: NativeWorkoutSession.SetPosition?, resting: Bool) -> some View {
        if resting {
            NativeFocusedWorkoutRestView(session: session, next: showNext ? next : nil,
                                         onAdjust: adjustRest,
                                         onTick: observeRestTime)
                .onDisappear { lastRestRemaining = nil }
        } else if let position {
            let move = session.plan.exercises[position.move]
            let rows = session.rows[position.move]
            let previous = exerciseHistory.matching(.init(move)).first {
                $0.isTimed == (move["seconds"].number > 0) && $0.warmup == NativeExerciseLabel(move).warmup
            }
            let previousLine = previous.flatMap { NativeExerciseHistory.previousRows(for: rows, from: $0, move: move)[position.row] }
            NativeFocusedWorkoutSetView(session: session, position: position,
                                        next: showNext ? followingSet(in: session, after: position) : nil,
                                        previous: previousLine, previousUnit: previous?.unit, showTempo: showTempo,
                                        showEffort: showEffort,
                                        onSelect: { selected in edit = nil; focusedSet = selected },
                                        onEdit: { key, right, value in
                                            activate(.init(move: position.move, row: position.row, key: key, right: right), value: value)
                                        },
                                        onAdjust: { key, right, step in
                                            // 数字键盘还开着旧数字，再按「向下填」会把它写回去。
                                            edit = nil
                                            guard let line = store.active?.session?.line(at: position) else { return }
                                            let value = (right ? line["right"] : line)[key].number + step
                                            if right { store.setRightNumber(move: position.move, row: position.row, key: key, value: value) }
                                            else { store.setNumber(move: position.move, row: position.row, key: key, value: value) }
                                        },
                                        onDemonstration: { edit = nil; panelMove = move; panel = .demonstration },
                                        onAddSet: { store.mutate { $0.addSet(move: position.move) } },
                                        exerciseSettings: {
                                            exerciseSettingsMenu(position.move, move: move, session: session, canReorder: session.exerciseOrderGroups.count > 1)
                                        }) {
                timedSetControl(session, position: position)
            }
        }
    }

    @ViewBuilder private func focusedAction(_ session: NativeWorkoutSession, position: NativeWorkoutSession.SetPosition?,
                                            hasNext: Bool, resting: Bool) -> some View {
        if resting {
            focusedButton(hasNext ? "进入下一组" : "返回训练", symbol: "arrow.right") { store.mutate { $0.clearRest() } }
                .accessibilityIdentifier("workout-rest-skip")
        } else if let position, let line = session.line(at: position) {
            let done = line["done"].bool
            let number = position.row + 1
            focusedButton(done ? "标记第 \(number) 组未完成" : "完成第 \(number) 组",
                          symbol: done ? "arrow.uturn.backward" : "checkmark", primary: !done) {
                toggleDone(move: position.move, row: position.row)
            }
            .accessibilityIdentifier("workout-focus-complete")
        }
    }

    private func focusedButton(_ title: String, symbol: String, primary: Bool = true, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 17)
        return Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.body.weight(.bold))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(primary ? SpotterPalette.deep : SpotterPalette.ink)
                .background(primary ? accent.fill : SpotterPalette.card, in: shape)
                .overlay { shape.strokeBorder(primary ? .clear : SpotterPalette.line).allowsHitTesting(false) }
                .contentShape(shape)
        }
        .buttonStyle(.spotterPress)
        .padding(.horizontal, 14)
        .padding(.top, 5)
    }

    private func focusedPosition(in session: NativeWorkoutSession, next: NativeWorkoutSession.SetPosition?) -> NativeWorkoutSession.SetPosition? {
        if let focusedSet, session.plan.exercises.indices.contains(focusedSet.move), session.line(at: focusedSet) != nil {
            return focusedSet
        }
        if let position = store.activeSetCountdown?.position ?? next ?? store.undoableSet { return position }
        let rows = session.rows
        guard let move = rows.indices.last(where: { session.plan.exercises.indices.contains($0) && !rows[$0].isEmpty }),
              let row = rows[move].indices.last else { return nil }
        return .init(move: move, row: row)
    }

    private func followingSet(in session: NativeWorkoutSession,
                              after position: NativeWorkoutSession.SetPosition) -> NativeWorkoutSession.SetPosition? {
        var preview = session
        preview.setLine(move: position.move, row: position.row, key: "done", value: .bool(true))
        return preview.nextSet(after: position)
    }

    private func restTimer(_ session: NativeWorkoutSession) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let rest = session.restStatus(at: Int64(context.date.timeIntervalSince1970 * 1_000)) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        restSummary(rest).fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                        restControls(rest)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        restSummary(rest)
                        restControls(rest)
                    }
                }
                .onAppear { lastRestRemaining = rest.remainingSeconds }
                .onChange(of: rest.remainingSeconds, perform: observeRestTime)
            }
        }
    }

    private func observeRestTime(_ remaining: Int) {
        if (lastRestRemaining ?? 0) > 0, remaining == 0, phase == .active {
            spotterAnnounce("休息结束，可以开始下一组")
            if restSound { AudioServicesPlaySystemSound(1057) }
            if restHaptics { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        }
        lastRestRemaining = remaining
    }

    private func adjustRest(by seconds: Int) {
        store.mutate { $0.adjustRest(by: seconds) }
        if let left = store.active?.session?.restStatus()?.remainingSeconds, left > 0 { spotterAnnounce("休息剩余 \(left) 秒") }
    }

    private func restSummary(_ rest: NativeWorkoutSession.RestStatus) -> some View {
        HStack(spacing: 6) {
            Text(rest.remainingSeconds > 0 ? rest.kind : "休息结束").font(.caption.weight(.semibold))
            if rest.remainingSeconds > 0 {
                Text(NativeWorkoutView.duration(rest.remainingSeconds * 1_000))
                    .font(.subheadline.bold()).monospacedDigit().contentTransition(.numericText(countsDown: true))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(rest.remainingSeconds > 0 ? rest.kind : "休息结束")
        .accessibilityValue(rest.remainingSeconds > 0 ? "剩余 \(rest.remainingSeconds) 秒" : "")
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityIdentifier("workout-rest-summary")
    }

    private func restControls(_ rest: NativeWorkoutSession.RestStatus) -> some View {
        HStack(spacing: 4) {
            restButton("−15 秒") { adjustRest(by: -15) }
                .disabled(rest.remainingSeconds == 0)
                .accessibilityLabel("减少休息 15 秒")
                .accessibilityIdentifier("workout-rest-less")
            restButton("+15 秒") { adjustRest(by: 15) }
                .disabled(rest.remainingSeconds >= NativeWorkoutSession.maximumRestSeconds)
                .accessibilityLabel("增加休息 15 秒")
                .accessibilityIdentifier("workout-rest-more")
            restButton(rest.remainingSeconds > 0 ? "跳过" : "关闭") { store.mutate { $0.clearRest() } }
                .accessibilityLabel(rest.remainingSeconds > 0 ? "跳过休息" : "关闭休息计时")
                .accessibilityIdentifier("workout-rest-skip")
        }
    }

    private func restButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.caption.weight(.semibold))
                .padding(.horizontal, 8).frame(minHeight: 26)
                .background(SpotterPalette.card.opacity(0.8), in: Capsule())
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }.buttonStyle(.spotterPress)
    }

    private func exerciseCard(_ index: Int, move: NativeJSON, session: NativeWorkoutSession, nextRow: Int?, canReorder: Bool) -> some View {
        let rows = session.rows.indices.contains(index) ? session.rows[index] : []
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Button { withAnimation(motion) { openedMove = openedMove == index ? -1 : index; edit = nil } } label: {
                    HStack(spacing: 9) {
                        Text(move["sourceSlot"].string.isEmpty ? "\(index + 1)" : move["sourceSlot"].string).spotterText(13, .bold).lineLimit(1).minimumScaleFactor(0.7).frame(width: 34, height: 30).background(SpotterPalette.wash, in: RoundedRectangle(cornerRadius: 8))
                        Text(move["name"].string).spotterText(16, .bold).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Text("\(rows.filter { $0["done"].bool }.count)/\(rows.count) 组")
                            .spotterText(12).foregroundStyle(SpotterPalette.muted)
                            .monospacedDigit().fixedSize()
                        Image(systemName: "chevron.down").font(.system(size: 12)).foregroundStyle(SpotterPalette.muted)
                            .rotationEffect(.degrees(openedMove == index ? 180 : 0))
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }.buttonStyle(.spotterPress)
                    .accessibilityValue(openedMove == index ? "已展开" : "已收起")
                exerciseSettingsMenu(index, move: move, session: session, canReorder: canReorder)
            }
            exerciseSummary(index, move: move, category: session.plan.category)
            if openedMove == index {
                let warmup = NativeExerciseLabel(move).warmup
                let previous = exerciseHistory.matching(.init(move)).first {
                    $0.isTimed == (move["seconds"].number > 0) &&
                        $0.warmup == warmup
                }
                let reference = previous.map { NativeExerciseHistory.previousRows(for: rows, from: $0, move: move) }
                let suggestion = session.plan.adaptsLoads ? exerciseHistory.increase(for: move) : nil
                VStack(alignment: .leading, spacing: 8) {
                    if !move["cue"].string.isEmpty { Text(move["cue"].string).spotterText(13).foregroundStyle(SpotterPalette.muted) }
                    if let previous, let reference, zip(rows, reference).contains(where: { row, source in
                        source.map { NativeExerciseHistory.copied(row, from: $0, record: previous, move: move) != row } ?? false
                    }) {
                        reuseButton(index, move: move, record: previous).buttonStyle(.spotterControl)
                    }
                    if let suggestion { progressionButton(index, move: move, rows: rows, suggestion: suggestion) }
                    ForEach(Array(rows.enumerated()), id: \.offset) { row, line in
                        setRow(index, row: row, move: move, line: line, session: session,
                               previous: reference?[row], previousUnit: previous?.unit, isNext: row == nextRow)
                            .id(NativeWorkoutSession.SetPosition(move: index, row: row))
                    }
                    Button { withAnimation(motion) { store.mutate { $0.addSet(move: index) } } } label: { Label("增加一组", systemImage: "plus").spotterText(13, .semibold).frame(maxWidth: .infinity) }
                        .buttonStyle(SpotterNativeButtonStyle(primary: false)).disabled((session.rows.indices.contains(index) ? session.rows[index].count : 30) >= 30)
                }.transition(.offset(y: -5).combined(with: .opacity))
            }
        }.padding(12).spotterCard()
    }

    private func exerciseSummary(_ index: Int, move: NativeJSON, category: String) -> some View {
        let summary = HStack(spacing: 6) {
            Text(prescription(move)).spotterText(13).foregroundStyle(SpotterPalette.muted)
            if showTempo, let tempo = NativeExerciseTempo.display(move, category: category) {
                Text(tempo.prescribed ? tempo.value : "建议 \(tempo.value)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(accent.tint)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(SpotterPalette.wash, in: Capsule())
                    .fixedSize()
                    .accessibilityLabel(tempo.accessibilityDescription)
                    .accessibilityIdentifier("workout-exercise-tempo-\(index)")
            }
        }
        let demonstration = Button {
            edit = nil
            panelMove = move
            panel = .demonstration
        } label: {
            Label("动作演示", systemImage: "play.rectangle")
                .font(.caption2.weight(.semibold)).fixedSize()
                .padding(.horizontal, 8)
                .frame(height: 25)
                .background(SpotterPalette.background, in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.spotterPress)
        .accessibilityIdentifier("workout-exercise-demonstration-\(index)")
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                summary.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                demonstration
            }
            VStack(alignment: .leading, spacing: 0) {
                summary
                demonstration.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private func reuseButton(_ index: Int, move: NativeJSON, record: NativeExerciseHistory.Record) -> some View {
        Button {
            edit = nil
            changeExerciseRows(index, move: move) { rows in
                let sources = NativeExerciseHistory.previousRows(for: rows, from: record, move: move)
                return zip(rows, sources).map { row, previous in
                    previous.map { NativeExerciseHistory.copied(row, from: $0, record: record, move: move) } ?? row
                }
            }
            setFeedback.impactOccurred()
        } label: {
            Label("沿用上次", systemImage: "arrow.uturn.backward")
                .font(.caption.weight(.semibold))
        }
        .accessibilityIdentifier("workout-reuse-exercise")
        .accessibilityHint("填入对应的未完成组，可以继续编辑")
    }

    @ViewBuilder private func progressionButton(_ index: Int, move: NativeJSON, rows: [NativeJSON],
                                                suggestion: NativeExerciseHistory.Increase) -> some View {
        if rows.contains(where: { NativeExerciseHistory.withIncrease($0, suggestion: suggestion) != $0 }) {
            let unit = NativeExerciseHistory.unit(of: move)
            let display = suggestion.rightWeight.map { "左 \(suggestion.weight.formatted()) · 右 \($0.formatted()) \(unit)" }
                ?? "\(suggestion.weight.formatted()) \(unit)"
            HStack(alignment: .center, spacing: 7) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("连续两次达到目标").font(.caption.weight(.semibold))
                    Text("建议试 \(display)").font(.caption).foregroundStyle(SpotterPalette.muted)
                }
                Spacer(minLength: 0)
                Button("采用重量") {
                    edit = nil
                    changeExerciseRows(index, move: move) { $0.map { NativeExerciseHistory.withIncrease($0, suggestion: suggestion) } }
                    setFeedback.impactOccurred()
                }
                .buttonStyle(.spotterControl)
                .font(.caption.weight(.semibold))
                .accessibilityIdentifier("workout-adopt-exercise-load")
            }
            .padding(9).background(SpotterPalette.wash, in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func changeExerciseRows(_ index: Int, move: NativeJSON, transform: ([NativeJSON]) -> [NativeJSON]) {
        store.mutate { session in
            var rows = session.rows
            guard rows.indices.contains(index), session.plan.exercises.indices.contains(index),
                  session.plan.exercises[index] == move else { return }
            let updated = transform(rows[index])
            guard updated != rows[index] else { return }
            rows[index] = updated
            session.raw["rows"] = .array(rows.map(NativeJSON.array))
        }
    }

    private func setRow(_ moveIndex: Int, row: Int, move: NativeJSON, line: NativeJSON, session: NativeWorkoutSession,
                        previous: NativeJSON?, previousUnit: String?, isNext: Bool) -> some View {
        HStack(alignment: .top, spacing: 4) {
            VStack(spacing: 3) {
                Text("\(row + 1)").spotterText(16, .bold).lineLimit(1).minimumScaleFactor(0.6)
                if !line["kind"].string.isEmpty { Text(line["kind"].string == "warmup" ? "热身" : "递减").spotterText(9).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(SpotterPalette.muted) }
            }.frame(width: 24, height: 50)
            VStack(spacing: 5) {
                HStack(spacing: 5) {
                    setNumber(NativeSetTarget(move: moveIndex, row: row, key: "weight"), label: line["right"] == .null ? move["unit"].string : "左 \(move["unit"].string)", value: line["weight"].number, done: line["done"].bool)
                    let timed = move["seconds"].number > 0 || line["seconds"].number > 0
                    setNumber(NativeSetTarget(move: moveIndex, row: row, key: timed ? "seconds" : "reps"), label: timed ? "秒数" : (line["right"] == .null ? "次数" : "左 次数"), value: line[timed ? "seconds" : "reps"].number, done: line["done"].bool)
                }
                if case .object = line["right"] {
                    HStack(spacing: 5) {
                        setNumber(NativeSetTarget(move: moveIndex, row: row, key: "weight", right: true), label: "右 \(move["unit"].string)", value: line["right"]["weight"].number, done: line["done"].bool)
                        setNumber(NativeSetTarget(move: moveIndex, row: row, key: "reps", right: true), label: "右 次数", value: line["right"]["reps"].number, done: line["done"].bool)
                    }
                }
                if showEffort && line["rpe"] != .null { Text("RPE \(line["rpe"].number.formatted())").spotterText(11, .semibold).padding(.horizontal, 7).padding(.vertical, 4).background(SpotterPalette.wash, in: RoundedRectangle(cornerRadius: 7)).frame(maxWidth: .infinity, alignment: .leading) }
                if let previous, let previousUnit {
                    Text("上次 " + NativeExerciseHistory.amount(previous, unit: previousUnit, showEffort: showEffort))
                        .font(.caption2)
                        .foregroundStyle(SpotterPalette.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                timedSetControl(session, position: .init(move: moveIndex, row: row))
            }
            Button { toggleDone(move: moveIndex, row: row) } label: {
                Image(systemName: line["done"].bool ? "checkmark.circle.fill" : "circle").font(.system(size: 24, weight: .medium)).frame(width: 44, height: 50).contentShape(Rectangle())
                    .foregroundStyle(line["done"].bool ? SpotterPalette.accent : SpotterPalette.muted.opacity(0.55))
                    .scaleEffect(line["done"].bool ? 1.08 : 1)
            }
            .buttonStyle(.spotterPress)
            .accessibilityLabel("标记第\(row + 1)组\(line["done"].bool ? "未完成" : "完成")")
            .accessibilityHint(isNext ? "下一组" : "")
            .accessibilityIdentifier("workout-set-done-\(moveIndex)-\(row)")
        }
        .padding(7)
        .background(line["done"].bool ? SpotterPalette.wash : SpotterPalette.background, in: RoundedRectangle(cornerRadius: 11))
        .overlay {
            if isNext {
                RoundedRectangle(cornerRadius: 11).strokeBorder(accent.tint.opacity(0.55)).allowsHitTesting(false)
            }
        }
        .animation(motion, value: line["done"].bool)
    }

    @ViewBuilder private func timedSetControl(_ session: NativeWorkoutSession, position: NativeWorkoutSession.SetPosition) -> some View {
        if session.countdownTarget(at: position) != nil {
            let running = store.activeSetCountdown
            let id = "\(position.move)-\(position.row)"
            if let timer = running, timer.position == position {
                HStack(spacing: 8) {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let elapsed = session.elapsedMilliseconds(at: Int64(context.date.timeIntervalSince1970 * 1_000))
                        let remaining = timer.remaining(at: elapsed)
                        HStack(spacing: 5) {
                            Image(systemName: remaining == 0 ? "checkmark" : "timer")
                            Text(NativeWorkoutView.duration(remaining * 1_000)).monospacedDigit()
                            if remaining == 0 || !session.isRunning {
                                Text(remaining == 0 ? "计时结束" : "已暂停").font(.caption)
                            }
                        }
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(accent.tint)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(remaining == 0 ? "计时结束" : !session.isRunning ? "计时已暂停" : "动作倒计时")
                        .accessibilityValue("剩余 \(remaining) 秒")
                        .accessibilityAddTraits(.updatesFrequently)
                        .accessibilityIdentifier("workout-set-timer-countdown-\(id)")
                        .onChange(of: remaining) { left in
                            if left == 0 { spotterAnnounce("计时结束，可以完成这一组") }
                        }
                    }
                    Spacer(minLength: 0)
                    Button { store.cancelSetCountdown(at: position) } label: { Image(systemName: "xmark") }
                        .buttonStyle(.spotterControl)
                        .accessibilityLabel("取消计时")
                }
                .padding(.leading, 10)
                .background(accent.selection, in: RoundedRectangle(cornerRadius: 12))
            } else {
                Button {
                    edit = nil
                    store.startSetCountdown(at: position)
                } label: {
                    Label("开始计时", systemImage: "play.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.spotterControl)
                .disabled(running != nil)
                .accessibilityHint(running == nil ? "按本组秒数倒计时" : "已有一组正在计时")
                .accessibilityIdentifier("workout-set-timer-start-\(id)")
            }
        }
    }

    private func toggleDone(move: Int, row: Int) {
        edit = nil
        guard store.toggleDone(move: move, row: row) else { return }
        setFeedback.impactOccurred()
    }

    private func undoLatestSet() {
        guard let position = store.undoLastCompletedSet() else { return }
        setFeedback.impactOccurred()
        edit = nil
        undoneSet = position
        revealSet(position)
    }

    private func revealSet(_ position: NativeWorkoutSession.SetPosition) {
        withAnimation(motion) {
            openedMove = position.move
            focusedSet = position
            setToReveal = position
        }
    }

    private func updateIdleTimer(_ enabled: Bool) {
        if enabled && !UIApplication.shared.isIdleTimerDisabled {
            UIApplication.shared.isIdleTimerDisabled = true
            changedIdleTimer = true
        } else if !enabled && changedIdleTimer {
            UIApplication.shared.isIdleTimerDisabled = false
            changedIdleTimer = false
        }
    }

    private func setNumber(_ target: NativeSetTarget, label: String, value: Double, done: Bool) -> some View {
        Button { activate(target, value: value) } label: {
            VStack(spacing: 1) { Text(label).spotterText(10, .semibold).foregroundStyle(SpotterPalette.muted); Text(value.formatted(.number.precision(.fractionLength(0...2)))).spotterText(19, .bold).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6) }
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(edit == target ? accent.selection : done ? SpotterPalette.wash.opacity(0.4) : SpotterPalette.card, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(edit == target ? accent.tint : SpotterPalette.line, lineWidth: edit == target ? 2 : 1))
        }.buttonStyle(.spotterPress).accessibilityLabel("第\(target.row + 1)组\(label) \(value.formatted())")
            .accessibilityAddTraits(edit == target ? .isSelected : [])
    }

    private func actionBar(_ session: NativeWorkoutSession) -> some View {
        HStack(spacing: 3) {
            footerAction("最小化", symbol: "arrow.down.right.and.arrow.up.left") { Task { await store.saveDraft() }; dismiss() }
            footerAction("更多", symbol: "ellipsis") { panel = .settings }
            if session.cardioActivity == nil {
                Button { panel = .add } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "plus").font(.system(size: 20, weight: .semibold))
                        Text("加动作").spotterText(10, .bold).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(SpotterChoiceStyle(selected: true, horizontalPadding: 1))
                .disabled(session.plan.exercises.count >= 30)
            }
            if #available(iOS 17.0, *) {
                footerAction("手表", symbol: "applewatch") { panel = .watch }
                    .accessibilityHint("连接 Apple Watch 并查看实时心率")
                    .accessibilityIdentifier("workout-watch")
            }
            footerAction("退出", symbol: "rectangle.portrait.and.arrow.right", action: exitWorkout)
                .accessibilityHint("暂停计时并返回")
                .accessibilityIdentifier("workout-exit")
        }
        .spotterGlassToolbar()
        .padding(.horizontal, 10).padding(.vertical, 5)
    }

    private func prompt(_ prompt: WorkoutPrompt, for draft: NativeWorkoutEntry) {
        workoutPrompt = (prompt, draft)
    }

    private func exitWorkout() {
        store.pauseClock()
        guard store.active?.session?.isRunning == false else { return }
        Task { await store.saveDraft() }
        dismiss()
    }

    private func footerAction(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 19))
                Text(title).spotterText(10, .semibold).lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
        }
        .buttonStyle(SpotterChoiceStyle(selected: false, horizontalPadding: 1))
    }
    private func activate(_ target: NativeSetTarget, value: Double) {
        edit = target
        // 还没填的 RPE 显示为空，输入后才写进记录。小数点固定用「.」，与键盘一致。
        editText = target.key == "rpe" && value == 0 ? ""
            : value.formatted(.number.grouping(.never).precision(.fractionLength(0...2)).locale(Locale(identifier: "en_US_POSIX")))
        pristine = true
        openedMove = target.move
        // 旁白的焦点跟到键盘上方的读数，不然键盘在屏幕另一头，听不出已经打开。
        guard UIAccessibility.isVoiceOverRunning else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            readsKeypad = true
        }
    }
    private func nextSet(_ session: NativeWorkoutSession) -> NativeSetTarget? {
        let reopened = undoneSet.flatMap { position in
            session.plan.exercises.indices.contains(position.move) && session.line(at: position)?["done"].bool == false
                ? position : nil
        }
        let position = reopened ?? session.nextSet(after: store.undoableSet)
        return position.map { NativeSetTarget(move: $0.move, row: $0.row, key: "weight") }
    }
    private func finish(_ entry: NativeWorkoutEntry) {
        guard store.active?.key == entry.key, let session = store.active?.session else { return }
        let remaining = session.totalSets - session.completedSets
        // 昨晚做完、今早才点结束：先问按哪个时间保存，免得记成今天，还多出一整夜的时长。
        if let last = store.idleSince {
            store.settleIdleClock()
            prompt(.idle(last, remaining: max(0, remaining)), for: entry)
            return
        }
        // 还有没做完的组时先确认。这时不暂停计时，点错了可以原样接着练。全部做完时照旧一下结束。
        if remaining > 0, session.hasCheckinContent() {
            prompt(.unfinished(remaining), for: entry)
            return
        }
        if session.cardioActivity != nil, session.raw["cardio"]["durationSeconds"].number < 1,
           session.elapsedMilliseconds() < 60_000, session.hasCheckinContent() {
            prompt(.brief, for: entry)
            return
        }
        // 有氧和跟练没有逐组记录，只能看计时。走了四小时以上、又没手填时长，先确认一次。
        let elapsed = session.elapsedMilliseconds()
        let typed = session.cardioActivity == nil ? session.raw["minutes"].number : session.raw["cardio"]["durationSeconds"].number
        if session.completedSets == 0, session.hasCheckinContent(), typed <= 0, elapsed >= 4 * 3_600_000 {
            prompt(.long(elapsed / 60_000), for: entry)
            return
        }
        saveCheckin(entry)
    }

    private func saveCheckin(_ entry: NativeWorkoutEntry, at end: Int64? = nil) {
        finishAt = end
        let wasRunning = store.active?.session?.isRunning == true
        store.pauseClock()
        guard store.active?.key == entry.key, let session = store.active?.session, !session.isRunning else { return }
        if !session.hasCheckinContent() {
            prompt(.empty, for: entry)
            return
        }
        if (store.tracksWorkoutProtein && !store.proteinProducts.isEmpty) || store.active?.data["proteinShake"].bool == true {
            resumeAfterPanel = wasRunning
            panel = .finish
        } else {
            Task {
                if let record = await store.finish(at: end) { completed(record); dismiss() }
            }
        }
    }

    private func keypad(_ target: NativeSetTarget, session: NativeWorkoutSession) -> some View {
        let line = session.line(at: .init(move: target.move, row: target.row)) ?? .null
        let moves = session.plan.exercises
        let move = moves.indices.contains(target.move) ? moves[target.move] : .null
        let split = line["right"] != .null
        let timed = move["seconds"].number > 0 || line["seconds"].number > 0
        let kind = line["kind"].string
        let field = target.key == "weight" ? "重量" : target.key == "reps" ? "次数" : target.key == "rpe" ? "RPE" : "秒数"
        let side = split && target.key != "rpe" ? (target.right ? "右侧" : "左侧") : ""
        let leftLabels = [move["unit"].string == "kg" ? "用 lb" : "用 kg", "热身组", "递减组", split ? "仅留左侧" : "记录左右"]
        let leftSelected = [false, kind == "warmup", kind == "drop", split]
        return VStack(spacing: 6) {
            HStack {
                HStack {
                    Text("第 \(target.row + 1) 组 · \(side)\(field)").spotterText(12).foregroundStyle(SpotterPalette.muted)
                    Text(editText.isEmpty ? (target.key == "rpe" ? "未填" : "0") : editText).spotterText(17, .bold).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
                .accessibilityFocused($readsKeypad)
                Spacer()
                Button("完成") { edit = nil }.spotterText(14, .bold).padding(7)
            }
            ForEach(0..<4) { row in
                HStack(spacing: 5) {
                    padAction(leftLabels[row], selected: leftSelected[row]) { leftAction(row, target: target) }
                        .disabled(row == 3 && timed && !split)
                    ForEach(0..<3) { column in
                        let value = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], [".", "0", "⌫"]][row][column]
                        Button { press(value, target: target) } label: { Text(value).font(.system(size: 23, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 44).background(SpotterPalette.card, in: RoundedRectangle(cornerRadius: 9)) }.buttonStyle(.spotterPress)
                            .accessibilityLabel(value == "⌫" ? "退格" : value == "." ? "小数点" : value)
                    }
                    padAction(["加一组", "向上填", "向下填", "RPE"][row]) { rightAction(row, target: target) }
                }
            }
        }.padding(10).background(SpotterPalette.wash).overlay(alignment: .top) { Rectangle().fill(SpotterPalette.line).frame(height: 1) }
    }
    private func padAction(_ label: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).spotterText(11, .semibold)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(selected ? accent.selection : SpotterPalette.background, in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.spotterPress)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private func press(_ digit: String, target: NativeSetTarget) {
        let accepted = NativeSetNumberText.pressing(digit, text: editText, pristine: pristine, field: target.key)
        // 每按一下都读出现在的数字。没接受的数字读原来的，漏按和多按都听得出来。
        let shown = accepted ?? editText
        spotterAnnounce(shown.isEmpty ? (target.key == "rpe" ? "未填" : "0") : shown)
        guard let text = accepted else { return }
        editText = text; pristine = false
        if target.key == "rpe" && text.isEmpty { store.clearEffort(move: target.move, row: target.row); return }
        guard let value = text.isEmpty ? 0 : NativeSetNumberText.number(in: text) else { return }
        if target.right { store.setRightNumber(move: target.move, row: target.row, key: target.key, value: value) }
        else { store.setNumber(move: target.move, row: target.row, key: target.key, value: value) }
    }
    private func leftAction(_ index: Int, target: NativeSetTarget) {
        if index == 0 { store.convertUnit(move: target.move); edit = nil }
        else if index == 1 { store.toggleSetKind(move: target.move, row: target.row, kind: "warmup") }
        else if index == 2 { store.toggleSetKind(move: target.move, row: target.row, kind: "drop") }
        else { store.toggleRight(move: target.move, row: target.row); edit = nil }
    }
    private func rightAction(_ index: Int, target: NativeSetTarget) {
        if index == 0 { store.mutate { $0.addSet(move: target.move) } }
        else if index == 3 {
            let value = store.active?.session?.line(at: .init(move: target.move, row: target.row))?["rpe"].number ?? 0
            activate(NativeSetTarget(move: target.move, row: target.row, key: "rpe"), value: value)
        } else if let value = editText.isEmpty && target.key != "rpe" ? 0 : NativeSetNumberText.number(in: editText) {
            guard value.isFinite, value >= 0, value <= NativeSetNumberText.maximum(for: target.key),
                  target.key != "rpe" || (value >= 1 && (value * 2).rounded() == value * 2) else { return }
            store.mutate { session in
                guard session.line(at: .init(move: target.move, row: target.row)) != nil else { return }
                let indices = index == 1 ? Array(0..<target.row) : Array((target.row + 1)..<session.rows[target.move].count)
                for row in indices {
                    if target.right { var right = session.rows[target.move][row]["right"]; guard case .object = right else { continue }; right[target.key] = .number(value); session.setLine(move: target.move, row: row, key: "right", value: right) }
                    else { session.setLine(move: target.move, row: row, key: target.key, value: .number(value)) }
                }
            }
        }
    }
}

struct UnevenTopRoundedShape: Shape {
    var radius: CGFloat
    func path(in rect: CGRect) -> Path { Path(UIBezierPath(roundedRect: rect, byRoundingCorners: [.topLeft, .topRight], cornerRadii: CGSize(width: radius, height: radius)).cgPath) }
}

private struct NativeWorkoutNotePanel: View {
    @ObservedObject var store: NativeWorkoutStore
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 18) {
            TextEditor(text: Binding(get: { store.active?.data["note"].string ?? "" }, set: { value in store.mutate { $0.raw["note"] = .string(value.limited(toUTF16: 1500)) } }))
                .spotterText(16).frame(minHeight: 130).padding(8).spotterCard()
            Button("完成") { dismiss() }.buttonStyle(SpotterNativeButtonStyle(primary: true)).frame(maxWidth: .infinity, alignment: .trailing)
            Spacer()
        }.padding(18).background(SpotterPalette.background).navigationTitle("训练心得").navigationBarTitleDisplayMode(.inline)
    }
}

private struct NativeWorkoutSettingsPanel: View {
    @ObservedObject var store: NativeWorkoutStore
    @Environment(\.dismiss) private var dismiss
    @State private var rest = 0.0
    @State private var minutes = 0.0
    @State private var savedRest: Double?
    var body: some View {
        // 有氧没有组间休息，时长在训练页的「实际时长」里填。
        let strength = store.active?.session?.cardioActivity == nil
        return Form {
            if strength { Section {
                HStack { Text("本次默认休息（秒）"); Spacer(); TextField("秒", value: $rest, format: .number).accessibilityLabel("本次默认休息，秒").multilineTextAlignment(.trailing).keyboardType(.numberPad).frame(width: 70) }
                HStack { Text("实际时长（分钟）"); Spacer(); TextField("使用计时", value: $minutes, format: .number).accessibilityLabel("实际时长，分钟").multilineTextAlignment(.trailing).keyboardType(.numberPad).frame(width: 70) }
                Text("时长填 0 时使用训练计时。").font(.footnote).foregroundStyle(SpotterPalette.muted)
            } }
            NavigationLink {
                NativeWorkoutNotePanel(store: store)
            } label: {
                Label("训练心得", systemImage: "square.and.pencil")
            }
            if strength { Button("保存设置") {
                let seconds = max(0, min(600, rest.rounded()))
                store.mutate {
                    // 没改休息时长就不写本次设置，继续跟随计划或「训练偏好」。
                    if seconds != savedRest { $0.raw["defaultRestOverride"] = .number(seconds) }
                    $0.raw["minutes"] = .number(max(0, min(720, minutes.rounded())))
                }
                dismiss()
            } }
        }.scrollContentBackground(.hidden).background(SpotterPalette.background).navigationTitle("训练设置").navigationBarTitleDisplayMode(.inline)
            .onAppear {
                // 从「训练心得」返回时也会触发，已填的内容保留。
                guard savedRest == nil else { return }
                let raw = store.active?.data ?? .null
                let current = raw["defaultRestOverride"] != .null ? raw["defaultRestOverride"].number
                    : raw["plan"]["defaultRestSeconds"] != .null ? raw["plan"]["defaultRestSeconds"].number
                    : Double(NativePreferenceKey.restSeconds)
                rest = current; savedRest = current
                minutes = raw["minutes"].number
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
    }
}

private struct NativeWorkoutAddPanel: View {
    struct Pick {
        let title: String
        let action: String
        let select: (NativeJSON) -> String?
    }

    private struct PreviousMove: Identifiable, Sendable {
        let move: NativeJSON
        let set: NativeJSON
        var id: String { Self.identity(of: move) }

        var amount: String {
            if set["seconds"].number > 0 { return "\(Int(set["seconds"].number)) 秒" }
            let unit = move["unit"].string.isEmpty ? "kg" : move["unit"].string
            let left = "\(set["weight"].number.formatted()) \(unit) × \(Int(set["reps"].number))"
            if case .object = set["right"] {
                let right = set["right"]
                return "左 \(left) · 右 \(right["weight"].number.formatted()) \(unit) × \(Int(right["reps"].number))"
            }
            return left
        }

        static func name(_ move: NativeJSON) -> String {
            NativeExerciseLabel(move).name.precomposedStringWithCompatibilityMapping.lowercased()
        }

        static func identity(of move: NativeJSON) -> String {
            let id = move["catalogueId"].string
            return id.isEmpty ? "name:" + name(move) : "id:" + id
        }
    }

    @ObservedObject var store: NativeWorkoutStore
    var pick: Pick? = nil
    var didAdd: () -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage(NativeGymPreferences.storageKey) private var gyms = Data()
    @AppStorage(NativePreferenceKey.equipment) private var legacyGear = ""
    @State private var name = ""
    @State private var index: NativeCatalogIndex?
    @State private var catalogueFailed = false
    @State private var histories: [PreviousMove] = []
    @State private var matches: [NativeCatalogEntry] = []
    @State private var selection: NativeCatalogEntry?
    @State private var availableOnly = true
    @State private var pickError: String?
    private var query: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var configuredGear: Set<String> { NativeGymPreferences.read(gyms, legacy: legacyGear).catalogueGear }
    private var searchKey: String { query + "\n" + (availableOnly ? configuredGear.sorted().joined(separator: "|") : "") }

    var body: some View {
        List {
            Section {
                TextField("搜索动作名称", text: $name)
                    .autocorrectionDisabled()
                if !configuredGear.isEmpty {
                    Toggle("只看可用器械", isOn: $availableOnly)
                }
            }
            if let pickError {
                Section { Text(pickError).font(.footnote).foregroundStyle(SpotterPalette.muted) }
            }
            if pick == nil, query.isEmpty, !histories.isEmpty {
                Section("最近练过") {
                    ForEach(Array(histories.prefix(8))) { previous in
                        Button {
                            add(NativePreferenceKey.newMove(name: NativeExerciseLabel(previous.move).name), previous: previous)
                        } label: {
                            row(NativeExerciseLabel(previous.move).name, detail: "上次 \(previous.amount)", action: "沿用")
                        }.buttonStyle(.spotterPress)
                    }
                }
            }
            if !matches.isEmpty {
                Section(query.isEmpty ? "推荐动作" : "搜索结果") {
                    ForEach(matches) { entry in
                        Button {
                            if pick != nil { add(NativeCataloguePlanMove.planMove(entry)) }
                            else { selection = entry }
                        } label: {
                            let prior = pick == nil ? previous(for: NativeCataloguePlanMove.planMove(entry)) : nil
                            row(entry.name, detail: prior.map { "上次 \($0.amount)" } ?? index?.label(entry.equipment) ?? "",
                                action: pick?.action ?? (selection?.id == entry.id ? "已选" : "选择"))
                        }.buttonStyle(.spotterPress)
                        if pick == nil, selection?.id == entry.id { choices(for: entry) }
                    }
                }
            } else if catalogueFailed {
                Section { Text("动作库暂不可用，可以手动输入动作名称。").font(.footnote).foregroundStyle(SpotterPalette.muted) }
            } else if index == nil {
                Section { ProgressView("正在读取动作库") }
            }
            if !query.isEmpty {
                Section {
                    Button {
                        add(NativePreferenceKey.newMove(name: query.limited(toUTF16: 100)))
                    } label: {
                        Label("\(pick?.action ?? "添加")手输动作「\(query)」", systemImage: "plus")
                    }.buttonStyle(.spotterTextPress)
                }
            }
        }
        .scrollContentBackground(.hidden).background(SpotterPalette.background)
        .navigationTitle(pick?.title ?? "添加动作").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        .task {
            if pick == nil {
                let recent = Array(store.logs.prefix(60))
                histories = await Task.detached(priority: .userInitiated) { Self.prepareHistory(recent) }.value
            }
            do { index = try await NativeCatalogIndex.bundled() }
            catch { catalogueFailed = true }
        }
        .task(id: searchKey + (index == nil ? "" : "#")) { await search() }
        .onChange(of: name) { _ in selection = nil; pickError = nil }
    }

    /// 选中后的添加方式紧跟在这个动作下面，滚动过列表也能看到。
    @ViewBuilder private func choices(for entry: NativeCatalogEntry) -> some View {
        let move = NativeCataloguePlanMove.planMove(entry)
        if let previous = previous(for: move) {
            Button { add(move, previous: previous) } label: {
                row("沿用上次记录", detail: previous.amount, action: "添加").padding(.leading, 14)
            }.buttonStyle(.spotterPress)
        }
        Button { add(move) } label: {
            row("使用默认组数", detail: prescription(move), action: "添加").padding(.leading, 14)
        }.buttonStyle(.spotterPress)
    }

    private func row(_ title: String, detail: String, action: String) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(SpotterPalette.ink)
                if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(SpotterPalette.muted) }
            }.multilineTextAlignment(.leading)
            Spacer(minLength: 5)
            Text(action).font(.footnote.weight(.semibold)).foregroundStyle(SpotterPalette.accent)
        }.frame(minHeight: 44).contentShape(Rectangle())
    }

    nonisolated private static func prepareHistory(_ logs: [NativeWorkoutEntry]) -> [PreviousMove] {
        var seen: Set<String> = []
        return logs.flatMap { record -> [PreviousMove] in
            guard let session = record.session else { return [] }
            let rows = session.rows
            return session.plan.exercises.enumerated().compactMap { index, move in
                guard !NativeExerciseLabel(move).warmup, rows.indices.contains(index),
                      let set = rows[index].last(where: { $0["done"].bool && $0["kind"].string.isEmpty }),
                      seen.insert(PreviousMove.identity(of: move)).inserted else { return nil }
                return PreviousMove(move: move, set: set)
            }
        }
    }

    private func previous(for move: NativeJSON) -> PreviousMove? {
        let identity = PreviousMove.identity(of: move)
        if !move["catalogueId"].string.isEmpty, let match = histories.first(where: { $0.id == identity }) { return match }
        let named = histories.filter { PreviousMove.name($0.move) == PreviousMove.name(move) }
        return named.contains(where: { !$0.move["catalogueId"].string.isEmpty }) ? nil : named.first
    }

    private func search() async {
        guard let index else { return }
        let query = self.query
        let gear = availableOnly ? configuredGear : []
        let frequent = Set(histories.map { NativeExerciseLabel($0.move).name })
        if !query.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
        guard !Task.isCancelled else { return }
        let result = await Task.detached(priority: .userInitiated) {
            let result = index.results(query: query, gear: gear, frequent: frequent)
            return Array((query.isEmpty && !result.featured.isEmpty ? result.featured : result.sections.flatMap(\.rows)).prefix(30))
        }.value
        if !Task.isCancelled { matches = result }
    }

    private func add(_ entry: NativeJSON, previous: PreviousMove? = nil) {
        if let pick {
            pickError = pick.select(entry)
            if pickError == nil { dismiss() }
            return
        }
        guard let active = store.active?.session, active.plan.exercises.count < 30 else { return }
        var move = entry
        if let previous {
            move["unit"] = previous.move["unit"]
            move["weight"] = previous.set["weight"]
            move["reps"] = previous.set["reps"]
            move["seconds"] = previous.set["seconds"]
            if move["catalogueId"] == .null, previous.move["catalogueId"] != .null { move["catalogueId"] = previous.move["catalogueId"] }
        }
        store.mutate { $0.addExercise(move, previousSet: previous?.set) }
        didAdd()
        dismiss()
    }
}

private struct NativeWorkoutFinishPanel: View {
    @ObservedObject var store: NativeWorkoutStore
    var finishAt: Int64? = nil
    var saved: (NativeWorkoutEntry) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Toggle("已喝蛋白粉", isOn: Binding(get: { store.active?.data["proteinShake"].bool ?? false }, set: { store.setProteinConsumed($0) })).spotterText(16, .semibold)
                if let product = store.active?.data["proteinProduct"], product != .null {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(product["name"].string).spotterText(16, .bold)
                        Text("1 勺 · \(product["scoopGrams"].number.formatted()) g · \(product["mixer"]["name"].string.isEmpty ? "水" : product["mixer"]["name"].string) \(product["cupMl"].number.formatted()) mL").spotterText(13).foregroundStyle(SpotterPalette.muted)
                    }.padding(14).frame(maxWidth: .infinity, alignment: .leading).spotterCard()
                }
                if store.proteinProducts.count > 1 {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("喝的是哪款？").spotterText(14, .semibold)
                        ForEach(Array(store.proteinProducts.enumerated()), id: \.offset) { _, product in productRow(product) }
                    }
                }
            }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                if let error = store.errorMessage { Text(error).spotterText(13).foregroundStyle(SpotterPalette.danger) }
                HStack {
                    Button("返回训练") { dismiss() }.buttonStyle(SpotterNativeButtonStyle(primary: false))
                    Spacer()
                    Button { Task { if let record = await store.finish(at: finishAt) { saved(record) } } } label: { Label("保存打卡", systemImage: "checkmark") }
                        .buttonStyle(SpotterNativeButtonStyle(primary: true))
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading).background(SpotterPalette.background)
        }
        .background(SpotterPalette.background).navigationTitle("完成训练").navigationBarTitleDisplayMode(.inline)
    }

    private func productRow(_ product: NativeJSON) -> some View {
        let selected = store.active?.data["proteinProduct"]["id"].string == product["id"].string
        return Button { store.setProteinConsumed(true, productID: product["id"].string) } label: {
            HStack {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle").accessibilityHidden(true)
                Text(product["name"].string).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.spotterPress).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct NativeWorkoutCardioFields: View {
    @ObservedObject var store: NativeWorkoutStore
    let activity: NativeWorkoutSession.CardioActivity
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(activity.title).font(.headline)
            Text("结束时自动使用本次计时。也可以手动填写实际时长。").font(.footnote).foregroundStyle(SpotterPalette.muted)
            cardioDuration
            if activity == .incline {
                VStack(alignment: .leading, spacing: 5) {
                    Text("坡度").font(.caption).foregroundStyle(SpotterPalette.muted)
                    NativeCardioInclineField(incline: store.active?.data["cardio"]["incline"] ?? .null) { incline in
                        store.mutate { $0.raw["cardio"]["incline"] = incline }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 3)
                    .background(SpotterPalette.background, in: RoundedRectangle(cornerRadius: 9))
                }
            }
            if activity.tracksDistance {
                HStack {
                    cardioNumber("距离 km", key: "distanceKm", maximum: 500)
                    cardioNumber("速度 km/h", key: "speedKmh", maximum: activity.maximumSpeedKmh)
                }
            }
        }.padding(14).spotterCard()
    }

    private var durationSeconds: Int? {
        guard case .number(let seconds) = store.active?.data["cardio"]["durationSeconds"] else { return nil }
        return Int(seconds)
    }

    private var cardioDuration: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("实际时长").font(.caption).foregroundStyle(SpotterPalette.muted)
            HStack(spacing: 8) {
                durationField("分钟", value: durationSeconds.map { $0 / 60 }) {
                    setDuration(minutes: $0 ?? 0, seconds: (durationSeconds ?? 0) % 60)
                }
                durationField("秒", value: durationSeconds.map { $0 % 60 }) {
                    setDuration(minutes: (durationSeconds ?? 0) / 60, seconds: $0 ?? 0)
                }
            }
        }
    }

    private func durationField(_ unit: String, value: Int?, change: @escaping (Int?) -> Void) -> some View {
        HStack(spacing: 6) {
            TextField("计时", value: Binding<Int?>(get: { value }, set: change), format: .number.grouping(.never))
                .keyboardType(.numberPad)
                .accessibilityLabel("实际时长 \(unit)")
            Text(unit).font(.caption).foregroundStyle(SpotterPalette.muted).accessibilityHidden(true)
        }
        .padding(10).background(SpotterPalette.background, in: RoundedRectangle(cornerRadius: 9))
    }

    /// 两格合成总秒数。都清空时去掉手填时长，结束时改用本次计时。
    private func setDuration(minutes: Int, seconds: Int) {
        let total = min(43_200, min(720, max(0, minutes)) * 60 + min(59, max(0, seconds)))
        store.mutate { session in
            var cardio = session.raw["cardio"].object
            cardio["durationSeconds"] = total > 0 ? .number(Double(total)) : nil
            session.raw["cardio"] = .object(cardio)
        }
    }

    private func cardioNumber(_ label: String, key: String, maximum: Double) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).spotterText(12).foregroundStyle(SpotterPalette.muted)
            TextField("可不填", value: Binding<Double?>(get: {
                guard case .number(let value) = store.active?.data["cardio"][key] else { return nil }
                return value
            }, set: { value in
                store.mutate { session in
                    var cardio = session.raw["cardio"].object
                    cardio[key] = value.flatMap { $0.isFinite ? .number(max(0, min(maximum, $0))) : nil }
                    session.raw["cardio"] = .object(cardio)
                }
            }), format: .number.precision(.fractionLength(0...2)))
                .keyboardType(.decimalPad).accessibilityLabel(label)
                .padding(10).background(SpotterPalette.background, in: RoundedRectangle(cornerRadius: 9))
        }
    }
}

/// 爬坡走的坡度读数：百分比或跑步机档位，范围与服务端一致。
struct NativeCardioInclineField: View {
    let incline: NativeJSON
    let change: (NativeJSON) -> Void

    private var kind: String { incline["kind"].string == "level" ? "level" : "percent" }

    var body: some View {
        HStack(spacing: 8) {
            Picker("坡度读数", selection: Binding(get: { kind }, set: { newKind in
                guard newKind != kind else { return }
                change(.object(["kind": .string(newKind)]))
            })) {
                Text("坡度 %").tag("percent")
                Text("跑步机档位").tag("level")
            }
            .labelsHidden()
            .pickerStyle(.menu)
            TextField("可不填", value: Binding<Double?>(get: {
                guard case .number(let value) = incline["value"] else { return nil }
                return value
            }, set: { value in
                var fields: [String: NativeJSON] = ["kind": .string(kind)]
                if let value, value.isFinite {
                    fields["value"] = .number(kind == "percent" ? min(100, max(-100, value)) : min(1_000, max(0, value)))
                }
                change(.object(fields))
            }), format: .number.grouping(.never).precision(.fractionLength(0...2)))
                .multilineTextAlignment(.trailing)
                .keyboardType(.decimalPad)
                .accessibilityLabel(kind == "percent" ? "坡度百分比" : "跑步机坡度档位")
        }
        .frame(minHeight: 40)
    }
}
