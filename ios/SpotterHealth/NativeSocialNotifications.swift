import SwiftUI
import UIKit
import UserNotifications

struct NativeSocialNotification: Decodable, Identifiable, Equatable {
    enum Kind: String, Decodable {
        case buddyReminder = "buddy-reminder"
        case friendWorkout = "friend-workout"
    }

    let id: String
    let kind: Kind
    let actorName: String
    let createdAt: String
    var read: Bool
    let actorId: String?
    let workoutId: String?
    let date: String?

    func title(displayName: String) -> String {
        switch kind {
        case .buddyReminder: return "\(displayName) 提醒你训练"
        case .friendWorkout: return "\(displayName) 完成了训练"
        }
    }

    var symbol: String { kind == .buddyReminder ? "bell.badge" : "dumbbell" }

    var timeLabel: String { created?.formatted(date: .abbreviated, time: .shortened) ?? "" }

    /// 打开对方资料时看哪一天。服务器没给训练日期时，用通知当天。提醒训练看今天。
    var day: String? {
        if let date { return date }
        return kind == .friendWorkout ? created.map { spotterDay($0) } : nil
    }

    private var created: Date? {
        (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(createdAt))
            ?? (try? Date.ISO8601FormatStyle().parse(createdAt))
    }
}

struct NativeSocialNotificationPreferences: Encodable, Decodable, Equatable {
    var buddyReminders: Bool
    var friendWorkouts: Bool
}

@MainActor
final class NativeSocialNotifications: ObservableObject {
    static let shared = NativeSocialNotifications()

    @Published private(set) var items: [NativeSocialNotification] = []
    @Published private(set) var preferences: NativeSocialNotificationPreferences?
    @Published private(set) var pushAvailable = false
    @Published private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined
    @Published private(set) var deviceRegistered = false
    @Published private(set) var registrationIssue: String?
    @Published private(set) var loading = false
    @Published private(set) var saving = false
    @Published private(set) var error: String?
    @Published private(set) var banner: NativeSocialNotification?
    @Published private(set) var requestedItem: NativeSocialNotification?

    private struct Snapshot: Decodable {
        let items: [NativeSocialNotification]
        let preferences: NativeSocialNotificationPreferences
        let pushAvailable: Bool
    }

    private struct Scope: Equatable {
        let origin: String
        let owner: String
    }

    private let center = UNUserNotificationCenter.current()
    private let installationId: String
    private var api: NativeAPI?
    private var scope: Scope?
    private var generation = 0
    private var refreshSequence = 0
    private var acceptedSequence = 0
    private var refreshing = 0
    private(set) var fetched = false
    private var token: String?
    private var registeredToken: String?
    private var registeringToken: String?
    private var pendingTap: String?
    private var bannerExpiry: Task<Void, Never>?

    private init() {
        let key = "spotter.native.notifications.installation"
        if let value = UserDefaults.standard.string(forKey: key), UUID(uuidString: value) != nil {
            installationId = value
        } else {
            let value = UUID().uuidString.lowercased()
            UserDefaults.standard.set(value, forKey: key)
            installationId = value
        }
    }

