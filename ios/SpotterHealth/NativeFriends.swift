import Charts
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private enum NativeConnectionKind: String {
    case friend, buddy

    var invitationTitle: String { self == .buddy ? "找训练搭子" : "添加好友" }
    var requestTitle: String { self == .buddy ? "搭子申请" : "好友申请" }
}

struct SecondaryFriend: Decodable, Identifiable {
    struct Sharing: Decodable, Equatable {
        var training: Bool
        var nutrition: Bool
        var nutritionDetails: Bool

        var body: [String: Bool] { ["training": training, "nutrition": nutrition, "nutritionDetails": nutritionDetails] }
    }

    let id: String
    let name: String
    let buddy: Bool
    let checkedIn: Bool?
    let sharing: Sharing?
}

struct SecondaryFriendList: Decodable {
    struct Invite: Decodable {
        let code: String
        let expiresAt: String
    }
    let friends: [SecondaryFriend]
    let invite: Invite?
}

private struct SecondarySocial: Decodable {
    struct Preferences: Decodable {
        var closed: Bool
        var discoverable: Bool
        var recentOnly: Bool
        var body: [String: Bool] { ["closed": closed, "discoverable": discoverable, "recentOnly": recentOnly] }
    }
    struct Request: Decodable, Identifiable {
        let id: String
        let personId: String
        let name: String
        let kind: String?

        var connectionKind: NativeConnectionKind { kind == "buddy" ? .buddy : .friend }
    }
    let preferences: Preferences
    let incoming: [Request]
    let outgoing: [Request]
    let betaSocialDefaults: Bool?
}

private struct SecondaryFriendFeed: Decodable {
    struct Day: Decodable, Identifiable {
        struct Item: Decodable, Identifiable {
            struct Cheer: Decodable {
                let count: Int
                let given: Bool
                let available: Bool
            }

            struct Workout: Decodable, Identifiable {
                let id: String
                let title: String
                let category: String?
                let minutes: Int
                let sets: Int

                var icon: String {
                    switch category {
                    case "有氧训练": return "figure.run"
                    case "拉伸恢复": return "figure.cooldown"
                    case "跟练视频": return "play.rectangle"
                    case "其他": return "figure.walk"
                    default: return "dumbbell"
                    }
                }
            }
            let friend: SecondaryFriend
            let workouts: [Workout]?
            let cheer: Cheer?
            var id: String { friend.id }
        }
        let date: String
        let items: [Item]
        var id: String { date }
    }
    let days: [Day]
}

private let secondaryFriendEngagementPath = "/api/friends/engagement"

private struct SecondaryFriendEngagement: Decodable {
    struct Cheers: Decodable, Identifiable {
        struct Workout: Decodable, Identifiable {
            let id: String
            let title: String
        }
        let date: String
        let names: [String]
        let workouts: [Workout]
        var id: String { date }
    }

    struct Appointment: Decodable, Identifiable {
        let id: String
        let sender: String
        let recipient: String
        let startsAt: Double
        let note: String
        let status: String
        var date: Date { Date(timeIntervalSince1970: startsAt / 1000) }
        var statusLabel: String {
            switch status {
            case "accepted": "已约好"
            case "declined": "已婉拒"
            case "cancelled": "已取消"
            default: date < .now ? "已过期" : "待确认"
            }
        }
    }
    let cheers: [Cheers]
    let appointments: [Appointment]?
}

private func friendPath(_ query: [URLQueryItem]) -> String {
    var parts = URLComponents()
    parts.path = "/api/friends"
    parts.queryItems = query
    return parts.string ?? "/api/friends"
}

@MainActor
final class NativeSocialRemarks: ObservableObject {
    static let maximumLength = 40
    private static let path = "/api/social/remarks"

    let owner: String
    private let api: NativeAPI
    @Published private var values: [String: String] = [:]
    private var revision = 0
    private var refreshing = false
    private var closed = false

    private struct List: Decodable { let remarks: [String: String] }
    private struct Update: Encodable { let id: String; let remark: String; let expectedOwner: String }
    private struct Receipt: Decodable { let id: String; let remark: String? }

    init(api: NativeAPI, owner: String) {
        self.api = api
        self.owner = owner
    }

    func remark(for id: String) -> String? { id == owner ? nil : values[id] }

    func name(for id: String?, fallback: String) -> String {
        id.flatMap { remark(for: $0) } ?? fallback
    }

    func refresh() async {
        guard !closed, !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let startedAt = revision
        var endpoint = URLComponents()
        endpoint.path = Self.path
        endpoint.queryItems = [URLQueryItem(name: "expectedOwner", value: owner)]
        guard let path = endpoint.string else { return }
        do {
            let data = try await api.request(path, method: "GET", json: nil, for: owner)
            let next = try JSONDecoder().decode(List.self, from: data).remarks
            guard !Task.isCancelled, !closed, startedAt == revision else { return }
            if next != values { values = next }
        } catch { }
    }

    func save(_ remark: String, for id: String) async throws {
        guard !closed else { throw NativeAPIError.accountChanged }
        let body = try JSONEncoder().encode(Update(id: id, remark: remark, expectedOwner: owner))
        let data = try await api.request(Self.path, method: "PATCH", json: body, for: owner)
        guard !closed else { throw NativeAPIError.accountChanged }
        let receipt = try JSONDecoder().decode(Receipt.self, from: data)
        guard receipt.id == id else { throw NativeAPIError.invalidResponse }
        revision &+= 1
        if values[id] != receipt.remark { values[id] = receipt.remark }
    }

    func forget(_ id: String) {
        revision &+= 1
        if values[id] != nil { values.removeValue(forKey: id) }
    }

    func clear() {
        closed = true
        values.removeAll()
    }
}

enum NativeFriendsPage: String, CaseIterable { case contacts = "联系人", feed = "朋友圈", privacy = "权限设置" }

@MainActor
struct NativeWidgetBuddyDay: Identifiable {
    let id = UUID()
    let partner: String
    let day: String
}

struct NativeFriends: View {
    let api: NativeAPI
    let owner: String
    @Binding var buddySearchRequest: Int
    @Binding var widgetBuddyRequest: NativeWidgetBuddyDay?
    let notificationRequest: NativeSocialNotification?
    let openOwnLog: (@MainActor (String) -> Void)?
    let openOwnLogDay: (@MainActor (String, String) -> Void)?
    let refreshPlans: @MainActor () async -> Void
    @AppStorage(NativePreferenceKey.coachingEntry) private var showsCoaching = false
    @Environment(\.spotterAccent) private var accent
    @Environment(\.spotterInteractionMotion) private var motion
    @Environment(\.spotterGuide) private var guide
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var notifications: NativeSocialNotifications
    @EnvironmentObject private var remarks: NativeSocialRemarks

    @State private var page: NativeFriendsPage
    @State private var data: SecondaryFriendList?
    @State private var listLoadedAt: Date?
    @State private var isOnScreen = false
    @State private var social: SecondarySocial?
    @State private var feed: SecondaryFriendFeed?
    @State private var feedError: String?
    @State private var feedExpires: Date?
    @State private var feedLoad: Task<Void, Never>?
    @State private var feedRevision = 0
    @State private var pendingCheer: PendingCheer?
    @State private var dialog: Dialog?
    @State private var inviteTab = InviteTab.search
    @State private var inviteKind = NativeConnectionKind.friend
    @State private var sharesBuddyNutrition = true
    @State private var pendingBuddyAcceptance: String?
    @State private var sharesAcceptedBuddyNutrition = true
    @State private var code = ""
    @State private var search = ""
    @State private var results: [SearchPerson]?
    @State private var notice: String?
    @State private var error = false
    /// 名单没读到。读到以后撤掉对应的红色提示，其他提示保留。
    @State private var loadFailed = false
    @State private var busy = false
    @State private var engagement: SecondaryFriendEngagement?
    @State private var engagementError: String?
    @State private var engagementLoading = false
    @State private var selectedCheerWorkout: (id: String, date: String)?
    @State private var showNotifications = false
    @State private var inboxSelection: NativeSocialNotification?
    @State private var notificationDestination: FriendDestination?
    @State private var blockTarget: NativeSocialSafetyTarget?
    @State private var reportTarget: NativeSocialSafetyTarget?

    private enum Dialog: String, Identifiable {
        case invite = "添加好友", requests = "新的朋友", cheers = "收到的加油"
        var id: Self { self }
    }
    private enum InviteTab: String, CaseIterable { case search = "搜索用户名", code = "邀请链接" }
    private struct SearchPerson: Decodable, Identifiable { let id: String; let name: String; let handle: String? }
    private struct SearchResponse: Decodable { let results: [SearchPerson] }
    private struct PendingCheer {
        let friend: String
        let date: String
        let value: SecondaryFriendFeed.Day.Item.Cheer
    }
    private struct FriendDestination {
        /// 每次打开都重建详情页，否则会留着上一位好友或上一天的内容和共享开关。
        let id = UUID()
        let friend: SecondaryFriend
        let day: String?
    }

    init(api: NativeAPI, owner: String, initialPage: NativeFriendsPage = .contacts, initialBuddySearch: Bool = false,
         buddySearchRequest: Binding<Int> = .constant(0), widgetBuddyRequest: Binding<NativeWidgetBuddyDay?> = .constant(nil),
         notificationRequest: NativeSocialNotification? = nil,
         openOwnLog: (@MainActor (String) -> Void)? = nil,
         openOwnLogDay: (@MainActor (String, String) -> Void)? = nil,
         refreshPlans: @escaping @MainActor () async -> Void) {
        self.api = api
        self.owner = owner
        _buddySearchRequest = buddySearchRequest
        _widgetBuddyRequest = widgetBuddyRequest
        self.notificationRequest = notificationRequest
        self.openOwnLog = openOwnLog
        self.openOwnLogDay = openOwnLogDay
        self.refreshPlans = refreshPlans
        _page = State(initialValue: initialPage)
        _dialog = State(initialValue: initialBuddySearch ? .invite : nil)
        _inviteKind = State(initialValue: initialBuddySearch ? .buddy : .friend)
    }

