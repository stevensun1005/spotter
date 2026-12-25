import HealthKit
import SwiftUI
import WatchConnectivity

@available(iOS 17.0, *)
@MainActor
final class NativeWatchHeartRate: NSObject, ObservableObject {
    enum Connection: Equatable {
        case idle, connecting, measuring, paused, disconnected, permissionRequired, unavailable

        var detail: String {
            switch self {
            case .idle: return "手表上记录组次、查看心率"
            case .connecting: return "连接中，请查看手表"
            case .measuring: return "等待手表心率"
            case .paused: return "训练已暂停"
            case .disconnected: return "手表连接已中断"
            case .permissionRequired: return "请在手表检查健康权限"
            case .unavailable: return "请在手表打开训练搭子后重试"
            }
        }
    }

    static let shared = NativeWatchHeartRate()
    @Published private(set) var connection: Connection = .idle
    @Published private(set) var reading: NativeWatchHeartRateReading?

    private struct Request: Codable {
        let id: UUID
        let startedAt: Date
        let owner: String
        let workoutID: String
    }

    private static let requestKey = "spotter.native.watch.request"

    private let healthStore = HKHealthStore()
    private var context: NativeWatchWorkoutContext?
    private var request: Request?
    private var session: HKWorkoutSession?
    private var lastSampleDate: Date?
    private var timeout: Task<Void, Never>?
    private var listening = false
    private var workoutSnapshot: NativeWatchWorkoutSnapshot?
    private var workoutRevision = 0
    private var workoutCommand: (@MainActor (NativeWatchWorkoutCommand, NativeWatchWorkoutSnapshot) -> NativeWatchWorkoutSnapshot?)?
    private var acknowledgements: [NativeWatchWorkoutAcknowledgement] = []
    private var finishing: UUID?
    private var finishMessage: Data?
    private var mirroredAtLeastOnce = false
    private var trainingCatalog: NativeWatchTrainingCatalog?
    private var publishedCatalog: NativeWatchTrainingCatalog?
    private var startFromWatch: (@MainActor (NativeWatchNearbyLaunch) -> Bool)?
    private var acceptWatchCheckin: (@MainActor (NativeWatchOfflineCheckin) -> Bool)?
    private var deferredCheckins: [UUID: NativeWatchOfflineCheckin] = [:]

    func prepare() {
        guard !listening, HKHealthStore.isHealthDataAvailable() else { return }
        listening = true
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
        // 训练中 App 被系统结束后重新启动：认出手表上仍在进行的训练，否则会让手表停下并丢掉心率和热量。
        if request == nil, let data = UserDefaults.standard.data(forKey: Self.requestKey),
           let saved = try? JSONDecoder().decode(Request.self, from: data),
           Date.now.timeIntervalSince(saved.startedAt) < 86_400 {
            request = saved
            mirroredAtLeastOnce = true
        }
        healthStore.workoutSessionMirroringStartHandler = { [weak self] incoming in
            Task { @MainActor in self?.receiveSession(incoming) }
        }
    }

    func updateTrainingCatalog(_ catalog: NativeWatchTrainingCatalog,
                               start: (@MainActor (NativeWatchNearbyLaunch) -> Bool)? = nil,
                               accept: (@MainActor (NativeWatchOfflineCheckin) -> Bool)? = nil) {
        prepare()
        trainingCatalog = catalog
        startFromWatch = start
        acceptWatchCheckin = accept
        if let binding = catalog.binding {
            for packet in deferredCheckins.values.filter({ $0.binding == binding }) { receiveWatchCheckin(packet) }
        }
        publishTrainingCatalog()
    }

    private func publishTrainingCatalog(force: Bool = false) {
        guard WCSession.isSupported(), let trainingCatalog,
              force || publishedCatalog != trainingCatalog,
              WCSession.default.activationState == .activated, WCSession.default.isPaired,
              WCSession.default.isWatchAppInstalled, let payload = trainingCatalog.encoded() else { return }
        do {
            try WCSession.default.updateApplicationContext([NativeWatchTrainingCatalog.key: payload])
            publishedCatalog = trainingCatalog
        } catch {
            // The activation and watch state callbacks retry the current catalogue.
        }
    }