    private var environment: String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "SpotterAPNsEnvironment") as? String,
              ["production", "development"].contains(value) else { return nil }
        return value
    }

    var canUseSystemPush: Bool { pushAvailable && environment != nil }
    var unreadCount: Int { items.filter { !$0.read }.count }

    func belongs(to owner: String) -> Bool { scope?.owner == owner }

    func useAccount(_ api: NativeAPI, owner: String?) {
        let next = owner.map { Scope(origin: api.origin, owner: $0) }
        guard next != scope else { return }
        if scope != nil {
            pendingTap = nil
            clearDeliveredSocialNotifications()
            if environment != nil {
                UIApplication.shared.unregisterForRemoteNotifications()
                token = nil
            }
        }
        generation += 1
        refreshing = 0
        scope = next
        self.api = owner == nil ? nil : api
        items = []
        preferences = nil
        pushAvailable = false
        loading = false
        saving = false
        error = nil
        requestedItem = nil
        registeredToken = nil
        registeringToken = nil
        deviceRegistered = false
        registrationIssue = nil
        fetched = false
        bannerExpiry?.cancel()
        banner = nil
    }

    func runWhileActive() async {
        guard scope != nil else { return }
        let revision = generation
        await refreshPermission()
        while generation == revision && !Task.isCancelled {
            await refresh(announce: true)
            guard generation == revision && !Task.isCancelled else { return }
            if registeredToken == nil, canUseSystemPush, hasPermission {
                let cachedToken = token
                if let cachedToken { await registerDevice(cachedToken) }
                else { UIApplication.shared.registerForRemoteNotifications() }
            }
            do { try await Task.sleep(for: .seconds(35)) }
            catch { return }
        }
    }

    func refresh(announce: Bool = false) async {
        guard let api, let scope else { return }
        let revision = generation
        refreshSequence += 1
        let sequence = refreshSequence
        refreshing += 1
        loading = true
        defer {
            if generation == revision {
                refreshing -= 1
                loading = refreshing > 0
            }
        }

        do {
            let data = try await api.request("/api/notifications", method: "GET", json: nil, for: scope.owner)
            let snapshot = try JSONDecoder().decode(Snapshot.self, from: data)
            guard generation == revision, !Task.isCancelled, sequence >= acceptedSequence else { return }
            let known = Set(items.map(\.id))
            if announce, fetched, registeredToken == nil,
               let item = snapshot.items.first(where: { !$0.read && !known.contains($0.id) }) {
                showBanner(item)
            }
            acceptedSequence = sequence
            fetched = true
            items = snapshot.items
            preferences = snapshot.preferences
            pushAvailable = snapshot.pushAvailable
            error = nil
            if let pendingTap {
                self.pendingTap = nil
                if let item = items.first(where: { $0.id == pendingTap }) { await open(item) }
            }
        } catch where generation == revision && !Task.isCancelled && sequence >= acceptedSequence {
            acceptedSequence = sequence
            self.error = error.localizedDescription
        } catch { }
    }

    func updatePreferences(_ value: NativeSocialNotificationPreferences) async {
        guard !saving, let scope else { return }
        let revision = generation
        saving = true
        defer { if generation == revision { saving = false } }
        do {
            try await post("preferences", ["buddyReminders": value.buddyReminders, "friendWorkouts": value.friendWorkouts], owner: scope.owner)
            guard generation == revision else { return }
            await refresh()
        } catch where generation == revision && !Task.isCancelled {
            self.error = error.localizedDescription
        } catch { }
    }

    func sendReminder(to buddyId: String, owner: String) async throws {
        try await post("nudge", ["buddyId": buddyId], owner: owner)
    }

    func markAllRead() async {
        guard let scope else { return }
        await markRead(id: nil, owner: scope.owner)
    }

    func open(_ item: NativeSocialNotification) async {
        guard let scope, let verified = items.first(where: { $0.id == item.id }) else { return }
        requestedItem = verified
        if banner?.id == item.id { dismissBanner() }
        if !verified.read { await markRead(id: verified.id, owner: scope.owner) }
    }

    func read(_ item: NativeSocialNotification) async {
        guard let scope, items.contains(where: { $0.id == item.id && !$0.read }) else { return }
        await markRead(id: item.id, owner: scope.owner)
    }

    func clearRequest(_ id: String) {
        if requestedItem?.id == id { requestedItem = nil }
    }

    private func markRead(id: String?, owner: String) async {
        let revision = generation
        do {
            let fields = id.map { ["id": $0] } ?? [:]
            try await post("read", fields, owner: owner)
            guard generation == revision else { return }
            await refresh()
        } catch where generation == revision && !Task.isCancelled {
            self.error = error.localizedDescription
        } catch { }
    }

    private func post(_ action: String, _ fields: [String: Any], owner: String) async throws {
        guard let api, scope?.owner == owner else { throw NativeAPIError.accountChanged }
        let revision = generation
        var body = fields
        body["action"] = action
        body["expectedOwner"] = owner
        let json = try JSONSerialization.data(withJSONObject: body)
        _ = try await api.request("/api/notifications", method: "POST", json: json, for: owner)
        guard generation == revision else { throw NativeAPIError.accountChanged }
    }

    func refreshPermission() async {
        let revision = generation
        let status = await center.notificationSettings().authorizationStatus
        guard generation == revision else { return }
        authorizationStatus = status
        if !hasPermission, registeredToken != nil, let scope {
            registeredToken = nil
            deviceRegistered = false
            try? await post("remove-device", ["installationId": installationId], owner: scope.owner)
        }
    }

    func enableSystemPush() async {
        guard canUseSystemPush, scope != nil else { return }
        let revision = generation
        do { _ = try await center.requestAuthorization(options: [.alert, .sound]) }
        catch { if generation == revision { self.error = error.localizedDescription } }
        await refreshPermission()
        guard generation == revision, hasPermission else { return }
        UIApplication.shared.registerForRemoteNotifications()
    }

    private var hasPermission: Bool {
        [.authorized, .provisional, .ephemeral].contains(authorizationStatus)
    }

    func receivedToken(_ data: Data) {
        let value = data.map { String(format: "%02x", $0) }.joined()
        guard !value.isEmpty else { return }
        token = value
        Task { await registerDevice(value) }
    }

    func registrationFailed() {
        guard scope != nil, canUseSystemPush else { return }
        registrationIssue = "系统推送暂未注册成功，请稍后重试。"
    }

    private func registerDevice(_ value: String) async {
        guard pushAvailable, hasPermission, let scope, let environment,
              registeredToken != value, registeringToken != value else { return }
        let revision = generation
        registeringToken = value
        defer { if generation == revision, registeringToken == value { registeringToken = nil } }
        do {
            try await post("device", ["token": value, "installationId": installationId, "environment": environment], owner: scope.owner)
            if generation == revision, token == value {
                registeredToken = value
                deviceRegistered = true
                registrationIssue = nil
            }
        } catch where generation == revision && !Task.isCancelled {
            registrationFailed()
        } catch { }
    }

    func tappedPush(id: String) async {
        pendingTap = id
        if scope != nil { await refresh() }
    }

    func shouldPresentPush(id: String) async -> Bool {
        guard scope != nil else { return false }
        let revision = generation
        await refresh()
        return generation == revision && items.contains { $0.id == id && !$0.read }
    }

    func dismissBanner() {
        bannerExpiry?.cancel()
        banner = nil
    }

    private func showBanner(_ item: NativeSocialNotification) {
        dismissBanner()
        banner = item
        bannerExpiry = Task {
            do { try await Task.sleep(for: .seconds(7)) }
            catch { return }
            if banner?.id == item.id { banner = nil }
        }
    }

    private func clearDeliveredSocialNotifications() {
        Task {
            let delivered = await center.deliveredNotifications()
            let social = delivered.compactMap { notification in
                notification.request.content.userInfo["notificationId"] is String ? notification.request.identifier : nil
            }
            center.removeDeliveredNotifications(withIdentifiers: social)
        }
    }
}