    private var listPath: String { friendPath([URLQueryItem(name: "today", value: spotterDay())]) }
    private var socialPath: String { "/api/friends?section=social&includeBuddy=1" }
    private var feedPath: String { "/api/friends?feed=2" }
    private var betaSocialDefaults: Bool { social?.betaSocialDefaults == true }
    /// 粘贴邀请码、分享链接或整条消息都可以。
    private var cleanedCode: String {
        let value = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let range = value.range(of: "(?<![a-f0-9])[a-f0-9]{32}(?![a-f0-9])", options: .regularExpression) else { return value }
        return String(value[range])
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    SpotterSegments("好友页面", options: NativeFriendsPage.allCases, value: $page, usesUIKitControl: true,
                                         guideTarget: { $0 == .privacy ? .privacy : nil }, title: \.rawValue)
                    notificationButton
                }
                if dialog == nil, let notice { SecondaryNotice(message: notice, warning: error).transition(.opacity) }
                switch page {
                case .contacts: contacts
                case .feed: feedContent
                case .privacy:
                    privacy
                    blockListLink
                }
            }.secondaryPage()
        }
        .foregroundStyle(SpotterPalette.ink).background(SpotterPalette.background)
        .task { await load() }
        .task(id: notificationRequest?.id) { await openRequestedNotification() }
        .task(id: widgetBuddyRequest?.id) { await openRequestedWidgetDay() }
        // 好友详情还盖在上面时，换一天或换一位也马上打开。
        .onChange(of: widgetBuddyRequest?.id) { id in
            if id != nil { Task { await openRequestedWidgetDay() } }
        }
        // 点通知也一样。单参数 onChange 运行的是上一次 body 的闭包，要用传进来的值。
        .onChange(of: notificationRequest) { item in
            guard let item else { return }
            Task { await openNotificationDestination(item) }
        }
        .onAppear {
            isOnScreen = true
            presentRequestedBuddySearch()
        }
        .onChange(of: scenePhase) { phase in
            // App 回到前台时，好友页正在屏幕上就重读一次。不在屏幕上的话，回到这一页时本来就会重读。
            guard phase == .active, isOnScreen else { return }
            Task { await refreshAfterReturn() }
        }
        .onChange(of: buddySearchRequest) { _ in presentRequestedBuddySearch() }
        .onChange(of: search) { _ in results = nil }
        .task(id: page) {
            if page == .feed { await loadFeed() }
        }
        .onChange(of: latestFriendWorkout) { id in
            // 收到新的好友打卡通知：正在看朋友圈就马上重读，否则下次打开朋友圈时重读。
            guard id != nil else { return }
            if page == .feed, isOnScreen, scenePhase == .active { Task { await loadFeed(force: true) } }
            else { feedExpires = nil }
        }
        .onDisappear {
            isOnScreen = false
            if feedLoad != nil { cancelFeedLoad() }
        }
        .task(id: guide?.step) {
            if guide?.step == .findBuddy { page = .contacts }
        }
        .refreshable {
            async let refreshRemarks: Void = remarks.refresh()
            await load()
            if page == .feed { await loadFeed(force: true) }
            await refreshRemarks
        }
        .navigationDestination(isPresented: Binding(get: { notificationDestination != nil }, set: { if !$0 { notificationDestination = nil } })) {
            if let destination = notificationDestination { friendDetail(destination.friend, day: destination.day).id(destination.id) }
        }
        .sheet(isPresented: $showNotifications, onDismiss: {
            if let item = inboxSelection {
                inboxSelection = nil
                Task {
                    await notifications.open(item)
                    await openNotificationDestination(item)
                }
            }
        }) {
            NativeNotificationInbox(owner: owner) { inboxSelection = $0 }.presentationDragIndicator(.visible)
        }
        .sheet(item: $dialog, onDismiss: {
            guide?.advance(.buddySearch)
            openSelectedCheerWorkout()
        }) { item in
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 13) {
                        switch item {
                        case .invite: invitation
                        case .requests: requests
                        case .cheers: receivedCheers
                        }
                        if let notice { SecondaryNotice(message: notice, warning: error).transition(.opacity) }
                    }.secondaryPage()
                }.background(SpotterPalette.background)
                    .nativeGuideLayer(.invitation) { closeDialog() }
                    .navigationTitle(item == .invite ? inviteKind.invitationTitle : item.rawValue).navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("完成") { closeDialog() }.buttonStyle(.spotterPress).disabled(busy) }
                    }
            }
            .nativeSocialSafety(api: api, owner: owner, block: $blockTarget, report: $reportTarget) { person in
                results = results?.filter { $0.id != person.id }
                invalidateFeed()
                await load()
                await refreshPlans()
                report("已拉黑\(person.name)。")
            }
            .task {
                if item == .cheers { await loadEngagement() }
            }
            .presentationDetents(item == .invite && inviteKind == .friend && guide?.step != .buddySearch ? [.medium, .large] : [.large])
            .presentationDragIndicator(.visible)
            .interactiveDismissDisabled(busy)
        }
    }

    private var notificationButton: some View {
        let unreadCount = notifications.belongs(to: owner) ? notifications.unreadCount : 0
        return Button { showNotifications = true } label: {
            Image(systemName: unreadCount == 0 ? "bell" : "bell.badge.fill")
                .font(.headline).frame(width: 44, height: 44).secondaryCard(radius: 13)
        }
        .buttonStyle(.spotterPress)
        .accessibilityLabel("通知")
        .accessibilityValue(unreadCount > 0 ? "\(unreadCount) 条未读" : "无未读")
    }

    private func openRequestedNotification() async {
        guard let item = notificationRequest else { return }
        await openNotificationDestination(item)
    }

    private func openRequestedWidgetDay() async {
        guard let request = widgetBuddyRequest else { return }
        if data?.friends.contains(where: { $0.buddy && $0.id == request.partner }) != true { await load() }
        guard !Task.isCancelled, widgetBuddyRequest?.id == request.id else { return }
        widgetBuddyRequest = nil
        page = .contacts
        if let friend = data?.friends.first(where: { $0.buddy && $0.id == request.partner }) {
            notificationDestination = FriendDestination(friend: friend, day: request.day)
        }
    }

    private func openNotificationDestination(_ item: NativeSocialNotification) async {
        if data == nil { await load() }
        guard !Task.isCancelled, notifications.belongs(to: owner), notifications.requestedItem?.id == item.id else { return }
        notifications.clearRequest(item.id)
        if let actor = item.actorId, let friend = data?.friends.first(where: { $0.id == actor }) {
            page = .contacts
            notificationDestination = FriendDestination(friend: friend, day: item.day)
        } else {
            page = item.kind == .friendWorkout ? .feed : .contacts
        }
    }

    private var contacts: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Text("联系人").font(.headline)
                if let data { SecondaryBadge(text: "\(data.friends.count) 位") }
                Spacer()
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 7) { contactActions }

                    .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 7) { contactActions }
            }
            Button { open(.requests) } label: {
                let count = social?.incoming.count ?? 0
                SecondaryRow(title: "新的朋友", detail: count > 0 ? "\(count) 条申请" : nil, icon: "person.badge.plus", color: SpotterPalette.wash)
                    .secondaryCard()
            }.buttonStyle(.spotterPress)
            if let data {
                let buddies = data.friends.filter(\.buddy)
                let ordinary = data.friends.filter { !$0.buddy }
                if !buddies.isEmpty { contactGroup("训练搭子", friends: buddies) }
                if !ordinary.isEmpty { contactGroup("普通好友", friends: ordinary) }
                if data.friends.isEmpty { SecondaryNotice(message: "添加好友后，可从联系人查看对方分享的每日记录。") }
            } else if !loadFailed { ProgressView("正在读取好友…") }
            else { Button("重新读取") { Task { await load() } }.buttonStyle(SecondaryButtonStyle()) }
        }.animation(motion, value: data?.friends.map(\.id))
    }

    @ViewBuilder private var contactActions: some View {
        Button { open(.invite) } label: { Label("添加好友", systemImage: "person.badge.plus") }
            .buttonStyle(SecondaryButtonStyle(primary: true)).disabled(busy)
        Button {
            open(.invite, kind: .buddy)
            guide?.advance(.findBuddy)
        } label: { Label("找搭子", systemImage: "person.2") }
            .buttonStyle(SecondaryButtonStyle()).disabled(busy)
            .nativeGuideTarget(.findBuddy)
        if showsCoaching {
            NavigationLink {
                NativeCoachingView(api: api, owner: owner).onDisappear { Task { await refreshPlans() } }
            } label: {
                Label("教练与学员", systemImage: "graduationcap")
            }.buttonStyle(SecondaryButtonStyle())
        }
    }

    private func contactGroup(_ title: String, friends: [SecondaryFriend]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Text(title).font(.subheadline.weight(.semibold))
                if title == "普通好友" { SecondaryBadge(text: "\(friends.count) 位") }
            }.padding(.horizontal, 13).padding(.vertical, 10)
            ForEach(friends) { friend in
                Divider().padding(.horizontal, 12)
                friendLink(friend)
            }
        }.secondaryCard()
    }

    private func friendDetail(_ friend: SecondaryFriend, day: String? = nil) -> some View {
        SecondaryFriendDetail(api: api, owner: owner, friend: data?.friends.first(where: { $0.id == friend.id }) ?? friend,
                              initialDay: day, listPath: listPath) {
            invalidateFeed()
            if page == .feed { await loadFeed() }
            await load()
            await refreshPlans()
        }
    }

    private func displayName(_ friend: SecondaryFriend) -> String {
        remarks.name(for: friend.id, fallback: friend.name)
    }

    /// 搭子发来、还没回复的「约下次训练」。
    private func hasNewInvitation(from friend: String) -> Bool {
        engagement?.appointments?.contains {
            $0.sender == friend && $0.recipient == owner && $0.status == "pending" && $0.date > .now
        } == true
    }

    private func friendLink(_ friend: SecondaryFriend) -> some View {
        NavigationLink { friendDetail(friend) } label: {
            HStack(spacing: 10) {
                avatar(displayName(friend), id: friend.id, buddy: friend.buddy)
                VStack(alignment: .leading, spacing: 5) {
                    Text(displayName(friend)).font(.subheadline.weight(.semibold))
                    Text(friend.buddy ? "训练搭子" : "查看每日记录").font(.caption).foregroundStyle(SpotterPalette.muted)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if friend.buddy, hasNewInvitation(from: friend.id) { SecondaryBadge(text: "有新邀约", green: true) }
                if friend.checkedIn == true { SecondaryBadge(text: "已打卡", green: true) }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(SpotterPalette.muted).accessibilityHidden(true)
            }.padding(12).frame(minHeight: 58).contentShape(Rectangle())
        }.buttonStyle(.spotterPress)
    }

    private var feedContent: some View {
        LazyVStack(alignment: .leading, spacing: 18) {
            Button { open(.cheers) } label: {
                SecondaryRow(title: "收到的加油", detail: "查看好友最近为你的哪些打卡加油了",
                             icon: "heart.fill", color: accent.selection)
                    .secondaryCard()
            }.buttonStyle(.spotterPress)
            if let feed {
                let activeDays = feed.days.filter { !$0.items.isEmpty }
                if let feedError { SecondaryNotice(message: feedError, warning: true) }
                if activeDays.isEmpty { emptyFeed }
                ForEach(activeDays) { day in
                    feedDayHeading(day.date)
                    ForEach(day.items.filter(isOwn) + day.items.filter { !isOwn($0) }) { item in
                        feedCard(item, day: day.date)
                    }
                }
            } else if let feedError {
                VStack(alignment: .leading, spacing: 10) {
                    SecondaryNotice(message: feedError, warning: true)
                    Button("重新读取") { Task { await loadFeed(force: true) } }.buttonStyle(SecondaryButtonStyle())
                }.padding(14).secondaryCard()
            } else {
                ProgressView("正在读取朋友圈…")
                    .font(.subheadline).padding(24).frame(maxWidth: .infinity)
                    .secondaryCard(radius: 18)
            }
        }
    }

    @ViewBuilder private var receivedCheers: some View {
        Text("近 14 天").font(.caption.weight(.semibold)).foregroundStyle(SpotterPalette.muted)
        if let engagement {
            if engagement.cheers.isEmpty {
                SecondaryNotice(message: "这段时间还没有收到加油。")
            }
            ForEach(engagement.cheers) { day in
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 8) {
                        SecondaryTile(icon: "heart.fill", color: accent.selection)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(day.date).font(.caption.monospacedDigit()).foregroundStyle(SpotterPalette.muted)
                            Text(day.names.joined(separator: "、") + " 给你加油了").font(.subheadline.weight(.semibold))
                        }
                    }
                    ForEach(day.workouts) { workout in
                        Button {
                            selectedCheerWorkout = (workout.id, day.date)
                            closeDialog()
                        } label: {
                            SecondaryRow(title: workout.title, icon: "dumbbell", color: SpotterPalette.wash)
                        }
                        .buttonStyle(.spotterPress)
                        .disabled(openOwnLogDay == nil && openOwnLog == nil)
                    }
                }.padding(11).secondaryCard()
            }
        } else {
            engagementLoadState
        }
    }

    @ViewBuilder private var engagementLoadState: some View {
        if let engagementError {
            SecondaryNotice(message: engagementError, warning: true)
            Button("重新读取") { Task { await loadEngagement() } }.buttonStyle(.spotterControl)
        } else {
            ProgressView("正在读取…").font(.footnote)
        }
    }

    private func openSelectedCheerWorkout() {
        guard let workout = selectedCheerWorkout else { return }
        selectedCheerWorkout = nil
        if let openOwnLogDay { openOwnLogDay(workout.id, workout.date) }
        else { openOwnLog?(workout.id) }
    }

    private func loadEngagement() async {
        guard !engagementLoading else { return }
        engagementLoading = true
        defer { engagementLoading = false }
        engagementError = nil
        do {
            let response = try await api.request(secondaryFriendEngagementPath, method: "GET", json: nil, for: owner)
            let current = try JSONDecoder().decode(SecondaryFriendEngagement.self, from: response)
            withAnimation(motion) { engagement = current }
        } catch is CancellationError {
        } catch { engagementError = error.localizedDescription }
    }

    private var emptyFeed: some View {
        let hasNoFriends = data?.friends.isEmpty == true
        return VStack(alignment: .center, spacing: 11) {
            Image(systemName: "person.2.wave.2").font(.title2.weight(.semibold))
                .foregroundStyle(accent.tint).frame(width: 58, height: 58)
                .background(accent.selection, in: Circle()).accessibilityHidden(true)
            Text("还没有新打卡").font(.headline).accessibilityAddTraits(.isHeader)
            Text(hasNoFriends ? "在这里查看自己的训练打卡，添加好友后也能看到对方分享的动态。" : "这里会显示你和好友近 3 天的训练打卡。")
                .font(.subheadline).foregroundStyle(SpotterPalette.muted).multilineTextAlignment(.center)
            if hasNoFriends {
                Button { open(.invite) } label: { Label("添加好友", systemImage: "person.badge.plus") }
                    .buttonStyle(SecondaryButtonStyle(primary: true))
            }
        }
        .padding(24).frame(maxWidth: .infinity).secondaryCard(radius: 20)
    }

    private func feedDayHeading(_ day: String) -> some View {
        let date = SecondaryDate.parse(day)
        let shortDate = date.map {
            let parts = SecondaryDate.calendar.dateComponents([.month, .day], from: $0)
            return "\(parts.month ?? 0)月\(parts.day ?? 0)日"
        } ?? day
        let relative: String?
        switch day {
        case spotterDay(): relative = "今天"
        case spotterDay(SecondaryDate.shift(SecondaryDate.today, -1)): relative = "昨天"
        default: relative = nil
        }
        return HStack(spacing: 8) {
            Circle().fill(accent.tint).frame(width: 7, height: 7).accessibilityHidden(true)
            if let relative {
                Text(relative).font(.headline)
                Text(shortDate).font(.caption.weight(.semibold)).foregroundStyle(SpotterPalette.muted)
            } else {
                Text(shortDate).font(.headline)
            }
            Rectangle().fill(SpotterPalette.line).frame(height: 1).accessibilityHidden(true)
        }.padding(.horizontal, 3).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }

    private func isOwn(_ item: SecondaryFriendFeed.Day.Item) -> Bool { item.id == owner }

    private func feedCard(_ item: SecondaryFriendFeed.Day.Item, day: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if isOwn(item) {
                feedHeader(item)
                ForEach(item.workouts ?? []) { workout in
                    if let openOwnLog {
                        Button { openOwnLog(workout.id) } label: {
                            feedWorkout(workout, opensRecord: true)
                        }.buttonStyle(.spotterPress).accessibilityHint("查看这条训练记录")
                    } else {
                        feedWorkout(workout)
                    }
                }
                if let cheer = item.cheer {
                    HStack {
                        Spacer(minLength: 0)
                        Label("收到 \(cheer.count) 次加油", systemImage: "heart")
                            .font(.caption.weight(.semibold)).foregroundStyle(SpotterPalette.muted)
                            .padding(.horizontal, 8).padding(.vertical, 5)
                    }
                }
            } else {
                NavigationLink { friendDetail(item.friend, day: day) } label: {
                    VStack(alignment: .leading, spacing: 12) {
                        feedHeader(item)
                        if let workouts = item.workouts {
                            ForEach(workouts) { workout in feedWorkout(workout) }
                        } else {
                            Label("训练详情未共享", systemImage: "lock").font(.caption)
                                .foregroundStyle(SpotterPalette.muted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(11).background(SpotterPalette.background.opacity(0.64), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }.contentShape(Rectangle())
                }.buttonStyle(.spotterPress).accessibilityHint("查看这一天的好友记录")
                if let cheer = item.cheer, cheer.available { feedCheerButton(item, cheer: cheer, day: day) }
            }
        }
        .padding(13)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(LinearGradient(colors: [accent.selection.opacity(isOwn(item) || item.friend.buddy ? 0.76 : 0.31), SpotterPalette.card],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(SpotterPalette.line).allowsHitTesting(false) }
    }

    private func feedHeader(_ item: SecondaryFriendFeed.Day.Item) -> some View {
        HStack(spacing: 11) {
            avatar(displayName(item.friend), id: item.friend.id, buddy: isOwn(item) || item.friend.buddy, size: 44, circular: true)
            VStack(alignment: .leading, spacing: 3) {
                Text(displayName(item.friend)).font(.headline)
                if isOwn(item) || item.friend.buddy {
                    Text(isOwn(item) ? "我的打卡" : "训练搭子").font(.caption.weight(.semibold)).foregroundStyle(accent.tint)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Label("已打卡", systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.semibold)).foregroundStyle(SpotterPalette.accent)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(SpotterPalette.wash, in: Capsule())
            if !isOwn(item) {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    .foregroundStyle(SpotterPalette.muted).accessibilityHidden(true)
            }
        }
    }

    private func feedCheerButton(_ item: SecondaryFriendFeed.Day.Item, cheer: SecondaryFriendFeed.Day.Item.Cheer, day: String) -> some View {
        let shown = pendingCheer.flatMap { $0.friend == item.id && $0.date == day ? $0.value : nil } ?? cheer
        return HStack {
            Spacer(minLength: 0)
            Button {
                Task { await updateCheer(item, cheer: cheer, day: day) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: shown.given ? "heart.fill" : "heart").accessibilityHidden(true)
                    Text(shown.given ? "已加油" : "加油")
                    Text(shown.count.formatted()).monospacedDigit()
                }
                .font(.caption.weight(.semibold)).foregroundStyle(shown.given ? accent.tint : SpotterPalette.muted)
                .padding(.horizontal, 13).frame(minHeight: 44)
                .background(shown.given ? accent.selection : SpotterPalette.background, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.spotterPress).disabled(pendingCheer != nil)
            .accessibilityLabel(shown.given ? "取消给\(displayName(item.friend))加油" : "给\(displayName(item.friend))加油")
            .accessibilityValue("\(shown.count) 次加油")
            .accessibilityIdentifier("feed-cheer-\(item.id)-\(day)")
        }
    }

    private func feedWorkout(_ workout: SecondaryFriendFeed.Day.Item.Workout, opensRecord: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 10) {
            SecondaryTile(icon: workout.icon, color: accent.selection, size: 36)
            VStack(alignment: .leading, spacing: 6) {
                Text(workout.title).font(.subheadline.weight(.semibold))
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 9) { feedWorkoutMetrics(workout) }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 5) { feedWorkoutMetrics(workout) }
                }.font(.caption).foregroundStyle(SpotterPalette.muted)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if opensRecord {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    .foregroundStyle(SpotterPalette.muted).accessibilityHidden(true)
                    .frame(minHeight: 36)
            }
        }.padding(10)
            .background(SpotterPalette.background.opacity(0.72), in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder private func feedWorkoutMetrics(_ workout: SecondaryFriendFeed.Day.Item.Workout) -> some View {
        Label("\(workout.minutes) 分钟", systemImage: "clock")
        if workout.sets > 0 { Label("\(workout.sets) 组", systemImage: "checklist") }
    }

    /// Only the account-wide 朋友圈 switches live here. What each friend or buddy can see is set from
    /// that person's profile under 联系人, so this page no longer repeats the contact list.
    private var privacy: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { SecondaryTile(icon: "lock", color: secondaryLilac); Text("朋友圈权限").font(.headline) }
            if let social {
                privacySwitch("关闭朋友圈", detail: "向普通好友隐藏训练和饮食记录。搭子的共享设置照常生效。", value: social.preferences.closed, key: \.closed)
                privacySwitch("允许通过用户名找到我", detail: "其他用户可输入你的用户名或完整的用户名#编号。", value: social.preferences.discoverable, key: \.discoverable)
                privacySwitch("仅显示最近 3 天", detail: "你与搭子、好友互相查看最近 3 天的活动。", value: social.preferences.recentOnly, key: \.recentOnly)
                Text("要单独调整对某个人的分享，在「联系人」打开对方资料。")
                    .font(.footnote).foregroundStyle(SpotterPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !loadFailed { ProgressView("正在读取朋友圈权限…") }
            else { Button("重新读取") { Task { await load() } }.buttonStyle(SecondaryButtonStyle()) }
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).secondaryCard()
    }

    private var blockListLink: some View {
        NavigationLink {
            NativeSocialBlockList(api: api, owner: owner) { await load() }
        } label: {
            SecondaryRow(title: "黑名单", detail: "查看和解除已拉黑的人", icon: "hand.raised", color: secondaryLilac)
                .secondaryCard()
        }
        .buttonStyle(.spotterPress)
        .accessibilityIdentifier("friends-block-list")
    }

    private func privacySwitch(_ title: String, detail: String, value: Bool, key: WritableKeyPath<SecondarySocial.Preferences, Bool>) -> some View {
        SecondaryToggle(title: title, detail: detail, value: Binding(get: { value }, set: { next in
            guard var preferences = social?.preferences else { return }
            preferences[keyPath: key] = next
            Task { await mutateSocial(["action": "social-preferences", "preferences": preferences.body], confirmation: "朋友圈权限已保存。") }
        })).disabled(busy)
    }

    private var invitation: some View {
        VStack(alignment: .leading, spacing: 11) {
            if inviteKind == .buddy {
                if guide?.step == .buddySearch { searchPanel }
                relationshipComparison
                if betaSocialDefaults {
                    buddyNutritionChoice($sharesBuddyNutrition)
                }
                if guide?.step != .buddySearch { searchPanel }
                Divider()
                VStack(alignment: .leading, spacing: 7) {
                    Text("想加普通好友？").font(.subheadline).foregroundStyle(SpotterPalette.muted)
                    Button { open(.invite, kind: .friend) } label: { Label("添加好友", systemImage: "person.badge.plus") }
                        .buttonStyle(SecondaryButtonStyle()).disabled(busy || guide?.step == .buddySearch)
                }
            } else {
                SecondaryNotice(message: betaSocialDefaults ? "在这里完成添加后，默认可见训练打卡与详情。可在好友资料里开启饮食分享。" :
                                    "添加后默认互相分享训练打卡、详情和饮食记录状态，具体范围遵循双方的分享设置。")
                SpotterSegments("邀请方式", options: InviteTab.allCases, value: $inviteTab, title: \.rawValue)
                if inviteTab == .search { searchPanel } else { codePanel }
            }
        }
    }

    private var relationshipComparison: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("搭子和好友的区别").font(.headline).accessibilityAddTraits(.isHeader)
            SecondaryGroup {
                SecondaryRow(title: "训练搭子", detail: "对方接受后即绑定，每人同时只能有 1 位。搭子可看训练记录，以及你选择共享的饮食等私人数据。",
                             icon: "person.2.fill", color: accent.selection, accessory: nil)
                Divider().padding(.horizontal, 12)
                SecondaryRow(title: "普通好友", detail: betaSocialDefaults
                             ? "默认只看你共享的健身打卡和训练详情。饮食需你手动开启共享。"
                             : "可看你共享的健身打卡和训练详情，饮食可见范围由分享设置决定。",
                             icon: "person.crop.circle", color: secondaryLilac, accessory: nil)
            }
            Text("后续计划为搭子加入训练、睡眠和恢复分析，届时按你授权的范围共享。")
                .font(.footnote).foregroundStyle(SpotterPalette.muted)
        }
    }

    private var searchPanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("对方的用户名").font(.subheadline.weight(.semibold))
            HStack {
                TextField("例如 spotter#1234", text: $search).textFieldStyle(.roundedBorder).submitLabel(.search)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityLabel("对方的用户名")
                    .onSubmit { Task { await findFriends() } }
                    .nativeGuideTarget(.buddySearch)
                Button { Task { await findFriends() } } label: { Label("搜索", systemImage: "magnifyingglass") }
                    .buttonStyle(SecondaryButtonStyle(primary: true)).disabled(busy || search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let results {
                if results.isEmpty {
                    let hasBuddy = data?.friends.contains(where: \.buddy) == true
                    SecondaryNotice(message: inviteKind == .buddy
                        ? (hasBuddy ? "你已有训练搭子，每人同时只能有 1 位，所以搜不到其他人。要换搭子，先在搭子资料右上角「⋯」里解除。"
                                    : "暂无匹配用户。请核对用户名，或请对方开启用户名搜索。对方已有搭子时也搜不到。")
                        : "暂无匹配用户。请核对用户名、请对方开启用户名搜索，或使用邀请码。")
                }
                ForEach(results) { result in
                    let waiting = social?.outgoing.contains { $0.personId == result.id && $0.connectionKind == inviteKind } == true
                    let received = social?.incoming.contains { $0.personId == result.id && $0.connectionKind == inviteKind } == true
                    personRow {
                        HStack {
                            avatar(result.name, id: data?.friends.contains(where: { $0.id == result.id }) == true ? result.id : nil)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(result.name).font(.subheadline.weight(.semibold))
                                if let handle = result.handle { Text(handle).font(.caption.monospaced()).foregroundStyle(SpotterPalette.muted) }
                            }
                            Spacer(minLength: 3)
                        }
                        HStack(spacing: 5) {
                            Button(received ? "处理申请" : waiting ? "已申请" : "发送申请") {
                                if received { open(.requests) }
                                else { sendConnectionRequest(to: result) }
                            }.buttonStyle(SecondaryButtonStyle()).disabled(busy || waiting || guide?.step == .buddySearch)
                            if guide?.step != .buddySearch { safetyMenu(NativeSocialSafetyTarget(id: result.id, name: result.name)) }
                        }.fixedSize(horizontal: !stacksPeople, vertical: false)
                    }.padding(.vertical, 5)
                }
            }
        }
    }

    private func sendConnectionRequest(to person: SearchPerson) {
        let kind = inviteKind
        var body: [String: Any] = ["action": "request", "id": person.id, "kind": kind.rawValue]
        if betaSocialDefaults && kind == .buddy { body["shareNutrition"] = sharesBuddyNutrition }
        Task { await mutateSocial(body, confirmation: kind.requestTitle + "已发送。") }
    }

    private var codePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("我的邀请码").font(.headline)
            if let invite = data?.invite {
                Text(invite.code).font(.footnote.monospaced()).textSelection(.enabled)
                if let date = inviteDate(invite.expiresAt) {
                    Text("有效至 \(date.formatted(date: .abbreviated, time: .shortened))，使用一次后失效。")
                        .font(.caption).foregroundStyle(SpotterPalette.muted)
                }
                HStack {
                    ShareLink(item: api.origin + "/invite/" + invite.code) { Label("分享链接", systemImage: "square.and.arrow.up") }
                        .buttonStyle(SecondaryButtonStyle(primary: true))
                    Button("复制邀请码") { UIPasteboard.general.string = invite.code; report("已复制邀请码。") }
                        .buttonStyle(SecondaryButtonStyle())
                }

                Button("停用邀请码") { Task { await mutateList(["action": "revoke"], confirmation: "邀请码已停用。") } }
                    .buttonStyle(.spotterTextPress).foregroundStyle(SpotterPalette.accent).disabled(busy)
            } else {
                Button("生成邀请码") { Task { await mutateList(["action": "invite"], confirmation: "邀请码已生成。") } }
                    .buttonStyle(SecondaryButtonStyle(primary: true)).disabled(busy)
            }
            Divider()
            Text("对方的邀请码").font(.subheadline.weight(.semibold))
            TextField("输入或粘贴好友邀请码、链接", text: $code).textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("添加为好友") { Task { await mutateList(["action": "join", "code": cleanedCode], confirmation: "好友已添加。") } }
                .buttonStyle(SecondaryButtonStyle()).disabled(busy || cleanedCode.range(of: "^[a-f0-9]{32}$", options: .regularExpression) == nil)
        }
    }

    private var requests: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let social {
                if social.incoming.isEmpty && social.outgoing.isEmpty { SecondaryNotice(message: "还没有好友或搭子申请。") }
                if !social.incoming.isEmpty { requestGroup("收到的申请", values: social.incoming, incoming: true) }
                if !social.outgoing.isEmpty { requestGroup("发出的申请", values: social.outgoing, incoming: false) }
            } else if !loadFailed { ProgressView("正在读取好友申请…") }
            else { Button("重新读取") { Task { await load() } }.buttonStyle(SecondaryButtonStyle()) }
        }
    }

    /// 文字放大后，名字和按钮分成两行，免得名字被挤成一字一行。
    private var stacksPeople: Bool { textSize >= .xxxLarge }
    private var personRow: AnyLayout {
        stacksPeople ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 7))
    }

    private func requestGroup(_ title: String, values: [SecondarySocial.Request], incoming: Bool) -> some View {
        SecondaryGroup(title: title) {
            ForEach(values) { request in
                let confirmsBuddy = incoming && pendingBuddyAcceptance == request.id
                VStack(alignment: .leading, spacing: 8) {
                    personRow {
                        HStack(spacing: 7) {
                            avatar(request.name, id: data?.friends.contains(where: { $0.id == request.personId }) == true ? request.personId : nil)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(request.name).font(.subheadline.weight(.semibold))
                                Text(request.connectionKind.requestTitle).font(.caption).foregroundStyle(SpotterPalette.muted)
                            }
                            Spacer(minLength: 3)
                        }
                        if !confirmsBuddy {
                            HStack(spacing: 5) {
                                if incoming { acceptRequestButton(request) }
                                requestButton(incoming ? "拒绝" : "撤回", request: request, decision: incoming ? "decline" : "cancel",
                                              confirmation: incoming ? "已拒绝申请。" : "申请已撤回。")
                                if incoming { safetyMenu(NativeSocialSafetyTarget(id: request.personId, name: request.name)) }
                            }.fixedSize(horizontal: !stacksPeople, vertical: false)
                        }
                    }
                    if confirmsBuddy {
                        buddyNutritionChoice($sharesAcceptedBuddyNutrition)
                        HStack {
                            Button("返回") { withAnimation(motion) { pendingBuddyAcceptance = nil } }
                                .buttonStyle(SecondaryButtonStyle()).disabled(busy)
                            Button("确认成为搭子") {
                                let requestBody: [String: Any] = ["action": "respond", "id": request.id, "decision": "accept",
                                                                  "shareNutrition": sharesAcceptedBuddyNutrition]
                                Task { await mutateSocial(requestBody, confirmation: "已连接训练搭子。") }
                            }
                            .buttonStyle(SecondaryButtonStyle(primary: true)).disabled(busy)
                        }
                    }
                }.padding(11)
            }
        }
    }

    @ViewBuilder private func acceptRequestButton(_ request: SecondarySocial.Request) -> some View {
        if betaSocialDefaults && request.connectionKind == .buddy {
            Button("接受") {
                sharesAcceptedBuddyNutrition = true
                withAnimation(motion) { pendingBuddyAcceptance = request.id }
            }.buttonStyle(SecondaryButtonStyle(primary: true)).disabled(busy)
        } else {
            requestButton("接受", request: request, decision: "accept",
                          confirmation: request.connectionKind == .buddy ? "已连接训练搭子。" : "好友已添加。")
        }
    }

    private func buddyNutritionChoice(_ value: Binding<Bool>) -> some View {
        SecondaryToggle(title: "共享我的饮食记录和详情", detail: "搭子可以看见餐次、食物、克数和营养。日后可在搭子资料里关闭。", value: value)
            .disabled(busy)
    }

    /// 举报 and 拉黑 for someone who is not a contact yet: a search result or the sender of a request.
    private func safetyMenu(_ person: NativeSocialSafetyTarget) -> some View {
        Menu {
            NativeSocialSafetyMenuItems(report: { reportTarget = person }, block: { blockTarget = person })
        } label: {
            Image(systemName: "ellipsis").font(.subheadline.weight(.semibold)).foregroundStyle(SpotterPalette.muted)
                .frame(width: 32, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("举报或拉黑\(person.name)")
        .accessibilityIdentifier("person-safety-\(person.id)")
        .disabled(busy)
    }

    private func requestButton(_ title: String, request: SecondarySocial.Request, decision: String, confirmation: String) -> some View {
        Button(title) { Task { await mutateSocial(["action": "respond", "id": request.id, "decision": decision], confirmation: confirmation) } }
            .buttonStyle(SecondaryButtonStyle(primary: decision == "accept")).disabled(busy)
    }

    private func open(_ item: Dialog, kind: NativeConnectionKind = .friend) {
        notice = nil
        error = false
        pendingBuddyAcceptance = nil
        if item == .invite {
            inviteTab = .search
            inviteKind = kind
            sharesBuddyNutrition = true
            search = ""
            results = nil
        }
        dialog = item
    }

    private func presentRequestedBuddySearch() {
        guard buddySearchRequest > 0 else { return }
        // 用过就清掉。这一页重新建立时不能再自己打开一次。
        buddySearchRequest = 0
        page = .contacts
        open(.invite, kind: .buddy)
    }

    private func closeDialog() { dialog = nil; notice = nil; error = false }
    private func report(_ text: String, failure: Bool = false) {
        spotterAnnounce(text)
        withAnimation(motion) {
            notice = text
            error = failure
        }
    }

    /// 最新一条好友打卡通知。它变了，说明朋友圈有新内容。
    private var latestFriendWorkout: String? {
        guard notifications.belongs(to: owner) else { return nil }
        return notifications.items.first { $0.kind == .friendWorkout }?.id
    }

    /// App 回到前台后的自动刷新。名单 30 秒内读过就不重读，朋友圈沿用自己的 30 秒复用。
    /// 已有内容时失败不弹红色提示，保留原来的内容。
    private func refreshAfterReturn() async {
        if listLoadedAt.map({ Date.now.timeIntervalSince($0) >= 30 }) ?? true {
            await load(quiet: data != nil)
        }
        if page == .feed, isOnScreen { await loadFeed() }
    }

    private func load(quiet: Bool = false) async {
        if loadFailed, !quiet { loadFailed = false; notice = nil; error = false }
        async let contacts = api.spotterRead(listPath, as: SecondaryFriendList.self)
        async let preferences = api.spotterRead(socialPath, as: SecondarySocial.self)
        do {
            data = try await contacts
            social = try await preferences
            listLoadedAt = .now
            if loadFailed { loadFailed = false; notice = nil; error = false }
            if data?.friends.contains(where: \.buddy) == true { await loadEngagement() }
        }
        catch is CancellationError { if data == nil || social == nil { loadFailed = true } }
        catch let reason as URLError where reason.code == .cancelled { if data == nil || social == nil { loadFailed = true } }
        catch {
            guard !quiet else { return }
            loadFailed = true
            report(error.localizedDescription, failure: true)
        }
    }

    private func cancelFeedLoad() {
        feedRevision &+= 1
        feedLoad?.cancel()
        feedLoad = nil
    }

    private func invalidateFeed() {
        cancelFeedLoad()
        feed = nil
        feedError = nil
        feedExpires = nil
    }

    private func loadFeed(force: Bool = false) async {
        guard pendingCheer == nil else { return }
        if let feedLoad {
            await feedLoad.value
            return
        }
        if !force, let feedExpires, feedExpires > .now { return }
        feedError = nil
        let revision = feedRevision
        let task = Task {
            defer { if revision == feedRevision { feedLoad = nil } }
            do {
                let value = try await api.spotterRead(feedPath, as: SecondaryFriendFeed.self)
                guard !Task.isCancelled, revision == feedRevision else { return }
                acceptFeed(value)
            } catch is CancellationError { }
            catch let error as URLError where error.code == .cancelled { }
            catch {
                if !Task.isCancelled, revision == feedRevision { feedError = error.localizedDescription }
            }
        }
        feedLoad = task
        await task.value
    }

    private func acceptFeed(_ value: SecondaryFriendFeed) {
        feed = value
        feedExpires = .now.addingTimeInterval(30)
    }

    private func updateCheer(_ item: SecondaryFriendFeed.Day.Item, cheer: SecondaryFriendFeed.Day.Item.Cheer, day: String) async {
        guard !isOwn(item), cheer.available, pendingCheer == nil else { return }
        let active = !cheer.given
        let value = SecondaryFriendFeed.Day.Item.Cheer(count: max(0, cheer.count + (active ? 1 : -1)), given: active, available: true)
        cancelFeedLoad()
        let revision = feedRevision
        withAnimation(motion) {
            pendingCheer = PendingCheer(friend: item.id, date: day, value: value)
            feedError = nil
        }
        var needsRefresh = false
        do {
            let body: [String: Any] = ["action": "feed-cheer", "friend": item.id, "date": day, "active": active, "expectedOwner": owner]
            let result = try await api.request(feedPath, method: "POST", json: JSONSerialization.data(withJSONObject: body), for: owner)
            let updated = try JSONDecoder().decode(SecondaryFriendFeed.self, from: result)
            if revision == feedRevision {
                acceptFeed(updated)
            } else {
                needsRefresh = true
            }
        } catch is CancellationError { }
        catch let reason as URLError where reason.code == .cancelled { }
        catch { if revision == feedRevision { feedError = error.localizedDescription } }
        withAnimation(motion) { pendingCheer = nil }
        if (needsRefresh || feed == nil), page == .feed { await loadFeed(force: true) }
    }

    private func findFriends() async {
        let value = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let kind = inviteKind
        guard !busy, !value.isEmpty else { return }
        guard value.count <= 29 else { report("请输入用户名或完整的用户名#编号。", failure: true); return }
        notice = nil
        busy = true
        defer { busy = false }
        do {
            let result = try await api.spotterRead(friendPath([URLQueryItem(name: "search", value: value), URLQueryItem(name: "mode", value: kind.rawValue)]), as: SearchResponse.self)
            guard dialog == .invite, inviteKind == kind, search.trimmingCharacters(in: .whitespacesAndNewlines) == value else { return }
            withAnimation(motion) { results = result.results }
        } catch { report(error.localizedDescription, failure: true) }
    }

    private func mutateList(_ body: [String: Any], confirmation: String) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let response = try await api.spotterSend(listPath, body: body)
            let updated = try JSONDecoder().decode(SecondaryFriendList.self, from: response)
            withAnimation(motion) { data = updated }
            if body["action"] as? String == "join" { invalidateFeed(); code = ""; closeDialog(); await refreshPlans() }
            report(confirmation)
        } catch { report(error.localizedDescription, failure: true) }
    }

    private func mutateSocial(_ body: [String: Any], confirmation: String) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            var request = body
            request["expectedOwner"] = owner
            let response = try await api.spotterSend("/api/friends?includeBuddy=1", body: request)
            let updated = try JSONDecoder().decode(SecondarySocial.self, from: response)
            withAnimation(motion) { social = updated }
            if body["decision"] as? String == "accept" {
                pendingBuddyAcceptance = nil
                invalidateFeed()
                await load()
                await refreshPlans()
            }
            if body["action"] as? String == "social-preferences" { invalidateFeed() }
            if body["action"] as? String == "request", let id = body["id"] as? String, let kind = body["kind"] as? String,
               updated.incoming.contains(where: { $0.personId == id && $0.connectionKind.rawValue == kind }) {
                report("对方已先向你发了申请，点「处理申请」接受。")
            } else {
                report(confirmation)
            }
        } catch {
            report(error.localizedDescription, failure: true)
            // 申请可能已在别处处理或撤回，换成最新的列表，提示保留。
            if body["decision"] != nil { await load(quiet: true) }
        }
    }

    private func inviteDate(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}