    private func receiveWatchCheckin(_ packet: NativeWatchOfflineCheckin) {
        guard trainingCatalog?.binding == packet.binding, acceptWatchCheckin?(packet) == true else {
            if deferredCheckins.count < 32 { deferredCheckins[packet.id] = packet }
            return
        }
        deferredCheckins.removeValue(forKey: packet.id)
        let connectivity = WCSession.default
        if connectivity.activationState == .activated, connectivity.isWatchAppInstalled {
            connectivity.transferUserInfo([NativeWatchOfflineCheckin.acceptedKey: packet.id.uuidString])
        }
    }

    func useWorkout(_ context: NativeWatchWorkoutContext?) {
        if let context, let previous = self.context, context.matches(previous) {
            self.context = context
            guard context.isRunning != previous.isRunning, let session else { return }
            if !context.isRunning {
                reading = nil
                connection = .paused
                if session.state == .running { session.pause() }
            } else {
                connection = .measuring
                if session.state == .paused { session.resume() }
            }
        } else {
            let resumes = self.context == nil && context != nil && finishing == nil
                && request?.owner == context?.owner && request?.workoutID == context?.workoutID
            if !resumes, context != nil || finishing == nil { end() }
            self.context = context
            workoutSnapshot = nil
            workoutCommand = nil
            // 手表忽略同一次训练里更小的版本号，重新启动后从更大的数接着数。
            workoutRevision = resumes ? Int(Date.now.timeIntervalSince1970) : 0
            if resumes {
                if let session { receiveSession(session) } else { connection = .disconnected }
            }
        }
    }

    func updateWorkout(context: NativeWatchWorkoutContext?, snapshot: NativeWatchWorkoutSnapshot?,
                       apply: (@MainActor (NativeWatchWorkoutCommand, NativeWatchWorkoutSnapshot) -> NativeWatchWorkoutSnapshot?)? = nil) {
        useWorkout(context)
        guard context != nil else { return }
        workoutCommand = apply
        guard workoutSnapshot != snapshot else { return }
        workoutSnapshot = snapshot
        workoutRevision += 1
        sendWorkout()
    }

    func state(for context: NativeWatchWorkoutContext) -> Connection {
        self.context?.matches(context) == true ? connection : .idle
    }

    func latest(for context: NativeWatchWorkoutContext) -> NativeWatchHeartRateReading? {
        state(for: context) == .measuring ? reading : nil
    }

    func connect(_ context: NativeWatchWorkoutContext, cardio: NativeWorkoutSession.CardioActivity?) {
        connect(context, activity: Self.activityType(for: cardio), location: Self.locationType(for: cardio))
    }

