import CryptoKit
import Foundation
import AudioToolbox
import Network
import SwiftUI
import UIKit

enum NativeWorkoutSyncStatus: Equatable {
    case localSaveFailed, waitingForNetwork, queued, uploading, synced
    /// 云端明确拒绝了这条打卡。记录留在手机上，等用户重试或删除。
    case rejected

    var title: String {
        switch self {
        case .localSaveFailed: return "本机保存失败"
        case .waitingForNetwork: return "已保存到手机 · 等待联网"
        case .queued: return "已保存到手机 · 等待同步"
        case .uploading: return "正在同步"
        case .synced: return "已同步"
        case .rejected: return "需要处理 · 云端没有接受"
        }
    }

    var icon: String {
        switch self {
        case .localSaveFailed: return "exclamationmark.triangle"
        case .waitingForNetwork: return "wifi.slash"
        case .queued: return "icloud.and.arrow.up"
        case .uploading: return "arrow.triangle.2.circlepath"
        case .synced: return "checkmark.icloud"
        case .rejected: return "exclamationmark.icloud"
        }
    }

    var needsAttention: Bool { self == .localSaveFailed || self == .rejected }
}

struct NativeWorkoutSyncLabel: View {
    let status: NativeWorkoutSyncStatus

    var body: some View {
        Label(status.title, systemImage: status.icon)
            .font(.caption.weight(.semibold))
            .foregroundStyle(status.needsAttention ? SpotterPalette.danger : SpotterPalette.muted)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(status.title)
            .accessibilityIdentifier("workout-sync-status")
    }
}

struct NativeWorkoutScheduleIndex {
    let plansByDay: [String: [NativeWorkoutEntry]]
    let pendingByDay: [String: [NativeWorkoutEntry]]
    let recordsByDay: [String: [NativeWorkoutEntry]]
    let completions: [NativeWorkoutEntry.Key: [NativeWorkoutEntry]]
    let pendingPlans: [NativeWorkoutEntry]
    let completedRecords: [NativeWorkoutEntry]
}

@MainActor
final class NativeWorkoutStore: ObservableObject {
    @Published private(set) var widgetRevision = 0
    @Published private(set) var entries: [NativeWorkoutEntry] = [] {
        didSet { rebuildEntries(); widgetRevision &+= 1 }
    }
    @Published private(set) var active: NativeWorkoutEntry?
    @Published private var setCountdown: NativeWorkoutSession.SetCountdown?
    @Published private(set) var pendingCheckins: [NativeWorkoutEntry] = [] {
        didSet { rebuildLogs(); widgetRevision &+= 1 }
    }
    /// 正在保存计划或动作资料。只锁计划和草稿的操作，进行中的训练照常记录。
    @Published private(set) var isBusy = false
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?
    @Published private(set) var networkAvailable: Bool?
    @Published private(set) var syncProblem: String?
    @Published private var draftNeedsSync = false
    @Published private var draftSaveInFlight = false
    @Published private var localDraftSaved = true
    @Published private var uploading = false
    @Published private var uploadingCheckinID: String?
    @Published private(set) var status = "正在连接"
    @Published private(set) var proteinProducts: [NativeJSON] = []
    @Published private(set) var defaultProteinProductID: String?
    @Published private(set) var tracksWorkoutProtein = false
    @Published private(set) var libraryLoaded = false
    @Published private(set) var libraryRows: [NativeJSON] = [] {
        didSet { catalogueProfiles = libraryRows.filter { $0["kind"].string == "exercise" }.map { $0["item"] } }
    }
    @Published private(set) var room: NativeJSON = .null {
        didSet {
            if oldValue["partner"]["id"] != room["partner"]["id"]
                || oldValue["partnerTrainingShared"] != room["partnerTrainingShared"] {
                scheduleIndexCache = nil
            }
        }
    }
    /// 教练发来、还没答复的计划份数。
    @Published private(set) var waitingCoachPlans = 0
    @Published private(set) var viewerName = "我"
    @Published private var viewerAnatomyVariant: NativeAnatomyVariant?
    /// 训练概览读到过（联网或本机快照）。没读到时，空列表不代表没有内容。
    var hasReadOverview: Bool { recentHistoryStart != nil }
    @Published private(set) var recentHistoryStart: String? {
        didSet { if oldValue != recentHistoryStart { scheduleIndexCache = nil } }
    }
    @Published private var completedPlanIds: Set<String> = [] {
        didSet { scheduleIndexCache = nil; widgetRevision &+= 1 }
    }
    @Published private var discardedDrafts: [String] = []
    /// 云端明确拒绝的打卡：记录编号和拒绝原因。这些记录留在 `pendingCheckins` 里，但不再自动上传，也不挡住后面的打卡。
    @Published private var rejectedCheckins: [String: String] = [:]
    let owner: String
    let api: NativeAPI
    private let origin: String
    private let cacheURL: URL?
    private let snapshotURL: URL?
    private let reachability = NWPathMonitor()
    private static let snapshotQueue = DispatchQueue(label: "app.spotter.health.workout-snapshot", qos: .utility)
    private var draftTask: Task<Void, Never>?
    private var draftAgain = false
    /// 这份草稿上次读到或保存的云端版本。服务端不返回版本时没有它，保存会直接替换云端草稿。
    private var draftBase: DraftBase?
    /// 已发出但没收到结果的草稿。云端留着它时只是需要再存一次，不算另一台设备的改动。
    private var unconfirmedDraft: NativeWorkoutEntry?
    private var pendingRemovalAfterUpload = false
    private var syncRetryTask: Task<Void, Never>?
    private var syncRetryAttempt = 0
    private var reloadAfterPlanWrite = false
    private var localRevision = 0
    private var entryRevision = 0
    private var anatomyEditRevision = 0
    private var localCompletedPlanIds: Set<String> = []
    private var lastSetCompletion: LastSetCompletion?
    private var receivedWatchCheckins: [UUID] = []
    private var logsRevision = 0
    private var watchHistory: (revision: Int, history: NativeExerciseHistory)?
    private var watchHistoryBuild: Task<Void, Never>?
    /// 手表的「上次」数据算好后加一，界面据此再发一次给手表。
    @Published private(set) var watchHistoryRevision = 0

    private(set) var plans: [NativeWorkoutEntry] = []
    private(set) var nutritionScheduleMinutes: [String: Int] = [:]
    private(set) var logs: [NativeWorkoutEntry] = []
    private(set) var plansByKey: [NativeWorkoutEntry.Key: NativeWorkoutEntry] = [:]
    private(set) var catalogueProfiles: [NativeJSON] = []
    private(set) var catalogueExerciseNames: [String] = []
    private var plannedExerciseNames: [String] = []
    private var sharedLogsByOwner: [String: [NativeWorkoutEntry]] = [:]
    private var scheduleIndexCache: NativeWorkoutScheduleIndex?
    private var scheduleIndexCacheDay = ""
    private var savedDrafts: [NativeWorkoutEntry] = []
    private var savedLogs: [NativeWorkoutEntry] = []
    private(set) var widgetOverviewDay: String?
    private var widgetHistory: WidgetHistory?
    private(set) var widgetNutrition: SpotterWidgetSnapshot.Nutrition?
    private(set) var widgetNutritionDay: String?
    private var widgetHistoryInFlight = false
    private var reloadWidgetHistory = false
    private var widgetNutritionInFlight = false
    private var reloadWidgetNutrition = false
    private var widgetNutritionUpdatedAt: Date?
    /// 已经结束、还在等上传的训练不再作为草稿出现，否则删除或继续它会丢掉这次打卡。
    var drafts: [NativeWorkoutEntry] {
        savedDrafts.filter { draft in draft.id != active?.id && !pendingCheckins.contains { $0.id == draft.id } }
    }
    var latestSetCompletionID: UUID? { lastSetCompletion?.eventID }

    var undoableSet: NativeWorkoutSession.SetPosition? {
        guard let active, let lastSetCompletion, lastSetCompletion.workoutID == active.id,
              active.session?.line(at: lastSetCompletion.completion.position)?["done"].bool == true else { return nil }
        return lastSetCompletion.completion.position
    }
    var activeSetCountdown: NativeWorkoutSession.SetCountdown? {
        guard let active, let session = active.session, let setCountdown,
              setCountdown.workoutID == active.id, setCountdown.matches(session) else { return nil }
        return setCountdown
    }
    var pendingDraftRemovalCount: Int { discardedDrafts.count }
    /// 还会自动上传的打卡。被云端拒绝的不算。
    private var hasWaitingCheckins: Bool { pendingCheckins.contains { rejectedCheckins[$0.id] == nil } }
    var waitingCheckinCount: Int { pendingCheckins.filter { rejectedCheckins[$0.id] == nil }.count }
    /// 云端拒绝、等用户重试或删除的打卡。
    var rejectedCheckinEntries: [NativeWorkoutEntry] { pendingCheckins.filter { rejectedCheckins[$0.id] != nil } }
    func checkinRejection(id: String) -> String? { rejectedCheckins[id] }
    var hasPendingSync: Bool { draftNeedsSync || hasWaitingCheckins || !discardedDrafts.isEmpty }
    var isSyncing: Bool { uploading || draftSaveInFlight }

    var draftSyncStatus: NativeWorkoutSyncStatus {
        if !draftNeedsSync { return .synced }
        if draftSaveInFlight { return .uploading }
        if !localDraftSaved { return .localSaveFailed }
        return networkAvailable == false ? .waitingForNetwork : .queued
    }

    func checkinSyncStatus(id: String) -> NativeWorkoutSyncStatus {
        if !pendingCheckins.contains(where: { $0.id == id }) { return .synced }
        if uploadingCheckinID == id { return .uploading }
        if rejectedCheckins[id] != nil { return .rejected }
        return networkAvailable == false ? .waitingForNetwork : .queued
    }
    var todayPendingPlans: [NativeWorkoutEntry] { pendingPlans(on: NativeWorkoutSession.day()) }
    var partnerID: String { room["partner"]["id"].string }
    var partnerName: String {
        let name = room["partner"]["name"].string
        return name.isEmpty ? "训练搭子" : name
    }
    var partnerLogs: [NativeWorkoutEntry] {
        guard !partnerID.isEmpty, room["partnerTrainingShared"] != .bool(false) else { return [] }
        return sharedLogsByOwner[partnerID] ?? []
    }