@MainActor
private func avatar(_ name: String, id: String?, buddy: Bool = false, size: CGFloat = 35, circular: Bool = false) -> some View {
    NativePersonAvatar(id: id, name: name.isEmpty ? "友" : name, size: size, appearance: .init(
        foreground: SpotterPalette.ink, background: buddy ? SpotterPalette.wash : secondaryLilac,
        cornerRadius: circular ? nil : 9, outlined: false
    ))
}

private struct SecondaryToggle: View {
    let title: String
    let detail: String
    @Binding var value: Bool

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            Toggle(isOn: $value) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(detail).font(.caption).foregroundStyle(SpotterPalette.muted)
                }
            }.tint(SpotterPalette.accent).padding(.vertical, 8)
        }
    }
}

/// 好友详情和首页「搭子约你训练」共用。
@MainActor
struct SecondaryBuddyAppointments: View {
    let api: NativeAPI
    let owner: String
    let buddyID: String
    let buddyName: String

    @Environment(\.dismiss) private var dismiss
    @Environment(\.spotterAccent) private var accent
    @Environment(\.spotterInteractionMotion) private var motion
    @State private var appointments: [SecondaryFriendEngagement.Appointment]?
    @State private var time = Date.now.addingTimeInterval(3_600)
    @State private var note = ""
    @State private var requestID = UUID().uuidString.lowercased()
    @State private var notice: String?
    @State private var failed = false
    @State private var busy = false
    @State private var loadRevision = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    invitation
                    if let notice { SecondaryNotice(message: notice, warning: failed).transition(.opacity) }
                    if let appointments {
                        if appointments.isEmpty { SecondaryNotice(message: "还没有近期训练邀约。") }
                        ForEach(appointments) { appointmentCard($0) }
                    } else if failed {
                        Button("重新读取") { loadRevision &+= 1 }.buttonStyle(.spotterControl)
                    } else {
                        ProgressView("正在读取训练邀约…").font(.footnote)
                    }
                }.secondaryPage()
            }
            .background(SpotterPalette.background)
            .navigationTitle("约下次训练").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.buttonStyle(.spotterPress).disabled(busy)
                }
            }
        }
        .task(id: loadRevision) { await load() }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(busy)
    }

    private var invitation: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("邀请 \(buddyName) 一起训练", systemImage: "person.2.fill").font(.headline)
            DatePicker("训练时间", selection: $time, in: Date.now..., displayedComponents: [.date, .hourAndMinute])
                .tint(accent.tint).font(.subheadline)
                .onChange(of: time) { _ in requestID = UUID().uuidString.lowercased() }
                .disabled(busy)
            TextField("地点或备注（选填）", text: $note)
                .textFieldStyle(.roundedBorder)
                .onChange(of: note) { value in
                    let next = value.limited(toUTF16: 180)
                    if next != value { note = next }
                    requestID = UUID().uuidString.lowercased()
                }
                .disabled(busy)
            Button {
                let body: [String: Any] = ["action": "propose", "expectedOwner": owner, "id": requestID,
                    "partner": buddyID, "startsAt": Int(time.timeIntervalSince1970 * 1000), "note": note]
                Task { await mutate(body, proposed: true) }
            } label: {
                Label("发出训练邀约", systemImage: "paperplane.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(SpotterNativeButtonStyle(primary: true))
            .disabled(busy || appointments == nil || time <= .now)
        }
        .padding(13).secondaryCard()
    }

    private func appointmentCard(_ appointment: SecondaryFriendEngagement.Appointment) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(appointment.sender == owner ? "我发起的邀约" : "搭子的邀约", systemImage: "calendar")
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 3)
                SecondaryBadge(text: appointment.statusLabel, green: appointment.status == "accepted")
            }
            Text(appointment.date, format: .dateTime.month().day().hour().minute()).font(.headline)
            if !appointment.note.isEmpty { Text(appointment.note).font(.footnote).foregroundStyle(SpotterPalette.muted) }
            if appointment.date > .now {
                if appointment.recipient == owner && appointment.status == "pending" {
                    HStack {
                        appointmentButton("接受", action: "accept", item: appointment, primary: true)
                        appointmentButton("婉拒", action: "decline", item: appointment)
                    }
                } else if (appointment.sender == owner && appointment.status == "pending") || appointment.status == "accepted" {
                    appointmentButton("取消邀约", action: "cancel", item: appointment)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(13).secondaryCard()
    }

    private func appointmentButton(_ title: String, action: String, item: SecondaryFriendEngagement.Appointment, primary: Bool = false) -> some View {
        Button(title) {
            Task { await mutate(["action": action, "expectedOwner": owner, "id": item.id]) }
        }.buttonStyle(SecondaryButtonStyle(primary: primary)).disabled(busy)
    }

    private struct Response: Decodable { let appointments: [SecondaryFriendEngagement.Appointment] }

    private func load() async {
        notice = nil
        failed = false
        do {
            let data = try await api.request(secondaryFriendEngagementPath, method: "GET", json: nil, for: owner)
            try Task.checkCancellation()
            try apply(data)
        } catch is CancellationError {
        } catch { report(error.localizedDescription, failure: true) }
    }

    private func mutate(_ body: [String: Any], proposed: Bool = false) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let json = try JSONSerialization.data(withJSONObject: body)
            let data = try await api.request(secondaryFriendEngagementPath, method: "POST", json: json, for: owner)
            try apply(data)
            if proposed {
                note = ""
                requestID = UUID().uuidString.lowercased()
            }
            report(proposed ? "训练邀约已发出。" : "训练邀约已更新。")
        } catch {
            // 对方刚取消或已在别处处理：换成最新的列表，否则卡片一直停在「待确认」。
            if !proposed, (error as? NativeAPIError)?.statusCode == 409,
               let latest = try? await api.request(secondaryFriendEngagementPath, method: "GET", json: nil, for: owner),
               (try? apply(latest)) != nil {
                report("这条邀约刚在别处更新过，下面已换成最新状态。", failure: true)
            } else {
                report(error.localizedDescription, failure: true)
            }
        }
    }

    private func apply(_ data: Data) throws {
        let response = try JSONDecoder().decode(Response.self, from: data)
        let related = response.appointments.filter { item in
            (item.sender == owner && item.recipient == buddyID) || (item.sender == buddyID && item.recipient == owner)
        }
        withAnimation(motion) { appointments = related }
    }

    private func report(_ message: String, failure: Bool = false) {
        spotterAnnounce(message)
        withAnimation(motion) {
            notice = message
            failed = failure
        }
    }
}