@MainActor
final class SpotterNotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        NativeSocialNotifications.shared.receivedToken(deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        NativeSocialNotifications.shared.registrationFailed()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        // 训练提醒是本地通知，没有 notificationId。App 开着时也要显示，否则当天这条就没了。
        if notification.request.identifier.hasPrefix("spotter.training.reminder.") { return [.banner, .sound, .list] }
        guard let id = notification.request.content.userInfo["notificationId"] as? String,
              await NativeSocialNotifications.shared.shouldPresentPush(id: id) else { return [] }
        return [.banner, .sound, .list]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let id = response.notification.request.content.userInfo["notificationId"] as? String else { return }
        await NativeSocialNotifications.shared.tappedPush(id: id)
    }
}

@MainActor
struct NativeNotificationInbox: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var notifications: NativeSocialNotifications
    @EnvironmentObject private var remarks: NativeSocialRemarks
    let owner: String
    var onOpen: (NativeSocialNotification) -> Void = { _ in }

    private var items: [NativeSocialNotification] { notifications.belongs(to: owner) ? notifications.items : [] }
    private var unreadCount: Int { notifications.belongs(to: owner) ? notifications.unreadCount : 0 }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 9) {
                    if notifications.belongs(to: owner), let error = notifications.error {
                        Text(error).font(.footnote).foregroundStyle(SpotterPalette.danger)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if items.isEmpty {
                        if notifications.loading || (!notifications.fetched && notifications.error == nil) { ProgressView("正在读取通知…") }
                        else if !notifications.fetched {
                            Button("重试") { Task { await notifications.refresh() } }.buttonStyle(.spotterControl)
                        } else {
                            Label("还没有训练通知", systemImage: "bell.slash")
                                .font(.subheadline).foregroundStyle(SpotterPalette.muted)
                                .frame(maxWidth: .infinity, minHeight: 84)
                        }
                    }
                    ForEach(items) { item in
                        Button { onOpen(item); dismiss() } label: {
                            HStack(spacing: 11) {
                                Image(systemName: item.symbol).font(.headline)
                                    .frame(width: 36, height: 36)
                                    .background(SpotterPalette.wash, in: RoundedRectangle(cornerRadius: 9))
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title(displayName: remarks.name(for: item.actorId, fallback: item.actorName)))
                                        .font(.subheadline.weight(item.read ? .medium : .semibold))
                                    if !item.timeLabel.isEmpty {
                                        Text(item.timeLabel).font(.caption).foregroundStyle(SpotterPalette.muted)
                                    }
                                }
                                Spacer(minLength: 4)
                                if !item.read {
                                    Circle().fill(SpotterPalette.accent).frame(width: 7, height: 7).accessibilityHidden(true)
                                }
                            }
                            .padding(12).frame(minHeight: 58)
                            .spotterCard(radius: 12).contentShape(Rectangle())
                        }
                        .buttonStyle(.spotterPress)
                        .accessibilityValue(item.read ? "已读" : "未读")
                    }
                }.padding(16)
            }
            .background(SpotterPalette.background.ignoresSafeArea())
            .foregroundStyle(SpotterPalette.ink)
            .navigationTitle("通知")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("全部已读") { Task { await notifications.markAllRead() } }
                        .disabled(unreadCount == 0)
                }
            }
            .task { await notifications.refresh() }
            .refreshable { await notifications.refresh() }
        }
    }
}

