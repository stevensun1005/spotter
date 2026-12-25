import Charts
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor
struct NativeSettings: View {
    @ObservedObject var account: NativeAccount
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var avatars: NativeAvatarStore
    @State private var search = ""
    @State private var showDelete = false
    @State private var working = false
    @State private var note: String?
    @State private var confirmsSignOut = false
    @State private var confirmsSignOutOthers = false
    @State private var signingOutOthers = false
    @State private var othersNotice: String?
    @State private var othersFailed = false
    @State private var handle: NativeHandleProfile?
    @State private var username = ""
    @State private var usernameTag = ""
    @ScaledMetric(relativeTo: .subheadline) private var tagWidth: CGFloat = 66
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var handleBusy = false
    @State private var handleNotice: String?
    @State private var handleError = false
    @State private var nicknameDraft: String?
    @State private var nicknameBusy = false
    @State private var nicknameNotice: String?
    @State private var nicknameError = false
    @State private var showRestSchedule = false
    @State private var showProfileEditor = false
    let owner: String
    var onDeleted: () -> Void
    var refreshPlans: @MainActor () async -> Void = {}
    var openTraining: (() -> Void)? = nil
    var workoutStore: NativeWorkoutStore? = nil
    var trainingPreferences: NativeAccountPreferences? = nil
    var restartWelcome: (() -> Void)? = nil

    private enum Page: String, CaseIterable, Identifiable {
        case account = "账号", workout = "训练偏好", protein = "蛋白粉仓库", timer = "计时提醒", schedule = "计划与日程", planImport = "粘贴已有内容", programs = "训练周期", reminders = "训练提醒"
        case units = "单位与统计", equipment = "器械", appearance = "外观与辅助功能", modules = "功能模块", data = "数据导入与导出"
        case watches = "手表与健康", coach = "AI 教练", agent = "外部 Agent", about = "关于与更新"
        case notifications = "通知", privacy = "权限与隐私"
        var id: Self { self }

        var detail: String {
            switch self {
            case .account: return "头像、昵称、用户名、登录绑定和退出当前账号"
            case .workout: return "训练界面、经典列表与专注训练、默认组次"
            case .protein: return "常喝的蛋白粉、一勺粉量和杯量"
            case .timer: return "休息时间、提示声音和震动、保持屏幕常亮"
            case .schedule: return "训练计划、固定休息日和临时休息"
            case .planImport: return "训练文本、计划 JSON 和跟练视频"
            case .programs: return "多周训练、周期草稿和排期"
            case .reminders: return "待训练计划、每日提醒时间"
            case .notifications: return "搭子提醒、好友打卡、iPhone 通知权限"
            case .privacy: return "好友分享设置、隐私政策和删除账号"
            case .units: return "新动作的重量单位、动作名称、1RM 估算方式"
            case .equipment: return "健身房配置和可用器械"
            case .appearance: return "主题、强调色、文字大小和减少动画"
            case .modules: return "今日饮食、官方模板、好友和教练入口"
            case .data: return "导出训练资料、恢复 Spotter 备份"
            case .watches: return "Apple Watch 与 Apple 健康"
            case .coach: return "训练对话、计划草稿和数据授权"
            case .agent: return "个人 API 令牌、读取与写入权限、提示词"
            case .about: return "帮助、更新和版本"
            }
        }

        var icon: String {
            switch self {
            case .account: return "person.crop.circle"
            case .workout: return "dumbbell"
            case .protein: return "shippingbox"
            case .timer: return "timer"
            case .schedule: return "calendar"
            case .planImport: return "list.bullet.clipboard"
            case .programs: return "calendar.badge.plus"
            case .reminders: return "bell"
            case .notifications: return "bell.badge"
            case .privacy: return "lock.shield"
            case .units: return "ruler"
            case .equipment: return "slider.horizontal.3"
            case .appearance: return "textformat.size"
            case .modules: return "square.grid.2x2"
            case .data: return "externaldrive"
            case .watches: return "applewatch"
            case .coach: return "sparkles"
            case .agent: return "link"
            case .about: return "info.circle"
            }
        }

        var color: Color {
            switch self {
            case .protein: return secondaryTeal
            case .privacy: return secondaryLilac
            case .coach: return SpotterPalette.wash
            default: return secondarySlate
            }
        }
    }

