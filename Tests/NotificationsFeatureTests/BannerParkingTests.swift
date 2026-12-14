import Foundation
import Testing
@testable import NotificationsFeature

struct BannerParkingTests {
    let start = Date(timeIntervalSinceReferenceDate: 1_000)
    let home = CGPoint(x: 1200, y: 40)
    let delay = BannerParking.restoreDelay

    func at(_ seconds: TimeInterval) -> Date {
        start.addingTimeInterval(seconds)
    }

    @Test func restoreDelayAndTimeoutValues() {
        #expect(BannerParking.restoreDelay == 0.35)
        #expect(BannerParking.maximumDuration == 8)
    }

    @Test func windowGoesBackOnlyRestoreDelayAfterItsBannerDisappears() {
        var parking = BannerParking()
        var restored: [Int: CGPoint] = [:]
        parking.park("a", window: 1, savedPosition: home, at: start)
        #expect(parking.isParked(window: 1))
        restored = parking.update(live: ["a": 1], at: at(1))
        #expect(restored == [:])
        // Gone: the window waits out the delay before it moves back.
        restored = parking.update(live: [:], at: at(2))
        #expect(restored == [:])
        #expect(parking.isParked(window: 1))
        #expect(parking.nextDeadline == at(2 + delay))
        restored = parking.update(live: [:], at: at(2 + delay / 2))
        #expect(restored == [:])
        restored = parking.update(live: [:], at: at(2 + delay))
        #expect(restored == [1: home])
        #expect(!parking.isParked(window: 1))
        #expect(parking.nextDeadline == nil)
    }

    @Test func tokenReappearingDuringTheDelayKeepsItParked() {
        var parking = BannerParking()
        var restored: [Int: CGPoint] = [:]
        parking.park("a", window: 1, savedPosition: home, at: start)
        restored = parking.update(live: [:], at: at(1))
        #expect(restored == [:])
        restored = parking.update(live: ["a": 1], at: at(1 + delay / 2))
        #expect(restored == [:])
        // The delay starts over from the next time it goes.
        restored = parking.update(live: [:], at: at(2))
        #expect(restored == [:])
        #expect(parking.nextDeadline == at(2 + delay))
        restored = parking.update(live: [:], at: at(2 + delay))
        #expect(restored == [1: home])
    }

    @Test func bannerArrivingDuringTheDelayJoinsTheParkedWindow() {
        var parking = BannerParking()
        var restored: [Int: CGPoint] = [:]
        parking.park("a", window: 1, savedPosition: home, at: start)
        restored = parking.update(live: [:], at: at(1))
        #expect(restored == [:])
        let joined = parking.join("b", window: 1, at: at(1))
        #expect(joined)
        #expect(parking.windows[1]?.parkedAt == start)
        restored = parking.update(live: ["b": 1], at: at(1 + delay))
        #expect(restored == [:])
        #expect(parking.isParked(window: 1))
    }

    @Test func timeoutStillAppliesDuringTheDelay() {
        var parking = BannerParking()
        var restored: [Int: CGPoint] = [:]
        parking.park("a", window: 1, savedPosition: home, at: start)
        restored = parking.update(live: [:], at: at(7.9))
        #expect(restored == [:])
        // The timeout comes before the end of the delay.
        #expect(parking.nextDeadline == at(8))
        restored = parking.update(live: [:], at: at(8))
        #expect(restored == [1: home])
    }

    @Test func tokenInAnotherWindowDoesNotKeepItParked() {
        var parking = BannerParking()
        var restored: [Int: CGPoint] = [:]
        parking.park("a", window: 1, savedPosition: home, at: start)
        restored = parking.update(live: ["a": 2], at: at(1))
        #expect(restored == [:])
        restored = parking.update(live: ["a": 2], at: at(1 + delay))
        #expect(restored == [1: home])
    }

    @Test func sharedWindowGoesBackOnlyWithItsLastBanner() {
        var parking = BannerParking()
        var restored: [Int: CGPoint] = [:]
        parking.park("a", window: 1, savedPosition: home, at: start)
        let joined = parking.join("b", window: 1, at: start)
        #expect(joined)
        restored = parking.update(live: ["b": 1], at: at(1))
        #expect(restored == [:])
        restored = parking.update(live: ["b": 1], at: at(2))
        #expect(restored == [:])
        #expect(parking.isParked(window: 1))
        restored = parking.update(live: [:], at: at(3))
        #expect(restored == [:])
        restored = parking.update(live: [:], at: at(3 + delay))
        #expect(restored == [1: home])
    }