@MainActor
struct NativeSocialNotificationBanner: View {
    @EnvironmentObject private var remarks: NativeSocialRemarks
    let item: NativeSocialNotification
    let open: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 1) {
            Button(action: open) {
                Label(item.title(displayName: remarks.name(for: item.actorId, fallback: item.actorName)), systemImage: item.symbol)
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.spotterPress)
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.caption.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.spotterPress)
            .accessibilityLabel("关闭通知")
        }
        .padding(.leading, 12).padding(.vertical, 2)
        .foregroundStyle(SpotterPalette.ink)
        .spotterCard(radius: 13)
        .shadow(color: .black.opacity(0.12), radius: 9, y: 3)
    }
}

// MARK: - 拉黑与举报

struct NativeSocialSafetyTarget: Identifiable, Equatable {
    let id: String
    let name: String
}

enum NativeSocialSafety {
    struct Blocked: Decodable, Identifiable {
        let id: String
        let name: String
        let blockedAt: String

        var dateLabel: String? {
            let precise = ISO8601DateFormatter()
            precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            guard let date = precise.date(from: blockedAt) ?? ISO8601DateFormatter().date(from: blockedAt) else { return nil }
            return "拉黑于 " + date.formatted(date: .abbreviated, time: .omitted)
        }
    }