@MainActor
private struct SecondaryFriendDetail: View {
    let api: NativeAPI
    let owner: String
    let friend: SecondaryFriend
    let listPath: String
    let changed: @MainActor () async -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var avatars: NativeAvatarStore
    @EnvironmentObject private var remarks: NativeSocialRemarks
    @Environment(\.spotterInteractionMotion) private var motion
    @Environment(\.spotterAccent) private var accent
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var notifications: NativeSocialNotifications
    @State private var date: Date
    @State private var record: Record?
    @State private var sharing: SecondaryFriend.Sharing?
    @State private var saved: SecondaryFriend.Sharing?
    @State private var busy = false
    @State private var showRemove = false
    @State private var showUnpair = false
    @State private var blockTarget: NativeSocialSafetyTarget?
    @State private var reportTarget: NativeSocialSafetyTarget?
    @State private var showDatePicker = false
    @State private var showRemarkEditor = false
    @State private var showAppointments = false
    @State private var loadError: String?
    @State private var actionError: String?
    /// 从右上角菜单解除或删除失败的原因，固定在页面顶部。
    @State private var removalError: String?
    @State private var loadRevision = 0
    @State private var reminderSending = false
    @State private var reminderError: String?
    @State private var reminderSent = false

    private static let firstDay = SecondaryDate.parse("1900-01-01") ?? .distantPast
    private let ahead: Date
    private var lastDay: Date { max(SecondaryDate.today, ahead) }
    private var remark: String? { remarks.remark(for: friend.id) }
    private var displayName: String { remark ?? friend.name }
    private var safetyTarget: NativeSocialSafetyTarget { NativeSocialSafetyTarget(id: friend.id, name: displayName) }

