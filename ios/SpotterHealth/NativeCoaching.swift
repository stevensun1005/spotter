import SwiftUI

private struct CoachingRelationship: Decodable, Identifiable {
    let id: String
    let coachId: String
    let coachName: String
    let studentId: String
    let studentName: String
    let shareDetails: Bool
}

private struct CoachingAssignmentRow: Decodable, Identifiable {
    let id: String
    let title: String
    let note: String
    let coachName: String
    let studentName: String
    let viewerRole: String
    let startDate: String
    let sessionCount: Int
    let status: String
    /// 旧服务端不返回它。
    let relationshipActive: Bool?
    /// 只有已接受、关系还在的计划才有。旧服务端不返回它。
    let progress: Progress?

    struct Progress: Decodable { let total: Int; let completed: Int; let inProgress: Int }

    var progressLabel: String {
        guard status == "accepted", let progress, progress.total > 0 else { return "" }
        let active = progress.inProgress > 0 ? "，进行中 \(progress.inProgress) 堂" : ""
        return " · 已完成 \(progress.completed) / \(progress.total) 堂" + active
    }

    /// 关系结束后，还没确认的计划不能再接收。
    var isPending: Bool { status == "pending" && relationshipActive != false }

    var statusLabel: String {
        if status == "pending", relationshipActive == false { return "教练关系已结束" }
        return switch status {
        case "pending": "待确认"
        case "accepted": "已加入日程"
        case "declined": "已婉拒"
        case "cancelled": "已撤回"
        default: "状态待同步"
        }
    }
}

private struct CoachingPlanSource: Decodable, Identifiable {
    let id: String
    let title: String
    let kind: String
    let sessionCount: Int
    let expectedHash: String?
    var key: String { kind + ":" + id }
}

private struct CoachingHomeData: Decodable {
    let viewerId: String
    let links: [CoachingRelationship]
    let assignments: [CoachingAssignmentRow]
    let sources: [CoachingPlanSource]
}

private struct CoachingInviteData: Decodable {
    struct Invite: Decodable {
        let code: String
    }
    let invite: Invite
}

private struct CoachingInviteReview: Decodable {
    let coachName: String
}

private struct CoachingSourceResponse: Decodable {
    let source: CoachingPlanSource
}

private struct CoachingAssignmentPreview: Decodable, Identifiable {
    struct Preview: Decodable {
        struct Item: Decodable, Identifiable {
            let id: String
            let title: String
            let date: String
            let reason: String
        }
        let revision: String
        let token: String
        let items: [Item]
    }
    let assignment: CoachingAssignmentRow
    let preview: Preview
    var id: String { assignment.id }
}

@MainActor
struct NativeCoachingView: View {
    @Environment(\.spotterInteractionMotion) private var motion
    let api: NativeAPI
    let owner: String
    @State private var home: CoachingHomeData?
    @State private var isBusy = false
    @State private var notice: String?
    @State private var failure: String?
    @State private var inviteCode: String?
    @State private var receivedCode = ""
    @State private var reviewedCode: String?
    @State private var inviteReview: CoachingInviteReview?
    @State private var student = ""
    @State private var sourceKey = ""
    @State private var start = Date.now
    @State private var attempt = SendAttempt()
    @State private var assignmentPreview: CoachingAssignmentPreview?
    @State private var disconnecting: CoachingRelationship?
    @State private var answering: CoachingAssignmentRow?

    private struct SendAttempt {
        var fields: [String] = []
        var id = UUID().uuidString.lowercased()

        mutating func identifier(for fields: [String]) -> String {
            if self.fields != fields { self = SendAttempt(fields: fields) }
            return id
        }
    }