    private var matches: [Page] {
        Page.allCases.filter { page in
            search.split(whereSeparator: \.isWhitespace).allSatisfy {
                (page.rawValue + " " + page.detail).localizedCaseInsensitiveContains(String($0))
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass").foregroundStyle(SpotterPalette.muted)
                    TextField("搜索设置", text: $search).textInputAutocapitalization(.never).autocorrectionDisabled()
                    if !search.isEmpty {
                        Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(SpotterPalette.muted) }
                            .buttonStyle(.spotterTextPress).accessibilityLabel("清除设置搜索")
                    }
                }.padding(.leading, 13).padding(.trailing, search.isEmpty ? 13 : 0).frame(minHeight: 45).secondaryCard(radius: 13)

                if search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    accountHeader
                    rows([.workout, .protein, .timer, .schedule, .reminders], title: "训练")
                    rows([.notifications, .privacy, .units, .equipment, .appearance, .modules], title: "首选项")
                    rows([.watches, .coach, .agent], title: "连接")
                    rows([.data], title: "数据")
                    rows([.about])
                } else if matches.isEmpty {
                    SecondaryNotice(message: "没有匹配的设置")
                } else {
                    rows(matches, title: "搜索结果")
                }
            }.secondaryPage()
        }
        .background(SpotterPalette.background.ignoresSafeArea())
        .navigationDestination(for: Page.self) { destination($0) }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button { dismiss() } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("返回")
                    .accessibilityIdentifier("spotter-settings-back")
            }
        }
        // 不用 .task：点进下一层时它会取消读取，用户名就一直空着。
        .onAppear { if handle == nil { Task { await loadHandle() } } }
        .sheet(isPresented: $showRestSchedule, onDismiss: { Task { await refreshPlans() } }) {
            NativeRestSchedule(api: account.api, owner: owner, addToday: false)
        }
    }

    private var profileName: String { account.profile?.name ?? handle?.handle ?? "我的账号" }

    private var accountHeader: some View {
        NavigationLink(value: Page.account) {
            HStack(spacing: 12) {
                profileIdentity(avatarSize: 54)
                Spacer(minLength: 5)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                    .foregroundStyle(SpotterPalette.muted).accessibilityHidden(true)
            }
            .padding(14)
            .frame(minHeight: 80)
            .secondaryCard(radius: 18)
        }
        .buttonStyle(.spotterPress)
    }

    private func profileIdentity(avatarSize: CGFloat) -> some View {
        HStack(spacing: 12) {
            NativePersonAvatar(id: owner, name: profileName, size: avatarSize)
            VStack(alignment: .leading, spacing: 4) {
                Text(profileName).font(avatarSize > 60 ? .title2.bold() : .headline)
                    .foregroundStyle(SpotterPalette.ink)
                if let handle {
                    Text(handle.handle)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(SpotterPalette.muted)
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
        }
    }

    private var accountProfileCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            profileIdentity(avatarSize: 72)
            Divider()
            Button {
                showProfileEditor = true
            } label: {
                HStack {
                    Label("编辑资料", systemImage: "pencil")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).accessibilityHidden(true)
                }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 42)
                .contentShape(Rectangle())
            }
            .buttonStyle(.spotterPress)
            .accessibilityIdentifier("spotter-edit-account-profile")
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .secondaryCard(radius: 20)
    }

    private var profileEditor: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    NativeAccountAvatarEditor(api: account.api, owner: owner, name: profileName, current: Binding(
                        get: { avatars.photo(for: owner) },
                        set: { avatars.confirmOwnPhoto($0, for: owner) }
                    ))
                    nicknameContent
                    usernameContent
                }
                .secondaryPage()
            }
            .background(SpotterPalette.background.ignoresSafeArea())
            .navigationTitle("编辑资料")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showProfileEditor = false }
                }
            }
        }
    }

    private func rows(_ pages: [Page], title: String? = nil) -> some View {
        SecondaryGroup(title: title) {
            ForEach(pages) { page in
                if page != pages.first { Divider().overlay(SpotterPalette.line) }
                link(page)
            }
        }
    }

    private func link(_ page: Page) -> some View {
        NavigationLink(value: page) { SecondaryRow(title: page.rawValue, detail: page.detail, icon: page.icon, color: page.color) }
            .buttonStyle(.spotterPress)
    }

    @ViewBuilder private func destination(_ page: Page) -> some View {
        switch page {
        case .protein: NativeProteinView(api: account.api, owner: owner).toolbar(.visible, for: .navigationBar)
        case .equipment: NativeEquipmentPreferences(sync: trainingPreferences)
        case .planImport: NativePlanImportView(api: account.api, owner: owner, didImport: refreshPlans)
        case .programs: NativeProgramsView(api: account.api, owner: owner, didSchedule: refreshPlans, store: workoutStore)
        case .agent: NativeAgentAccessView(api: account.api, owner: owner)
        default:
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch page {
                    case .account: accountContent
                    case .workout: NativeWorkoutPreferences()
                    case .timer: NativeTimerPreferences(sync: trainingPreferences)
                    case .schedule: scheduleContent
                    case .planImport: EmptyView()
                    case .programs: EmptyView()
                    case .reminders: NativeTrainingReminderSettings(owner: owner)
                    case .notifications: NativeSocialNotificationSettings(owner: owner)
                    case .privacy: privacyContent
                    case .units: NativeUnitsPreferences(sync: trainingPreferences)
                    case .equipment: EmptyView()
                    case .appearance: NativeAppearancePreferences()
                    case .modules: NativeModulePreferences()
                    case .data: NativeBackupSettings(api: account.api, owner: owner, didImport: refreshPlans)
                    case .watches: NativeHealthSummary(api: account.api, owner: owner, workouts: workoutStore)
                    case .coach: coachContent
                    case .agent: EmptyView()
                    case .about: aboutContent
                    case .protein: EmptyView()
                    }
                }.secondaryPage()
            }
            .background(SpotterPalette.background.ignoresSafeArea())
            .navigationTitle(page.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
        }
    }

    private var scheduleContent: some View {
        SecondaryGroup(title: "训练安排") {
            if let openTraining {
                Button(action: openTraining) {
                    SecondaryRow(title: "我的计划", detail: "在训练页查看和编辑计划", icon: "list.clipboard")
                }.buttonStyle(.spotterPress)
                Divider()
            }
            Button { showRestSchedule = true } label: {
                SecondaryRow(title: "管理休息日", detail: "每周固定休息日和临时休息日期", icon: "calendar.badge.clock")
            }.buttonStyle(.spotterPress)
            Divider()
            link(.planImport)
            Divider()
            link(.programs)
        }
    }

    private var coachContent: some View {
        SecondaryGroup {
            NativeCoachMessageUsage(api: account.api)
            Divider()
            NavigationLink {
                NativeCoachView(api: account.api, owner: owner, workoutStore: workoutStore)
                    .toolbar(.visible, for: .navigationBar)
            } label: { SecondaryRow(title: "打开 AI 教练", icon: "sparkles") }.buttonStyle(.spotterPress)
            Divider()
            link(.agent)
            Divider()
            NativeCoachSharingSettings(owner: owner, origin: account.api.origin).padding(13)
        }
    }

    private var accountContent: some View {
        VStack(alignment: .leading, spacing: 15) {
            accountProfileCard
            VStack(alignment: .leading, spacing: 10) {
                Text("绑定登录方式").font(.headline).accessibilityAddTraits(.isHeader)
                Text("绑定后，Apple 和 Google 都会打开这个训练搭子账号。")
                    .font(.footnote).foregroundStyle(SpotterPalette.muted)
                providerRow("Apple", icon: "apple.logo", option: account.providerStatus.apple) { await account.linkApple() }
                providerRow("Google", icon: "g.circle", option: account.providerStatus.google) { await account.linkGoogle() }
                if let error = account.errorMessage { SecondaryNotice(message: error, warning: true) }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading).secondaryCard()

            SecondaryGroup(title: "账户与同步") {
                NavigationLink {
                    NativeBodyData(api: account.api, owner: owner, onProfileSaved: { workoutStore?.useSavedAnatomyVariant($0) })
                        .toolbar(.visible, for: .navigationBar)
                } label: {
                    SecondaryRow(title: "身体档案", detail: "查看体重、身体数据与性别", icon: "person.text.rectangle")
                }.buttonStyle(.spotterPress)
                Divider()
                Button {
                    Task { await refreshPlans(); await loadHandle() }
                } label: {
                    SecondaryRow(title: "立即同步", detail: workoutStore?.status, icon: "arrow.clockwise", accessory: nil)
                }.buttonStyle(.spotterPress).disabled(handleBusy || nicknameBusy || account.isBusy)
                if let trainingPreferences { NativePreferenceSyncStatus(sync: trainingPreferences) }
            }

            SecondaryGroup {
                NavigationLink {
                    NativeFriends(api: account.api, owner: owner, initialBuddySearch: true, refreshPlans: refreshPlans)
                        .toolbar(.visible, for: .navigationBar)
                } label: { SecondaryRow(title: "搭子空间", detail: "通过用户名找训练搭子", icon: "person.2") }
                    .buttonStyle(.spotterPress)
                if let notices = URL(string: account.api.origin + "/open-gym/NOTICE.txt") {
                    Divider()
                    Link(destination: notices) { SecondaryRow(title: "第三方许可声明", icon: "doc.text") }.buttonStyle(.spotterPress)
                }
            }

            SecondaryGroup {
                Button { confirmsSignOutOthers = true } label: {
                    SecondaryRow(title: signingOutOthers ? "正在退出其他设备…" : "退出其他设备", detail: "手机丢失或借用过别人的电脑时使用",
                                 icon: "laptopcomputer.and.iphone", accessory: nil)
                }.buttonStyle(.spotterPress).disabled(signingOutOthers || account.isBusy)
                    .confirmationDialog("退出其他设备？", isPresented: $confirmsSignOutOthers, titleVisibility: .visible) {
                        Button("退出其他设备", role: .destructive) { Task { await signOutOthers() } }
                        Button("取消", role: .cancel) {}
                    } message: {
                        Text("其他手机和浏览器需要重新登录，在那之前不再收到推送。这台手机保持登录。还没上传的训练会留在原设备上，重新登录后继续上传。")
                    }
                Divider()
                Button { confirmsSignOut = true } label: {
                    SecondaryRow(title: "退出当前账号", icon: "rectangle.portrait.and.arrow.right", accessory: nil)
                }.buttonStyle(.spotterPress).disabled(account.isBusy)
                    .confirmationDialog("退出当前账号？", isPresented: $confirmsSignOut, titleVisibility: .visible) {
                        Button("退出", role: .destructive) { Task { await account.signOut() } }
                        Button("取消", role: .cancel) {}
                    } message: { Text("还没上传的训练会留在这台手机，重新登录同一账号后继续上传。") }
            }
            if let othersNotice { SecondaryNotice(message: othersNotice, warning: othersFailed) }
        }
        .sheet(isPresented: $showProfileEditor) { profileEditor }
        .task { if account.needsReconnect { await account.restore(quietly: true) } }
    }

    private var privacyContent: some View {
        VStack(alignment: .leading, spacing: 15) {
            SecondaryGroup {
                NavigationLink {
                    NativeFriends(api: account.api, owner: owner, initialPage: .privacy, refreshPlans: refreshPlans)
                        .toolbar(.visible, for: .navigationBar)
                } label: { SecondaryRow(title: "好友分享设置", detail: "调整好友和搭子可见的数据", icon: "lock.shield") }
                    .buttonStyle(.spotterPress)
                if let privacy = URL(string: account.api.origin + "/privacy") {
                    Divider()
                    Link(destination: privacy) { SecondaryRow(title: "隐私政策", icon: "shield") }.buttonStyle(.spotterPress)
                }
            }

            SecondaryGroup {
                Button(role: .destructive) { showDelete = true } label: {
                    Label("删除账号", systemImage: "trash").font(.subheadline.weight(.semibold)).foregroundStyle(SpotterPalette.danger)
                        .padding(.horizontal, 13).frame(maxWidth: .infinity, minHeight: 55, alignment: .leading)
                }.buttonStyle(.spotterPress).disabled(working || account.isBusy)
            }
            if let note { SecondaryNotice(message: note, warning: true) }
        }
        .confirmationDialog("永久删除训练搭子账号？", isPresented: $showDelete, titleVisibility: .visible) {
            Button("删除账号和数据", role: .destructive) { Task { await deleteAccount() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("你的训练、饮食、计划和登录绑定会一并删除，所有设备都会退出。想留一份记录，请先在「设置 → 数据导入与导出」保存备份。训练周期不在备份里，需要在「训练周期」逐个导出。固定模版和收藏的食物会一起删除，也不在备份里。")
        }
    }

    private var nicknameContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("昵称").font(.headline).accessibilityAddTraits(.isHeader)
            TextField("输入昵称", text: Binding(get: { nicknameDraft ?? account.profile?.name ?? "" }, set: { nicknameDraft = $0 }))
                .textFieldStyle(.roundedBorder).textContentType(.nickname).submitLabel(.done)
                .accessibilityLabel("昵称")
                .onSubmit { Task { await saveNickname() } }
                .disabled(nicknameBusy)
            Text("搭子、好友和搜索结果默认显示昵称。填写 1–32 个字符，避开邮箱地址（@）和系统占位名称。")
                .font(.caption).foregroundStyle(SpotterPalette.muted)
            Button(nicknameBusy ? "正在保存…" : "保存昵称") { Task { await saveNickname() } }
                .buttonStyle(SecondaryButtonStyle(primary: true)).disabled(!canSaveNickname)
            if let nicknameNotice { SecondaryNotice(message: nicknameNotice, warning: nicknameError) }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).secondaryCard()
    }

    private var proposedNickname: String? {
        nicknameDraft?.split(whereSeparator: \.isWhitespace).joined(separator: " ").precomposedStringWithCanonicalMapping
    }

    private var canSaveNickname: Bool {
        guard let proposedNickname, proposedNickname != account.profile?.name,
              account.profile?.id == owner, !handleBusy, !nicknameBusy, !account.isBusy else { return false }
        // 与服务器相同：带 @ 的名称和系统占位名称不能用作昵称。
        let comparable = proposedNickname.precomposedStringWithCompatibilityMapping.lowercased()
        return (1...32).contains(proposedNickname.unicodeScalars.count) && !comparable.contains("@") &&
            !["spotter 用户", "spotter用户", "spotter user", "训练搭子用户"].contains(comparable)
    }

    private func saveNickname() async {
        guard canSaveNickname, let proposedNickname else { return }
        nicknameBusy = true
        nicknameNotice = nil
        defer { nicknameBusy = false }
        do {
            let body = try JSONEncoder().encode(NicknameUpdate(name: proposedNickname, expectedOwner: owner))
            let data = try await account.api.request("/api/auth/profile", method: "PATCH", json: body, for: owner)
            let result = try JSONDecoder().decode(NativeHandleResponse.self, from: data).profile
            guard let name = result.name, !name.isEmpty else { throw NativeAPIError.invalidResponse }
            try useProfileName(name)
            nicknameDraft = nil
            nicknameNotice = "已更新昵称。"
            nicknameError = false
        } catch is CancellationError { }
        catch { nicknameNotice = error.localizedDescription; nicknameError = true }
    }

    private func useProfileName(_ name: String) throws {
        try account.useConfirmedName(name, for: owner)
        workoutStore?.useConfirmedViewerName(name)
    }

    private var usernameContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("用户名").font(.headline).accessibilityAddTraits(.isHeader)
            if let handle {
                HStack {
                    Text(handle.handle).font(.system(.subheadline, design: .monospaced)).textSelection(.enabled)
                    Spacer()
                    Button {
                        UIPasteboard.general.string = handle.handle
                        handleNotice = "已复制用户名。"; handleError = false
                    } label: { Label("复制用户名", systemImage: "doc.on.doc") }
                    .labelStyle(.iconOnly).buttonStyle(SecondaryButtonStyle())
                }
                let row = textSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 6))
                row {
                    TextField("输入新的用户名", text: $username)
                        .textFieldStyle(.roundedBorder).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .submitLabel(.done).onSubmit { Task { await saveHandle() } }
                        .accessibilityLabel("新的用户名")
                    HStack(spacing: 6) {
                        Text("#").font(.subheadline.monospaced()).foregroundStyle(SpotterPalette.muted).accessibilityHidden(true)
                        TextField("0000", text: $usernameTag).textFieldStyle(.roundedBorder)
                            .font(.subheadline.monospaced()).keyboardType(.numberPad).frame(width: tagWidth)
                            .accessibilityLabel("四位数字标签")
                            .onChange(of: usernameTag) { value in
                                let digits = String(value.precomposedStringWithCompatibilityMapping.filter { ("0"..."9").contains($0) }.prefix(4))
                                if digits != value { usernameTag = digits }
                            }
                    }
                    Button("保存") { Task { await saveHandle() } }
                        .buttonStyle(SecondaryButtonStyle(primary: true)).disabled(!canSaveHandle)
                }
                Text("用于搜索好友和搭子。由 3–24 个英文字母、数字、点或下划线组成，两端须为字母或数字。标签为四位数字，完整组合需唯一。")
                    .font(.caption).foregroundStyle(SpotterPalette.muted)
            } else if handleBusy {
                ProgressView("正在读取用户名…")
            } else {
                Button("重新读取用户名") { Task { await loadHandle() } }.buttonStyle(SecondaryButtonStyle())
            }
            if let handleNotice { SecondaryNotice(message: handleNotice, warning: handleError) }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).secondaryCard()
    }

    private var proposedUsername: String {
        username.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var canSaveHandle: Bool {
        guard let handle, !handleBusy, !nicknameBusy, !account.isBusy,
              proposedUsername != handle.username || usernameTag != handle.tag,
              usernameTag.count == 4, usernameTag.allSatisfy({ ("0"..."9").contains($0) }) else { return false }
        return proposedUsername.range(of: "^[a-z0-9][a-z0-9._]{1,22}[a-z0-9]$", options: .regularExpression) != nil
    }

    private func loadHandle() async {
        guard !handleBusy, !nicknameBusy else { return }
        handleBusy = true
        defer { handleBusy = false }
        do {
            let result = try await account.api.spotterRead("/api/auth/profile", as: NativeHandleResponse.self)
            if let name = result.profile.name, !name.isEmpty { try useProfileName(name) }
            // 等回复时可能已经开始输入新的用户名，改过的不覆盖。
            let editing = showProfileEditor && handle != nil && (username != handle?.username || usernameTag != handle?.tag)
            handle = result.profile
            if !editing {
                username = result.profile.username
                usernameTag = result.profile.tag
            }
            handleNotice = nil
        } catch is CancellationError { }
        catch { handleNotice = error.localizedDescription; handleError = true }
    }

    private func saveHandle() async {
        guard canSaveHandle else { return }
        handleBusy = true
        defer { handleBusy = false }
        do {
            let result = try await account.api.spotterSend("/api/auth/profile", body: [
                "username": proposedUsername, "tag": usernameTag, "expectedOwner": owner
            ])
            let updated = try JSONDecoder().decode(NativeHandleResponse.self, from: result).profile
            if let name = updated.name, !name.isEmpty { try useProfileName(name) }
            handle = updated
            username = updated.username
            usernameTag = updated.tag
            handleNotice = "已更新用户名。"; handleError = false
        } catch { handleNotice = error.localizedDescription; handleError = true }
    }

    private var aboutContent: some View {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return VStack(spacing: 12) {
            SecondaryGroup(title: "训练搭子 · Spotter") {
                SecondaryRow(title: "App 版本", detail: "\(version) (\(build))", icon: "info.circle", accessory: nil)
                if let restartWelcome {
                    Divider()
                    Button(action: restartWelcome) {
                        SecondaryRow(title: "重新查看使用引导", icon: "sparkle.magnifyingglass")
                    }.buttonStyle(.spotterPress)
                }
                Divider()
                NativeSupportLinks().frame(maxWidth: .infinity, minHeight: 54, alignment: .leading).padding(.horizontal, 13)
            }
            SecondaryGroup(title: "Build 69 更新") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("欢迎试试用自己的 AI").font(.headline)
                    Text("把你常用的 AI 连到训练搭子，让它按你授予的权限分析记录、起草训练计划或帮你记餐。连接页有分步教程，可以先从读取一周训练记录试起。")
                        .font(.subheadline).foregroundStyle(SpotterPalette.muted)
                    Text("这一版也修好了跨天记餐、购物筐数量、多项记餐撤销、训练环和统计小组件跳转。")
                        .font(.subheadline).foregroundStyle(SpotterPalette.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(13)
                Divider()
                link(.agent)
            }
        }
    }

    private func providerRow(_ provider: String, icon: String, option: NativeProviderStatus.Option,
                             action: @escaping @MainActor () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            HStack {
                Label(provider, systemImage: icon).font(.subheadline.weight(.semibold))
                Spacer()
                SecondaryBadge(text: option.linked ? "已绑定" : option.enabled ? "绑定" : account.needsReconnect ? "联网后显示" : "待开通", green: option.linked)
            }.padding(.horizontal, 11).frame(minHeight: 45).secondaryCard(radius: 10).contentShape(Rectangle())
        }
        .buttonStyle(.spotterPress).foregroundStyle(SpotterPalette.ink)
        .disabled(option.linked || !option.enabled || account.isBusy)
    }

    private func signOutOthers() async {
        guard !signingOutOthers else { return }
        signingOutOthers = true
        othersNotice = nil
        defer { signingOutOthers = false }
        do {
            _ = try await account.api.spotterSend("/api/auth/sign-out-others", body: ["expectedOwner": owner])
            othersNotice = "其他设备已退出，这台手机保持登录。"
            othersFailed = false
        } catch {
            // The web service gains this endpoint in a separate release.
            othersNotice = (error as? NativeAPIError)?.statusCode == 404 ? "服务器还不支持这个操作，请以后再试。" : error.localizedDescription
            othersFailed = true
        }
    }

    private func deleteAccount() async {
        working = true
        defer { working = false }
        do {
            let response = try await account.api.spotterSend("/api/auth/delete-account", body: ["expectedOwner": owner, "confirm": true])
            let result = try JSONSerialization.jsonObject(with: response) as? [String: Any]
            let revokeInSettings = result?["appleRevocation"] as? String == "manual"
            onDeleted()
            NativeCoachConsent.revoke(owner: owner)
            await account.finishDeletion("账号已删除。" + (revokeInSettings
                ? "可在 iPhone「设置 → 你的姓名 → 通过 Apple 登录」中撤销训练搭子的 Apple 授权。" : ""))
        } catch { note = error.localizedDescription }
    }
}

