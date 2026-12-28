import ActivityKit
import Foundation

@available(iOS 16.1, *)
struct SpotterTrainingActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let completedSets: Int
        let totalSets: Int
        let nextMovement: String?
        let nextSet: Int?
        let isRunning: Bool
        let restDeadline: Date?
        let pausedRestSeconds: Int?
        var elapsedStartedAt: Date? = nil
        var elapsedSeconds: Int? = nil
        var heartBPM: Int? = nil
        var heartExpiresAt: Date? = nil

        var progress: Double {
            guard totalSets > 0 else { return 0 }
            return min(1, Double(completedSets) / Double(totalSets))
        }

        var staleHeartDate: Date? {
            guard isRunning, let heartBPM, (20...260).contains(heartBPM) else { return nil }
            return heartExpiresAt
        }

        /// 心率过期或休息结束时需要重画，取较早的一个。
        var refreshDate: Date? { [staleHeartDate, restDeadline].compactMap { $0 }.min() }

        /// 休息已经结束后返回 nil，锁屏不再停在 0:00。
        func visibleRest(at now: Date = .now) -> Date? {
            restDeadline.flatMap { $0 > now ? $0 : nil }
        }

        func visibleHeart(at now: Date = .now) -> Int? {
            guard let expiry = staleHeartDate, expiry > now else { return nil }
            return heartBPM
        }
    }

    let workoutKey: String
}