    struct BlockList: Decodable {
        let blocked: [Blocked]
    }

    enum Reason: String, CaseIterable, Identifiable {
        case harassment, inappropriate, impersonation, spam, other

        var id: String { rawValue }
        var title: String {
            switch self {
            case .harassment: return "骚扰或辱骂"
            case .inappropriate: return "不当的昵称、头像或记录内容"
            case .impersonation: return "冒充他人"
            case .spam: return "垃圾信息或广告"
            case .other: return "其他"
            }
        }
    }

    static let detailsLimit = 300
    static let blockedPath = "/api/friends?section=blocked"
    static let blockMessage = "拉黑后，你们的好友、搭子和教练关系会解除，互相搜不到对方，也无法再发送申请或查看记录。对方不会收到通知。可在「好友 → 权限设置 → 黑名单」解除。"

    @MainActor
    @discardableResult
    static func send(_ body: [String: Any], api: NativeAPI, owner: String) async throws -> BlockList {
        var request = body
        request["expectedOwner"] = owner
        let json = try JSONSerialization.data(withJSONObject: request)
        let data = try await api.request("/api/friends", method: "POST", json: json, for: owner)
        return try JSONDecoder().decode(BlockList.self, from: data)
    }
}

/// The two entries every 「⋯」 menu about another person offers.
struct NativeSocialSafetyMenuItems: View {
    let report: () -> Void
    let block: () -> Void

    var body: some View {
        Button("举报", systemImage: "exclamationmark.bubble", action: report)
        Button("拉黑", systemImage: "hand.raised", role: .destructive, action: block)
    }
}

/// Confirms a block, presents the report form, and tells the host once a block has taken effect.
@MainActor
private struct NativeSocialSafetyFlow: ViewModifier {
    let api: NativeAPI
    let owner: String
    @Binding var blockTarget: NativeSocialSafetyTarget?
    @Binding var reportTarget: NativeSocialSafetyTarget?
    let blocked: @MainActor (NativeSocialSafetyTarget) async -> Void

    @State private var problem: String?
    @State private var blockedByReport: NativeSocialSafetyTarget?