private struct NativeHandleProfile: Decodable {
    let username: String
    let tag: String
    let handle: String
    let name: String?
}

private struct NativeHandleResponse: Decodable { let profile: NativeHandleProfile }
private struct NicknameUpdate: Encodable { let name: String; let expectedOwner: String }

private struct NativeSettingToggle: View {
    let title: String
    let detail: String
    @Binding var value: Bool

    var body: some View {
        Toggle(isOn: $value) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(SpotterPalette.muted)
            }
        }.tint(SpotterPalette.accent).padding(13)
    }
}

@MainActor
private struct NativeSocialNotificationSettings: View {
    @EnvironmentObject private var notifications: NativeSocialNotifications
    @Environment(\.openURL) private var openURL
    @State private var showInbox = false
    let owner: String

    private var isScoped: Bool { notifications.belongs(to: owner) }
    private var unreadCount: Int { isScoped ? notifications.unreadCount : 0 }

    var body: some View {
        SecondaryGroup(title: "好友和搭子") {
            if isScoped, notifications.preferences != nil {
                NativeSettingToggle(title: "搭子提醒我训练", detail: "接收当前训练搭子发给你的提醒。", value: binding(\.buddyReminders))
                Divider()
                NativeSettingToggle(title: "好友完成训练", detail: "好友完成训练并向你共享打卡后发送提醒。", value: binding(\.friendWorkouts))
            } else if notifications.loading {
                ProgressView("正在读取通知设置…").padding(13)
            }
            if isScoped, let error = notifications.error {
                SecondaryNotice(message: error, warning: true).padding(10)
                Button("重试") { Task { await notifications.refresh() } }
                    .buttonStyle(SecondaryButtonStyle()).padding(.horizontal, 13).padding(.bottom, 8)
            }
            Divider()
            Button { showInbox = true } label: {
                SecondaryRow(title: "通知收件箱", detail: unreadCount > 0 ? "\(unreadCount) 条未读" : nil,
                             icon: "tray", color: SpotterPalette.wash)
            }.buttonStyle(.spotterPress)
        }.disabled(notifications.saving)
        SecondaryGroup(title: "在 iPhone 上接收") {
            if isScoped, notifications.canUseSystemPush {
                if let issue = notifications.registrationIssue {
                    SecondaryNotice(message: issue, warning: true).padding(10)
                }
                Button {
                    if notifications.authorizationStatus != .denied, !notifications.deviceRegistered {
                        Task { await notifications.enableSystemPush() }
                    } else if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                } label: {
                    if notifications.authorizationStatus != .denied, !notifications.deviceRegistered {
                        SecondaryRow(title: notifications.authorizationStatus == .notDetermined ? "允许 iPhone 通知" : "连接 iPhone 通知",
                                     detail: "在 App 关闭时仍可收到训练通知。",
                                     icon: "bell", color: SpotterPalette.wash)
                    } else {
                        SecondaryRow(title: "打开 iPhone 通知设置", detail: notifications.authorizationStatus == .denied ? "系统通知权限已关闭" : "管理横幅、声音和锁屏显示",
                                     icon: "gearshape", color: SpotterPalette.wash)
                    }
                }.buttonStyle(.spotterPress)
            } else {
                SecondaryRow(title: "站内通知", detail: "这台设备暂不能接收系统推送。你仍可在 App 内查看通知。",
                             icon: "bell.badge", color: SpotterPalette.wash, accessory: nil)
            }
        }
        .task { await notifications.refreshPermission(); await notifications.refresh() }
        .sheet(isPresented: $showInbox) {
            NativeNotificationInbox(owner: owner) { item in Task { await notifications.read(item) } }
                .presentationDragIndicator(.visible)
        }
    }

