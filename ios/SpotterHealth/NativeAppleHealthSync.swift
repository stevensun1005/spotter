import Foundation
import HealthKit
import SwiftUI

// Two background syncs with Apple Health, each behind its own switch per account on this iPhone:
// new weight and body-fat readings into the account, and the account's food, water and weight records into Apple Health.
// The rules for what is written live in NativeAppleHealthSyncModel.swift.

extension NativeHealthBodySample {
    /// A reading Spotter saved to Apple Health itself. The account already has it, so it is never imported.
    var isWrittenBySpotter: Bool {
        guard let bundle = Bundle.main.bundleIdentifier, !bundle.isEmpty else { return false }
        return sourceID.hasPrefix(bundle + ":")
    }
}

extension NativeHealthPreferences {
    var syncsBody: Bool { UserDefaults.standard.bool(forKey: key("autoBody")) }
    var writesHealth: Bool { UserDefaults.standard.bool(forKey: key("writeBack")) }

    var sentBodySamples: [String] {
        get { UserDefaults.standard.stringArray(forKey: key("bodySent")) ?? [] }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: key("bodySent")) }
    }

    /// Marks the samples written for this account on this service, so another account on the same iPhone leaves them alone.
    var exportTag: String { String(base.suffix(16)) }
}

/// Sends Apple Health weight and body-fat readings of the last weeks that the account does not have yet.
@MainActor
final class NativeAutomaticBodySync {
    static let shared = NativeAutomaticBodySync()
    /// Covers the 28 days of weigh-ins the calorie calibration reads, with a week to spare.
    static let lookbackDays = 35
    private static let metrics: [NativeHealthMetric] = [.bodyMass, .bodyFat]
    private var activeScopes: Set<String> = []
    private var attempts: [String: Date] = [:]

    func run(api: NativeAPI, owner: String, force: Bool = false) async {
        let preferences = NativeHealthPreferences(origin: api.origin, owner: owner)
        guard preferences.syncsBody, HealthKitReader.nativeDataAvailable else { return }
        let now = Date.now
        if !force, let last = attempts[preferences.base], now.timeIntervalSince(last) < 60 { return }
        guard activeScopes.insert(preferences.base).inserted else { return }
        defer { activeScopes.remove(preferences.base) }
        attempts[preferences.base] = now

        let calendar = Calendar.current
        let start = calendar.date(byAdding: .day, value: -Self.lookbackDays, to: calendar.startOfDay(for: now)) ?? now
        do {
            let readings = try await HealthKitReader().readNativeMetrics(Set(Self.metrics), from: start, to: now, calendar: calendar)
            try Task.checkCancellation()
            let sent = Set(preferences.sentBodySamples)
            let pending = Self.metrics.flatMap { metric -> [NativeHealthBodySample] in
                guard case let .body(records)? = readings.values[metric] else { return [] }
                return records
            }
            .filter { sample in
                !sample.isWrittenBySpotter && !sent.contains(sample.id) &&
                    sample.metric.accountMeasurement?.range.contains(sample.value) == true
            }
            .sorted { left, right in left.date == right.date ? left.id < right.id : left.date < right.date }
            guard preferences.syncsBody else { return }
            guard !pending.isEmpty else {
                if !readings.failed.isEmpty {
                    preferences.report("部分 Apple 健康数据暂时读不到，下次回到训练搭子时再试。", kind: "body")
                } else if force {
                    preferences.report("近 \(Self.lookbackDays) 天没有新的体重或体脂率。", kind: "body")
                }
                return
            }
            let receipt = try await NativeAppleBodyHistoryImport.save(pending, api: api, owner: owner)
            preferences.sentBodySamples = NativeHealthSentSamples.merged(preferences.sentBodySamples, adding: pending.map(\.id))
            preferences.report(receipt.skipped > 0 ? "新增 \(receipt.saved) 条 · 账号已有 \(receipt.skipped) 条" : "新增 \(receipt.saved) 条",
                               kind: "body")
        } catch is CancellationError {
        } catch {
            preferences.report("同步未完成，下次回到训练搭子时再试。" + error.localizedDescription, kind: "body")
        }
    }
}

/// Keeps Apple Health in step with the account's food, water and weight records of the last days.
@MainActor
final class NativeHealthWriteBack {
    typealias Kind = NativeHealthExportSample.Kind

    static let shared = NativeHealthWriteBack()
    private static let recordKey = "SpotterRecord"
    private static let dayKey = "SpotterDay"
    private static let accountKey = "SpotterAccount"
    private static let mealKey = "SpotterMeal"

    private let store = HKHealthStore()
    private var activeScopes: Set<String> = []
    private var repeatScopes: Set<String> = []
    private var finished: [String: Date] = [:]