    private struct Record: Decodable {
        let restricted: Bool?
        let workoutCheckin: Bool
        let dietCheckin: Bool?
        let training: [NativeJSON]?
        let plannedTraining: [NativeJSON]?
        let nutrition: [NativeJSON]?
    }

    init(api: NativeAPI, owner: String, friend: SecondaryFriend, initialDay: String?, listPath: String,
         changed: @escaping @MainActor () async -> Void) {
        self.api = api
        self.owner = owner
        self.friend = friend
        self.listPath = listPath
        self.changed = changed
        let today = SecondaryDate.today
        let day = initialDay.flatMap(SecondaryDate.parse) ?? today
        // 好友在更早的时区时，通知里的训练日期可能比这里早一天到。
        let latest = max(today, min(SecondaryDate.shift(today, 1), day))
        ahead = latest
        _date = State(initialValue: min(latest, max(Self.firstDay, day)))
        _sharing = State(initialValue: friend.sharing)
        _saved = State(initialValue: friend.sharing)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                profileCard
                activityCard
                if friend.buddy {
                    Button { showAppointments = true } label: {
                        SecondaryRow(title: "约下次训练", detail: "发邀约、确认时间和查看近期安排",
                                     icon: "calendar.badge.plus", color: accent.selection)
                            .secondaryCard(radius: 16)
                    }.buttonStyle(.spotterPress)
                }
                if let sharing { sharingCard(sharing) }
                if let actionError { SecondaryNotice(message: actionError, warning: true) }
            }.secondaryPage()
        }.background(SpotterPalette.background)
            .safeAreaInset(edge: .top, spacing: 0) {
                if let removalError {
                    SecondaryNotice(message: removalError, warning: true)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(SpotterPalette.background)
                }
            }
            .navigationTitle(friend.buddy ? "训练搭子" : "好友").navigationBarTitleDisplayMode(.inline).toolbar(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    SpotterMenu {
                        if friend.buddy {
                            Button("解除搭子", systemImage: "person.2.slash", role: .destructive) { showUnpair = true }
                        } else {
                            Button("删除好友", systemImage: "person.crop.circle.badge.minus", role: .destructive) {
                                showRemove = true
                            }
                        }
                        NativeSocialSafetyMenuItems(report: { reportTarget = safetyTarget }, block: { blockTarget = safetyTarget })
                    } label: {
                        Image(systemName: "ellipsis").font(.subheadline.weight(.semibold))
                    }
                    .accessibilityLabel(friend.buddy ? "搭子选项" : "好友选项")
                    .accessibilityIdentifier("friend-options")
                    .disabled(busy)
                }
            }
            .nativeSocialSafety(api: api, owner: owner, block: $blockTarget, report: $reportTarget) { _ in
                avatars.forgetPeer(friend.id)
                remarks.forget(friend.id)
                await changed()
                dismiss()
            }
            .task(id: "\(spotterDay(date)):\(loadRevision)") { await load() }
            .sheet(isPresented: $showDatePicker) {
                SecondaryFriendDateSheet(day: date, firstDay: Self.firstDay, lastDay: lastDay, apply: selectDay)
            }
            .sheet(isPresented: $showRemarkEditor) {
                SecondaryFriendRemarkEditor(remarks: remarks, friendID: friend.id, nickname: friend.name)
            }
            .sheet(isPresented: $showAppointments) {
                SecondaryBuddyAppointments(api: api, owner: owner, buddyID: friend.id, buddyName: displayName)
            }
            .alert("删除好友？", isPresented: $showRemove) {
                Button("确认删除", role: .destructive) { Task { await mutate(["action": "remove", "id": friend.id], remove: true) } }
                Button("取消", role: .cancel) {}
            } message: { Text("删除后，你和\(displayName)的好友关系会解除，好友页的分享也会停止。") }
            .alert("解除搭子关系？", isPresented: $showUnpair) {
                Button("确认解除", role: .destructive) { Task { await unpair() } }
                Button("取消", role: .cancel) {}
            } message: {
                Text("解除后，你和\(displayName)不再是搭子，搭子身份带来的训练和饮食访问会结束。如果你们也互加了好友，原有的好友分享设置仍然适用。")
            }
    }

    private struct PairState: Decodable { let room: NativeJSON? }

    private func unpair() async {
        guard !busy else { return }
        busy = true
        removalError = nil
        defer { busy = false }
        do {
            let data = try await api.request("/api/workout?scope=overview", method: "GET", json: nil, for: owner)
            let room = try JSONDecoder().decode(PairState.self, from: data).room ?? .null
            // 已在别处解除或换了搭子时，只重读名单。
            if room["partner"]["id"].string == friend.id {
                let body = ["action": "disconnect", "partner": friend.id, "connection": room["connectionId"].string]
                _ = try await api.request("/api/workout", method: "POST", json: JSONEncoder().encode(body), for: owner)
            }
            await changed()
            dismiss()
        } catch { removalError = error.localizedDescription }
    }

    private var profileCard: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 10))
        return VStack(alignment: .leading, spacing: 10) {
            layout {
                HStack(spacing: 12) {
                    avatar(displayName, id: friend.id, buddy: friend.buddy, size: 47, circular: true)
                        .overlay { Circle().strokeBorder(accent.tint.opacity(0.18)).allowsHitTesting(false) }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(displayName).font(.title2.weight(.bold)).foregroundStyle(SpotterPalette.ink)
                            .accessibilityAddTraits(.isHeader)
                        if remark != nil {
                            Text("昵称 · \(friend.name)").font(.footnote).foregroundStyle(SpotterPalette.muted)
                        }
                        Text(friend.buddy ? "训练搭子" : "好友").font(.footnote.weight(.medium))
                            .foregroundStyle(accent.tint)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if friend.buddy { reminderButton }
            }
            Button { showRemarkEditor = true } label: {
                HStack(spacing: 8) {
                    Label(remark == nil ? "添加备注" : "编辑备注", systemImage: "pencil.line")
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        .foregroundStyle(SpotterPalette.muted).accessibilityHidden(true)
                }
                .padding(.horizontal, 11).frame(minHeight: 44)
                .background(SpotterPalette.card.opacity(0.65), in: RoundedRectangle(cornerRadius: 11))
                .contentShape(Rectangle())
            }
            .buttonStyle(.spotterPress)
            .accessibilityIdentifier("friend-remark-edit")
            if let reminderError { SecondaryNotice(message: reminderError, warning: true) }
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 19).fill(
                LinearGradient(colors: [accent.selection, SpotterPalette.card], startPoint: .topLeading, endPoint: .bottomTrailing)
            )
        }
        .overlay { RoundedRectangle(cornerRadius: 19).strokeBorder(SpotterPalette.line).allowsHitTesting(false) }
    }

    private var reminderButton: some View {
        Button { Task { await remindBuddy() } } label: {
            HStack(spacing: 6) {
                if reminderSending { ProgressView().controlSize(.small).accessibilityHidden(true) }
                else { Image(systemName: reminderSent ? "checkmark" : "bell.badge").accessibilityHidden(true) }
                Text(reminderSent ? "提醒已发送" : "提醒训练")
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(SecondaryButtonStyle(primary: !reminderSent))
        .disabled(reminderSending || reminderSent)
    }

    private var activityCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("活动记录").font(.headline).accessibilityAddTraits(.isHeader)
            dayNavigation
            if let record {
                if record.restricted == true {
                    activityNote("这一天的记录未开放查看。", symbol: "lock")
                } else {
                    dailyRecords(record)
                }
            } else if let loadError {
                SecondaryNotice(message: loadError, warning: true)
                Button("重新读取") { loadRevision += 1 }.buttonStyle(.spotterControl)
            } else {
                ProgressView("正在读取当天记录…").font(.footnote).tint(accent.tint)
                    .frame(maxWidth: .infinity, minHeight: 70)
            }
        }
        .padding(14)
        .secondaryCard(radius: 19)
        .animation(motion, value: record != nil)
    }

    private var dayNavigation: some View {
        HStack(spacing: 2) {
            dayStep(-1, name: "前一天", symbol: "chevron.left", disabled: date <= Self.firstDay)
            Button { showDatePicker = true } label: {
                HStack(spacing: 7) {
                    Image(systemName: "calendar").foregroundStyle(accent.tint).accessibilityHidden(true)
                    Text(dayLabel).multilineTextAlignment(.center)
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                        .foregroundStyle(SpotterPalette.muted).accessibilityHidden(true)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(SpotterPalette.ink)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.spotterPress)
            .accessibilityLabel("好友记录日期")
            .accessibilityValue(dayLabel)
            dayStep(1, name: "后一天", symbol: "chevron.right", disabled: date >= lastDay)
        }
        .padding(2)
        .background(accent.selection.opacity(0.6), in: RoundedRectangle(cornerRadius: 13))
    }

    private var dayLabel: String {
        let calendar = SecondaryDate.calendar
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return spotterDay(date) }
        let shortDate = "\(month)月\(day)日"
        if date == SecondaryDate.today { return "今天 · \(shortDate)" }
        return year == calendar.component(.year, from: SecondaryDate.today) ? shortDate : "\(year)年\(shortDate)"
    }

    private func dayStep(_ direction: Int, name: String, symbol: String, disabled: Bool) -> some View {
        Button { selectDay(SecondaryDate.shift(date, direction)) } label: {
            Image(systemName: symbol).font(.footnote.weight(.bold))
                .foregroundStyle(SpotterPalette.ink).opacity(disabled ? 0.35 : 1)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.spotterPress)
        .accessibilityLabel(name)
        .disabled(disabled)
    }

    private func selectDay(_ selection: Date) {
        let next = SecondaryDate.calendar.startOfDay(for: selection)
        guard next != date else { return }
        record = nil
        loadError = nil
        date = next
    }

    private func remindBuddy() async {
        guard friend.buddy, !reminderSending, !reminderSent else { return }
        reminderSending = true
        reminderError = nil
        defer { reminderSending = false }
        do {
            try await notifications.sendReminder(to: friend.id, owner: owner)
            reminderSent = true
        } catch {
            reminderError = error.localizedDescription
        }
    }

    private func dailyRecords(_ record: Record) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            activityHeader("训练", icon: "dumbbell", color: accent.selection,
                           status: record.workoutCheckin ? "已打卡" : "未打卡", complete: record.workoutCheckin)
            if friend.buddy, let plans = record.plannedTraining, !plans.isEmpty {
                plannedTraining(plans)
            }
            if let training = record.training {
                ForEach(Array(training.enumerated()), id: \.offset) { _, workout in
                    if workout["exercises"].array.isEmpty {
                        workoutHeader(workout).padding(10)
                            .background(SpotterPalette.background, in: RoundedRectangle(cornerRadius: 10))
                    } else {
                        SpotterDisclosure {
                            ForEach(Array(workout["exercises"].array.enumerated()), id: \.offset) { _, exercise in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(exercise["name"].string).font(.subheadline.weight(.semibold))
                                    ForEach(Array(exercise["sets"].array.enumerated()), id: \.offset) { index, set in
                                        let unit = exercise["unit"].string
                                        Text("第 \(index + 1) 组 · \(setSummary(set, unit: unit))")
                                            .font(.caption).foregroundStyle(SpotterPalette.muted)
                                        if case .object = set["right"] {
                                            Text("右侧 · \(setSummary(set["right"], unit: unit))")
                                                .font(.caption).foregroundStyle(SpotterPalette.muted)
                                        }
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5)
                            }
                        } label: { workoutHeader(workout).padding(.vertical, 6) }
                    }
                }
            } else { activityNote("训练详情未共享", symbol: "lock") }

            Divider()

            activityHeader("饮食", icon: "fork.knife", color: secondaryTeal,
                           status: record.dietCheckin.map { $0 ? "已记录" : "未记录" }, complete: record.dietCheckin == true)
            if let nutrition = record.nutrition {
                ForEach(Array(nutrition.enumerated()), id: \.offset) { _, meal in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(meal["meal"].string) · \(meal["name"].string)").font(.subheadline.weight(.semibold))
                        Text("\(statNumber(meal["calories"].number)) kcal · 蛋白质 \(statNumber(meal["protein"].number)) g")
                            .font(.caption).foregroundStyle(SpotterPalette.muted)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 3)
                }
            } else { activityNote("饮食详情未共享", symbol: "lock") }
        }
    }

    private func plannedTraining(_ plans: [NativeJSON]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(date == SecondaryDate.today ? "今日训练计划" : "当天训练计划", systemImage: "calendar")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent.tint)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("spotter-buddy-plans")
            ForEach(plans.map { (id: $0["id"].string, plan: $0) }, id: \.id) { _, plan in
                let exercises = plan["exercises"].array
                if exercises.isEmpty {
                    plannedWorkoutHeader(plan).padding(10)
                        .background(SpotterPalette.background, in: RoundedRectangle(cornerRadius: 10))
                } else {
                    SpotterDisclosure {
                        ForEach(Array(exercises.enumerated()), id: \.offset) { _, exercise in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(exercise["name"].string).font(.subheadline.weight(.semibold))
                                Text(planExercisePrescription(exercise))
                                    .font(.caption).foregroundStyle(SpotterPalette.muted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                        }
                    } label: { plannedWorkoutHeader(plan).padding(.vertical, 6) }
                }
            }
        }
    }

    private func plannedWorkoutHeader(_ plan: NativeJSON) -> some View {
        let category = plan["category"].string
        let minutes = Int(plan["minutes"].number)
        let count = plan["exercises"].array.count
        let details = [category, minutes > 0 ? "\(minutes) 分钟" : "", count > 0 ? "\(count) 个动作" : ""].filter { !$0.isEmpty }
        return VStack(alignment: .leading, spacing: 4) {
            Text(plan["title"].string).font(.subheadline.weight(.semibold)).foregroundStyle(SpotterPalette.ink)
            if !details.isEmpty {
                Text(details.joined(separator: " · ")).font(.caption).foregroundStyle(SpotterPalette.muted)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func planExercisePrescription(_ exercise: NativeJSON) -> String {
        let sets = Int(exercise["sets"].number)
        let seconds = Int(exercise["seconds"].number)
        let repetitions = Int(exercise["reps"].number)
        let maximum = Int(exercise["repsMax"].number)
        let weight = exercise["weight"].number
        let unit = exercise["unit"].string
        var prescription = "\(sets) 组"
        if seconds > 0 {
            prescription += " × \(seconds) 秒"
        } else if repetitions > 0 {
            prescription += maximum > repetitions ? " × \(repetitions)–\(maximum) 次" : " × \(repetitions) 次"
        }
        if weight > 0, !unit.isEmpty { prescription += " · \(statNumber(weight)) \(unit)" }
        return prescription
    }

    private func activityHeader(_ title: String, icon: String, color: Color, status: String?, complete: Bool) -> some View {
        HStack(spacing: 9) {
            SecondaryTile(icon: icon, color: color, size: 32)
            Text(title).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let status { SecondaryBadge(text: status, green: complete) }
        }
    }

    /// 计时动作写秒数，自重动作不写 0 kg。
    private func setSummary(_ set: NativeJSON, unit: String) -> String {
        let weight = set["weight"].number, seconds = Int(set["seconds"].number)
        let load = weight > 0 ? "\(statNumber(weight)) \(unit)" : ""
        if seconds > 0 { return load.isEmpty ? "\(seconds) 秒" : "\(load) · \(seconds) 秒" }
        return (load.isEmpty ? "" : load + " × ") + "\(Int(set["reps"].number)) 次"
    }

    private func activityNote(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.footnote).foregroundStyle(SpotterPalette.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func workoutHeader(_ workout: NativeJSON) -> some View {
        let minutes = Int(workout["minutes"].number), sets = Int(workout["sets"].number)
        let summary = [minutes > 0 ? "\(minutes) 分钟" : nil, sets > 0 ? "\(sets) 组" : nil]
            .compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 4) {
            Text(workout["title"].string).font(.subheadline.weight(.semibold)).foregroundStyle(SpotterPalette.ink)
            if !summary.isEmpty { Text(summary).font(.caption).foregroundStyle(SpotterPalette.muted) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sharingCard(_ value: SecondaryFriend.Sharing) -> some View {
        SpotterDisclosure {
            VStack(alignment: .leading, spacing: 5) {
                if !friend.buddy {
                    SecondaryToggle(title: "训练详情", detail: "已完成的动作、组数、重量和次数", value: shareValue(\.training))
                }
                SecondaryToggle(title: friend.buddy ? "饮食记录与详情" : "饮食记录状态",
                                detail: friend.buddy ? "餐次、食物、克数和营养" : "当天有没有记录餐食", value: shareValue(\.nutrition))
                if !friend.buddy {
                    SecondaryToggle(title: "饮食详情", detail: value.nutrition ? "餐次、食物、克数和营养" : "先开启饮食记录状态", value: shareValue(\.nutritionDetails))
                        .disabled(!value.nutrition)
                }
            }
            .padding(.horizontal, 5).padding(.bottom, 4)
            .disabled(busy)
        } label: {
            HStack(spacing: 8) {
                SecondaryTile(icon: "lock", color: secondaryLilac, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text("我共享的内容").font(.subheadline.weight(.semibold))
                    Text(value == saved ? sharingSummary(value) : "正在保存…")
                        .font(.caption).foregroundStyle(SpotterPalette.muted)
                }
            }.padding(.vertical, 5)
        }
        .padding(6).secondaryCard(radius: 16)
    }

    private func sharingSummary(_ value: SecondaryFriend.Sharing) -> String {
        if friend.buddy { return value.nutrition ? "已共享饮食记录与详情" : "饮食记录未共享" }
        let types = [value.training ? "训练详情" : nil,
                     value.nutrition ? (value.nutritionDetails ? "饮食详情" : "饮食记录状态") : nil].compactMap { $0 }
        return types.isEmpty ? "详情未共享" : types.joined(separator: " · ")
    }

    private func shareValue(_ key: WritableKeyPath<SecondaryFriend.Sharing, Bool>) -> Binding<Bool> {
        Binding(get: { sharing?[keyPath: key] ?? false }, set: { next in
            guard !busy, var new = sharing else { return }
            new[keyPath: key] = next
            if key == \.nutrition && (friend.buddy || !next) { new.nutritionDetails = next }
            sharing = new
            // 切换后马上保存。没保存成功就恢复原来的开关，避免误以为已经关掉。
            Task {
                await mutate(["action": "share", "id": friend.id, "sharing": new.body])
                if actionError != nil { sharing = saved }
            }
        })
    }

    private func load() async {
        record = nil
        loadError = nil
        let day = spotterDay(date)
        do {
            let path = friendPath([URLQueryItem(name: "friend", value: friend.id), URLQueryItem(name: "date", value: day)])
            let data = try await api.request(path, method: "GET", json: nil, for: owner)
            let next = try JSONDecoder().decode(Record.self, from: data)
            if !Task.isCancelled && day == spotterDay(date) { record = next }
        } catch is CancellationError { }
        catch let reason as URLError where reason.code == .cancelled { }
        catch { if !Task.isCancelled && day == spotterDay(date) { loadError = error.localizedDescription } }
    }

    private func mutate(_ body: [String: Any], remove: Bool = false) async {
        guard !busy else { return }
        busy = true
        actionError = nil
        removalError = nil
        defer { busy = false }
        do {
            let response = try await api.spotterSend(listPath, body: body)
            if let refreshed = try JSONDecoder().decode(SecondaryFriendList.self, from: response).friends.first(where: { $0.id == friend.id }) {
                saved = refreshed.sharing
                sharing = refreshed.sharing
            }
            if remove {
                avatars.forgetPeer(friend.id)
                remarks.forget(friend.id)
            }
            await changed()
            if remove { dismiss() }
        } catch {
            if remove { removalError = error.localizedDescription } else { actionError = error.localizedDescription }
        }
    }
}

@MainActor
private struct SecondaryFriendRemarkEditor: View {
    @Environment(\.dismiss) private var dismiss
    let remarks: NativeSocialRemarks
    let friendID: String
    let nickname: String
    private let previous: String
    @State private var draft: String
    @State private var busy = false
    @State private var problem: String?

    init(remarks: NativeSocialRemarks, friendID: String, nickname: String) {
        self.remarks = remarks
        self.friendID = friendID
        self.nickname = nickname
        let previous = remarks.remark(for: friendID) ?? ""
        self.previous = previous
        self._draft = State(initialValue: previous)
    }

    private var title: String { previous.isEmpty ? "添加备注" : "编辑备注" }
    private var candidate: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var length: Int { candidate.unicodeScalars.count }
    private var validLength: Bool { length <= NativeSocialRemarks.maximumLength }
    private var singleLine: Bool { candidate.rangeOfCharacter(from: .newlines) == nil }
    private var canSave: Bool { !busy && validLength && singleLine && candidate != previous }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("昵称 · \(nickname)").font(.footnote).foregroundStyle(SpotterPalette.muted)
                    TextField("姓名或称呼", text: $draft)
                        .textFieldStyle(.roundedBorder)
                        .submitLabel(.done)
                        .onSubmit { if canSave { Task { await save(candidate) } } }
                        .accessibilityIdentifier("friend-remark-name")
                        .disabled(busy)
                    HStack(alignment: .top, spacing: 6) {
                        Text("备注仅你可见。清空后显示对方昵称。")
                        Spacer(minLength: 4)
                        Text("\(length)/\(NativeSocialRemarks.maximumLength)").monospacedDigit()
                            .foregroundStyle(validLength ? SpotterPalette.muted : SpotterPalette.danger)
                    }.font(.footnote).foregroundStyle(SpotterPalette.muted)
                    if !singleLine { SecondaryNotice(message: "备注请写在一行内。", warning: true) }
                    if let problem { SecondaryNotice(message: problem, warning: true) }
                    if !previous.isEmpty {
                        Button("移除备注", role: .destructive) { Task { await save("") } }
                            .buttonStyle(.spotterTextPress).foregroundStyle(SpotterPalette.danger).disabled(busy)
                    }
                }.padding(14).secondaryCard().padding(14)
            }
            .background(SpotterPalette.background.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(busy ? "保存中" : "保存") { Task { await save(candidate) } }.disabled(!canSave)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(busy)
    }

    private func save(_ value: String) async {
        guard !busy else { return }
        busy = true
        problem = nil
        defer { busy = false }
        do {
            try await remarks.save(value, for: friendID)
            dismiss()
        } catch { problem = error.localizedDescription }
    }
}

private struct SecondaryFriendDateSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.spotterAccent) private var accent
    @State var day: Date
    let firstDay: Date
    let lastDay: Date
    let apply: (Date) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                DatePicker("好友记录日期", selection: $day, in: firstDay...lastDay, displayedComponents: .date)
                    .datePickerStyle(.graphical).labelsHidden()
                    .environment(\.calendar, SecondaryDate.calendar)
                    .environment(\.locale, Locale(identifier: "zh_CN"))
                    .tint(accent.tint)
                    .padding(8).secondaryCard(radius: 19).secondaryPage()
            }
            .background(SpotterPalette.background)
            .navigationTitle("选择日期").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        apply(day)
                        dismiss()
                    }
                }
            }
        }
        .presentationDragIndicator(.visible)
    }
}