    private func binding(_ key: WritableKeyPath<NativeSocialNotificationPreferences, Bool>) -> Binding<Bool> {
        Binding(get: { isScoped && notifications.preferences?[keyPath: key] == true }, set: { value in
            guard isScoped, var preferences = notifications.preferences else { return }
            preferences[keyPath: key] = value
            Task { await notifications.updatePreferences(preferences) }
        })
    }
}

private struct NativeWorkoutPreferences: View {
    @AppStorage(NativePreferenceKey.workoutPresentation) private var presentation: NativeWorkoutPresentation = .classic
    @Environment(\.spotterAccent) private var accent
    @AppStorage(NativePreferenceKey.sets) private var sets = 3
    @AppStorage(NativePreferenceKey.reps) private var reps = 10
    @AppStorage(NativePreferenceKey.showNext) private var showNext = true
    @AppStorage(NativePreferenceKey.showTempo) private var showTempo = true
    @AppStorage(NativePreferenceKey.showEffort) private var showEffort = true
    @AppStorage(NativePreferenceKey.autoAdvance) private var autoAdvance = false

    var body: some View {
        SecondaryGroup(title: "训练界面") {
            ForEach(NativeWorkoutPresentation.allCases) { option in
                if option != .classic { Divider().overlay(SpotterPalette.line) }
                Button { presentation = option } label: {
                    SecondaryRow(title: option.title,
                                 detail: option == .classic ? "在列表里查看全部动作和组次。" : "每次记录一组，休息时显示大号倒计时。",
                                 icon: option == .classic ? "list.bullet.rectangle" : "scope",
                                 color: presentation == option ? accent.selection : secondarySlate,
                                 accessory: presentation == option ? "checkmark.circle.fill" : "circle")
                }
                .buttonStyle(.spotterPress)
                .accessibilityAddTraits(presentation == option ? .isSelected : [])
                .accessibilityIdentifier("spotter-workout-presentation-\(option.rawValue)")
            }
        }
        SecondaryGroup(title: "新动作") {
            Stepper("默认组数 · \(sets) 组", value: $sets, in: 1...30).padding(13)
            Divider()
            Stepper("默认次数 · \(reps) 次", value: $reps, in: 1...100).padding(13)
        }
        SecondaryGroup(title: "训练记录") {
            NativeSettingToggle(title: "高亮下一组", detail: "在动作卡片里标出下一个待完成组。", value: $showNext)
            Divider()
            NativeSettingToggle(title: "自动切换动作", detail: "完成一组训练后，自动打开下一动作。超级组始终按轮次切换。", value: $autoAdvance)
            Divider()
            NativeSettingToggle(title: "显示动作节奏", detail: "在动作组次旁显示计划节奏或建议节奏。", value: $showTempo)
            Divider()
            NativeSettingToggle(title: "显示 RPE", detail: "在组次下方显示已录入的主观用力程度。", value: $showEffort)
        }
    }
}