    private static func quantityType(_ kind: Kind) -> HKQuantityType? {
        switch kind {
        case .energy: return HKQuantityType.quantityType(forIdentifier: .dietaryEnergyConsumed)
        case .protein: return HKQuantityType.quantityType(forIdentifier: .dietaryProtein)
        case .carbs: return HKQuantityType.quantityType(forIdentifier: .dietaryCarbohydrates)
        case .fat: return HKQuantityType.quantityType(forIdentifier: .dietaryFatTotal)
        case .water: return HKQuantityType.quantityType(forIdentifier: .dietaryWater)
        case .bodyMass: return HKQuantityType.quantityType(forIdentifier: .bodyMass)
        }
    }

    private static func unit(_ kind: Kind) -> HKUnit {
        switch kind {
        case .energy: return .kilocalorie()
        case .protein, .carbs, .fat: return .gram()
        case .water: return .literUnit(with: .milli)
        case .bodyMass: return .gramUnit(with: .kilo)
        }
    }

    /// Shows the system sheet for the quantities Spotter saves. Asking again after an answer shows nothing.
    func authorize() async throws {
        guard HKHealthStore.isHealthDataAvailable() else { throw HealthError.unavailable }
        var types = Set<HKSampleType>()
        for kind in Kind.allCases {
            if let type = Self.quantityType(kind) { types.insert(type) }
        }
        try await store.requestAuthorization(toShare: types, read: [])
    }

    /// Quantities the person lets Spotter write. Unlike reading, HealthKit does report this.
    var writableKinds: Set<Kind> {
        guard HKHealthStore.isHealthDataAvailable() else { return [] }
        return Set(Kind.allCases.filter { kind in
            guard let type = Self.quantityType(kind) else { return false }
            return store.authorizationStatus(for: type) == .sharingAuthorized
        })
    }

    /// - Parameter onlyIfStale: skip when the last run finished moments ago, for calls that are not tied to a change.
    func run(api: NativeAPI, owner: String, onlyIfStale: Bool = false) async {
        let preferences = NativeHealthPreferences(origin: api.origin, owner: owner)
        guard preferences.writesHealth, HKHealthStore.isHealthDataAvailable() else { return }
        let scope = preferences.base
        if onlyIfStale, let last = finished[scope], Date.now.timeIntervalSince(last) < 120 { return }
        // A change that arrives during a run is picked up by one more pass.
        guard activeScopes.insert(scope).inserted else {
            repeatScopes.insert(scope)
            return
        }
        defer {
            activeScopes.remove(scope)
            repeatScopes.remove(scope)
        }
        repeat {
            repeatScopes.remove(scope)
            await reconcile(api: api, owner: owner, preferences: preferences)
        } while repeatScopes.contains(scope) && !Task.isCancelled
    }