    var scheduleIndex: NativeWorkoutScheduleIndex {
        let today = NativeWorkoutSession.day()
        if let scheduleIndexCache, scheduleIndexCacheDay == today { return scheduleIndexCache }
        let shared = partnerLogs
        let completedRecords = (logs + shared).sorted(by: newestRecord)
        let completions = Dictionary(grouping: completedRecords.compactMap { record in
            finishedPlanKey(record).map { (key: $0, record: record) }
        }, by: { $0.key }).mapValues { $0.map { $0.record } }
        let pendingPlans = plans.filter {
            if $0.owner == owner { return completions[$0.key] == nil && !hasCompletedPlan(id: $0.id) }
            // 搭子共享的计划由我自己的打卡算完成。搭子先练完时，当天还可以一起练或补练，过了那天才收起。
            if completions[$0.key]?.contains(where: { $0.owner == owner }) == true { return false }
            // 搭子的打卡只读到近期。更早的计划分不清练没练完，不当作待训练。
            return $0.day >= today || completions[$0.key] == nil && $0.day >= (recentHistoryStart ?? "")
        }.sorted { $0.day < $1.day }
        let records = logs + shared.filter { $0.planKey.flatMap { plansByKey[$0] } != nil }
        let index = NativeWorkoutScheduleIndex(
            plansByDay: Dictionary(grouping: plans, by: \.day),
            pendingByDay: Dictionary(grouping: pendingPlans, by: \.day),
            recordsByDay: Dictionary(grouping: records, by: \.day),
            completions: completions,
            pendingPlans: pendingPlans,
            completedRecords: completedRecords
        )
        scheduleIndexCache = index
        scheduleIndexCacheDay = today
        return index
    }

    /// 这次打卡完成的是哪一项计划。练了搭子共享的计划，打卡记在我名下，计划在搭子名下。
    private func finishedPlanKey(_ record: NativeWorkoutEntry) -> NativeWorkoutEntry.Key? {
        guard let key = record.planKey, record.owner == owner, plansByKey[key] == nil else { return record.planKey }
        let shared = NativeWorkoutEntry.Key(owner: partnerID, id: key.id)
        return plansByKey[shared] == nil ? key : shared
    }

    func anatomyVariant(for personID: String) -> NativeAnatomyVariant? {
        if personID == owner { return viewerAnatomyVariant }
        guard !partnerID.isEmpty, personID == partnerID, room["partnerTrainingShared"] != .bool(false) else { return nil }
        return NativeAnatomyVariant(rawValue: room["partner"]["anatomyVariant"].string)
    }

    /// 搭子在自己账号里设的肌群读不到，统计搭子时用动作库的标注。
    func personalMuscles(for personID: String) -> [String: [String: Int]] {
        personID == owner ? SecondaryMusclePanel.personalMuscles(catalogueProfiles) : [:]
    }

    func useSavedAnatomyVariant(_ variant: NativeAnatomyVariant?) {
        anatomyEditRevision &+= 1
        guard viewerAnatomyVariant != variant else { return }
        viewerAnatomyVariant = variant
        saveSnapshot()
    }

    private func rebuildEntries() {
        plans = entries.filter { $0.kind == "plan" }
        plansByKey = Dictionary(plans.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        savedDrafts = entries.filter { $0.kind == "draft" && $0.owner == owner && !discardedDrafts.contains($0.id) }
        savedLogs = entries.filter { $0.kind == "log" && $0.owner == owner }
        sharedLogsByOwner = Dictionary(grouping: entries.filter { $0.kind == "log" && $0.owner != owner }, by: \.owner)
        let ownPlans = plans.filter { $0.owner == owner }
        plannedExerciseNames = ownPlans.flatMap { $0.data["exercises"].array.map { $0["name"].string } }
        nutritionScheduleMinutes = ownPlans.reduce(into: [:]) { minutes, plan in
            let duration = plan.data["minutes"].number
            let plannedMinutes = duration > 0 ? Int(min(360, duration).rounded()) : 45
            minutes[plan.day] = min(360, minutes[plan.day, default: 0] + plannedMinutes)
        }
        rebuildLogs()
    }

    private func pendingPlans(on day: String) -> [NativeWorkoutEntry] {
        plans.filter { $0.owner == owner && $0.day == day && !hasCompletedPlan(id: $0.id) }
    }

    func hasCompletedPlan(id: String) -> Bool {
        completedPlanIds.contains(id) || localCompletedPlanIds.contains(id)
    }

    func nextPlan(after day: String) -> NativeWorkoutEntry? {
        plans.filter { $0.owner == owner && $0.day > day && !hasCompletedPlan(id: $0.id) }
            .min { $0.day < $1.day }
    }

    private func rebuildLogs() {
        scheduleIndexCache = nil
        logsRevision &+= 1
        let pendingIds = Set(pendingCheckins.map(\.id))
        logs = (pendingCheckins + savedLogs.filter { !pendingIds.contains($0.id) })
            .map { record in
                let start = record.data["started"].number.rounded(.towardZero)
                return (record: record, started: max(0, Int(exactly: start) ?? 0))
            }
            .sorted { $0.started > $1.started }
            .map(\.record)
        localCompletedPlanIds = Set(logs.compactMap { $0.planKey?.id })
        catalogueExerciseNames = Set(plannedExerciseNames + logs.flatMap {
            $0.data["plan"]["exercises"].array.map { $0["name"].string }
        }).sorted()
    }

    init(api: NativeAPI, owner: String) {
        self.api = api
        self.owner = owner
        origin = api.origin
        let digest = SHA256.hash(data: Data((api.origin + "\n" + owner).utf8)).map { String(format: "%02x", $0) }.joined()
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Spotter/WorkoutRecovery", isDirectory: true)
        cacheURL = directory?.appendingPathComponent(digest + ".json")
        snapshotURL = directory?.appendingPathComponent(digest + "-snapshot.json")
        if let cacheURL, let data = try? Data(contentsOf: cacheURL), let saved = try? JSONDecoder().decode(Recovery.self, from: data),
           saved.owner == owner, saved.origin == api.origin {
            active = saved.active?.owner == owner && saved.active?.kind == "draft" ? saved.active : nil
            if let completion = saved.lastSetCompletion, completion.workoutID == active?.id { lastSetCompletion = completion }
            setCountdown = saved.setCountdown
            draftNeedsSync = active != nil && (saved.draftNeedsSync ?? true)
            draftBase = saved.draftBase.flatMap { $0.workoutID == active?.id ? $0 : nil }
            pendingCheckins = saved.pending.filter { $0.owner == owner && $0.kind == "log" }
            let queued = Set(pendingCheckins.map(\.id))
            rejectedCheckins = (saved.rejected ?? [:]).filter { queued.contains($0.key) }
            discardedDrafts = (saved.discarded ?? []).filter { UUID(uuidString: $0) != nil }
            receivedWatchCheckins = saved.receivedWatchCheckins ?? []
        }
        if let snapshotURL, let data = try? Data(contentsOf: snapshotURL), let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
           snapshot.owner == owner, snapshot.origin == api.origin {
            completedPlanIds = Set(snapshot.completedPlanIds ?? [])
            recentHistoryStart = snapshot.historyFrom
            widgetHistory = snapshot.widgetHistory
            viewerAnatomyVariant = snapshot.viewerAnatomyVariant
            // init 里赋值不会触发 didSet，动作资料要一起放回。
            libraryRows = snapshot.library ?? []
            catalogueProfiles = libraryRows.filter { $0["kind"].string == "exercise" }.map { $0["item"] }
            entries = snapshot.entries.filter { $0.owner == owner }
            rebuildEntries()
        } else { rebuildLogs() }
        if active != nil || !pendingCheckins.isEmpty || !entries.isEmpty { status = "本机记录已恢复，等待同步" }
        reachability.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            Task { @MainActor [weak self] in
                guard let self else { return }
                let reconnected = networkAvailable == false && available
                if networkAvailable != available { networkAvailable = available }
                guard reconnected else { return }
                await syncLocalChanges()
                if isLoading { reloadAfterPlanWrite = true }
                else { await load() }
                let waiting = Set(pendingCheckins.map(\.id))
                let uploaded = logs.filter { !waiting.contains($0.id) }
                async let summaries: Void = NativeWorkoutHealthSync.shared.run(api: api, owner: owner, entries: uploaded)
                async let nutrition: Void = refreshWidgetNutrition(force: true)
                await refreshWidgetHistory()
                await nutrition
                await summaries
            }
        }
        reachability.start(queue: DispatchQueue(label: "app.spotter.health.workout-connectivity"))
    }

    deinit {
        reachability.cancel()
        draftTask?.cancel()
        syncRetryTask?.cancel()
    }

    private struct LastSetCompletion: Codable {
        let workoutID: String
        let completion: NativeWorkoutSession.SetCompletion
        var eventID: UUID? = nil
    }

    private struct Recovery: Codable {
        let origin: String
        let owner: String
        let active: NativeWorkoutEntry?
        let pending: [NativeWorkoutEntry]
        let discarded: [String]?
        let draftNeedsSync: Bool?
        let lastSetCompletion: LastSetCompletion?
        let setCountdown: NativeWorkoutSession.SetCountdown?
        var receivedWatchCheckins: [UUID]? = nil
        var rejected: [String: String]? = nil
        var draftBase: DraftBase? = nil
    }

    private struct DraftBase: Codable { let workoutID: String; let updated: String }

    private struct Snapshot: Codable {
        let origin: String
        let owner: String
        let entries: [NativeWorkoutEntry]
        let completedPlanIds: [String]?
        let historyFrom: String?
        let widgetHistory: WidgetHistory?
        let viewerAnatomyVariant: NativeAnatomyVariant?
        /// 个人模板和动作资料，没有信号时也能从模板开练。
        var library: [NativeJSON]? = nil
    }

    private struct WidgetHistory: Codable {
        let from: String
        let through: String
        let fetchedAt: Date
        let dailyMinutes: [String: Int]
    }

    nonisolated private static func writeLocal<Value: Encodable>(_ value: Value, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        try JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        var target = url; try? target.setResourceValues(values)
    }