    func body(content: Content) -> some View {
        content
            .confirmationDialog("拉黑\(blockTarget?.name ?? "对方")？", isPresented: Binding(
                get: { blockTarget != nil }, set: { if !$0 { blockTarget = nil } }
            ), titleVisibility: .visible, presenting: blockTarget) { target in
                Button("确认拉黑", role: .destructive) { Task { await block(target) } }
                Button("取消", role: .cancel) {}
            } message: { _ in
                Text(NativeSocialSafety.blockMessage)
            }
            .alert("暂时无法拉黑", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("好", role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
            .sheet(item: $reportTarget, onDismiss: {
                guard let target = blockedByReport else { return }
                blockedByReport = nil
                Task { await blocked(target) }
            }) { target in
                NativeSocialReportSheet(api: api, owner: owner, target: target) { blockedByReport = target }
            }
    }

    private func block(_ target: NativeSocialSafetyTarget) async {
        do {
            try await NativeSocialSafety.send(["action": "block", "id": target.id], api: api, owner: owner)
            await blocked(target)
        } catch is CancellationError {
        } catch { problem = error.localizedDescription }
    }
}

extension View {
    /// Attach inside the presentation that shows the 「⋯」 menu, so the dialog and the form appear above it.
    @MainActor
    func nativeSocialSafety(api: NativeAPI, owner: String, block: Binding<NativeSocialSafetyTarget?>,
                            report: Binding<NativeSocialSafetyTarget?>,
                            blocked: @escaping @MainActor (NativeSocialSafetyTarget) async -> Void) -> some View {
        modifier(NativeSocialSafetyFlow(api: api, owner: owner, blockTarget: block, reportTarget: report, blocked: blocked))
    }
}

@MainActor
struct NativeSocialReportSheet: View {
    @Environment(\.dismiss) private var dismiss
    let api: NativeAPI
    let owner: String
    let target: NativeSocialSafetyTarget
    let blocked: @MainActor () -> Void

    @State private var reason: NativeSocialSafety.Reason?
    @State private var details = ""
    @State private var alsoBlock = true
    @State private var busy = false
    @State private var problem: String?
    @State private var submitted = false

    private var cleanDetails: String { details.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var validLength: Bool { cleanDetails.unicodeScalars.count <= NativeSocialSafety.detailsLimit }
    private var canSubmit: Bool { !busy && reason != nil && validLength }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if submitted { confirmation } else { form }
                }.padding(16)
            }
            .background(SpotterPalette.background.ignoresSafeArea())
            .foregroundStyle(SpotterPalette.ink)
            .navigationTitle(submitted ? "举报已提交" : "举报\(target.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !submitted { Button("取消") { dismiss() }.disabled(busy) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if submitted {
                        Button("完成") { dismiss() }
                    } else {
                        Button(busy ? "提交中" : "提交") { Task { await submit() } }.disabled(!canSubmit)
                    }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(busy)
    }

    @ViewBuilder private var form: some View {
        Text("举报原因").font(.subheadline.weight(.semibold))
        VStack(spacing: 0) {
            ForEach(NativeSocialSafety.Reason.allCases) { option in
                if option != NativeSocialSafety.Reason.allCases.first { Divider().padding(.horizontal, 12) }
                Button { reason = option } label: {
                    HStack(spacing: 10) {
                        Text(option.title).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: reason == option ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(reason == option ? SpotterPalette.accent : SpotterPalette.muted)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 12).frame(minHeight: 46).contentShape(Rectangle())
                }
                .buttonStyle(.spotterPress)
                .accessibilityAddTraits(reason == option ? .isSelected : [])
                .accessibilityIdentifier("report-reason-\(option.rawValue)")
            }
        }.spotterCard(radius: 12)
        TextField("补充说明（选填）", text: $details, axis: .vertical)
            .lineLimit(3...6).textFieldStyle(.roundedBorder).disabled(busy)
            .accessibilityIdentifier("report-details")
        HStack(alignment: .top, spacing: 6) {
            Text("请写清发生了什么。不要填写密码、访问码等敏感信息。")
            Spacer(minLength: 4)
            Text("\(cleanDetails.unicodeScalars.count)/\(NativeSocialSafety.detailsLimit)").monospacedDigit()
                .foregroundStyle(validLength ? SpotterPalette.muted : SpotterPalette.danger)
        }.font(.footnote).foregroundStyle(SpotterPalette.muted)
        Toggle(isOn: $alsoBlock) {
            VStack(alignment: .leading, spacing: 4) {
                Text("同时拉黑对方").font(.subheadline.weight(.semibold))
                Text("解除你们的关系，对方无法再联系你或查看你的记录。").font(.caption).foregroundStyle(SpotterPalette.muted)
            }
        }
        .tint(SpotterPalette.accent).padding(12).spotterCard(radius: 12).disabled(busy)
        if let problem {
            Text(problem).font(.footnote).foregroundStyle(SpotterPalette.danger).frame(maxWidth: .infinity, alignment: .leading)
        }
        Text("举报会交给训练搭子团队核实处理。对方不会知道是谁举报的。")
            .font(.footnote).foregroundStyle(SpotterPalette.muted)
    }