    @Test func joiningKeepsTheFirstSavedPositionAndRestartsTheTimeout() {
        var parking = BannerParking()
        parking.park("a", window: 1, savedPosition: home, at: start)
        parking.join("b", window: 1, at: at(3))
        #expect(parking.windows[1]?.savedPosition == home)
        #expect(parking.windows[1]?.parkedAt == start)
        #expect(parking.nextDeadline == at(3 + BannerParking.maximumDuration))
    }

    @Test func aStreamOfBannersKeepsTheWindowParkedPastTheTimeout() {
        var parking = BannerParking()
        var restored: [Int: CGPoint] = [:]
        parking.park("a", window: 1, savedPosition: home, at: start)
        // A new banner every second, under the one token an app's banners share.
        for second in 1...20 {
            parking.join("a", window: 1, at: at(TimeInterval(second)))
            restored = parking.update(live: ["a": 1], at: at(TimeInterval(second) + 0.5))
            #expect(restored == [:])
        }
        #expect(parking.isParked(window: 1))
        // The last banner lingers: the timeout counts from it.
        restored = parking.update(live: ["a": 1], at: at(20 + BannerParking.maximumDuration - 0.1))
        #expect(restored == [:])
        restored = parking.update(live: ["a": 1], at: at(20 + BannerParking.maximumDuration))
        #expect(restored == [1: home])
        #expect(!parking.canPark("a"))
    }

    @Test func joiningAWindowThatIsNotParkedFails() {
        var parking = BannerParking()
        let joined = parking.join("a", window: 1, at: start)
        #expect(!joined)
        #expect(parking.windows.isEmpty)
    }

    @Test func timeoutRestoresAndBlocksParkingAgain() {
        var parking = BannerParking()
        var restored: [Int: CGPoint] = [:]
        parking.park("a", window: 1, savedPosition: home, at: start)
        #expect(parking.nextDeadline == at(8))
        restored = parking.update(live: ["a": 1], at: at(7.9))
        #expect(restored == [:])
        restored = parking.update(live: ["a": 1], at: at(8))
        #expect(restored == [1: home])
        #expect(!parking.canPark("a"))
        // Still blocked while it stays live...
        restored = parking.update(live: ["a": 1], at: at(9))
        #expect(restored == [:])
        #expect(!parking.canPark("a"))
        // ...and free again once it is gone.
        _ = parking.update(live: [:], at: at(10))
        #expect(parking.canPark("a"))
    }

    @Test func otherWindowsKeepTheirOwnTimeout() {
        var parking = BannerParking()
        var restored: [Int: CGPoint] = [:]
        parking.park("a", window: 1, savedPosition: home, at: start)
        let other = CGPoint(x: 1200, y: 120)
        parking.park("b", window: 2, savedPosition: other, at: at(5))
        restored = parking.update(live: ["a": 1, "b": 2], at: at(8))
        #expect(restored == [1: home])
        #expect(parking.canPark("b"))
        #expect(parking.nextDeadline == at(13))
        restored = parking.update(live: ["a": 1, "b": 2], at: at(13))
        #expect(restored == [2: other])
    }

    @Test func parkedWindowThatTurnsBlockedGoesBackAtOnce() {
        var parking = BannerParking()
        var restored: [Int: CGPoint] = [:]
        parking.park("a", window: 1, savedPosition: home, at: start)
        restored = parking.update(live: ["a": 1, "alert": 1], blocked: [1], at: at(1))
        #expect(restored == [1: home])
        #expect(!parking.isParked(window: 1))
    }

    @Test func blockedWindowIsNeitherParkedNorJoined() {
        var parking = BannerParking()
        let parked = parking.park("a", window: 1, savedPosition: home, at: start, blocked: [1])
        #expect(!parked)
        #expect(!parking.isParked(window: 1))
        parking.park("b", window: 2, savedPosition: home, at: start)
        let joined = parking.join("c", window: 2, at: start, blocked: [2])
        #expect(!joined)
        #expect(parking.windows[2]?.tokens == ["b"])
    }

    @Test func positionOffScreenIsNoHome() {
        var parking = BannerParking()
        #expect(!BannerParking.isHome(BannerParking.parkingPosition))
        #expect(BannerParking.isHome(home))
        let parked = parking.park("a", window: 1, savedPosition: BannerParking.parkingPosition, at: start)
        #expect(!parked)
        #expect(parking.windows.isEmpty)
    }

    @Test func latestSavedPositionIsTheLastParkedWindows() {
        var parking = BannerParking()
        #expect(parking.latestSavedPosition == nil)
        let other = CGPoint(x: 10, y: 20)
        parking.park("a", window: 1, savedPosition: home, at: start)
        parking.park("b", window: 2, savedPosition: other, at: at(1))
        #expect(parking.latestSavedPosition == other)
    }