    @discardableResult
    private func persist() -> Bool {
        guard let cacheURL else { errorMessage = "无法保存本机恢复记录，请保持 App 打开并联网保存。"; return false }
        do {
            let completion = lastSetCompletion.flatMap { $0.workoutID == active?.id ? $0 : nil }
            let recovery = Recovery(origin: origin, owner: owner, active: active, pending: pendingCheckins,
                                    discarded: discardedDrafts, draftNeedsSync: draftNeedsSync, lastSetCompletion: completion,
                                    setCountdown: activeSetCountdown, receivedWatchCheckins: receivedWatchCheckins,
                                    rejected: rejectedCheckins.isEmpty ? nil : rejectedCheckins,
                                    draftBase: draftBase.flatMap { $0.workoutID == active?.id ? $0 : nil })
            try Self.writeLocal(recovery, to: cacheURL)
            return true
        } catch { errorMessage = "本机恢复记录未保存，请保持 App 打开并联网保存。"; return false }
    }

    private func saveSnapshot() {
        guard let snapshotURL else { return }
        let own = entries.filter { $0.owner == owner }
        let scheduled = own.filter { $0.kind == "plan" }
        let history = own.filter { $0.kind == "log" }.sorted { $0.updated > $1.updated }.prefix(120)
        let snapshot = Snapshot(origin: origin, owner: owner, entries: scheduled + history,
                                completedPlanIds: completedPlanIds.sorted(), historyFrom: recentHistoryStart,
                                widgetHistory: widgetHistory, viewerAnatomyVariant: viewerAnatomyVariant,
                                library: libraryRows.filter { ["template", "exercise"].contains($0["kind"].string) })
        Self.snapshotQueue.async { try? Self.writeLocal(snapshot, to: snapshotURL) }
    }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer {
            isLoading = false
            if reloadAfterPlanWrite {
                reloadAfterPlanWrite = false
                Task { await load() }
            }
        }
        do {
            let revision = localRevision
            let edit = entryRevision
            let anatomyEdit = anatomyEditRevision
            let loadedViewerName = viewerName
            let removalsWhenRequested = Set(discardedDrafts)
            let value = try await api.spotterRead("/api/workout?scope=overview", as: NativeWorkoutState.self)
            guard revision == localRevision, edit == entryRevision else { return }
            guard value.me.id == owner else {
                entries = []; room = .null; viewerAnatomyVariant = nil; waitingCoachPlans = 0
                throw NativeWorkoutProblem.accountChanged
            }
            let anatomyVariant = value.me.anatomyVariant.flatMap(NativeAnatomyVariant.init(rawValue:))
            let anatomyChanged = anatomyEdit == anatomyEditRevision && viewerAnatomyVariant != anatomyVariant
            if anatomyChanged { viewerAnatomyVariant = anatomyVariant }
            let currentRoom = value.room ?? .null
            let cutoff = value.historyFrom ?? ""
            let incomingCompleted = Set(value.completedPlanIds ?? [])
            let snapshotNeedsRefresh = recentHistoryStart != value.historyFrom || completedPlanIds != incomingCompleted
            if recentHistoryStart != value.historyFrom { recentHistoryStart = value.historyFrom }
            if completedPlanIds != incomingCompleted { completedPlanIds = incomingCompleted }
            let sharedSince = currentRoom["partnerCheckinsFrom"].string
            let partner = currentRoom["partner"]["id"].string
            let retained = entries.filter {
                guard $0.kind == "log", $0.day < cutoff else { return false }
                return $0.owner == owner || (!partner.isEmpty && $0.owner == partner && $0.day >= sharedSince)
            }
            let updatedKeys = Set(value.entries.map(\.key))
            // A deletion acknowledged while this request was in flight can still be in its response.
            let removedDrafts = removalsWhenRequested.union(discardedDrafts)
            let updated = value.entries.filter { $0.kind != "draft" || !removedDrafts.contains($0.id) } +
                retained.filter { !updatedKeys.contains($0.key) }
            let historyChanged = entries != updated
            if historyChanged { entries = updated }
            if historyChanged || snapshotNeedsRefresh || anatomyChanged { saveSnapshot() }
            let overviewDay = SpotterWidgetSnapshot.dayKey(for: .now)
            if widgetOverviewDay != overviewDay || room != currentRoom {
                widgetOverviewDay = overviewDay
                room = currentRoom
                widgetRevision &+= 1
            }
            let coachPlans = max(0, value.coachPlans ?? 0)
            if waitingCoachPlans != coachPlans { waitingCoachPlans = coachPlans }
            if viewerName == loadedViewerName, let name = value.me.name { useConfirmedViewerName(name) }
            if let active, value.entries.contains(where: { $0.owner == owner && $0.kind == "log" && $0.id == active.id }) {
                self.active = nil
                lastSetCompletion = nil
                draftNeedsSync = false
                persist()
            }
            adoptNewerDraft(from: value.entries)
            if status != "云端已连接" { status = "云端已连接" }
            if errorMessage != nil { errorMessage = nil }
            await flushLocalChanges()
            await loadProteinPreferences()
        } catch {
            status = "暂未连接云端"
            if !hasPendingSync || networkAvailable != false { errorMessage = error.localizedDescription }
            if hasPendingSync { await flushLocalChanges() }
        }
    }

    func refreshWidgetHistory() async {
        if widgetHistoryInFlight {
            reloadWidgetHistory = true
            return
        }
        let now = Date.now
        let day = SpotterWidgetSnapshot.dayKey(for: now)
        guard widgetOverviewDay == day,
              let start = widgetDate(now, addingDays: -364), let cutoff = recentHistoryStart,
              cutoff > start, let cutoffDate = nativePlanDate(cutoff),
              let through = widgetDate(cutoffDate, addingDays: -1) else { return }
        if let current = widgetHistory, current.from <= start, current.through >= through,
           (0..<3 * 60 * 60).contains(now.timeIntervalSince(current.fetchedAt)) { return }
        let revision = localRevision
        let edit = entryRevision
        widgetHistoryInFlight = true
        defer {
            widgetHistoryInFlight = false
            if reloadWidgetHistory {
                reloadWidgetHistory = false
                Task { await refreshWidgetHistory() }
            }
        }
        do {
            let value = try await api.spotterRead("/api/workout?scope=history&from=\(start)&to=\(through)", as: NativeWorkoutState.self)
            guard !Task.isCancelled, revision == localRevision, value.me.id == owner,
                  recentHistoryStart == cutoff, widgetOverviewDay == day else { return }
            guard edit == entryRevision else {
                reloadWidgetHistory = true
                return
            }
            let logs = value.entries.filter { $0.owner == owner && $0.kind == "log" && $0.day >= start && $0.day <= through }
            widgetHistory = .init(from: start, through: through, fetchedAt: now, dailyMinutes: Self.widgetMinutes(for: logs))
            widgetRevision &+= 1
            saveSnapshot()
        } catch {
            // Keep the last confirmed summary available when the cloud cannot be reached.
        }
    }

    func refreshWidgetNutrition(force: Bool = false) async {
        if widgetNutritionInFlight {
            reloadWidgetNutrition = reloadWidgetNutrition || force
            return
        }
        let now = Date.now
        let day = SpotterWidgetSnapshot.dayKey(for: now)
        if !force, widgetNutritionDay == day, let updated = widgetNutritionUpdatedAt,
           (0..<60).contains(now.timeIntervalSince(updated)) { return }
        let revision = localRevision
        widgetNutritionInFlight = true
        defer {
            widgetNutritionInFlight = false
            if reloadWidgetNutrition {
                reloadWidgetNutrition = false
                Task { await refreshWidgetNutrition(force: true) }
            }
        }
        do {
            let result = try await readWidgetNutrition(on: day)
            guard !Task.isCancelled, revision == localRevision,
                  day == SpotterWidgetSnapshot.dayKey(for: .now) else { return }
            if widgetNutrition != result || widgetNutritionDay != day {
                widgetNutrition = result
                widgetNutritionDay = day
                widgetRevision &+= 1
            }
            widgetNutritionUpdatedAt = now
        } catch {
            // An unsuccessful fetch must not turn a partially loaded day into zero totals.
        }
    }

    func widgetYear(endingAt now: Date) -> SpotterWidgetSnapshot.Year? {
        let day = SpotterWidgetSnapshot.dayKey(for: now)
        guard widgetOverviewDay == day, let from = widgetDate(now, addingDays: -364) else { return nil }
        let cutoff = max(from, recentHistoryStart ?? from)
        var minutes: [String: Int] = [:]
        if from < cutoff {
            guard let widgetHistory, let cutoffDate = nativePlanDate(cutoff),
                  let through = widgetDate(cutoffDate, addingDays: -1),
                  widgetHistory.from <= from, widgetHistory.through >= through else { return nil }
            minutes = widgetHistory.dailyMinutes.filter { $0.key >= from && $0.key < cutoff }
        }
        let recent = logs.filter { $0.owner == owner && $0.day >= cutoff && $0.day <= day }
        minutes.merge(Self.widgetMinutes(for: recent), uniquingKeysWith: { _, current in current })
        return .init(dailyMinutes: minutes)
    }

    static func widgetMinutes(for logs: [NativeWorkoutEntry]) -> [String: Int] {
        logs.reduce(into: [:]) { minutes, log in
            let duration = max(0, min(1_440, log.data["minutes"].number))
            minutes[log.day, default: 0] += Int(exactly: duration.rounded(.towardZero)) ?? 0
        }
    }

    private func widgetDate(_ date: Date, addingDays count: Int) -> String? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar.date(byAdding: .day, value: count, to: date).map {
            SpotterWidgetSnapshot.dayKey(for: $0, timeZone: calendar.timeZone)
        }
    }

    private func invalidateWidgetHistory(for days: String...) {
        guard let current = widgetHistory, days.contains(where: { $0 >= current.from && $0 <= current.through }) else { return }
        widgetHistory = nil
        saveSnapshot()
        Task { await refreshWidgetHistory() }
    }

    @discardableResult
    func loadHistory(from: String, through: String) async -> Bool {
        guard from <= through, let first = nativePlanDate(from), let last = nativePlanDate(through) else { return false }
        var start = first
        while start <= last, !Task.isCancelled {
            guard let bound = Calendar.current.date(byAdding: .day, value: 3_660, to: start) else { return false }
            let end = min(bound, last)
            guard await loadHistoryPage(from: NativeWorkoutSession.day(start), through: NativeWorkoutSession.day(end)) else { return false }
            if end == last { return !Task.isCancelled }
            guard let next = Calendar.current.date(byAdding: .day, value: 1, to: end) else { return false }
            start = next
        }
        return false
    }

    func loadOlderHistoryIfNeeded(from: String, through: String) async {
        guard let recentHistoryStart, from < recentHistoryStart else { return }
        await loadHistory(from: from, through: through)
    }

    func loadOlderHistory(weekOf date: Date) async {
        let week = SpotterWeekDateStrip.dates(containing: date)
        guard let first = week.first, let last = week.last else { return }
        await loadOlderHistoryIfNeeded(from: spotterDay(first), through: spotterDay(last))
    }

    func loadEarlierHistory(before: String) async -> String? {
        guard let first = nativePlanDate(before),
              let end = Calendar.current.date(byAdding: .day, value: -1, to: first),
              let begin = Calendar.current.date(byAdding: .day, value: -89, to: end) else { return nil }
        let next = NativeWorkoutSession.day(begin)
        return await loadHistoryPage(from: next, through: NativeWorkoutSession.day(end)) ? next : nil
    }

    private func loadHistoryPage(from: String, through: String) async -> Bool {
        let revision = localRevision
        let edit = entryRevision
        do {
            let value = try await api.spotterRead("/api/workout?scope=history&from=\(from)&to=\(through)", as: NativeWorkoutState.self)
            guard !Task.isCancelled, revision == localRevision, edit == entryRevision, value.me.id == owner else { return false }
            let partner = (value.room ?? .null)["partner"]["id"].string
            let records = value.entries.filter {
                $0.kind == "log" && $0.day >= from && $0.day <= through &&
                    ($0.owner == owner || (!partner.isEmpty && $0.owner == partner))
            }
            let updated = entries.filter { $0.kind != "log" || $0.day < from || $0.day > through } + records
            if entries != updated { entries = updated }
            refreshCachedWidgetHistory(with: records, from: from, through: through)
            return true
        } catch { return false }
    }

    private func refreshCachedWidgetHistory(with records: [NativeWorkoutEntry], from: String, through: String) {
        guard let archive = widgetHistory else { return }
        let first = max(from, archive.from)
        let last = min(through, archive.through)
        guard first <= last else { return }
        let known = records.filter { $0.owner == owner && $0.day >= first && $0.day <= last }
        let remaining = archive.dailyMinutes.filter { $0.key < first || $0.key > last }
        let days = remaining.merging(Self.widgetMinutes(for: known), uniquingKeysWith: { _, current in current })
        guard days != archive.dailyMinutes else { return }
        widgetHistory = .init(from: archive.from, through: archive.through, fetchedAt: archive.fetchedAt, dailyMinutes: days)
        widgetRevision &+= 1
        saveSnapshot()
    }

    func useConfirmedViewerName(_ name: String) {
        if viewerName != name { viewerName = name }
    }

    /// 读取个人模板、动作资料和蛋白粉设置。读到最新内容时返回 true。
    @discardableResult
    /// 从别的页面顺带读取时，失败不清掉正在使用的蛋白粉设置。
    func loadProteinPreferences(clearsOnFailure: Bool = true) async -> Bool {
        let revision = localRevision
        let edit = entryRevision
        do {
            let data = try await api.request("/api/library", method: "GET", json: nil, for: owner)
            guard revision == localRevision, edit == entryRevision else { return false }
            let library = try JSONDecoder().decode(NativeJSON.self, from: data)
            let rows = library["rows"].array
            if libraryRows != rows {
                let schedule = libraryRows.first { $0["kind"].string == "schedule" }
                libraryRows = rows
                if schedule != rows.first(where: { $0["kind"].string == "schedule" }) { widgetRevision &+= 1 }
                saveSnapshot()
            }
            if !libraryLoaded { libraryLoaded = true }
            let products = rows.first { $0["kind"].string == "protein-warehouse" }?["products"].array ?? []
            if proteinProducts != products { proteinProducts = products }
            let preference = rows.first { $0["kind"].string == "protein-preference" }
            let productID = preference?["defaultProductId"].string
            if defaultProteinProductID != productID { defaultProteinProductID = productID }
            let tracks = preference.map { $0["enabled"] != .bool(false) } ?? !products.isEmpty
            if tracksWorkoutProtein != tracks { tracksWorkoutProtein = tracks }
            return true
        } catch { /* Training can continue; no guessed or stale recipe is selected after an unreadable warehouse. */
            guard clearsOnFailure, revision == localRevision, edit == entryRevision else { return false }
            proteinProducts = []
            defaultProteinProductID = nil
            tracksWorkoutProtein = false
            return false
        }
    }

    var suggestedProteinProduct: NativeJSON? {
        if let preferred = proteinProducts.first(where: { $0["id"].string == defaultProteinProductID }) {
            if case .object = preferred["powder"] { return preferred }
            return nil
        }
        let complete = proteinProducts.filter { if case .object = $0["powder"] { return true }; return false }
        return complete.count == 1 ? complete[0] : nil
    }

    func setProteinConsumed(_ consumed: Bool, productID: String? = nil) {
        let product = productID.flatMap { id in proteinProducts.first { $0["id"].string == id } } ?? suggestedProteinProduct
        if consumed {
            guard let product, case .object = product["powder"] else { errorMessage = "请先在蛋白粉仓库保存营养配方，并选择这次喝的产品。"; return }
            mutate { $0.raw["proteinShake"] = .bool(true); $0.raw["proteinProduct"] = product }
        } else {
            mutate { session in
                var raw = session.raw.object
                raw.removeValue(forKey: "proteinShake"); raw.removeValue(forKey: "proteinProduct")
                session.raw = .object(raw)
            }
        }
    }

    func clearLocalData() {
        localRevision &+= 1
        NativePlanDraftRecovery.clear(self)
        widgetOverviewDay = nil
        widgetHistory = nil
        widgetNutrition = nil
        widgetNutritionDay = nil
        widgetNutritionUpdatedAt = nil
        reloadWidgetNutrition = false
        reloadWidgetHistory = false
        draftTask?.cancel()
        syncRetryTask?.cancel()
        syncRetryTask = nil
        syncRetryAttempt = 0
        syncProblem = nil
        draftNeedsSync = false
        discardedDrafts = []
        pendingRemovalAfterUpload = false
        completedPlanIds = []
        recentHistoryStart = nil
        lastSetCompletion = nil
        setCountdown = nil
        draftBase = nil
        unconfirmedDraft = nil
        receivedWatchCheckins = []
        watchHistoryBuild?.cancel()
        watchHistoryBuild = nil
        watchHistory = nil
        active = nil; pendingCheckins = []; rejectedCheckins = [:]; entries = []; room = .null; waitingCoachPlans = 0
        libraryRows = []
        libraryLoaded = false
        viewerAnatomyVariant = nil
        proteinProducts = []; defaultProteinProductID = nil; tracksWorkoutProtein = false
        if let cacheURL { try? FileManager.default.removeItem(at: cacheURL) }
        if let snapshotURL { Self.snapshotQueue.sync { try? FileManager.default.removeItem(at: snapshotURL) } }
    }

    func startScheduled(_ entry: NativeWorkoutEntry) {
        guard entry.kind == "plan", entry.owner == owner else { return }
        start(plan: NativePlan(raw: entry.data), id: entry.id)
    }

    @discardableResult
    func discardDraft(_ entry: NativeWorkoutEntry) -> Bool {
        removeDraft(entry, replacingWith: nil)
    }

    func restartPausedWorkout(_ entry: NativeWorkoutEntry) -> Bool {
        guard active?.key == entry.key, let session = active?.session, !session.isRunning else { return false }
        return removeDraft(entry, replacingWith: makeDraft(session.restarting()))
    }

    private func removeDraft(_ entry: NativeWorkoutEntry, replacingWith replacement: NativeWorkoutEntry?) -> Bool {
        guard entry.owner == owner, entry.kind == "draft", UUID(uuidString: entry.id) != nil,
              entry.key != active?.key || active?.session?.isRunning == false,
              active?.key == entry.key || drafts.contains(where: { $0.key == entry.key }) else { return false }
        let current = active
        let previousDirty = draftNeedsSync
        let previousRemovals = discardedDrafts
        if active?.key == entry.key {
            active = replacement
            draftNeedsSync = replacement != nil
        }
        if !discardedDrafts.contains(entry.id) { discardedDrafts.append(entry.id) }
        guard persist() else {
            active = current
            draftNeedsSync = previousDirty
            discardedDrafts = previousRemovals
            return false
        }
        if current?.key == entry.key { draftTask?.cancel(); lastSetCompletion = nil }
        entryRevision &+= 1
        if isLoading { reloadAfterPlanWrite = true }
        entries.removeAll { $0.key == entry.key && $0.kind == "draft" }
        saveSnapshot()
        errorMessage = nil
        if replacement != nil {
            localDraftSaved = true
            status = "已重新开始，等待同步"
        } else { status = "训练草稿已删除，等待同步" }
        if uploading { pendingRemovalAfterUpload = true }
        Task { await flushLocalChanges() }
        return true
    }

    func start(plan: NativePlan, id: String) {
        guard active == nil, !isBusy else { return }
        let existing = drafts.first { $0.data["planId"].string == id && $0.day == NativeWorkoutSession.day() }
        if let existing { resume(existing); return }
        begin(NativeWorkoutSession.start(plan: plan, planId: id))
    }

    /// 从个人模板直接开始，不关联已排的计划。
    func startTemplate(plan: NativePlan, id: String) {
        guard active == nil, !isBusy else { return }
        var fields = plan.raw.object
        fields["templateId"] = .string(id)
        fields["date"] = .string(NativeWorkoutSession.day())
        begin(NativeWorkoutSession.start(plan: NativePlan(raw: .object(fields)), planId: ""))
    }

    func startFreeWorkout(kind: String = "strength") {
        guard active == nil, !isBusy else { return }
        let cardio = kind == "incline" ? .incline : NativeWorkoutSession.CardioActivity(rawValue: kind)
        begin(.free(cardio: cardio))
    }

    private func begin(_ session: NativeWorkoutSession) {
        lastSetCompletion = nil
        active = makeDraft(session)
        errorMessage = nil
        changed()
    }

    private func makeDraft(_ session: NativeWorkoutSession) -> NativeWorkoutEntry {
        NativeWorkoutEntry(id: UUID().uuidString.lowercased(), owner: owner, kind: "draft",
                           updated: Date.now.formatted(.iso8601), data: session.raw)
    }

    func resume(_ entry: NativeWorkoutEntry) {
        guard active == nil, entry.owner == owner, entry.kind == "draft",
              !pendingCheckins.contains(where: { $0.id == entry.id }), let session = entry.session else { return }
        var restored = session
        // A draft opened from another device keeps saved elapsed time until explicitly resumed here.
        if restored.isRunning { restored.pause(at: Int64(restored.raw["clock"]["runningSince"].number)) }
        restored.resume()
        lastSetCompletion = nil
        active = entry
        active?.data = restored.raw
        draftBase = .init(workoutID: entry.id, updated: entry.updated)
        errorMessage = nil
        changed()
    }

    func mutate(_ change: (inout NativeWorkoutSession) -> Void) {
        guard var current = active, var session = current.session else { return }
        change(&session)
        guard current.data != session.raw else { return }
        // 计时停着时只改心得、蛋白粉或设置，不算训练操作。这样第二天补记以后，仍能按前一天的时间结束。
        let trained = current.session?.isRunning == true || session.isRunning || session.raw["rows"] != current.data["rows"]
        current.data = session.raw
        if trained { current.updated = Date.now.formatted(.iso8601) }
        active = current
        if setCountdown != nil, activeSetCountdown == nil { setCountdown = nil }
        changed()
    }

    @discardableResult
    func editExercises(workoutID: String, _ transform: (inout NativeWorkoutSession) -> NativeWorkoutSession.ExerciseEdit?) -> NativeWorkoutSession.ExerciseEdit? {
        guard var entry = active, entry.id == workoutID, var session = entry.session,
              let result = transform(&session), session.raw != entry.data else { return nil }
        let countdown = activeSetCountdown?.remapped(by: result)
        setCountdown = countdown.flatMap { $0.matches(session) ? $0 : nil }
        if let previous = lastSetCompletion, previous.workoutID == workoutID {
            let completion = previous.completion.remapped(by: result)
            lastSetCompletion = completion.map {
                LastSetCompletion(workoutID: workoutID, completion: $0, eventID: previous.eventID)
            }
            if completion == nil { session.clearRest() }
        }
        entry.data = session.raw
        entry.updated = Date.now.formatted(.iso8601)
        active = entry
        changed()
        return result
    }

    func startSetCountdown(at position: NativeWorkoutSession.SetPosition) {
        guard activeSetCountdown == nil, let active, let session = active.session,
              let target = session.countdownTarget(at: position) else { return }
        let now = NativeWorkoutSession.nowMilliseconds
        setCountdown = .init(workoutID: active.id, position: position,
                             startedAtElapsed: session.elapsedMilliseconds(at: now), targetSeconds: target)
        mutate { session in
            session.clearRest()
            session.resume(at: now)
        }
        if self.active?.data == active.data { persist() }
    }

    func cancelSetCountdown(at position: NativeWorkoutSession.SetPosition) {
        guard activeSetCountdown?.position == position else { return }
        setCountdown = nil
        persist()
    }

    func setNumber(move: Int, row: Int, key: String, value: Double) {
        guard value.isFinite else { return }
        if key == "rpe" {
            guard (1...10).contains(value), (value * 2).rounded() == value * 2 else { return }
            mutate { $0.setLine(move: move, row: row, key: key, value: .number(value)) }; return
        }
        let maximum = key == "weight" ? 2000.0 : key == "seconds" ? 18000.0 : 999.0
        let bounded = min(maximum, max(0, key == "weight" ? value : value.rounded()))
        mutate { $0.setLine(move: move, row: row, key: key, value: .number(bounded)) }
    }

    /// 清掉误填的 RPE。这一组回到未填状态。
    func clearEffort(move: Int, row: Int) {
        mutate { session in
            guard session.rows.indices.contains(move), session.rows[move].indices.contains(row) else { return }
            var line = session.rows[move][row].object
            guard line.removeValue(forKey: "rpe") != nil else { return }
            var rows = session.rows; rows[move][row] = .object(line); session.raw["rows"] = .array(rows.map(NativeJSON.array))
        }
    }

    @discardableResult
    func toggleDone(move: Int, row: Int) -> Bool {
        guard let id = active?.id else { return false }
        let position = NativeWorkoutSession.SetPosition(move: move, row: row)
        let previousPosition = undoableSet
        let countdown = activeSetCountdown.flatMap { $0.position == position ? $0 : nil }
        let now = NativeWorkoutSession.nowMilliseconds
        // 开练后没做就放下三小时以上：计时已经停了，做完第一组时重新走。
        let restarts = active?.session?.isRunning == false && active?.session?.completedSets == 0
            && active?.idleSince(now: now, needsSet: false) != nil
        var completed = false
        mutate { session in
            guard let line = session.line(at: position) else { return }
            if line["done"].bool {
                if previousPosition == position, let lastSetCompletion {
                    session.undoSetCompletion(lastSetCompletion.completion)
                    self.lastSetCompletion = nil
                } else {
                    session.setLine(move: move, row: row, key: "done", value: .bool(false))
                    if previousPosition == nil { session.clearRest() }
                }
            } else {
                if restarts { session.resume(at: now) }
                let measured = countdown?.recordedSeconds(at: session.elapsedMilliseconds(at: now))
                if let action = session.completeSet(at: position, after: previousPosition, measuredSeconds: measured, now: now) {
                    lastSetCompletion = LastSetCompletion(workoutID: id, completion: action, eventID: UUID())
                    completed = true
                }
            }
        }
        return completed
    }

    func undoLastCompletedSet() -> NativeWorkoutSession.SetPosition? {
        guard let position = undoableSet, let lastSetCompletion else { return nil }
        var undone = false
        mutate { session in
            guard session.undoSetCompletion(lastSetCompletion.completion) else { return }
            self.lastSetCompletion = nil
            undone = true
        }
        return undone ? position : nil
    }

    func toggleSetKind(move: Int, row: Int, kind: String) {
        mutate { session in
            guard session.rows.indices.contains(move), session.rows[move].indices.contains(row) else { return }
            var line = session.rows[move][row].object
            if line["kind"]?.string == kind { line.removeValue(forKey: "kind") } else { line["kind"] = .string(kind) }
            var rows = session.rows; rows[move][row] = .object(line); session.raw["rows"] = .array(rows.map(NativeJSON.array))
        }
    }

    func toggleRight(move: Int, row: Int) {
        mutate { session in
            guard session.rows.indices.contains(move), session.rows[move].indices.contains(row) else { return }
            var line = session.rows[move][row].object
            if line["right"] != nil { line.removeValue(forKey: "right") }
            else { line["right"] = .object(["weight": line["weight"] ?? .number(0), "reps": line["reps"] ?? .number(0)]) }
            var rows = session.rows; rows[move][row] = .object(line); session.raw["rows"] = .array(rows.map(NativeJSON.array))
        }
    }

    func convertUnit(move: Int) {
        guard let session = active?.session, session.plan.exercises.indices.contains(move) else { return }
        let unit = session.plan.exercises[move]["unit"].string
        let next = unit == "kg" ? "lb" : "kg"
        let converted = { (value: NativeJSON) in NativeExerciseHistory.convert(value.number, from: unit, to: next) }
        guard session.rows[move].allSatisfy({ max(converted($0["weight"]), converted($0["right"]["weight"])) <= 2000 }), converted(session.plan.exercises[move]["weight"]) <= 2000 else {
            errorMessage = "换算后超过单组可记录的最大重量。"; return
        }
        mutate { session in
            var moves = session.plan.exercises
            moves[move]["unit"] = .string(next)
            moves[move]["weight"] = .number(converted(moves[move]["weight"]))
            session.raw["plan"]["exercises"] = .array(moves)
            var rows = session.rows
            for index in rows[move].indices {
                rows[move][index]["weight"] = .number(converted(rows[move][index]["weight"]))
                if case .object = rows[move][index]["right"] { rows[move][index]["right"]["weight"] = .number(converted(rows[move][index]["right"]["weight"])) }
            }
            session.raw["rows"] = .array(rows.map(NativeJSON.array))
        }
    }

    func setRightNumber(move: Int, row: Int, key: String, value: Double) {
        guard value.isFinite else { return }
        mutate { session in
            guard session.rows.indices.contains(move), session.rows[move].indices.contains(row) else { return }
            var right = session.rows[move][row]["right"]
            guard case .object = right else { return }
            right[key] = .number(min(key == "weight" ? 2000 : 999, max(0, key == "weight" ? value : value.rounded())))
            session.setLine(move: move, row: row, key: "right", value: right)
        }
    }

    func toggleClock() {
        mutate { session in if session.isRunning { session.pause() } else { session.resume() } }
    }

    func pauseClock() {
        mutate { session in if session.isRunning { session.pause() } }
    }

    /// 这次训练已经很久没有操作时，最后一次操作的时间。
    var idleSince: Int64? { active?.idleSince() }

    /// 回到 App 时先停掉忘了结束的计时。没有这一步，过夜的时间会算进训练，超过 24 小时后休息和计时组也会停在原处。
    func settleIdleClock() {
        guard var entry = active, entry.settleIdleClock() else { return }
        setCountdown = nil
        active = entry
        changed()
    }

    var watchBinding: String {
        SHA256.hash(data: Data((origin + "\n" + owner).utf8)).map { String(format: "%02x", $0) }.joined()
    }

    var watchLaunchOptions: [NativeWatchLaunchOption] {
        let today = NativeWorkoutSession.day()
        // 多带一堂，今天的过去后表盘还能显示下一堂。
        let next = nextPlan(after: today)
        let upcoming = todayPendingPlans + [next, next.flatMap { nextPlan(after: $0.day) }].compactMap { $0 }
        let resume = (active ?? drafts.first { $0.day == today }).map {
            NativeWatchLaunchOption(id: $0.id, title: String($0.displayTitle.prefix(45)), day: today, isResume: true)
        }
        var seen = Set<String>()
        if let planID = (active ?? drafts.first { $0.day == today })?.data["planId"].string { seen.insert(planID) }
        let scheduled = upcoming.filter { seen.insert($0.id).inserted }.prefix(7).map { entry in
            let plan = NativePlan(raw: entry.data)
            let supportsOffline = !plan.exercises.isEmpty && plan.video.isEmpty
            return NativeWatchLaunchOption(id: entry.id, title: String(entry.displayTitle.prefix(45)), day: entry.day,
                                           isResume: false, plan: supportsOffline ? entry.data : nil,
                                           restSeconds: supportsOffline ? NativePreferenceKey.restSeconds : nil,
                                           phoneOnly: plan.exercises.isEmpty ? true : nil)
        }
        return (resume.map { [$0] } ?? []) + scheduled
    }

    func startWatchLaunch(_ request: NativeWatchNearbyLaunch) -> NativeWorkoutEntry? {
        guard request.binding == watchBinding else { return nil }
        settleIdleClock()
        if let active, active.id == request.optionID || active.data["planId"].string == request.optionID {
            if active.session?.isRunning == false { toggleClock() }
            return self.active
        }
        guard active == nil, !isBusy else { return nil }
        if let draft = drafts.first(where: { $0.id == request.optionID }) {
            resume(draft)
        } else if let scheduled = todayPendingPlans.first(where: { $0.id == request.optionID }) {
            guard !NativePlan(raw: scheduled.data).exercises.isEmpty else { return nil }
            startScheduled(scheduled)
        }
        return active
    }

    func acceptWatchCheckin(_ archive: NativeWatchOfflineCheckin) -> Bool {
        guard archive.binding == watchBinding else { return false }
        let id = archive.id.uuidString.lowercased()
        if receivedWatchCheckins.contains(archive.id) || logs.contains(where: { $0.id == id }) { return true }
        let workout = NativeWorkoutSession(raw: archive.finished)
        let ended = Int64(workout.raw["ended"].number)
        guard workout.raw["clock"]["runningSince"] == .null, ended >= workout.started,
              (try? workout.finalizing(at: ended)) != nil else { return false }
        let checkin = NativeWorkoutEntry(id: id, owner: owner, kind: "log",
                                         updated: Date(timeIntervalSince1970: Double(ended) / 1_000).formatted(.iso8601),
                                         data: archive.finished)
        let oldCheckins = pendingCheckins
        let oldReceipts = receivedWatchCheckins
        pendingCheckins.append(checkin)
        receivedWatchCheckins = Array((receivedWatchCheckins + [archive.id]).suffix(256))
        guard persist() else {
            pendingCheckins = oldCheckins
            receivedWatchCheckins = oldReceipts
            return false
        }
        if let summary = archive.summary {
            let health = NativeWorkoutHealthSync.shared
            _ = health.expect(token: archive.id, origin: origin, owner: owner, entry: checkin)
            health.accept(.init(token: archive.id, data: summary))
        }
        if active == nil { status = "手表打卡已保存到本机，正在上传" }
        Task { await retryPending() }
        return true
    }

    /// 训练中会补读更早的记录，记录变了就重算「上次」，几百次训练也不占主线程。算好之前手表先用原来的。
    private func prepareWatchHistory() {
        guard watchHistoryBuild == nil, watchHistory?.revision != logsRevision else { return }
        let revision = logsRevision
        let records = logs
        let account = owner
        watchHistoryBuild = Task { [weak self] in
            let history = await Task.detached(priority: .userInitiated) {
                NativeExerciseHistory(logs: records, owner: account)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.watchHistoryBuild = nil
            self.watchHistory = (revision, history)
            self.watchHistoryRevision &+= 1
        }
    }

    func watchSnapshot() -> NativeWatchWorkoutSnapshot? {
        guard let session = active?.session else { return nil }
        prepareWatchHistory()
        return .init(session: session, previous: undoableSet, countdown: activeSetCountdown, history: watchHistory?.history)
    }

    func applyWatchAction(_ command: NativeWatchWorkoutCommand, workoutID: String,
                          displayedWorkout: NativeWatchWorkoutSnapshot) -> NativeWatchWorkoutSnapshot? {
        settleIdleClock()
        guard let entry = active, entry.owner == owner, entry.id == workoutID,
              let session = entry.session else { return nil }
        // A phone edit can change positions before the next Watch snapshot has been published.
        // 「上次」只供参考，晚到的历史记录不算训练进度变了。
        if command.position != nil, watchSnapshot()?.withoutPrevious != displayedWorkout.withoutPrevious { return nil }
        let previous = undoableSet
        let position = command.position.map { NativeWorkoutSession.SetPosition(move: $0.move, row: $0.row) }
        switch command.action {
        case .completeSet:
            guard let position else { return nil }
            var completed = false
            let timer = activeSetCountdown
            mutate { workout in
                var candidate = workout
                guard let result = candidate.completeWatchSet(command, at: position, after: previous,
                                                              countdown: timer) else { return }
                workout = candidate
                self.lastSetCompletion = LastSetCompletion(workoutID: workoutID, completion: result, eventID: UUID())
                completed = true
            }
            guard completed else { return nil }
        case .editSet:
            guard let position, session.nextSet(after: previous) == position, activeSetCountdown == nil else { return nil }
            mutate { $0.applyWatchValues(command, at: position) }
        case .startSetTimer:
            guard let position, session.nextSet(after: previous) == position, activeSetCountdown == nil else { return nil }
            if let seconds = command.seconds {
                setNumber(move: position.move, row: position.row, key: "seconds", value: Double(seconds))
            }
            startSetCountdown(at: position)
            guard activeSetCountdown?.position == position else { return nil }
        case .cancelSetTimer:
            guard let position, activeSetCountdown?.position == position else { return nil }
            cancelSetCountdown(at: position)
        case .finishWorkout:
            let snapshot = watchSnapshot()
            // 手表上没有地方询问，忘了结束的训练直接按最后一次操作的时间保存。
            return finishLocally(at: idleSince) == nil ? nil : snapshot
        case .setRunning:
            guard let running = command.running else { return nil }
            if running != session.isRunning { toggleClock() }
        case .skipRest:
            mutate { $0.clearRest() }
        case .adjustRest:
            guard let adjustment = command.adjustment else { return nil }
            var changedRest = false
            mutate { changedRest = $0.adjustRest(by: adjustment) }
            guard changedRest else { return nil }
        case .refresh:
            break
        }
        return watchSnapshot()
    }

    private func changed() {
        draftNeedsSync = true
        let stored = persist()
        if localDraftSaved != stored { localDraftSaved = stored }
        if stored { status = "草稿已保存到本机，等待同步" }
        draftTask?.cancel()
        draftTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled, let self else { return }
            draftTask = nil
            await saveDraft()
        }
    }

    private struct Upload: Encodable {
        let action: String; let expectedOwner: String; let id: String; let data: NativeJSON
        /// 只有草稿带版本。云端已被另一台设备更新时返回 409 和当前草稿。
        var base: String? = nil
    }
    private struct Receipt: Decodable { let data: NativeJSON; let updated: String }
    private struct DraftReceipt: Decodable { let updated: String? }
    private struct DraftConflict: Decodable { let code: String?; let current: Receipt? }

    func saveDraft() async {
        guard draftNeedsSync, networkAvailable != false else { return }
        guard !draftSaveInFlight else { draftAgain = true; return }
        guard let snapshot = active, snapshot.kind == "draft" else { return }
        let base = draftBase.flatMap { $0.workoutID == snapshot.id ? $0.updated : nil }
        let unconfirmed = unconfirmedDraft.flatMap { $0.id == snapshot.id ? $0 : nil }
        draftSaveInFlight = true
        defer {
            draftSaveInFlight = false
            if draftAgain { draftAgain = false; Task { [weak self] in await self?.saveDraft() } }
        }
        do {
            let revision = localRevision
            let body = Upload(action: "draft", expectedOwner: owner, id: snapshot.id, data: snapshot.checkpointedData(), base: base)
            unconfirmedDraft = snapshot
            let response = try await api.request("/api/workout", method: "POST", json: JSONEncoder().encode(body))
            guard revision == localRevision else { return }
            unconfirmedDraft = nil
            guard active?.id == snapshot.id, active?.kind == "draft" else { return }
            draftBase = (try? JSONDecoder().decode(DraftReceipt.self, from: response))?.updated
                .map { DraftBase(workoutID: snapshot.id, updated: $0) }
            if active?.data == snapshot.data {
                draftNeedsSync = false
                localDraftSaved = persist()
                status = "草稿已保存到云端"
                clearRetryIfSynced()
            }
            else { draftAgain = true }
        } catch {
            guard !Task.isCancelled, active?.id == snapshot.id else { return }
            if mergeConflictingDraft(error, base: base, unconfirmed: unconfirmed) { return }
            status = localDraftSaved ? "草稿已保存到本机，等待同步" : "本机保存失败"
            retryIfTransient(error)
        }
    }

    /// 另一台设备更新过这份草稿：合并两边完成的组，再用新版本保存一次。
    private func mergeConflictingDraft(_ error: Error, base: String?, unconfirmed: NativeWorkoutEntry?) -> Bool {
        guard let failure = error as? NativeAPIError, failure.statusCode == 409, let body = failure.responseBody,
              let conflict = try? JSONDecoder().decode(DraftConflict.self, from: body), conflict.code == "draft_conflict",
              let current = conflict.current, current.updated != base,
              let entry = active, let session = entry.session else { return false }
        let cloud = NativeWorkoutEntry(id: entry.id, owner: owner, kind: "draft", updated: current.updated, data: current.data)
        unconfirmedDraft = nil
        draftBase = .init(workoutID: entry.id, updated: current.updated)
        let own = unconfirmed.map { $0.data["rows"] == current.data["rows"] } ?? false
        if !own, let theirs = cloud.session {
            replaceActive(with: session.merged(with: theirs), updated: current.updated)
            status = "已合并另一台设备上的训练进度"
        }
        draftAgain = true
        return true
    }

    /// 这台设备没有未保存的改动时，直接跟上另一台设备的新进度。
    private func adoptNewerDraft(from entries: [NativeWorkoutEntry]) {
        guard let entry = active, !isBusy, !draftNeedsSync, !draftSaveInFlight, activeSetCountdown == nil,
              let base = draftBase, base.workoutID == entry.id, let session = entry.session,
              let cloud = entries.first(where: { $0.id == entry.id && $0.owner == owner && $0.kind == "draft" }),
              cloud.updated > base.updated, let theirs = cloud.session else { return }
        draftBase = .init(workoutID: entry.id, updated: cloud.updated)
        replaceActive(with: session.adopting(theirs), updated: cloud.updated)
    }

    private func replaceActive(with session: NativeWorkoutSession, updated: String) {
        guard var entry = active else { return }
        // 另一台设备改过组才算更晚的操作。只改心得或停表不算，否则忘了结束的训练会记成今天。
        if session.raw["rows"] != entry.data["rows"], updated > entry.updated { entry.updated = updated }
        // 动作换了顺序或增减过时，原来的位置已经不是刚完成或正在计时的那一组。
        func moves(_ session: NativeWorkoutSession) -> [[String]] {
            session.plan.exercises.map { [$0["name"].string, $0["catalogueId"].string] }
        }
        if let current = entry.session, moves(current) != moves(session) {
            lastSetCompletion = nil
            setCountdown = nil
        }
        entry.data = session.raw
        active = entry
        if setCountdown != nil, activeSetCountdown == nil { setCountdown = nil }
        localDraftSaved = persist()
    }

    func finish(at end: Int64? = nil) async -> NativeWorkoutEntry? { finishLocally(at: end) }

    private func finishLocally(at end: Int64? = nil) -> NativeWorkoutEntry? {
        guard let current = active, let session = current.session else { return nil }
        do {
            let final = try session.finalizing(at: end ?? NativeWorkoutSession.nowMilliseconds)
            draftTask?.cancel()
            let checkin = NativeWorkoutEntry(id: current.id, owner: owner, kind: "log", updated: ISO8601DateFormatter().string(from: Date()), data: final.raw)
            let oldPending = pendingCheckins
            let previousDirty = draftNeedsSync
            if !pendingCheckins.contains(where: { $0.id == checkin.id }) { pendingCheckins.append(checkin) }
            active = nil
            draftNeedsSync = false
            guard persist() else { active = current; pendingCheckins = oldPending; draftNeedsSync = previousDirty; return nil }
            if #available(iOS 17.0, *) {
                let context = NativeWatchWorkoutContext(owner: owner, workoutID: current.id, isRunning: session.isRunning)
                NativeWatchHeartRate.shared.finishWorkout(context: context, entry: checkin, origin: api.origin)
            }
            lastSetCompletion = nil
            status = "打卡已保存在本机，正在上传"
            Task { await retryPending() }
            return checkin
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func retryPending() async {
        guard networkAvailable != false, !uploading, hasWaitingCheckins || !discardedDrafts.isEmpty else { return }
        uploading = true
        defer {
            uploadingCheckinID = nil
            uploading = false
            clearRetryIfSynced()
            if pendingRemovalAfterUpload {
                pendingRemovalAfterUpload = false
                Task { await retryPending() }
            }
        }
        while let id = discardedDrafts.first {
            do {
                let revision = localRevision
                let body = try JSONEncoder().encode(["action": "delete", "kind": "draft", "id": id, "expectedOwner": owner])
                _ = try await api.request("/api/workout", method: "POST", json: body)
                guard revision == localRevision else { return }
                discardedDrafts.removeAll { $0 == id }
                persist()
                if active == nil && pendingCheckins.isEmpty { status = "训练草稿已删除" }
            } catch let failure as NativeAPIError where failure.statusCode == 409 {
                // A completed workout takes precedence over a later deletion of its former draft.
                discardedDrafts.removeAll { $0 == id }
                persist()
                errorMessage = failure.localizedDescription
                if isLoading { reloadAfterPlanWrite = true }
                else { Task { await load() } }
            } catch {
                guard !Task.isCancelled else { return }
                retryIfTransient(error)
                break
            }
        }
        while let pending = pendingCheckins.first(where: { rejectedCheckins[$0.id] == nil }), pending.owner == owner {
            uploadingCheckinID = pending.id
            let revision = localRevision
            do {
                let body = Upload(action: "log", expectedOwner: owner, id: pending.id, data: pending.data)
                let payload = try await api.request("/api/workout", method: "POST", json: JSONEncoder().encode(body))
                guard revision == localRevision else { return }
                let receipt = try JSONDecoder().decode(Receipt.self, from: payload)
                let record = NativeWorkoutEntry(id: pending.id, owner: owner, kind: "log", updated: receipt.updated, data: receipt.data)
                entryRevision &+= 1
                if isLoading { reloadAfterPlanWrite = true }
                entries = [record] + entries.filter { $0.id != pending.id || $0.owner != owner }
                pendingCheckins.removeAll { $0.id == pending.id }
                invalidateWidgetHistory(for: record.day)
                NotificationCenter.default.post(name: .spotterNativeNutritionUpdated, object: nil)
                persist()
                saveSnapshot()
                errorMessage = nil
                if active == nil { status = "训练已打卡并保存到云端" }
            } catch {
                guard !Task.isCancelled else { return }
                if revision == localRevision, Self.rejectsCheckin(error) {
                    // 云端明确拒绝这一条：单独标出来等用户处理，继续上传后面的打卡。
                    rejectedCheckins[pending.id] = error.localizedDescription
                    persist()
                    status = "有打卡需要处理"
                    continue
                }
                status = "打卡已保存在本机，等待重试"
                retryIfTransient(error)
                return
            }
        }
    }

    /// 只有针对这一条记录的拒绝才算：内容校验不过（400、422）、记录已变更（409）、内容过长（413）。
    /// 登录失效、账号不符、限流、服务器故障和断网会影响整个队列，仍然停下来等重试。
    private static func rejectsCheckin(_ error: Error) -> Bool {
        guard let status = (error as? NativeAPIError)?.statusCode else { return false }
        return [400, 409, 413, 422].contains(status)
    }

    /// 把被云端拒绝的打卡放回队列再上传一次。
    func retryRejectedCheckin(id: String) async {
        guard rejectedCheckins[id] != nil else { return }
        // 旧版本可能存下超过服务器长度的心得或名称，重试前截到能上传的长度。
        if let index = pendingCheckins.firstIndex(where: { $0.id == id }) {
            var data = pendingCheckins[index].data
            if data["note"] != .null { data["note"] = .string(data["note"].string.limited(toUTF16: 1500)) }
            data["plan"]["title"] = .string(data["plan"]["title"].string.limited(toUTF16: 100))
            pendingCheckins[index].data = data
        }
        rejectedCheckins[id] = nil
        persist()
        await syncLocalChanges()
    }

    /// 删除被云端拒绝的打卡。云端可能还留着这次训练的草稿，一并排队删除，否则它会重新出现在草稿里。
    @discardableResult
    func discardRejectedCheckin(id: String) -> Bool {
        guard rejectedCheckins[id] != nil, uploadingCheckinID != id,
              pendingCheckins.contains(where: { $0.id == id }) else { return false }
        let oldPending = pendingCheckins
        let oldRejected = rejectedCheckins
        let oldRemovals = discardedDrafts
        pendingCheckins.removeAll { $0.id == id }
        rejectedCheckins[id] = nil
        if UUID(uuidString: id) != nil, !discardedDrafts.contains(id) { discardedDrafts.append(id) }
        guard persist() else {
            pendingCheckins = oldPending
            rejectedCheckins = oldRejected
            discardedDrafts = oldRemovals
            return false
        }
        entryRevision &+= 1
        if isLoading { reloadAfterPlanWrite = true }
        entries.removeAll { $0.owner == owner && $0.id == id && $0.kind == "draft" }
        saveSnapshot()
        errorMessage = nil
        status = "已删除这条打卡"
        if uploading { pendingRemovalAfterUpload = true }
        Task { await flushLocalChanges() }
        return true
    }

    func syncLocalChanges() async {
        syncRetryTask?.cancel()
        syncRetryTask = nil
        syncRetryAttempt = 0
        await flushLocalChanges()
    }

    private func flushLocalChanges() async {
        await retryPending()
        await saveDraft()
    }

    private func clearRetryIfSynced() {
        guard !hasPendingSync else { return }
        syncRetryTask?.cancel()
        syncRetryTask = nil
        syncRetryAttempt = 0
        if syncProblem != nil { syncProblem = nil }
    }

    private func retryIfTransient(_ error: Error) {
        guard networkAvailable != false, syncRetryTask == nil else { return }
        let retryable: Bool
        if let status = (error as? NativeAPIError)?.statusCode {
            retryable = [408, 429, 500, 502, 503, 504].contains(status)
        } else if let failure = error as? URLError {
            retryable = [.timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotFindHost,
                         .cannotConnectToHost, .dnsLookupFailed].contains(failure.code)
        } else {
            retryable = false
        }
        let delays: [UInt64] = [4, 12, 30]
        guard retryable, delays.indices.contains(syncRetryAttempt) else {
            syncProblem = retryable ? "暂时无法连接云端。可手动重试。" : error.localizedDescription
            return
        }
        let delay = delays[syncRetryAttempt]
        syncRetryAttempt += 1
        syncRetryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
            guard !Task.isCancelled, let self else { return }
            syncRetryTask = nil
            await flushLocalChanges()
        }
    }

    func savePlan(id: String, data: NativeJSON, revision: String?) async -> String? {
        await savePlanItem(.object(["action": .string("plans"), "expectedOwner": .string(owner), "items": .array([
            .object(["id": .string(id), "data": data, "revision": revision.map(NativeJSON.string) ?? .null])
        ])]), path: "/api/workout")
    }

    func saveTemplate(id: String, data: NativeJSON, revision: String?) async throws {
        let template: NativeJSON = .object(["kind": .string("template"), "id": .string(id), "plan": data])
        let body: NativeJSON = .object(["action": .string("save"), "expectedOwner": .string(owner),
                                       "revision": revision.map(NativeJSON.string) ?? .null, "data": template])
        try await writePlanChange(JSONEncoder().encode(body), path: "/api/library") { response in
            let receipt = try JSONDecoder().decode(NativeJSON.self, from: response)
            guard receipt["ok"].bool, !receipt["updated"].string.isEmpty else { throw NativeAPIError.invalidResponse }
            var row = template
            row["updated"] = receipt["updated"]
            libraryRows = [row] + libraryRows.filter { $0["kind"].string != "template" || $0["id"].string != id }
            saveSnapshot()
        }
    }

    func removeTemplate(id: String, revision: String) async throws {
        let body = ["action": "remove", "kind": "template", "id": id, "revision": revision, "expectedOwner": owner]
        try await writePlanChange(JSONEncoder().encode(body), path: "/api/library") { response in
            let receipt = try JSONDecoder().decode(NativeJSON.self, from: response)
            guard receipt["ok"].bool else { throw NativeAPIError.invalidResponse }
            libraryRows.removeAll { $0["kind"].string == "template" && $0["id"].string == id }
            saveSnapshot()
        }
    }

    func canMovePlan(_ plan: NativeWorkoutEntry) -> Bool {
        guard plan.kind == "plan", plan.owner == owner else { return false }
        guard !hasCompletedPlan(id: plan.id) else { return false }
        func usesPlan(_ entry: NativeWorkoutEntry) -> Bool {
            entry.owner == owner && (entry.id == plan.id || entry.data["planId"].string == plan.id)
        }
        return !(active.map(usesPlan) ?? false) && !savedDrafts.contains(where: usesPlan) && !logs.contains(where: usesPlan)
    }

    func isPlanRestDay(_ date: Date) -> Bool {
        guard let settings = libraryRows.first(where: { $0["kind"].string == "schedule" })?["values"] else { return false }
        let weekday = (Calendar(identifier: .gregorian).component(.weekday, from: date) + 5) % 7
        return settings["dates"].array.contains(.string(spotterDay(date))) || settings["weekdays"].array.contains(.number(Double(weekday)))
    }

    func previewPlanMove(_ choice: NativePlanMoveChoice) async throws -> NativePlanMovePreview {
        let plan = try targetPlan(id: choice.id, revision: choice.revision, day: choice.from)
        guard canMovePlan(plan) else { throw NativeAPIError.server(status: 409, message: "已开始或已完成的训练保留原日期。") }
        let response = try await api.request("/api/workout", method: "POST", json: JSONEncoder().encode(choice), for: owner)
        let preview = try JSONDecoder().decode(NativePlanMovePreview.self, from: response).checked(for: choice)
        try checkMoveTargets(preview)
        return preview
    }

    func movePlan(_ choice: NativePlanMoveChoice, using preview: NativePlanMovePreview) async throws -> NativePlanMoveReceipt {
        _ = try targetPlan(id: choice.id, revision: choice.revision, day: choice.from)
        try checkMoveTargets(preview)
        return try await writePlanChange(try JSONEncoder().encode(choice.confirmed(token: preview.token))) { response in
            let receipt = try JSONDecoder().decode(NativePlanMoveReceipt.self, from: response)
            guard receipt.moved == preview.changes.count, receipt.date == preview.changes.first(where: { $0.id == choice.id })?.date else {
                throw NativeAPIError.invalidResponse
            }
            let byID = Dictionary(uniqueKeysWithValues: preview.changes.map { ($0.id, $0) })
            entries = entries.map { entry in
                guard entry.kind == "plan", entry.owner == owner, let change = byID[entry.id], entry.day == change.from else { return entry }
                var moved = entry
                moved.data["date"] = .string(change.date)
                return moved
            }
            return receipt
        }
    }

    func removePlan(_ plan: NativeWorkoutEntry) async throws {
        guard plan.kind == "plan", plan.owner == owner else { throw NativeWorkoutProblem.invalid }
        _ = try targetPlan(id: plan.id, revision: plan.updated, day: plan.day)
        let body = ["action": "delete", "kind": "plan", "id": plan.id, "revision": plan.updated]
        try await writePlanChange(try JSONEncoder().encode(body)) { response in
            guard try JSONDecoder().decode(NativeJSON.self, from: response)["ok"].bool else {
                throw NativeAPIError.invalidResponse
            }
            entries = entries.filter { $0.kind != "plan" || $0.key != plan.key }
            saveSnapshot()
        }
    }

    private func targetPlan(id: String, revision: String, day: String) throws -> NativeWorkoutEntry {
        let key = NativeWorkoutEntry.Key(owner: owner, id: id)
        guard let plan = plansByKey[key], plan.updated == revision, plan.day == day else {
            throw NativeAPIError.server(status: 409, message: "计划已变更，请重新打开计划操作确认。")
        }
        return plan
    }

    private func checkMoveTargets(_ preview: NativePlanMovePreview) throws {
        for change in preview.changes {
            let key = NativeWorkoutEntry.Key(owner: owner, id: change.id)
            guard let plan = plansByKey[key], plan.day == change.from else {
                throw NativeAPIError.server(status: 409, message: "计划已变更，请重新核对日期。")
            }
            guard canMovePlan(plan) else {
                throw NativeAPIError.server(status: 409, message: "日期变更包含本机已开始或打卡的训练。先同步训练，再重新核对。")
            }
        }
    }

    private func writePlanChange<T>(_ body: Data, path: String = "/api/workout", apply: (Data) throws -> T) async throws -> T {
        guard !isBusy else { throw NativeAPIError.server(status: 409, message: "正在同步训练，请稍后重试。") }
        isBusy = true
        defer { isBusy = false }
        let revision = localRevision
        let response = try await api.request(path, method: "POST", json: body, for: owner)
        guard revision == localRevision else { throw NativeWorkoutProblem.accountChanged }
        entryRevision &+= 1
        let result = Result { try apply(response) }
        if isLoading { reloadAfterPlanWrite = true }
        else { await load() }
        return try result.get()
    }

    func editRecord(_ record: NativeWorkoutEntry, data: NativeJSON) async throws -> NativeWorkoutEntry {
        guard record.kind == "log", record.owner == owner, UUID(uuidString: record.id) != nil,
              !pendingCheckins.contains(where: { $0.id == record.id }) else { throw NativeWorkoutProblem.invalid }
        let revision = localRevision
        let body: NativeJSON = .object(["action": .string("editLog"), "id": .string(record.id),
                                       "revision": .string(record.updated), "data": data])
        let payload: Data
        do {
            payload = try await api.request("/api/workout", method: "POST", json: JSONEncoder().encode(body), for: owner)
        } catch let failure as NativeAPIError where failure.statusCode == 409 {
            // 换成云端的最新版本，关闭后重新打开就能接着改。日期可能在别处改到了别的日子，最近的打卡一起重读。
            let day = data["date"].string
            let first = day.isEmpty ? record.day : min(record.day, day)
            _ = await loadHistoryPage(from: min(first, recentHistoryStart ?? first),
                                      through: max(record.day, day, NativeWorkoutSession.day()))
            guard revision == localRevision else { throw NativeWorkoutProblem.accountChanged }
            // 仍没读到时保留原来的记录，编辑页和已填的内容不会消失。
            if !entries.contains(where: { $0.key == record.key && $0.kind == "log" }) { entries.append(record) }
            saveSnapshot()
            // 上次其实已经保存，只是没收到回复。
            if let latest = entries.first(where: { $0.key == record.key && $0.kind == "log" }), latest.updated != record.updated,
               ["date", "minutes", "note", "rows", "cardio", "proteinProduct"].allSatisfy({ latest.data[$0] == data[$0] }),
               latest.data["plan"]["title"] == data["plan"]["title"],
               latest.data["plan"]["exercises"].array.map({ $0["name"].string }) == data["plan"]["exercises"].array.map({ $0["name"].string }) {
                invalidateWidgetHistory(for: record.day, day)
                return latest
            }
            throw failure
        }
        let receipt = try JSONDecoder().decode(Receipt.self, from: payload)
        guard revision == localRevision else { throw NativeWorkoutProblem.accountChanged }
        var saved = record
        saved.updated = receipt.updated
        saved.data = receipt.data
        entryRevision &+= 1
        entries = entries.map { $0.key == saved.key && $0.kind == "log" ? saved : $0 }
        saveSnapshot()
        invalidateWidgetHistory(for: record.day, saved.day)
        return saved
    }

    func cheer(expectedPartner: String? = nil) async throws {
        if let expectedPartner {
            await load()
            guard partnerID == expectedPartner, !room["connectionId"].string.isEmpty else {
                throw NativeAPIError.server(status: 409, message: "搭子关系已变化，请打开搭子列表刷新。")
            }
        }
        let connection = room["connectionId"].string
        guard !partnerID.isEmpty, !connection.isEmpty else { return }
        let body: NativeJSON = .object(["action": .string("cheer"), "partner": .string(partnerID),
                                       "connection": .string(connection), "timeZone": .string(TimeZone.current.identifier)])
        _ = try await api.request("/api/workout", method: "POST", json: JSONEncoder().encode(body), for: owner)
        await load()
    }

    func saveExerciseProfile(_ item: NativeJSON) async -> String? {
        guard !isBusy else { return "正在保存，请稍后重试。" }
        isBusy = true
        defer { isBusy = false }
        let body: NativeJSON = .object(["action": .string("save"), "expectedOwner": .string(owner),
                                       "data": .object(["kind": .string("exercise"), "item": item])])
        let revision = localRevision
        do {
            let response = try await api.request("/api/library", method: "POST", json: JSONEncoder().encode(body))
            guard revision == localRevision else { return NativeWorkoutProblem.accountChanged.localizedDescription }
            let updated = try JSONDecoder().decode(NativeJSON.self, from: response)["updated"]
            let row: NativeJSON = .object(["kind": .string("exercise"), "item": item, "updated": updated])
            if let previous = libraryRows.firstIndex(where: { $0["kind"].string == "exercise" && $0["item"]["name"] == item["name"] }) {
                libraryRows[previous] = row
            } else {
                libraryRows.insert(row, at: 0)
            }
            saveSnapshot()
            return nil
        } catch { return error.localizedDescription }
    }

    func saveHistoryOrder(day: String, entryIDs: [String]) async throws {
        let payload = ["kind": NativeJSON.string("history-order"), "id": .string(day), "entries": .array(entryIDs.map(NativeJSON.string))]
        let body = NativeJSON.object(["action": .string("save"), "expectedOwner": .string(owner), "data": .object(payload)])
        let response = try await api.request("/api/library", method: "POST", json: JSONEncoder().encode(body))
        let updated = try JSONDecoder().decode(NativeJSON.self, from: response)["updated"]
        var row = payload
        row["updated"] = updated
        var rows = libraryRows
        rows.removeAll { $0["kind"].string == "history-order" && $0["id"].string == day }
        rows.insert(.object(row), at: 0)
        libraryRows = rows
    }

    private func savePlanItem(_ body: NativeJSON, path: String) async -> String? {
        guard !isBusy else { return "正在保存，请稍后重试。" }
        isBusy = true
        defer { isBusy = false }
        let revision = localRevision
        do {
            _ = try await api.request(path, method: "POST", json: JSONEncoder().encode(body), for: owner)
            guard revision == localRevision else { return NativeWorkoutProblem.accountChanged.localizedDescription }
            // 正在刷新时，那次读取可能早于这次保存。等它结束后再读一次。
            entryRevision &+= 1
            if isLoading { reloadAfterPlanWrite = true }
            else { await load() }
            return nil
        } catch { return error.localizedDescription }
    }
}
