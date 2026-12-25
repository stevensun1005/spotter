import CryptoKit
import Foundation
import AudioToolbox
import Network
import SwiftUI
import UIKit

@MainActor
struct NativeWorkoutDetailView: View {
    @ObservedObject var store: NativeWorkoutStore
    let entry: NativeWorkoutEntry
    var showsClose = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @EnvironmentObject private var remarks: NativeSocialRemarks
    @State private var action: Action?
    @State private var templateDraft: NativePlanDraft?
    @State private var savingProtein = false
    @State private var notice: String?

    private enum Action: String, Identifiable {
        case share, edit
        var id: Self { self }
    }

    private var own: Bool { entry.owner == store.owner }
    private var current: NativeWorkoutEntry? {
        (own ? store.logs : store.partnerLogs).first { $0.key == entry.key }
    }
    private var pending: Bool { own && store.pendingCheckins.contains { $0.id == entry.id } }
    private var scrollsActions: Bool { textSize.isAccessibilitySize || verticalSizeClass == .compact }

    var body: some View {
        Group {
            if let current, let session = current.session {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 13) {
                        overview(current, session: session)
                        if own { proteinRecord(current) }
                        if own && !current.data["note"].string.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("训练心得").font(.headline)
                                Text(current.data["note"].string).font(.subheadline)
                            }.padding(14).frame(maxWidth: .infinity, alignment: .leading).spotterCard()
                        }
                        if own, let video = URL(string: session.plan.video), video.scheme == "https" {
                            Link(destination: video) { Label("打开跟练视频", systemImage: "play.circle") }.buttonStyle(SpotterNativeButtonStyle(primary: false))
                        }
                        if own {
                            let rejected = store.checkinRejection(id: entry.id) != nil
                            HStack {
                                NativeWorkoutSyncLabel(status: store.checkinSyncStatus(id: entry.id))
                                Spacer(minLength: 8)
                                if pending, !rejected, store.networkAvailable != false, !store.isSyncing {
                                    Button("重试同步") { Task { await store.syncLocalChanges() } }
                                        .buttonStyle(.spotterControl)
                                }
                            }
                            if rejected {
                                NativeRejectedCheckins(store: store, entries: [current])
                                    .padding(14).frame(maxWidth: .infinity, alignment: .leading).spotterCard()
                            }
                        }
                        if own {
                            NativeHeartView(api: store.api, owner: store.owner, entry: current, isPending: pending)
                        }
                        if !session.plan.exercises.isEmpty {
                            Text("训练动作").font(.headline).accessibilityAddTraits(.isHeader)
                            ForEach(Array(session.plan.exercises.enumerated()), id: \.offset) { index, move in
                                exercise(move, rows: session.rows.indices.contains(index) ? session.rows[index] : [])
                            }
                        }
                        if session.completedSets > 0 {
                            SpotterDisclosure("肌群分布") {
                                SecondaryMusclePanel(entries: [current], subjectFigure: store.anatomyVariant(for: current.owner),
                                                     personalMuscles: store.personalMuscles(for: current.owner),
                                                     participationOnly: true).padding(.top, 8)
                            }.font(.subheadline.weight(.semibold)).padding(14).spotterCard()
                        }
                        if own && scrollsActions { actions(session, inset: false) }
                    }.padding(14)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if own && !scrollsActions { actions(session) }
                }
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "dumbbell").font(.title2)
                    Text("这条训练记录已不可用。").font(.subheadline)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(SpotterPalette.muted)
            }
        }
        .background(SpotterPalette.background)
        .foregroundStyle(SpotterPalette.ink)
        .navigationTitle("训练详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            if showsClose { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }
        .sheet(item: $action) { action in
            if own, let current {
                switch action {
                case .share:
                    NativeWorkoutShareView(entry: current, logs: store.logs, owner: store.owner, displayName: store.viewerName,
                                           api: store.api, subjectFigure: store.anatomyVariant(for: current.owner),
                                           personalMuscles: store.personalMuscles(for: current.owner))
                case .edit:
                    NavigationStack { NativeWorkoutLogEditor(entry: current, store: store) }
                        .presentationDragIndicator(.visible)
                }
            }
        }
        .fullScreenCover(item: $templateDraft) { draft in
            NavigationStack { NativePlanEditorPanel(store: store, draft: draft) { _ in actionSaved() } }
        }
    }

    private func actionSaved() { notice = "已另存为个人模板" }

    private func actions(_ session: NativeWorkoutSession, inset: Bool = true) -> some View {
        VStack(spacing: 7) {
            if let notice { Text(notice).font(.footnote).foregroundStyle(SpotterPalette.muted) }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5) { actionButtons(session, singleLine: true) }
                VStack(alignment: .leading, spacing: 6) { actionButtons(session, singleLine: false) }
            }
            .spotterGlassToolbar()
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, inset ? 14 : 0)
        .padding(.vertical, 9)
    }

    @ViewBuilder private func actionButtons(_ session: NativeWorkoutSession, singleLine: Bool) -> some View {
        if !pending {
            Button { action = .edit } label: {
                Label("编辑记录", systemImage: "pencil").fixedSize(horizontal: singleLine, vertical: true)
            }
                .buttonStyle(.spotterControl)
            if session.raw["cardio"] == .null && (!session.plan.exercises.isEmpty || !session.plan.video.isEmpty) {
                Button { templateDraft = NativePlanDraft(copying: session.performedPlan) } label: {
                    Label("另存为模板", systemImage: "bookmark").fixedSize(horizontal: singleLine, vertical: true)
                }
                    .buttonStyle(.spotterControl)
            }
        }
        Button { action = .share } label: {
            Label("分享训练", systemImage: "square.and.arrow.up").font(.subheadline.weight(.bold))
                .fixedSize(horizontal: singleLine, vertical: true)
        }
            .buttonStyle(.spotterPrimaryControl)
    }

    private func overview(_ current: NativeWorkoutEntry, session: NativeWorkoutSession) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(current.displayTitle).font(.system(.title, weight: .heavy)).accessibilityAddTraits(.isHeader)
            Text([shortDay(current.day), session.plan.weekDay, session.plan.category,
                  own ? "" : remarks.name(for: current.owner, fallback: store.partnerName)]
                .filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.subheadline).foregroundStyle(SpotterPalette.muted)
            if !own {
                Label("搭子共享的训练记录", systemImage: "person.2").font(.caption).foregroundStyle(SpotterPalette.muted)
            }
            if own, current.data["finishedVideo"].bool {
                Label("已完成跟练视频", systemImage: "checkmark.circle").font(.caption.weight(.semibold))
            }
            if case .object = current.data["cardio"] {
                cardioSummary(current.data["cardio"])
            } else {
                let layout = textSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 7)) : AnyLayout(HStackLayout(alignment: .top, spacing: 7))
                layout {
                    summary("分钟", value: current.durationMinutes.formatted())
                    summary("完成组数", value: session.completedSets.formatted())
                    summary("容量 kg", value: session.volumeKg.formatted(.number.precision(.fractionLength(0...1)).rounded(rule: .toNearestOrAwayFromZero)))
                }
            }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).spotterCard()
    }

    private func cardioSummary(_ cardio: NativeJSON) -> some View {
        let elapsed = Int(cardio["durationSeconds"].number)
        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 10) {
            summary("实际时长", value: elapsed > 0 ? String(format: "%02d:%02d", elapsed / 60, elapsed % 60) : "—")
            if case .number = cardio["incline"]["value"] {
                summary(cardio["incline"]["kind"].string == "percent" ? "坡度 %" : "跑步机档位", value: cardio["incline"]["value"].number.formatted())
            }
            if case .number = cardio["distanceKm"] { summary("距离 km", value: cardio["distanceKm"].number.formatted()) }
            if case .number = cardio["speedKmh"] { summary("速度 km/h", value: cardio["speedKmh"].number.formatted()) }
        }
    }

    @ViewBuilder private func proteinRecord(_ current: NativeWorkoutEntry) -> some View {
        let product = current.data["proteinProduct"]
        let products = store.proteinProducts.filter { if case .object = $0["powder"] { return true }; return false }
        let checked = current.data["proteinShake"].bool
        if checked || (store.tracksWorkoutProtein && !products.isEmpty) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Label("已喝蛋白粉", systemImage: checked ? "checkmark.circle.fill" : "mug").font(.subheadline.weight(.semibold))
                    Spacer()
                    if !pending && store.tracksWorkoutProtein {
                        SpotterMenu {
                            ForEach(Array(products.enumerated()), id: \.offset) { _, choice in
                                Button(choice["name"].string) { setProtein(choice, on: current) }
                            }
                            if checked {
                                Button("取消本次蛋白粉记录", role: .destructive) { setProtein(nil, on: current) }
                            }
                        } label: { Label("修改", systemImage: "chevron.down") }.disabled(savingProtein)
                    }
                }
                if checked && !product["name"].string.isEmpty {
                    let mixer = product["mixer"]["name"].string
                    Text(product["name"].string).font(.subheadline.weight(.medium))
                    Text("1 勺 · \(product["scoopGrams"].number.formatted()) g · \(mixer.isEmpty ? "水" : mixer) \(product["cupMl"].number.formatted()) mL")
                        .font(.caption).foregroundStyle(SpotterPalette.muted)
                } else if !checked {
                    Text("尚未记录").font(.caption).foregroundStyle(SpotterPalette.muted)
                }
            }.padding(14).spotterCard()
        }
    }

    private func setProtein(_ product: NativeJSON?, on current: NativeWorkoutEntry) {
        guard !savingProtein else { return }
        savingProtein = true
        notice = nil
        var fields = current.data.object
        fields["proteinShake"] = .bool(product != nil)
        fields["proteinProduct"] = product
        Task {
            defer { savingProtein = false }
            do {
                _ = try await store.editRecord(current, data: .object(fields))
                notice = product == nil ? "已取消本次蛋白粉记录" : "蛋白粉已记入饮食"
            } catch { notice = error.localizedDescription }
        }
    }

    private func exercise(_ move: NativeJSON, rows: [NativeJSON]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                let slot = move["sourceSlot"].string.isEmpty ? move["block"].string : move["sourceSlot"].string
                if !slot.isEmpty {
                    Text(slot).font(.caption.weight(.bold)).padding(.horizontal, 7).padding(.vertical, 3)
                        .background(SpotterPalette.wash, in: RoundedRectangle(cornerRadius: 5))
                }
                Text(move["name"].string).font(.headline)
                Spacer(minLength: 0)
                if own {
                    NavigationLink {
                        NativeExerciseProgressView(store: store, move: move, startsWithStats: true)
                    } label: {
                        Image(systemName: "chart.line.uptrend.xyaxis")
                            .foregroundStyle(SpotterPalette.accent)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.spotterPress)
                    .accessibilityLabel("查看 \(NativeExerciseLabel(move).name) 的动作进步")
                }
            }
            if own {
                Text("计划处方 · \(prescription(move))").font(.caption).foregroundStyle(SpotterPalette.muted)
                if !move["tempo"].string.isEmpty { Text("节奏 \(move["tempo"].string)").font(.caption).foregroundStyle(SpotterPalette.muted) }
                if case .number = move["restSeconds"] { Text("组间休息 \(Int(move["restSeconds"].number)) 秒").font(.caption).foregroundStyle(SpotterPalette.muted) }
                if !move["cue"].string.isEmpty { Text(move["cue"].string).font(.caption).foregroundStyle(SpotterPalette.muted) }
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if row["done"].bool {
                    Divider().overlay(SpotterPalette.line)
                    HStack(alignment: .top, spacing: 8) {
                        Text("第 \(index + 1) 组" + (row["kind"].string == "warmup" ? " · 热身" : row["kind"].string == "drop" ? " · 递减" : ""))
                            .font(.caption.weight(.semibold))
                        Spacer(minLength: 2)
                        Text(actualSet(row, move: move)).font(.subheadline).multilineTextAlignment(.trailing)
                        Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(SpotterPalette.accent).accessibilityHidden(true)
                    }
                }
            }
            if !rows.contains(where: { $0["done"].bool }) {
                Text("本动作没有完成的组").font(.caption).foregroundStyle(SpotterPalette.muted)
            }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).spotterCard()
    }

    private func actualSet(_ row: NativeJSON, move: NativeJSON) -> String {
        let unit = move["unit"].string
        let weight = row["weight"].number
        let reps = Int(row["reps"].number)
        let effort = row["rpe"] == .null ? "" : " · RPE \(row["rpe"].number.formatted())"
        if row["seconds"].number > 0 {
            return "\(Int(row["seconds"].number)) 秒" + (weight > 0 ? " · \(weight.formatted()) \(unit)" : "") + effort
        }
        if case .object = row["right"] {
            let right = row["right"]
            return "左 \(weight.formatted()) \(unit) × \(reps) · 右 \(right["weight"].number.formatted()) \(unit) × \(Int(right["reps"].number))" + effort
        }
        let side = NativeWorkoutSession.isPerSideLoad(move) && weight > 0 ? " · 每侧" : ""
        return "\(weight.formatted()) \(unit) × \(reps) 次" + side + effort
    }

    private func summary(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.title2.weight(.heavy)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
            Text(label).font(.caption).foregroundStyle(SpotterPalette.muted)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(9)
            .background(SpotterPalette.wash.opacity(0.55), in: RoundedRectangle(cornerRadius: 9))
    }
}