private struct NativePreferenceSyncStatus: View {
    @ObservedObject var sync: NativeAccountPreferences

    var body: some View {
        if let notice = sync.notice {
            Text(notice).font(.footnote).foregroundStyle(SpotterPalette.muted).padding(.horizontal, 13).padding(.bottom, 9)
        }
    }
}

private struct NativeCoachMessageUsage: View {
    private struct Config: Decodable {
        var enabled: Bool
        var quota: Quota?
    }

    private struct Quota: Decodable {
        let dailyLimit: Int
        let dailyRemaining: Int
        let monthlyLimit: Int
        let monthlyRemaining: Int
        let dailyResetsAt: String
        let monthlyResetsAt: String
    }

    let api: NativeAPI
    @State private var config: Config?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("AI 消息用量", systemImage: "chart.bar").font(.headline)
            if let quota = config?.quota {
                allowance("今天", remaining: quota.dailyRemaining, limit: quota.dailyLimit, reset: quota.dailyResetsAt)
                allowance("本月", remaining: quota.monthlyRemaining, limit: quota.monthlyLimit, reset: quota.monthlyResetsAt)
            } else if failed {
                Button { Task { await load() } } label: { Label("暂时无法读取用量，点此重试", systemImage: "arrow.clockwise") }
                    .buttonStyle(.spotterTextPress).font(.subheadline)
            } else if config != nil {
                Text("AI 教练当前不可用。").font(.subheadline).foregroundStyle(SpotterPalette.muted)
            } else {
                ProgressView("正在读取用量").font(.subheadline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .task { await load() }
    }

    private func allowance(_ label: String, remaining: Int, limit: Int, reset: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                Spacer()
                Text("剩余 \(remaining.formatted()) / \(limit.formatted()) 条")
                    .fontWeight(.semibold).monospacedDigit()
            }.font(.subheadline)
            ProgressView(value: Double(limit - remaining), total: Double(max(1, limit))).tint(SpotterPalette.accent)
            // 服务器的时间带毫秒，默认格式读不出来。
            if let time = (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(reset))
                ?? ISO8601DateFormatter().date(from: reset) {
                Text("重置于 \(time.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(SpotterPalette.muted)
            }
        }
    }