    @Test func strandedWindowsAreThoseAtTheParkingPosition() {
        let positions: [Int: CGPoint] = [1: BannerParking.parkingPosition, 2: home, 3: BannerParking.parkingPosition]
        #expect(BannerParking.windowsToRecover(positions: positions, home: home) == [1, 3])
        #expect(BannerParking.windowsToRecover(positions: positions, home: nil) == [])
        #expect(BannerParking.windowsToRecover(positions: [2: home], home: home) == [])
    }

    @Test func restoreAllReturnsEveryWindowAtOnceAndForgetsThem() {
        var parking = BannerParking()
        var restored: [Int: CGPoint] = [:]
        let other = CGPoint(x: 10, y: 20)
        parking.park("a", window: 1, savedPosition: home, at: start)
        parking.park("b", window: 2, savedPosition: other, at: start)
        // Window 2 is waiting out its delay; it goes back too.
        _ = parking.update(live: ["a": 1], at: at(1))
        restored = parking.restoreAll()
        #expect(restored == [1: home, 2: other])
        #expect(parking.windows.isEmpty)
        #expect(parking.nextDeadline == nil)
        restored = parking.restoreAll()
        #expect(restored == [:])
    }
}

struct PendingBannerMovesTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000)
    private let banner = BannerCapture(
        token: "banner-1",
        windowKey: 1,
        elementKey: 10,
        subrole: "AXNotificationCenterBanner",
        appName: "Messages",
        title: "Anna",
        subtitle: nil,
        body: "See you at 8"
    )

    @Test func aVisibleBannerCanRetryOnceAfterSettling() {
        var retries = PendingBannerMoves()
        retries.record(banner, at: start)

        #expect(retries.take(current: [banner], blocked: [], at: start.addingTimeInterval(0.05)).isEmpty)
        #expect(!retries.isEmpty)
        #expect(retries.take(current: [banner], blocked: [], at: start.addingTimeInterval(0.2)) == [banner])
        #expect(retries.isEmpty)
        #expect(retries.take(current: [banner], blocked: [], at: start.addingTimeInterval(0.4)).isEmpty)
    }

    @Test(arguments: [0.05, 0.2])
    func aScanDropsRetriesForMissingOrUnsafeBanners(age: TimeInterval) {
        var moved = banner
        moved.windowKey = 2
        var changed = banner
        changed.body = "See you at 9"
        var alert = banner
        alert.subrole = "AXNotificationCenterAlert"
        let scans: [(reason: String, current: [BannerCapture], blocked: Set<Int>)] = [
            ("vanished", [], []),
            ("changed window", [moved], []),
            ("changed text", [changed], []),
            ("blocked window", [banner], [banner.windowKey]),
            ("became an alert", [alert], []),
        ]

        for (reason, current, blocked) in scans {
            var retries = PendingBannerMoves()
            retries.record(banner, at: start)
            let eligible = retries.take(current: current, blocked: blocked, at: start.addingTimeInterval(age))
            #expect(eligible.isEmpty, "\(reason)")
            #expect(retries.isEmpty, "\(reason)")
            #expect(retries.take(current: [banner], blocked: [], at: start.addingTimeInterval(0.4)).isEmpty, "\(reason)")
        }
    }

    @Test func aRebuiltBannerRetriesWithItsCurrentElement() {
        var retries = PendingBannerMoves()
        retries.record(banner, at: start)
        var rebuilt = banner
        rebuilt.elementKey = 20

        #expect(retries.take(current: [rebuilt], blocked: [], at: start.addingTimeInterval(0.2)) == [rebuilt])
        #expect(retries.isEmpty)
    }

    @Test func aDeferredFirstMoveWaitsForACleanScan() {
        var pending = PendingBannerMoves(delay: 0)
        pending.record(banner, at: start)

        let now = start.addingTimeInterval(0.05)
        #expect(pending.take(current: [banner], blocked: [], at: now, allowMove: false).isEmpty)
        #expect(!pending.isEmpty)
        #expect(pending.take(current: [banner], blocked: [], at: now) == [banner])
        #expect(pending.isEmpty)
    }

    @Test(arguments: [false, true])
    func pendingMovesExpireWithOrWithoutAScan(isFirstMove: Bool) {
        var pending = isFirstMove ? PendingBannerMoves(delay: 0) : PendingBannerMoves()
        pending.record(banner, at: start)
        pending.discardExpired(at: start.addingTimeInterval(0.99))
        #expect(!pending.isEmpty)

        let expired = start.addingTimeInterval(1.01)
        var pendingWithScan = pending
        pending.discardExpired(at: expired)
        #expect(pending.isEmpty)
        #expect(pendingWithScan.take(current: [banner], blocked: [], at: expired).isEmpty)
        #expect(pendingWithScan.isEmpty)
    }
}