    @ViewBuilder private var confirmation: some View {
        Label("我们已收到对\(target.name)的举报", systemImage: "checkmark.circle.fill")
            .font(.headline).foregroundStyle(SpotterPalette.ink)
        Text(alsoBlock ? "会尽快核实处理。你已拉黑对方，可在「好友 → 权限设置 → 黑名单」解除。"
             : "会尽快核实处理。需要时可在对方资料或申请旁的「⋯」里拉黑。")
            .font(.subheadline).foregroundStyle(SpotterPalette.muted)
        Button { dismiss() } label: { Text("完成").frame(maxWidth: .infinity) }
            .buttonStyle(.spotterPrimaryControl)
    }

    private func submit() async {
        guard canSubmit, let reason else { return }
        busy = true
        problem = nil
        defer { busy = false }
        do {
            try await NativeSocialSafety.send([
                "action": "report", "id": target.id, "reason": reason.rawValue, "details": cleanDetails, "block": alsoBlock
            ], api: api, owner: owner)
            if alsoBlock { blocked() }
            submitted = true
        } catch is CancellationError {
        } catch { problem = error.localizedDescription }
    }
}

/// 好友 → 权限设置 → 黑名单
@MainActor
struct NativeSocialBlockList: View {
    let api: NativeAPI
    let owner: String
    let changed: @MainActor () async -> Void

    @State private var people: [NativeSocialSafety.Blocked]?
    @State private var problem: String?
    @State private var busy = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("被拉黑的人搜不到你，无法向你发送好友或搭子申请，也看不到你的记录。解除拉黑不会恢复原来的好友关系，需要重新添加。")
                    .font(.footnote).foregroundStyle(SpotterPalette.muted)
                if let problem {
                    Text(problem).font(.footnote).foregroundStyle(SpotterPalette.danger).frame(maxWidth: .infinity, alignment: .leading)
                }
                if let people {
                    if people.isEmpty {
                        Label("黑名单是空的", systemImage: "hand.raised.slash")
                            .font(.subheadline).foregroundStyle(SpotterPalette.muted)
                            .frame(maxWidth: .infinity, minHeight: 84)
                    }
                    ForEach(people) { person in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(person.name).font(.subheadline.weight(.semibold))
                                if let label = person.dateLabel {
                                    Text(label).font(.caption).foregroundStyle(SpotterPalette.muted)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Button("解除拉黑") { Task { await unblock(person) } }
                                .buttonStyle(.spotterControl).disabled(busy)
                                .accessibilityIdentifier("unblock-\(person.id)")
                        }
                        .padding(12).frame(minHeight: 58).spotterCard(radius: 12)
                    }
                } else if problem == nil {
                    ProgressView("正在读取黑名单…").frame(maxWidth: .infinity, minHeight: 84)
                } else {
                    Button("重新读取") { Task { await load() } }.buttonStyle(.spotterControl)
                }
            }
            .frame(maxWidth: 620, alignment: .leading).padding(16).frame(maxWidth: .infinity)
        }
        .background(SpotterPalette.background.ignoresSafeArea())
        .foregroundStyle(SpotterPalette.ink)
        .navigationTitle("黑名单").navigationBarTitleDisplayMode(.inline).toolbar(.visible, for: .navigationBar)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            let data = try await api.request(NativeSocialSafety.blockedPath, method: "GET", json: nil, for: owner)
            people = try JSONDecoder().decode(NativeSocialSafety.BlockList.self, from: data).blocked
            problem = nil
        } catch is CancellationError {
        } catch let reason as URLError where reason.code == .cancelled {
        } catch { problem = error.localizedDescription }
    }

    private func unblock(_ person: NativeSocialSafety.Blocked) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            people = try await NativeSocialSafety.send(["action": "unblock", "id": person.id], api: api, owner: owner).blocked
            problem = nil
            await changed()
        } catch is CancellationError {
        } catch { problem = error.localizedDescription }
    }
}