    private func load() async {
        failed = false
        do { config = try await api.spotterRead("/api/ai-coach", as: Config.self) }
        catch { if !Task.isCancelled { failed = true } }
    }
}

private struct NativeTimerPreferences: View {
    @AppStorage(NativePreferenceKey.defaultRest) private var rest = 30
    @AppStorage(NativePreferenceKey.restSound) private var sound = false
    @AppStorage(NativePreferenceKey.restHaptics) private var haptics = false
    @AppStorage(NativePreferenceKey.keepAwake) private var keepAwake = false
    @AppStorage(NativeTrainingNotifications.restPreference) private var backgroundRestAlerts = false
    @AppStorage(NativeTrainingNotifications.liveActivityPreference) private var showsTrainingLiveActivity = true
    @Environment(\.openURL) private var openURL
    @State private var askingForNotifications = false
    @State private var notificationDenied = false
    var sync: NativeAccountPreferences?

    var body: some View {
        SecondaryGroup(title: "组间休息") {
            Stepper("默认休息 · \(rest) 秒", value: Binding(get: { rest }, set: { value in
                rest = value
                sync?.save(rest: value)
            }), in: 0...600, step: 5).padding(13)
            Divider()
            NativeSettingToggle(title: "提示声音", detail: "组间休息倒数结束后响一声。「锁屏时提醒」是否出声或振动，也由这个开关决定。", value: $sound)
            Divider()
            NativeSettingToggle(title: "提示触感", detail: "训练页面打开时，组间休息倒数结束后振动。", value: $haptics)
            Divider()
            NativeSettingToggle(title: "锁屏时提醒", detail: "App 进入后台或锁屏后，在组间休息结束时发送系统通知。要让通知出声或振动，请同时打开「提示声音」。", value: Binding(
                get: { backgroundRestAlerts },
                set: { value in
                    if value { Task { await requestRestNotifications() } }
                    else { backgroundRestAlerts = false; notificationDenied = false }
                }
            ))
            .disabled(askingForNotifications)
            if notificationDenied, let url = URL(string: UIApplication.openSettingsURLString) {
                Button { openURL(url) } label: {
                    SecondaryRow(title: "打开 iPhone 设置", detail: "允许通知后，再开启锁屏提醒。", icon: "bell.slash")
                }.buttonStyle(.spotterPress)
            }
        }
        SecondaryGroup(title: "训练计时") {
            NativeSettingToggle(title: "训练时保持常亮", detail: "训练页面打开且计时进行时延缓自动锁屏。", value: $keepAwake)
            if #available(iOS 16.1, *) {
                Divider()
                NativeSettingToggle(title: "锁屏实时训练", detail: "在锁屏和灵动岛显示下一组、完成组数和休息倒计时。离开训练搭子后，灵动岛才会出现。", value: $showsTrainingLiveActivity)
                if showsTrainingLiveActivity { NativeLiveActivityStatus(manager: .shared) }
            }
        }
    }

    private func requestRestNotifications() async {
        guard !askingForNotifications else { return }
        askingForNotifications = true
        let allowed = await NativeTrainingNotifications.shared.enable()
        backgroundRestAlerts = allowed
        notificationDenied = !allowed
        askingForNotifications = false
    }
}

@available(iOS 16.1, *)
private struct NativeLiveActivityStatus: View {
    @ObservedObject var manager: NativeTrainingLiveActivity
    @Environment(\.openURL) private var openURL

    var body: some View {
        if !manager.systemEnabled {
            Divider()
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            } label: {
                SecondaryRow(title: "打开 iPhone 设置", detail: "iPhone 已关闭训练搭子的实时活动。在设置里打开「实时活动」后，锁屏和灵动岛才会显示训练。", icon: "bolt.slash")
            }.buttonStyle(.spotterPress)
        } else if manager.dismissedCurrentWorkout {
            Divider()
            Button { manager.showCurrentWorkoutAgain() } label: {
                SecondaryRow(title: "重新显示本次训练", detail: "本次训练的实时活动已从锁屏移除。点按后会重新显示在锁屏和灵动岛。", icon: "arrow.clockwise")
            }.buttonStyle(.spotterPress)
        } else if let problem = manager.requestProblem {
            Divider()
            SecondaryRow(title: "实时活动没有开始", detail: problem, icon: "exclamationmark.triangle", accessory: nil)
        }
    }
}

private struct NativeTrainingReminderSettings: View {
    @AppStorage private var enabled: Bool
    @AppStorage private var minute: Int
    @State private var showPreview = false
    @State private var permissionMessage: String?
    @State private var permissionConfirmed = false
    @Environment(\.openURL) private var openURL

    init(owner: String) {
        _enabled = AppStorage(wrappedValue: false, NativePreferenceKey.reminderKey(owner, field: "enabled"))
        _minute = AppStorage(wrappedValue: 18 * 60, NativePreferenceKey.reminderKey(owner, field: "minute"))
    }

    private var time: Binding<Date> {
        Binding(get: {
            Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date()) ?? Date()
        }, set: { value in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: value)
            minute = (parts.hour ?? 18) * 60 + (parts.minute ?? 0)
        })
    }

    var body: some View {
        SecondaryGroup {
            NativeSettingToggle(title: "每日训练提醒", detail: "按已排训练发送提醒，锁屏时也可收到。", value: Binding(
                get: { enabled },
                set: { value in
                    if value { Task { await requestNotifications() } }
                    else { enabled = false; permissionMessage = nil; permissionConfirmed = false }
                }
            ))
            Divider()
            DatePicker("提醒时间", selection: time, displayedComponents: .hourAndMinute).padding(13).disabled(!enabled)
            if enabled {
                Divider()
                Button("检查系统通知权限") { Task { await requestNotifications(); permissionConfirmed = enabled } }
                    .buttonStyle(.spotterTextPress).padding(.horizontal, 13)
                if permissionConfirmed {
                    Text("系统通知已允许。有训练安排的日子会在上面的时间提醒。")
                        .font(.footnote).foregroundStyle(SpotterPalette.muted)
                        .padding(.horizontal, 13).padding(.bottom, 13)
                }
            }
            if let permissionMessage {
                Text(permissionMessage).font(.footnote).foregroundStyle(SpotterPalette.muted).padding(.horizontal, 13)
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    Button("打开 iPhone 设置") { openURL(url) }.buttonStyle(.spotterTextPress).padding(.horizontal, 13)
                }
            }
            Divider()
            Button { showPreview = true } label: {
                SecondaryRow(title: "试试提醒", icon: "bell.badge", accessory: nil)
            }.buttonStyle(.spotterPress)
        }
        .alert("训练提醒", isPresented: $showPreview) { Button("好", role: .cancel) {} } message: {
            Text(NativePreferenceKey.reminderTitle)
        }
    }

    private func requestNotifications() async {
        if await NativeTrainingNotifications.shared.enable() {
            enabled = true
            permissionMessage = nil
        } else {
            enabled = false
            permissionMessage = "系统通知未开启。可以在 iPhone 设置中选取训练搭子并允许通知。"
        }
    }
}