    private func reconcile(api: NativeAPI, owner: String, preferences: NativeHealthPreferences) async {
        let kinds = writableKinds
        guard !kinds.isEmpty else {
            preferences.report("Apple 健康没有允许训练搭子写入。在「健康」点头像，进「App 与服务 → 训练搭子」打开写入项目。", kind: "write")
            return
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let now = Date.now
        let window = NativeHealthExportPlan.window(today: now, calendar: calendar)
        do {
            var scopes: [String] = []
            if kinds != [.bodyMass] { scopes.append("nutrition") }
            if kinds.contains(.bodyMass) { scopes.append("body") }
            var rows: [NativeHealthExportLibrary.Row] = []
            for scope in scopes {
                let path = "/api/data?scope=\(scope)&from=\(window.from)&to=\(window.to)"
                let data = try await api.request(path, method: "GET", json: nil, for: owner)
                rows += try JSONDecoder().decode(NativeHealthExportLibrary.self, from: data).library
            }
            try Task.checkCancellation()
            guard preferences.writesHealth else { return }

            // A day of margin on both sides covers samples saved in another time zone. Which of them belong to
            // the window is decided by the day kept in their metadata.
            let today = calendar.startOfDay(for: now)
            let from = calendar.date(byAdding: .day, value: -NativeHealthExportPlan.lookbackDays - 1, to: today) ?? today
            let to = calendar.date(byAdding: .day, value: 2, to: today) ?? now
            let tag = preferences.exportTag
            var stored: [NativeHealthExportStored] = []
            var objects: [UUID: HKObject] = [:]
            for kind in kinds {
                guard let type = Self.quantityType(kind) else { continue }
                let unit = Self.unit(kind)
                for sample in try await samples(type, from: from, to: to, ownOnly: true) {
                    guard let metadata = sample.metadata, metadata[Self.accountKey] as? String == tag,
                          let key = metadata[Self.recordKey] as? String, let day = metadata[Self.dayKey] as? String else { continue }
                    stored.append(NativeHealthExportStored(uuid: sample.uuid, key: key, day: day,
                                                           value: sample.quantity.doubleValue(for: unit),
                                                           name: metadata[HKMetadataKeyFoodType] as? String,
                                                           meal: metadata[Self.mealKey] as? String))
                    objects[sample.uuid] = sample
                }
            }
            try Task.checkCancellation()

            // Account rows saved before imports were marked share their id with the Apple Health sample they came from.
            var importedIDs = Set<String>()
            if kinds.contains(.bodyMass), let type = Self.quantityType(.bodyMass),
               let readings = try? await samples(type, from: from, to: to, ownOnly: false) {
                let bundle = Bundle.main.bundleIdentifier
                importedIDs = Set(readings.filter { $0.sourceRevision.source.bundleIdentifier != bundle }
                    .map { $0.uuid.uuidString.lowercased() })
            }

            let wanted = NativeHealthExportPlan.samples(rows: rows, kinds: kinds, from: window.from, to: window.to,
                                                        importedIDs: importedIDs, now: now, calendar: calendar)
            let changes = NativeHealthExportPlan.changes(wanted: wanted, stored: stored, kinds: kinds,
                                                         from: window.from, to: window.to)
            let version = Int(now.timeIntervalSince1970)
            let additions = changes.save.compactMap { sample -> HKQuantitySample? in
                guard let type = Self.quantityType(sample.kind) else { return nil }
                var metadata: [String: Any] = [
                    Self.recordKey: sample.key, Self.dayKey: sample.day, Self.accountKey: tag,
                    // If two saves of one record ever overlap, Apple Health keeps the newer one.
                    HKMetadataKeySyncIdentifier: "spotter:" + tag + ":" + sample.key,
                    HKMetadataKeySyncVersion: version,
                ]
                if let name = sample.name { metadata[HKMetadataKeyFoodType] = name }
                if let meal = sample.meal { metadata[Self.mealKey] = meal }
                return HKQuantitySample(type: type, quantity: HKQuantity(unit: Self.unit(sample.kind), doubleValue: sample.value),
                                        start: sample.start, end: sample.start, metadata: metadata)
            }
            guard preferences.writesHealth, !Task.isCancelled else { return }
            try await change(changes.remove.compactMap { objects[$0] }, delete: true)
            try await change(additions, delete: false)
            finished[preferences.base] = .now

            var result: [String] = []
            if !additions.isEmpty { result.append("写入 \(additions.count) 项") }
            if !changes.remove.isEmpty { result.append("移除 \(changes.remove.count) 项") }
            let missing = Kind.allCases.filter { !kinds.contains($0) }.map(\.title)
            if !missing.isEmpty { result.append("未允许写入：" + missing.joined(separator: "、")) }
            preferences.report(result.isEmpty ? "近 \(NativeHealthExportPlan.lookbackDays) 天的记录已和 Apple 健康一致" : result.joined(separator: " · "),
                               kind: "write")
        } catch is CancellationError {
        } catch {
            preferences.report("写入未完成，下次记录或回到训练搭子时再试。" + error.localizedDescription, kind: "write")
        }
    }

    private func samples(_ type: HKQuantityType, from: Date, to: Date, ownOnly: Bool) async throws -> [HKQuantitySample] {
        var predicate: NSPredicate = HKQuery.predicateForSamples(withStart: from, end: to, options: [])
        if ownOnly {
            predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                predicate, HKQuery.predicateForObjects(from: HKSource.default()),
            ])
        }
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit,
                                      sortDescriptors: nil) { _, results, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: results as? [HKQuantitySample] ?? []) }
            }
            store.execute(query)
        }
    }

    private func change(_ objects: [HKObject], delete: Bool) async throws {
        guard !objects.isEmpty else { return }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            if delete {
                store.delete(objects) { _, error in
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume() }
                }
            } else {
                store.save(objects) { _, error in
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume() }
                }
            }
        }
    }
}

/// The switch for new Apple Health weight and body-fat readings, shown on the trend page and in 手表与健康.
@MainActor
struct NativeBodyAutoSyncOption: View {
    let api: NativeAPI
    let owner: String
    @AppStorage private var enabled: Bool
    @AppStorage private var syncedAt: Double
    @AppStorage private var result: String
    @State private var working = false
    @State private var message: String?