    func connect(_ context: NativeWatchWorkoutContext, activity: HKWorkoutActivityType, location: HKWorkoutSessionLocationType) {
        guard self.context?.matches(context) == true, connection != .connecting, session == nil else { return }
        prepare()
        guard listening else { connection = .unavailable; return }

        let reconnecting = request != nil
        let currentRequest = request ?? Request(id: UUID(), startedAt: .now, owner: context.owner, workoutID: context.workoutID)
        let requestID = currentRequest.id
        request = currentRequest
        if !reconnecting {
            lastSampleDate = nil
            mirroredAtLeastOnce = false
        }
        reading = nil
        connection = .connecting
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(55)) } catch { return }
            guard let self, self.request?.id == requestID, self.session == nil else { return }
            // 重连没成功时手表仍在记录，保留这次请求，等它自己连回来。
            if reconnecting { self.connection = .disconnected }
            else { self.end(showing: .unavailable) }
        }

        let configuration = HKWorkoutConfiguration()
        configuration.activityType = activity
        configuration.locationType = location
        Task { [weak self] in
            guard let self else { return }
            do {
                try await healthStore.startWatchApp(toHandle: configuration)
            } catch {
                guard request?.id == requestID, session == nil else { return }
                if reconnecting { connection = .disconnected }
                else { end(showing: .unavailable) }
            }
        }
    }

    func finishWorkout(context: NativeWatchWorkoutContext, entry: NativeWorkoutEntry, origin: String) {
        guard self.context?.matches(context) == true, context.workoutID == entry.id, mirroredAtLeastOnce, let request,
              let endedAt = entry.endedAt, let message = NativeWatchWorkoutFinishRequest(token: request.id, end: endedAt).encoded(),
              NativeWorkoutHealthSync.shared.expect(token: request.id, origin: origin, owner: context.owner, entry: entry)
        else { return }
        finishing = request.id
        // 训练已经结束，重新启动后不能再认领手表上的这次训练。
        UserDefaults.standard.removeObject(forKey: Self.requestKey)
        finishMessage = message
        sendFinish()
        timeout?.cancel()
        timeout = Task { [weak self] in
            var sent = 0
            // 手表断线后每 30 秒重连一次。结束请求在手表上两分钟内有效，这里等同样久。
            for _ in 0..<40 {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                guard let self, finishing == request.id else { return }
                if finishMessage == nil || sent >= 4 { break }
                if session != nil { sendFinish(); sent += 1 }
            }
            guard let self, finishing == request.id else { return }
            end()
        }
    }

    private func sendFinish() {
        guard let session, let finishMessage else { return }
        session.sendToRemoteWorkoutSession(data: finishMessage) { _, _ in }
    }

    func end(showing status: Connection = .idle) {
        timeout?.cancel()
        timeout = nil
        request = nil
        finishing = nil
        finishMessage = nil
        mirroredAtLeastOnce = false
        UserDefaults.standard.removeObject(forKey: Self.requestKey)
        acknowledgements = []
        lastSampleDate = nil
        reading = nil
        let current = session
        session = nil
        connection = status
        if let current {
            current.delegate = nil
            stop(current)
        }
    }

    private func stop(_ session: HKWorkoutSession) {
        guard session.state != .ended else { return }
        session.sendToRemoteWorkoutSession(data: NativeWatchHeartRatePacket.stop) { _, _ in }
        session.end()
    }

    private func receiveSession(_ incoming: HKWorkoutSession) {
        guard incoming.type == .mirrored else { return }
        guard let request else { stop(incoming); return }
        // HealthKit can replace the mirrored object when the same devices reconnect.
        if let session, session !== incoming { session.delegate = nil }
        session = incoming
        mirroredAtLeastOnce = true
        if finishing == nil { UserDefaults.standard.set(try? JSONEncoder().encode(request), forKey: Self.requestKey) }
        reading = nil
        incoming.delegate = self
        if finishing == request.id { sendFinish(); return }
        guard let context else { return }
        timeout?.cancel()
        timeout = nil
        connection = context.isRunning ? .measuring : .paused
        if context.isRunning, incoming.state == .paused { incoming.resume() }
        if !context.isRunning, incoming.state == .running { incoming.pause() }
        sendWorkout()
    }

    private func handle(_ status: NativeWatchHeartRatePacket.Status) {
        switch status {
        case .running:
            if context?.isRunning == true { connection = .measuring }
            sendWorkout()
        case .paused:
            connection = .paused
            reading = nil
            sendWorkout()
        case .ended: end(showing: .disconnected)
        case .permissionRequired: end(showing: .permissionRequired)
        case .unavailable, .failed: end(showing: .unavailable)
        }
    }

    private func receive(_ packets: [Data], via incoming: HKWorkoutSession) {
        for packet in packets {
            guard session === incoming, let request else { continue }
            if let summary = NativeWatchWorkoutSummaryPacket.decode(packet), finishing == summary.token {
                NativeWorkoutHealthSync.shared.accept(summary)
                finishMessage = nil
                continue
            }
            if finishing != nil { continue }
            guard let message = NativeWatchHeartRatePacket(packet, requestedAt: request.startedAt, after: lastSampleDate) else {
                if let action = NativeWatchWorkoutCommand.decode(packet) { receiveWorkoutCommand(action, requestID: request.id) }
                continue
            }
            switch message {
            case .reading(let reading):
                guard context?.isRunning == true, connection == .measuring else { continue }
                lastSampleDate = reading.measuredAt
                self.reading = reading
            case .status(let status): handle(status)
            }
        }
    }

    private func sendWorkout(acknowledgement: NativeWatchWorkoutAcknowledgement? = nil) {
        guard let session, let request, let workoutSnapshot,
              let data = NativeWatchWorkoutStatePacket(token: request.id, revision: workoutRevision,
                                                       snapshot: workoutSnapshot, acknowledgement: acknowledgement).encoded() else { return }
        session.sendToRemoteWorkoutSession(data: data) { _, _ in }
    }

    private func receiveWorkoutCommand(_ command: NativeWatchWorkoutCommand, requestID: UUID) {
        guard command.token == requestID, let context, let workoutSnapshot else { return }
        if let previous = acknowledgements.first(where: { $0.id == command.id }) {
            sendWorkout(acknowledgement: previous)
            return
        }
        if command.action == .refresh {
            sendWorkout(acknowledgement: .init(id: command.id, applied: true))
            return
        }

        let revision = workoutRevision
        let current = NativeWatchWorkoutStatePacket(token: requestID, revision: revision, snapshot: workoutSnapshot)
        var applied = false
        if current.allows(command), let next = workoutCommand?(command, current.snapshot) {
            // The store may synchronously publish its new state during the callback.
            guard self.context?.matches(context) == true, self.request?.id == requestID else { return }
            useWorkout(.init(owner: context.owner, workoutID: context.workoutID, isRunning: next.runningSinceMilliseconds != nil))
            self.workoutSnapshot = next
            if workoutRevision == revision { workoutRevision += 1 }
            applied = true
        }
        let response = NativeWatchWorkoutAcknowledgement(id: command.id, applied: applied)
        acknowledgements.append(response)
        if acknowledgements.count > 32 { acknowledgements.removeFirst() }
        sendWorkout(acknowledgement: response)
    }
}