    private let endpoint = "/api/coaching"
    private var students: [CoachingRelationship] { home?.links.filter { $0.coachId == owner } ?? [] }
    private var sources: [CoachingPlanSource] { home?.sources ?? [] }
    private var normalizedCode: String { receivedCode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    var body: some View {
        List {
            if home == nil, let failure {
                Section {
                    Text(failure).foregroundStyle(SpotterPalette.danger)
                    Button("重新读取") { Task { await reload() } }
                }
            }
            if isBusy { ProgressView("正在同步") }
            if let home {
                relationships(home.links)
                invitations
                if !students.isEmpty { assignmentForm }
                assignments(home.assignments)
            }
        }
        // 「发给学员」「婉拒」在列表靠下的位置，结果固定在顶部才看得到。
        .safeAreaInset(edge: .top, spacing: 0) {
            if notice != nil || home != nil && failure != nil {
                // 已经发出、只是随后重读失败时，两句都要看到，免得再发一次。
                VStack(alignment: .leading, spacing: 4) {
                    if let notice { Text(notice).foregroundStyle(SpotterPalette.ink) }
                    if home != nil, let failure { Text(failure).foregroundStyle(SpotterPalette.danger) }
                }
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(.bar)
            }
        }
        .navigationTitle("教练与学员")
        .animation(motion, value: inviteReview != nil)
        .animation(motion, value: inviteCode != nil)
        .task(id: owner) { await reload() }
        .refreshable { await reload() }
        .alert("断开教练关系？", isPresented: Binding(get: { disconnecting != nil }, set: { if !$0 { disconnecting = nil } }),
               presenting: disconnecting) { link in
            Button("断开", role: .destructive) {
                Task {
                    await mutate({
                        _ = try await api.spotterSend(endpoint, body: ["action": "disconnect", "linkId": link.id])
                    }, success: "教练关系已断开。")
                }
            }
            Button("继续保持连接", role: .cancel) { }
        } message: { link in
            Text("断开与「\(link.coachId == owner ? link.studentName : link.coachName)」的关系后，不能再下发新的计划，教练也不能再查看完成记录。已经接收的计划和训练历史保留在学员账号。")
        }
        .alert(answering?.viewerRole == "coach" ? "撤回这份计划？" : "婉拒这份计划？",
               isPresented: Binding(get: { answering != nil }, set: { if !$0 { answering = nil } }), presenting: answering) { item in
            let withdraws = item.viewerRole == "coach"
            Button(withdraws ? "撤回" : "婉拒", role: .destructive) {
                Task {
                    await mutate({
                        _ = try await api.spotterSend(endpoint, body: ["action": withdraws ? "cancel" : "decline", "assignmentId": item.id])
                    }, success: withdraws ? "已撤回「\(item.title)」。" : "已婉拒「\(item.title)」。")
                }
            }
            Button("取消", role: .cancel) { }
        } message: { item in
            Text(item.viewerRole == "coach" ? "撤回后，学员不能再接收「\(item.title)」。" : "婉拒后，「\(item.title)」不会加入你的日历。")
        }
        .sheet(item: $assignmentPreview) { review in
            NavigationStack {
                List {
                    Section(review.assignment.title) {
                        ForEach(review.preview.items) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title)
                                Text([item.date, item.reason].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if let failure { Text(failure).foregroundStyle(SpotterPalette.danger) }
                    Button("确认加入训练日程") {
                        Task {
                            await mutate {
                                let data = try await api.spotterSend(endpoint, body: [
                                    "action": "accept", "assignmentId": review.id, "revision": review.preview.revision,
                                    "previewToken": review.preview.token, "confirmed": true
                                ])
                                assignmentPreview = nil
                                notice = acceptedNotice(data)
                            }
                        }
                    }
                    .disabled(isBusy)
                }
                .navigationTitle("核对训练计划")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { assignmentPreview = nil }.disabled(isBusy)
                } }
            }
            .presentationDragIndicator(.visible)
        }
    }

    /// 落在不安排训练的日子上的课，服务器不会写进日程。
    private func acceptedNotice(_ data: Data) -> String {
        guard let counts = try? JSONDecoder().decode(CoachingAcceptResponse.self, from: data).result else { return "已接收训练计划。" }
        let written = counts.added + counts.updated
        if written == 0 { return "没有加入日程：这些日期设为不安排训练。计划保留在「训练周期」里。" }
        return counts.skipped > 0 ? "已加入训练日程 \(written) 堂，跳过 \(counts.skipped) 堂不安排训练的日子。" : "已加入训练日程。"
    }