private struct NativeUnitsPreferences: View {
    @AppStorage(NativePreferenceKey.unit) private var unit = "kg"
    @AppStorage(NativePreferenceKey.exerciseLanguage) private var language = "zh"
    @AppStorage(NativePreferenceKey.oneRepMax) private var oneRepMax = "epley"
    var sync: NativeAccountPreferences?

    var body: some View {
        SecondaryGroup {
            SpotterMenuPicker("新动作的重量单位", selection: Binding(get: { unit }, set: { value in
                unit = value
                sync?.save(unit: value)
            }), options: [("kg", "千克（kg）"), ("lb", "磅（lb）")]).padding(9)
            Divider()
            SpotterMenuPicker("动作库名称", selection: $language, options: [("zh", "中文"), ("en", "English"), ("both", "中英文")]).padding(9)
            Divider()
            SpotterMenuPicker("1RM 估算方式", selection: $oneRepMax, options: [("epley", "Epley"), ("brzycki", "Brzycki")]).padding(9)
        }
        SecondaryNotice(message: "切换单位只影响新添加的动作。训练容量和统计会统一换算为 kg。")
    }
}

private struct NativeEquipmentPreferences: View {
    @AppStorage(NativeGymPreferences.storageKey) private var saved = Data()
    @AppStorage(NativePreferenceKey.equipment) private var legacy = ""
    @State private var name = ""
    var sync: NativeAccountPreferences?

    private var preferences: NativeGymPreferences { .read(saved, legacy: legacy) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                gymPicker
                NativeGymEquipmentGrid(preferences: preferences, toggle: { key in update { $0.toggle(key) } },
                                       toggleAll: { update { $0.toggleAll() } })
                Text("器械配置随账号同步。配置留空时显示所有器械。")
                    .font(.footnote).foregroundStyle(SpotterPalette.muted).padding(.horizontal, 12)
            }.secondaryPage()
        }
        .background(SpotterPalette.background.ignoresSafeArea())
        .navigationTitle("器械")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }

    private var gymPicker: some View {
        SecondaryGroup(title: "健身房") {
            SpotterMenuPicker("当前器械配置", selection: Binding(get: { preferences.gym.id }, set: { id in
                update { $0.select(id) }
            }), options: preferences.profiles.map { ($0.id, $0.name) }).padding(9)
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("添加健身房").font(.subheadline.weight(.bold))
                HStack(spacing: 9) {
                    TextField("名称", text: $name)
                        .onChange(of: name) { name = $0.limited(toUTF16: 40) }
                        .padding(.horizontal, 10)
                        .frame(minHeight: 37)
                        .secondaryCard(radius: 10)
                        .submitLabel(.done)
                        .onSubmit(add)
                        .accessibilityLabel("健身房名称")
                    Button("添加", action: add)
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(!preferences.canAdd(name))
                        .opacity(preferences.canAdd(name) ? 1 : 0.5)
                }
            }.padding(13)
        }
    }

    private func add() {
        var next = preferences
        guard next.add(name), let data = try? JSONEncoder().encode(next) else { return }
        saved = data
        sync?.save(gyms: next)
        name = ""
    }

    private func update(_ change: (inout NativeGymPreferences) -> Void) {
        var next = preferences
        change(&next)
        if let data = try? JSONEncoder().encode(next) { saved = data; sync?.save(gyms: next) }
    }
}

struct NativeGymEquipmentGrid: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let preferences: NativeGymPreferences
    var toggle: (String) -> Void
    var toggleAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("可用器械").font(.caption.weight(.semibold)).foregroundStyle(SpotterPalette.muted)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(preferences.allSelected ? "清空" : "全选", action: toggleAll)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(SpotterPalette.accent)
                    .buttonStyle(.spotterTextPress)
                    .accessibilityLabel(preferences.allSelected ? "清空器械" : "全选器械")
            }.padding(.horizontal, 12)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading),
                                     count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 0) {
                ForEach(NativeGymPreferences.equipment) { option in
                    let selected = preferences.gym.gear.contains(option.id)
                    Button { toggle(option.id) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: selected ? "checkmark.square.fill" : "square")
                                .font(.system(size: 20))
                                .foregroundStyle(selected ? SpotterPalette.accent : SpotterPalette.muted)
                                .accessibilityHidden(true)
                            Text(option.label).font(.subheadline).foregroundStyle(SpotterPalette.ink)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.spotterPress)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 13).padding(.vertical, 6).secondaryCard()
        }
    }
}

private struct NativeAppearancePreferences: View {
    @AppStorage(SpotterTheme.storageKey) private var theme: SpotterTheme = .light
    @AppStorage(SpotterAccent.storageKey) private var accent: SpotterAccent = .lime
    @AppStorage(NativePreferenceKey.largerText) private var largerText = false
    @AppStorage(NativePreferenceKey.reduceMotion) private var reduceMotion = false

    var body: some View {
        SecondaryGroup {
            SpotterMenuPicker("主题", selection: $theme, options: SpotterTheme.allCases.map { ($0, $0.title) })
                .accessibilityIdentifier("spotter-theme-picker")
                .padding(9)
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                Text("强调色").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                    ForEach(SpotterAccent.allCases) { choice in
                        Button { accent = choice } label: {
                            VStack(spacing: 5) {
                                ZStack {
                                    Circle().fill(choice.fill)
                                    if accent == choice {
                                        Image(systemName: "checkmark").font(.caption.weight(.bold))
                                            .foregroundStyle(SpotterPalette.deep)
                                    }
                                }
                                .frame(width: 28, height: 28)
                                .accessibilityHidden(true)
                                Text(choice.title).font(.caption.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.75)
                            }
                            .frame(maxWidth: .infinity, minHeight: 57)
                            .foregroundStyle(SpotterPalette.ink)
                        }
                        .buttonStyle(SpotterChoiceStyle(selected: accent == choice, horizontalPadding: 2))
                        .accessibilityAddTraits(accent == choice ? .isSelected : [])
                        .accessibilityIdentifier("spotter-appearance-\(choice.rawValue)")
                    }
                }

            }.padding(13)
            Divider()
            NativeSettingToggle(title: "加大文字", detail: "放大 App 里的文字，训练页面也会跟着变大。", value: $largerText)
            Divider()
            NativeSettingToggle(title: "减少动画", detail: "减少应用内的界面过渡。", value: $reduceMotion)
        }
    }
}

private struct NativeModulePreferences: View {
    @AppStorage(NativePreferenceKey.friendsTab) private var friends = true
    @AppStorage(NativePreferenceKey.coachingEntry) private var coaching = false
    @AppStorage(NativePreferenceKey.nutritionModule) private var nutrition = true
    @AppStorage(NativePreferenceKey.weeklyCheckins) private var checkins = true
    @AppStorage(NativePreferenceKey.planShortcut) private var plans = true
    @AppStorage(NativePreferenceKey.officialTemplates) private var official = true