    init(api: NativeAPI, owner: String) {
        self.api = api
        self.owner = owner
        let preferences = NativeHealthPreferences(origin: api.origin, owner: owner)
        _enabled = AppStorage(wrappedValue: false, preferences.key("autoBody"))
        _syncedAt = AppStorage(wrappedValue: 0, preferences.key("bodyAt"))
        _result = AppStorage(wrappedValue: "", preferences.key("bodyResult"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("自动同步新的体重和体脂率", isOn: Binding(get: { enabled }, set: { turn($0) }))
                .font(.subheadline.weight(.semibold))
                .disabled(working)
                .accessibilityIdentifier("spotter-body-auto-sync")
            Text("打开后，每次回到训练搭子，Apple 健康里近 \(NativeAutomaticBodySync.lookbackDays) 天新增的体重和体脂率会保存到当前账号，热量估算和趋势图跟着更新。更早的记录用「导入 Apple 健康历史」。")
                .font(.caption).foregroundStyle(SpotterPalette.muted)
            NativeHealthSyncReport(title: "最近一次自动同步", timestamp: syncedAt, result: result)
            if enabled {
                Button("立即同步") { sync(authorizing: false) }
                    .buttonStyle(.spotterControl)
                    .disabled(working)
            }
            if let message {
                Text(message).font(.caption).foregroundStyle(SpotterPalette.muted)
            }
        }
    }

    private func turn(_ on: Bool) {
        if on { sync(authorizing: true) }
        else { enabled = false }
    }

    private func sync(authorizing: Bool) {
        guard !working else { return }
        working = true
        message = nil
        Task {
            defer { working = false }
            do {
                if authorizing {
                    try await HealthKitReader().authorizeNativeBodyHistory()
                    enabled = true
                }
                await NativeAutomaticBodySync.shared.run(api: api, owner: owner, force: true)
            } catch is CancellationError {
            } catch { message = error.localizedDescription }
        }
    }
}

/// The switch for saving the account's food, water and weight records to Apple Health, shown in 手表与健康.
@MainActor
struct NativeHealthWriteBackOption: View {
    let api: NativeAPI
    let owner: String
    @AppStorage private var enabled: Bool
    @AppStorage private var writtenAt: Double
    @AppStorage private var result: String
    @State private var working = false
    @State private var message: String?

    init(api: NativeAPI, owner: String) {
        self.api = api
        self.owner = owner
        let preferences = NativeHealthPreferences(origin: api.origin, owner: owner)
        _enabled = AppStorage(wrappedValue: false, preferences.key("writeBack"))
        _writtenAt = AppStorage(wrappedValue: 0, preferences.key("writeAt"))
        _result = AppStorage(wrappedValue: "", preferences.key("writeResult"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("把饮食、饮水和体重写入 Apple 健康", isOn: Binding(get: { enabled }, set: { turn($0) }))
                .font(.subheadline.weight(.semibold))
                .disabled(working)
                .accessibilityIdentifier("spotter-health-write-back")
            Text("打开后，账号里近 \(NativeHealthExportPlan.lookbackDays) 天的饮食热量、蛋白质、碳水、脂肪、饮水和手动记的体重会保存到 Apple 健康，在网页或 AI 教练里记的也算。改动或删除记录后，Apple 健康里对应的数据一起更新。从 Apple 健康同步来的体重不会写回。")
                .font(.caption).foregroundStyle(SpotterPalette.muted)
            Text("饮食记录只有日期，写入时按早餐 8:00、午餐 12:30、加餐 15:30、晚餐 18:30 标记时间。关闭后已写入的数据会留在 Apple 健康，可在「健康」的「App 与服务 → 训练搭子」里删除。")
                .font(.caption).foregroundStyle(SpotterPalette.muted)
            NativeHealthSyncReport(title: "最近一次写入", timestamp: writtenAt, result: result)
            if enabled {
                Button("立即写入") { sync(authorizing: false) }
                    .buttonStyle(.spotterControl)
                    .disabled(working)
            }
            if let message {
                Text(message).font(.caption).foregroundStyle(SpotterPalette.muted)
            }
        }
    }

    private func turn(_ on: Bool) {
        if on { sync(authorizing: true) }
        else { enabled = false }
    }

    private func sync(authorizing: Bool) {
        guard !working else { return }
        working = true
        message = nil
        Task {
            defer { working = false }
            do {
                if authorizing {
                    try await NativeHealthWriteBack.shared.authorize()
                    guard !NativeHealthWriteBack.shared.writableKinds.isEmpty else {
                        message = "Apple 健康没有允许训练搭子写入。在「健康」点头像，进「App 与服务 → 训练搭子」打开写入项目后再试。"
                        return
                    }
                    enabled = true
                }
                await NativeHealthWriteBack.shared.run(api: api, owner: owner)
            } catch is CancellationError {
            } catch { message = error.localizedDescription }
        }
    }
}

private struct NativeHealthSyncReport: View {
    let title: String
    let timestamp: Double
    let result: String

    var body: some View {
        if timestamp > 0 {
            VStack(alignment: .leading, spacing: 2) {
                Text(title + " · " + Date(timeIntervalSince1970: timestamp).formatted(.dateTime.month().day().hour().minute()))
                    .font(.caption.weight(.medium)).foregroundStyle(SpotterPalette.muted)
                if !result.isEmpty { Text(result).font(.caption).foregroundStyle(SpotterPalette.ink) }
            }
        }
    }
}