    private func relationships(_ links: [CoachingRelationship]) -> some View {
        Section("当前关系") {
            if links.isEmpty { Text("还没有教练或学员。").foregroundStyle(.secondary) }
            ForEach(links) { link in
                if link.coachId == owner {
                    HStack {
                        HStack {
                            NativePersonAvatar(id: link.studentId, name: link.studentName, size: 30)
                            Text(link.studentName)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("学员 \(link.studentName)")
                        Spacer(minLength: 8)
                        disconnectButton(link, name: link.studentName)
                    }
                } else if link.studentId == owner {
                    Toggle(isOn: Binding(get: { link.shareDetails }, set: { value in
                        Task {
                            await mutate {
                                try await api.spotterSend(endpoint, body: [
                                    "action": "sharing", "linkId": link.id, "shareDetails": value
                                ])
                            }
                        }
                    })) {
                        HStack {
                            NativePersonAvatar(id: link.coachId, name: link.coachName, size: 30)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("教练 \(link.coachName)")
                                Text("分享已分配训练的实际组数与记录").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }.disabled(isBusy)
                    disconnectButton(link, name: link.coachName)
                }
            }
        }
    }

    private func disconnectButton(_ link: CoachingRelationship, name: String) -> some View {
        Button("断开教练关系", role: .destructive) { disconnecting = link }
            .font(.subheadline).buttonStyle(.borderless).foregroundStyle(SpotterPalette.danger)
            .frame(minHeight: 44).contentShape(Rectangle())
            .disabled(isBusy).accessibilityLabel("断开与\(name)的教练关系")
    }

    private var invitations: some View {
        Section {
            Button("生成学员邀请码") {
                Task {
                    await mutate {
                        let data = try await api.spotterSend(endpoint, body: ["action": "invite"])
                        inviteCode = try JSONDecoder().decode(CoachingInviteData.self, from: data).invite.code
                    }
                }
            }.disabled(isBusy)
            if let inviteCode { ShareLink(item: inviteCode) { Label("分享一次性邀请码", systemImage: "square.and.arrow.up") } }
            TextField("教练发给你的邀请码", text: $receivedCode)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("检查邀请码") {
                let code = normalizedCode
                Task {
                    await mutate {
                        let data = try await api.spotterSend(endpoint, body: ["action": "inspectInvite", "code": code])
                        inviteReview = try JSONDecoder().decode(CoachingInviteReview.self, from: data)
                        reviewedCode = code
                    }
                }
            }.disabled(isBusy || normalizedCode.count != 64)
            if let inviteReview, let reviewedCode, reviewedCode == normalizedCode {
                Button("确认成为 \(inviteReview.coachName) 的学员") {
                    Task {
                        await mutate({
                            try await api.spotterSend(endpoint, body: [
                                "action": "join", "code": reviewedCode, "confirmed": true, "shareDetails": false
                            ])
                            receivedCode = ""
                            self.inviteReview = nil
                        }, success: "已建立教练关系。")
                    }
                }.disabled(isBusy)
                Text("连接后，教练能看到他发给你的训练有没有完成。实际组数和重量默认不分享，可以在「当前关系」里打开。其他训练、心率、身体和饮食记录不会分享。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text("建立关系")
        } footer: {
            Text("邀请码 24 小时内有效，只能由一位学员使用，离开本页后不再显示。重新生成会停用之前的邀请码。")
        }
    }

    private var assignmentForm: some View {
        Section("发训练计划") {
            if sources.isEmpty {
                Text("先在训练中保存一份计划。").foregroundStyle(.secondary)
            } else {
                SpotterMenuPicker("学员", selection: $student,
                                  options: [("", "选择学员")] + students.map { ($0.id, $0.studentName) })
                SpotterMenuPicker("已有计划", selection: $sourceKey,
                                  options: [("", "选择计划")] + sources.map { ($0.key, "\($0.title) · \($0.sessionCount) 堂") })
                DatePicker("开始日期", selection: $start, displayedComponents: .date)
                Button("发给学员") {
                    guard let source = sources.first(where: { $0.key == sourceKey }),
                          students.contains(where: { $0.id == student }) else { return }
                    let linkId = student
                    let day = spotterDay(start)
                    Task {
                        await mutate({
                            var components = URLComponents()
                            components.queryItems = [
                                URLQueryItem(name: "sourceKind", value: source.kind),
                                URLQueryItem(name: "sourceId", value: source.id)
                            ]
                            let path = endpoint + "?" + (components.percentEncodedQuery ?? "")
                            let response = try await api.spotterRead(path, as: CoachingSourceResponse.self)
                            guard let hash = response.source.expectedHash else { throw CoachingViewError.invalidSource }
                            let requestId = attempt.identifier(for: [linkId, source.key, day, hash])
                            try await api.spotterSend(endpoint, body: [
                                "action": "send", "linkId": linkId, "requestId": requestId, "startDate": day,
                                "source": ["id": source.id, "kind": source.kind, "expectedHash": hash]
                            ])
                            attempt = SendAttempt()
                        }, success: "已发给学员，等待对方确认。")
                    }
                }.disabled(isBusy || student.isEmpty || sourceKey.isEmpty)
            }
        }
    }

    private func assignments(_ values: [CoachingAssignmentRow]) -> some View {
        Section("计划记录") {
            if values.isEmpty { Text("还没有收到或发出的训练计划。").foregroundStyle(.secondary) }
            ForEach(values) { item in
                VStack(alignment: .leading, spacing: 7) {
                    Text(item.title).font(.headline)
                    Text("\(item.viewerRole == "student" ? item.coachName : item.studentName) · \(item.startDate) · \(item.sessionCount) 堂 · \(item.statusLabel)\(item.progressLabel)")
                        .font(.caption).foregroundStyle(.secondary)
                    if !item.note.isEmpty { Text(item.note).font(.subheadline) }
                    if item.viewerRole == "student", item.isPending {
                        Button("预览并接受") {
                            Task {
                                await mutate({
                                    let data = try await api.spotterSend(endpoint, body: ["action": "preview", "assignmentId": item.id])
                                    assignmentPreview = try JSONDecoder().decode(CoachingAssignmentPreview.self, from: data)
                                }, refresh: false)
                            }
                        }.buttonStyle(.spotterControl).disabled(isBusy)
                    }
                    if item.isPending {
                        Button(item.viewerRole == "coach" ? "撤回" : "婉拒", role: .destructive) { answering = item }
                            .font(.subheadline).buttonStyle(.borderless).foregroundStyle(SpotterPalette.danger)
                            .frame(minHeight: 44).contentShape(Rectangle()).disabled(isBusy)
                            .accessibilityLabel((item.viewerRole == "coach" ? "撤回" : "婉拒") + "「\(item.title)」")
                    }
                }
            }
        }
    }

    private func loadHome() async throws {
        let result = try await api.spotterRead(endpoint, as: CoachingHomeData.self)
        guard result.viewerId == owner else {
            home = nil
            throw CoachingViewError.accountChanged
        }
        home = result
    }

    private func reload() async {
        await mutate({ try await loadHome() }, refresh: false)
    }

    private func mutate(_ action: () async throws -> Void, success: String? = nil, refresh: Bool = true) async {
        guard !isBusy else { return }
        isBusy = true
        failure = nil
        notice = nil
        defer { isBusy = false }
        do {
            try await action()
            if let success { notice = success }
            if refresh { try await loadHome() }
        } catch is CancellationError {
            return
        } catch {
            failure = (error as? LocalizedError)?.errorDescription ?? "教练功能暂时无法同步。请检查网络后重试。"
            // 对方已先处理时服务端会拒绝，读一次最新状态，页面不再停在旧按钮上。
            let refused = [403, 404, 409].contains((error as? NativeAPIError)?.statusCode ?? 0)
            if refresh || refused, !(error is URLError) { try? await loadHome() }
        }
    }
}

private struct CoachingAcceptResponse: Decodable {
    struct Counts: Decodable { let added: Int; let updated: Int; let skipped: Int }
    let result: Counts
}

private enum CoachingViewError: LocalizedError {
    case accountChanged
    case invalidSource

    var errorDescription: String? {
        switch self {
        case .accountChanged: "登录账号已切换，请重新打开教练与学员。"
        case .invalidSource: "此计划暂时无法发送，请重新选择。"
        }
    }
}