@MainActor
private struct NativeWorkoutLogEditor: View {
    @Environment(\.spotterInteractionMotion) private var motion
    /// 打开时的版本。编辑期间云端有更新时仍按这个版本保存，免得悄悄盖掉别处的修改。
    @State private var opened: NativeWorkoutEntry
    let store: NativeWorkoutStore
    @Environment(\.dismiss) private var dismiss
    @State private var session: NativeWorkoutSession
    @State private var busy = false
    @State private var problem: String?
    @State private var confirmsDiscard = false

    init(entry: NativeWorkoutEntry, store: NativeWorkoutStore) {
        _opened = State(initialValue: entry)
        self.store = store
        _session = State(initialValue: NativeWorkoutSession(raw: entry.data))
    }

    private var changed: Bool { session.raw != opened.data }
    private var hasCardio: Bool { session.raw["cardio"] != .null }
    private var today: Date { Calendar.current.startOfDay(for: Date()) }

    var body: some View {
        Form {
            Section("打卡") {
                TextField("训练名称", text: Binding(get: { session.plan.title }, set: { session.raw["plan"]["title"] = .string($0.limited(toUTF16: 100)) }))
                DatePicker("打卡日期", selection: Binding(get: { min(nativePlanDate(session.raw["date"].string) ?? today, today) },
                    set: { session.raw["date"] = .string(NativeWorkoutSession.day($0)) }), in: ...today, displayedComponents: .date)
                if hasCardio { cardioFields }
                else { numberField("时长（分钟）", binding: number(session.raw["minutes"], range: 0...720, integer: true) { session.raw["minutes"] = $0 }, integer: true) }
                TextField("训练心得", text: Binding(get: { session.raw["note"].string },
                    set: { session.raw["note"] = .string($0.limited(toUTF16: 1500)) }), axis: .vertical)
                    .lineLimit(2...6)
            }
            ForEach(Array(session.plan.exercises.enumerated()), id: \.offset) { index, move in
                if session.rows.indices.contains(index) {
                    Section {
                        SpotterDisclosure(move["name"].string) { exerciseFields(at: index, move: move) }
                    }
                }
            }
        }
        .disabled(busy)
        // 动作展开后表单很长，写在最下面看不到。
        .alert("修改还没保存", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } }), presenting: problem) { _ in
            Button("知道了", role: .cancel) {}
        } message: { Text($0) }
        .scrollContentBackground(.hidden)
        .background(SpotterPalette.background)
        .navigationTitle("编辑训练记录")
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(busy || changed)
        .confirmationDialog("放弃这次修改？", isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button("放弃修改", role: .destructive) { dismiss() }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { if changed { confirmsDiscard = true } else { dismiss() } }.disabled(busy)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(busy ? "正在保存" : "保存修改") { Task { await save() } }.fontWeight(.bold).disabled(busy)
            }
        }
    }

    private var cardioFields: some View {
        Group {
            let elapsed = Int(session.raw["cardio"]["durationSeconds"].number)
            numberField("实际时长（分钟）", binding: Binding(get: { Double(elapsed / 60) }, set: {
                setCardioDuration(minutes: $0, seconds: Double(elapsed % 60))
            }), integer: true)
            numberField("实际时长（秒）", binding: Binding(get: { Double(elapsed % 60) }, set: {
                setCardioDuration(minutes: Double(elapsed / 60), seconds: $0)
            }), integer: true)
            if session.cardioActivity?.tracksDistance != false {
                cardioNumber("距离（km）", key: "distanceKm", range: 0...500)
                cardioNumber("速度（km/h）", key: "speedKmh", range: 0...(session.cardioActivity?.maximumSpeedKmh ?? 50))
            }
            if session.cardioActivity == .incline || session.raw["cardio"]["incline"] != .null {
                NativeCardioInclineField(incline: session.raw["cardio"]["incline"]) { session.raw["cardio"]["incline"] = $0 }
            }
        }
    }

    /// 分钟和秒两格合成总秒数，训练分钟随之更新，与服务端的取整一致。
    private func setCardioDuration(minutes: Double, seconds: Double) {
        guard minutes.isFinite, seconds.isFinite else { return }
        let total = min(43_200, max(1, min(720, max(0, minutes.rounded())) * 60 + min(59, max(0, seconds.rounded()))))
        session.raw["cardio"]["durationSeconds"] = .number(total)
        session.raw["minutes"] = .number(max(1, (total / 60).rounded()))
    }

    private func cardioNumber(_ title: String, key: String, range: ClosedRange<Double>, integer: Bool = false) -> some View {
        numberField(title, binding: number(session.raw["cardio"][key], range: range, integer: integer) {
            session.raw["cardio"][key] = $0
        }, integer: integer)
    }

    private func exerciseFields(at index: Int, move: NativeJSON) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            TextField("动作名称", text: Binding(get: { move["name"].string }, set: { value in
                var moves = session.plan.exercises
                guard moves.indices.contains(index) else { return }
                moves[index]["name"] = .string(value.limited(toUTF16: 100))
                session.raw["plan"]["exercises"] = .array(moves)
            }))
            let rows = session.rows[index]
            ForEach(Array(rows.enumerated()), id: \.offset) { position, row in
                Divider()
                HStack {
                    Toggle("第 \(position + 1) 组完成", isOn: Binding(get: { row["done"].bool }, set: {
                        session.setLine(move: index, row: position, key: "done", value: .bool($0))
                    }))
                    Button(role: .destructive) {
                        afterTyping { withAnimation(motion) { removeSet(move: index, row: position) } }
                    } label: { Image(systemName: "trash").frame(width: 44, height: 44).contentShape(Rectangle()) }
                        .buttonStyle(.spotterPress).foregroundStyle(SpotterPalette.danger).accessibilityLabel("移除第 \(position + 1) 组")
                }
                let isSplit = row["right"] != .null
                let mass = move["unit"].string
                setNumber(isSplit ? "左侧重量（\(mass)）" : "重量（\(mass)）", move: index, row: position, field: "weight", range: 0...2_000)
                if move["seconds"].number > 0 || row["seconds"].number > 0 {
                    setNumber("时长（秒）", move: index, row: position, field: "seconds", range: 0...18_000, integer: true)
                } else {
                    setNumber(isSplit ? "左侧次数" : "次数", move: index, row: position, field: "reps", range: 0...999, integer: true)
                }
                if isSplit {
                    setNumber("右侧重量（\(mass)）", move: index, row: position, field: "weight", range: 0...2_000, right: true)
                    setNumber("右侧次数", move: index, row: position, field: "reps", range: 0...999, integer: true, right: true)
                }
            }
            Button {
                withAnimation(motion) {
                    session.addSet(move: index)
                    session.setLine(move: index, row: rows.count, key: "done", value: .bool(true))
                }
            } label: { Label("加一组", systemImage: "plus.circle") }
                .buttonStyle(.spotterControl).disabled(rows.count >= 30).padding(.top, 5)
        }.padding(.vertical, 7)
    }

    private func removeSet(move: Int, row: Int) {
        var rows = session.rows
        guard rows.indices.contains(move), rows[move].indices.contains(row) else { return }
        if rows[move].count == 1 {
            session.setLine(move: move, row: row, key: "done", value: .bool(false))
            return
        }
        rows[move].remove(at: row)
        var exercises = session.plan.exercises
        exercises[move]["sets"] = .number(Double(rows[move].count))
        session.raw["plan"]["exercises"] = .array(exercises)
        session.raw["rows"] = .array(rows.map(NativeJSON.array))
    }

    private func setNumber(_ title: String, move: Int, row: Int, field: String, range: ClosedRange<Double>,
                           integer: Bool = false, right: Bool = false) -> some View {
        let line = session.rows[move][row]
        return numberField(title, binding: number(right ? line["right"][field] : line[field], range: range, integer: integer) { value in
            let rows = session.rows
            guard rows.indices.contains(move), rows[move].indices.contains(row) else { return }
            if right {
                var side = rows[move][row]["right"]
                side[field] = value
                session.setLine(move: move, row: row, key: "right", value: side)
            } else { session.setLine(move: move, row: row, key: field, value: value) }
        }, integer: integer)
    }

    private func number(_ value: NativeJSON, range: ClosedRange<Double>, integer: Bool = false,
                        set: @escaping (NativeJSON) -> Void) -> Binding<Double> {
        Binding(get: { value.number }, set: { number in
            guard number.isFinite else { return }
            set(.number(min(range.upperBound, max(range.lowerBound, integer ? number.rounded() : number))))
        })
    }

    private func numberField(_ title: String, binding: Binding<Double>, integer: Bool = false) -> some View {
        HStack {
            Text(title).font(.subheadline)
            Spacer()
            TextField(title, value: binding, format: .number.grouping(.never).precision(.fractionLength(0...(integer ? 0 : 2))))
                // 只给出本机地区的小数点。另一种小数点会让「62.5」读成 62。
                .multilineTextAlignment(.trailing).keyboardType(integer ? .numberPad : .decimalPad)
                .frame(minWidth: 60, maxWidth: 110)
        }
    }

    private func save() async {
        guard !busy else { return }
        let title = session.plan.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let namesValid = session.plan.exercises.allSatisfy { !$0["name"].string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !title.isEmpty, namesValid else { problem = "请填写训练和动作名称。"; return }
        let completed = hasCardio ? session.raw["cardio"]["durationSeconds"].number > 0 :
            (session.completedSets > 0 || session.raw["finishedVideo"].bool)
        guard completed else { problem = hasCardio ? "请记录有氧训练时长。" : "请至少保留一组完成记录。"; return }
        busy = true; problem = nil
        defer { busy = false }
        session.raw["plan"]["title"] = .string(title)
        do { _ = try await store.editRecord(opened, data: session.raw); dismiss() }
        catch { problem = error.localizedDescription }
    }
}