    var body: some View {
        SecondaryGroup {
            NativeSettingToggle(title: "好友入口", detail: "在底栏和今日页显示好友与搭子。", value: $friends)
            Divider()
            NativeSettingToggle(title: "教练与学员入口", detail: "在好友页的「找搭子」旁显示。", value: $coaching)
            Divider()
            NativeSettingToggle(title: "今日饮食", detail: "在今日页显示饮食记录。", value: $nutrition)
            Divider()
            NativeSettingToggle(title: "每周打卡", detail: "在今日页显示本周训练打卡。", value: $checkins)
            Divider()
            NativeSettingToggle(title: "计划快捷入口", detail: "在今日页显示添加计划快捷入口。", value: $plans)
            Divider()
            NativeSettingToggle(title: "官方模板", detail: "在训练页显示官方每周训练模板。", value: $official)
        }
    }
}

private struct NativeBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .commaSeparatedText] }
    let bytes: Data

    init(bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.bytes = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: bytes) }
}

@MainActor
private struct NativeBackupSettings: View {
    let api: NativeAPI
    let owner: String
    let didImport: @MainActor () async -> Void

    @State private var scope = Scope.all
    @State private var format = Format.json
    @State private var exportDocument: NativeBackupDocument?
    @State private var exportType = UTType.json
    @State private var filename = "spotter"
    @State private var isExporting = false
    @State private var isImporting = false
    @State private var showRestore = false
    @State private var selectedFile: NativeBackupFile?
    @State private var preview: String?
    @State private var notice: String?
    @State private var warning = false
    @State private var busy = false
    @State private var progress: String?

    private enum Scope: String, CaseIterable {
        case all, training, nutrition, body, templates
        var name: String {
            switch self {
            case .all: return "全部数据"
            case .training: return "训练资料"
            case .nutrition: return "饮食记录"
            case .body: return "身体数据"
            case .templates: return "训练模板"
            }
        }
        var supportsCSV: Bool { self == .training || self == .body }
    }

    private enum Format: String, CaseIterable {
        case json, csv
        var type: UTType { self == .json ? .json : .commaSeparatedText }
    }

    private struct RestoreResult: Decodable { let added: Int; let skipped: Int }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SecondaryGroup(title: "导出备份") {
                SpotterMenuPicker("数据范围", selection: $scope, options: Scope.allCases.map { ($0, $0.name) }).padding(9)
                Divider()
                SpotterMenuPicker("文件格式", selection: $format,
                                  options: Format.allCases.filter { $0 == .json || scope.supportsCSV }.map { ($0, $0.rawValue.uppercased()) }).padding(9)
                Divider()
                Button { Task { await export() } } label: { SecondaryRow(title: "保存备份文件", icon: "square.and.arrow.up") }
                    .buttonStyle(.spotterPress).disabled(busy)
            }
            Text("备份不包含训练周期、编排偏好、手表训练摘要和自己上传的动作动图。固定模版、收藏的食物和记住的条码只保存在这台 iPhone，也不在备份里。周期可以在「训练周期」里打开后逐个导出，文件会带上编排偏好。已排入日历的训练包含在备份里。")
                .font(.caption).foregroundStyle(SpotterPalette.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            SecondaryGroup(title: "恢复备份") {
                Button { isImporting = true } label: {
                    SecondaryRow(title: "选择 Spotter JSON 备份", detail: "补上当前账号里缺少的记录，已有记录保留。", icon: "square.and.arrow.down")
                }.buttonStyle(.spotterPress).disabled(busy)
            }
            if let progress { ProgressView(progress).font(.footnote).frame(maxWidth: .infinity) }
            if let notice { SecondaryNotice(message: notice, warning: warning) }
        }
        .onChange(of: scope) { value in if !value.supportsCSV { format = .json } }
        .fileExporter(isPresented: $isExporting, document: exportDocument, contentType: exportType, defaultFilename: filename) { result in
            switch result {
            case .success: report("备份文件已保存。")
            case .failure(let error): report(error.localizedDescription, failed: true)
            }
            exportDocument = nil
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
            Task { await loadFile(result) }
        }
        .confirmationDialog("恢复到当前账号？", isPresented: $showRestore, titleVisibility: .visible) {
            Button("恢复备份") { Task { await restore() } }
            Button("取消", role: .cancel) { selectedFile = nil }
        } message: { Text(preview ?? "") }
    }

    private func report(_ message: String, failed: Bool = false) { notice = message; warning = failed }

    private func export() async {
        guard !busy else { return }
        let chosenScope = scope
        let chosenFormat = format
        busy = true
        defer { busy = false }
        do {
            let bytes = try await api.request(dataPath([URLQueryItem(name: "scope", value: chosenScope.rawValue), URLQueryItem(name: "format", value: chosenFormat.rawValue)]))
            exportDocument = NativeBackupDocument(bytes: bytes)
            exportType = chosenFormat.type
            filename = "spotter-\(chosenScope.rawValue)-\(spotterDay())"
            isExporting = true
        } catch { report(error.localizedDescription, failed: true) }
    }

    private func dataPath(_ items: [URLQueryItem] = []) throws -> String {
        var components = URLComponents()
        components.path = "/api/data"
        components.queryItems = items + [URLQueryItem(name: "expectedOwner", value: owner)]
        guard let path = components.string else { throw URLError(.badURL) }
        return path
    }

    private func loadFile(_ result: Result<URL, Error>) async {
        do {
            let url = try result.get()
            let file = try await Task.detached(priority: .userInitiated) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
                guard let size, size <= NativeBackupFile.sizeLimit else { throw CocoaError(.fileReadTooLarge) }
                let data = try Data(contentsOf: url)
                guard data.count <= NativeBackupFile.sizeLimit else { throw CocoaError(.fileReadTooLarge) }
                return try NativeBackupFile(data)
            }.value
            selectedFile = file
            preview = "\(file.training) 条训练、\(file.library) 条个人资料、\(file.heart) 条心率记录。已有记录保留，备份之后删除过的计划会恢复。"
            showRestore = true
        } catch let error as CocoaError where error.code == .userCancelled {
        } catch { report("无法读取 Spotter 备份。请选择 50 MB 以内的 Spotter JSON 文件。", failed: true) }
    }

    private func restore() async {
        guard !busy, let selectedFile else { return }
        busy = true
        notice = nil
        defer { busy = false; progress = nil; self.selectedFile = nil }
        var added = 0, skipped = 0, done = 0
        do {
            let path = try dataPath()
            for part in selectedFile.parts {
                progress = selectedFile.parts.count > 1 ? "正在恢复第 \(done + 1) / \(selectedFile.parts.count) 部分…" : "正在恢复…"
                let result = try JSONDecoder().decode(RestoreResult.self, from: try await api.request(path, method: "POST", json: part))
                added += result.added
                skipped += result.skipped
                done += 1
            }
            report("已恢复 \(added) 条，跳过 \(skipped) 条已有或不匹配的记录。")
        } catch {
            report(error.localizedDescription + (done > 0 ? " 已恢复 \(added) 条，再选一次这个文件会接着处理，不会重复。" : ""), failed: true)
        }
        if done > 0 { await didImport() }
    }
}