@available(iOS 17.0, *)
extension NativeWatchHeartRate {
    fileprivate static func locationType(for cardio: NativeWorkoutSession.CardioActivity?) -> HKWorkoutSessionLocationType {
        switch cardio {
        case .treadmillRunning, .stationaryCycling, .incline, .rowing, .elliptical, .stairClimbing: return .indoor
        case .running, .cycling: return .outdoor
        default: return .unknown
        }
    }

    fileprivate static func activityType(for cardio: NativeWorkoutSession.CardioActivity?) -> HKWorkoutActivityType {
        switch cardio {
        case .walking, .incline: return .walking
        case .running, .treadmillRunning: return .running
        case .cycling, .stationaryCycling: return .cycling
        case .rowing: return .rowing
        case .elliptical: return .elliptical
        case .stairClimbing: return .stairClimbing
        case .swimming: return .swimming
        case .jumpRope: return .jumpRope
        case .hiit: return .highIntensityIntervalTraining
        case .cardio: return .mixedCardio
        case nil: return .traditionalStrengthTraining
        }
    }
}

@available(iOS 17.0, *)
extension NativeWatchHeartRate: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {
        Task { @MainActor in
            guard session === workoutSession else { return }
            switch toState {
            case .running:
                if context?.isRunning == false { workoutSession.pause() }
                else { handle(.running) }
            case .paused:
                // 暂停后马上继续：继续时手表还没停下来，这里补一次。
                if finishing == nil, context?.isRunning == true {
                    if workoutSession.state == .paused { workoutSession.resume() }
                } else { handle(.paused) }
            case .stopped, .ended:
                if finishing == nil { handle(.ended) }
            default: break
            }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in
            if session === workoutSession { end(showing: .unavailable) }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        Task { @MainActor in receive(data, via: workoutSession) }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: Error?) {
        Task { @MainActor in
            guard session === workoutSession else { return }
            workoutSession.delegate = nil
            session = nil
            reading = nil
            // Keep the explicit request scoped to this workout so HealthKit can reconnect.
            connection = .disconnected
        }
    }
}

@available(iOS 17.0, *)
extension NativeWatchHeartRate: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
                             error: Error?) {
        Task { @MainActor in publishTrainingCatalog(force: true) }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in publishTrainingCatalog(force: true) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                             replyHandler: @escaping ([String: Any]) -> Void) {
        guard let data = message[NativeWatchNearbyLaunch.key] as? Data, data.count <= 1_024,
              let request = try? JSONDecoder().decode(NativeWatchNearbyLaunch.self, from: data) else {
            replyHandler(["started": false])
            return
        }
        Task { @MainActor in
            let started = trainingCatalog?.binding == request.binding && (startFromWatch?(request) == true)
            // 后台唤起时还没有载入账号，手表据此改为在表上直接开始。
            replyHandler(["started": started, "ready": trainingCatalog?.binding != nil])
        }
    }

    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        guard file.metadata?[NativeWatchOfflineCheckin.key] != nil,
              let data = try? Data(contentsOf: file.fileURL),
              let packet = NativeWatchOfflineCheckin.decode(data) else { return }
        Task { @MainActor in receiveWatchCheckin(packet) }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let bytes = userInfo[NativeWatchWorkoutSummaryPacket.transferKey] as? Data,
              let packet = NativeWatchWorkoutSummaryPacket.decode(bytes) else { return }
        Task { @MainActor in NativeWorkoutHealthSync.shared.accept(packet) }
    }
}