struct NativePlanDraft: Identifiable, Codable {
    /// App 在编辑途中被系统结束，这是从本机恢复的内容。
    var recovered = false
    var id: String
    var revision: String?
    var plan: NativeJSON
    var isTemplate: Bool
    init(day: String, template: Bool = false) {
        id = UUID().uuidString.lowercased(); isTemplate = template
        plan = .object(["title": .string(""), "date": .string(day), "category": .string("力量训练"), "minutes": .number(0), "shared": .bool(false), "video": .string(""), "exercises": .array([])])
    }
    init(entry: NativeWorkoutEntry) { id = entry.id; revision = entry.updated; plan = entry.data; isTemplate = false }
    init(copying source: NativePlan) {
        id = UUID().uuidString.lowercased()
        revision = nil
        isTemplate = true
        var fields = source.raw.object
        for key in ["templateId", "ownExercises", "week", "day", "programId", "programSessionId", "phaseId"] {
            fields.removeValue(forKey: key)
        }
        fields["title"] = .string(source.displayTitle)
        fields["shared"] = .bool(false)
        plan = .object(fields)
    }
    init(template: NativeJSON, day: String, schedule: Bool) {
        id = schedule ? UUID().uuidString.lowercased() : template["id"].string
        revision = schedule ? nil : template["updated"].string
        isTemplate = !schedule
        plan = template["plan"]
        if schedule {
            var raw = plan.object
            raw["date"] = .string(day); raw["shared"] = .bool(false); raw["templateId"] = template["id"]
            raw.removeValue(forKey: "week"); raw.removeValue(forKey: "day")
            plan = .object(raw)
        }
    }
}

func nativePlanDate(_ day: String) -> Date? {
    let formatter = DateFormatter(); formatter.calendar = Calendar(identifier: .gregorian); formatter.timeZone = .current
    formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"
    if let date = formatter.date(from: day) { return date }
    // 有的地区夏令时从零点开始，那天没有 00:00，取当天最早的时刻。
    formatter.isLenient = true
    return formatter.date(from: day).flatMap { formatter.string(from: $0) == day ? $0 : nil }
}
