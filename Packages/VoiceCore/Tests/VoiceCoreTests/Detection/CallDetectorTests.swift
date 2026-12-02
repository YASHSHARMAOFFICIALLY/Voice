import XCTest
@testable import VoiceCore

final class CallDetectorTests: XCTestCase {
    private let zoom = KnownApp(bundleID: "us.zoom.xos", displayName: "Zoom")
    private let slack = KnownApp(bundleID: "com.tinyspeck.slackmacgap", displayName: "Slack")
    private let start = Date(timeIntervalSince1970: 10_000)
    private var detector = CallDetector()

    override func setUp() {
        detector = CallDetector()
    }

    /// Feeds one sample every second from `from` up to and including `through`.
    private func feed(_ bundleIDs: Set<String>, from: Int, through: Int) -> [CallEvent] {
        var events: [CallEvent] = []
        for second in from...through {
            events += detector.update(bundleIDs: bundleIDs, at: start.addingTimeInterval(Double(second)))
        }
        return events
    }

    func testAThreeSecondBlipEmitsNothing() {
        XCTAssertEqual(feed(["us.zoom.xos"], from: 0, through: 3), [])
        XCTAssertEqual(feed([], from: 4, through: 30), [])
        XCTAssertEqual(detector.activeCalls, [])
        // The earlier blip does not count toward a later use.
        XCTAssertEqual(feed(["us.zoom.xos"], from: 31, through: 35), [])
        XCTAssertEqual(feed(["us.zoom.xos"], from: 36, through: 36), [.callStarted(zoom)])
    }

    func testStartAfterFiveSecondsOfContinuousUse() {
        XCTAssertEqual(feed(["us.zoom.xos"], from: 0, through: 4), [])
        XCTAssertEqual(feed(["us.zoom.xos"], from: 5, through: 5), [.callStarted(zoom)])
        XCTAssertEqual(feed(["us.zoom.xos"], from: 6, through: 60), [], "started only once")
        XCTAssertEqual(detector.activeCalls, [zoom])
    }

    func testEndAfterFifteenSecondsWithoutUse() {
        _ = feed(["us.zoom.xos"], from: 0, through: 10)
        XCTAssertEqual(feed([], from: 11, through: 24), [])
        XCTAssertEqual(feed([], from: 25, through: 25), [.callEnded(zoom)])
        XCTAssertEqual(feed([], from: 26, through: 40), [])
        XCTAssertEqual(detector.activeCalls, [])
    }

    func testAShortDropDuringACallDoesNotEndIt() {
        _ = feed(["us.zoom.xos"], from: 0, through: 10)
        XCTAssertEqual(feed([], from: 11, through: 20), [])
        XCTAssertEqual(feed(["us.zoom.xos"], from: 21, through: 30), [])
        XCTAssertEqual(feed([], from: 31, through: 44), [])
        XCTAssertEqual(feed([], from: 45, through: 45), [.callEnded(zoom)])
    }

    func testUnknownAppsAreIgnored() {
        XCTAssertEqual(feed(["com.apple.VoiceMemos", "com.example.other"], from: 0, through: 60), [])
        XCTAssertEqual(detector.activeCalls, [])
    }

    func testASecondAppJoiningMidCall() {
        _ = feed(["us.zoom.xos"], from: 0, through: 10)
        let both: Set<String> = ["us.zoom.xos", "com.tinyspeck.slackmacgap"]
        XCTAssertEqual(feed(both, from: 11, through: 15), [])
        XCTAssertEqual(feed(both, from: 16, through: 16), [.callStarted(slack)])
        XCTAssertEqual(detector.activeCalls, [slack, zoom])
        // Zoom leaves, Slack continues: only Zoom ends.
        XCTAssertEqual(feed(["com.tinyspeck.slackmacgap"], from: 17, through: 30), [])
        XCTAssertEqual(feed(["com.tinyspeck.slackmacgap"], from: 31, through: 31), [.callEnded(zoom)])
        XCTAssertEqual(detector.activeCalls, [slack])
    }

    func testSparseSamplesStillRespectTheDelays() {
        // The monitor polls every 2 s.
        XCTAssertEqual(detector.update(bundleIDs: ["us.zoom.xos"], at: start), [])
        XCTAssertEqual(detector.update(bundleIDs: ["us.zoom.xos"], at: start + 4), [])
        XCTAssertEqual(detector.update(bundleIDs: ["us.zoom.xos"], at: start + 6), [.callStarted(zoom)])
        XCTAssertEqual(detector.update(bundleIDs: [], at: start + 8), [])
        XCTAssertEqual(detector.update(bundleIDs: [], at: start + 20), [])
        XCTAssertEqual(detector.update(bundleIDs: [], at: start + 22), [.callEnded(zoom)])
    }

    func testBrowsersAndHelpersAreBrowserCalls() {
        let ids = [
            "com.google.Chrome", "com.google.Chrome.helper", "com.apple.Safari", "com.apple.WebKit.GPU",
            "company.thebrowser.Browser", "org.mozilla.firefox", "com.microsoft.edgemac", "com.brave.Browser",
            "com.brave.Browser.helper"
        ]
        for bundleID in ids {
            let app = KnownApps.app(for: bundleID)
            XCTAssertEqual(app?.displayName, "Browser call", bundleID)
            XCTAssertEqual(app?.isBrowser, true, bundleID)
        }
        XCTAssertEqual(KnownApps.app(for: "com.google.Chrome.helper")?.bundleID, "com.google.Chrome")
        XCTAssertEqual(feed(["com.google.Chrome.helper"], from: 0, through: 5).count, 1)
    }

    func testKnownCallApps() {
        let expected = [
            "us.zoom.xos": "Zoom", "com.microsoft.teams2": "Microsoft Teams",
            "com.tinyspeck.slackmacgap": "Slack", "com.cisco.webexmeetingsapp": "Webex",
            "com.apple.FaceTime": "FaceTime", "com.hnc.Discord": "Discord"
        ]
        for (bundleID, name) in expected {
            XCTAssertEqual(KnownApps.app(for: bundleID)?.displayName, name)
            XCTAssertEqual(KnownApps.app(for: bundleID)?.isBrowser, false)
        }
        XCTAssertNil(KnownApps.app(for: "com.apple.VoiceMemos"))
        XCTAssertEqual(KnownApps.all.count, 15)
    }
}