@available(iOS 17.0, *)
struct NativeWatchWorkoutBPM: View {
    @ObservedObject private var watch = NativeWatchHeartRate.shared
    let context: NativeWatchWorkoutContext

    var body: some View {
        if let sample = watch.latest(for: context) {
            TimelineView(.periodic(from: .now, by: 5)) { clock in
                if sample.isFresh(at: clock.date) {
                    Label(sample.bpm.formatted(), systemImage: "heart.fill")
                        .font(.caption2.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(SpotterPalette.accent)
                        .accessibilityLabel("实时心率 \(sample.bpm) 次每分钟")
                        .accessibilityIdentifier("workout-watch-header-bpm")
                        .privacySensitive()
                }
            }
        }
    }
}

@available(iOS 17.0, *)
struct NativeWorkoutWatchPanel: View {
    @ObservedObject private var watch = NativeWatchHeartRate.shared
    @Environment(\.dismiss) private var dismiss
    let context: NativeWatchWorkoutContext
    var cardio: NativeWorkoutSession.CardioActivity?
    @State private var confirmsDisconnect = false

    var body: some View {
        ScrollView {
            connectionCard
                .padding(16)
        }
        .confirmationDialog("断开 Apple Watch？", isPresented: $confirmsDisconnect, titleVisibility: .visible) {
            Button("断开", role: .destructive) { watch.end() }
            Button("取消", role: .cancel) {}
        } message: { Text("手表会停止记录心率和热量，本次已记录的热量不会保存。iPhone 上的训练会继续。") }
        .background(SpotterPalette.background)
        .navigationTitle("Apple Watch")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
    }

    private var connectionCard: some View {
        TimelineView(.periodic(from: .now, by: 5)) { clock in
            let connection = watch.state(for: context)
            let sample = watch.latest(for: context)
            let live = sample.flatMap { $0.isFresh(at: clock.date) ? $0 : nil }
            HStack(spacing: 8) {
                Image(systemName: "heart.fill")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(SpotterPalette.accent)
                    .frame(width: 28, height: 28).background(SpotterPalette.wash, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Apple Watch 在表练").font(.caption.weight(.semibold))
                    Text(live == nil ? (sample == nil ? connection.detail : "等待新心率") : "实时")
                        .font(.caption2).foregroundStyle(SpotterPalette.muted)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if let live {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(live.bpm.formatted()).font(.title3.bold()).monospacedDigit()
                        Text("BPM").font(.caption2.weight(.semibold)).foregroundStyle(SpotterPalette.muted)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("实时心率 \(live.bpm) 次每分钟")
                    .accessibilityIdentifier("workout-watch-current-bpm")
                    .privacySensitive()
                }
                control(connection)
            }
            .padding(12)
            .background(SpotterPalette.card.opacity(0.8), in: RoundedRectangle(cornerRadius: 14))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workout-watch-heart-rate")
    }

    @ViewBuilder private func control(_ connection: NativeWatchHeartRate.Connection) -> some View {
        switch connection {
        case .idle, .unavailable, .permissionRequired, .disconnected:
            Button {
                watch.connect(context, cardio: cardio)
            } label: {
                Text(connection == .idle ? "连接" : "重试")
                    .font(.caption.weight(.semibold)).padding(.horizontal, 12)
                    .frame(minWidth: 44, minHeight: 40).background(SpotterPalette.wash, in: Capsule())
            }
            .buttonStyle(.spotterPress)
            .accessibilityLabel(connection == .idle ? "连接 Apple Watch" : "重试连接 Apple Watch")
        case .connecting, .measuring, .paused:
            Button {
                if connection == .connecting { watch.end() } else { confirmsDisconnect = true }
            } label: {
                Image(systemName: "xmark").font(.caption.weight(.semibold))
                    .frame(width: 44, height: 40).background(SpotterPalette.wash, in: Capsule())
            }
            .buttonStyle(.spotterPress)
            .accessibilityLabel(connection == .connecting ? "取消连接 Apple Watch" : "断开 Apple Watch")
        }
    }

}
