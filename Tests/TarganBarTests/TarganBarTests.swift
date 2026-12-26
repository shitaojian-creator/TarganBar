import XCTest
@testable import TarganBar

final class TarganBarTests: XCTestCase {

    func testSettingsCodableRoundTripAndFallbackDefaults() throws {
        var settings = TarganSettings()
        settings.openWidth = 720
        settings.autoAdaptWidth = false
        settings.enableTerminal = false
        settings.mouse.reverseWheel = false
        settings.mouse.glidePreset = .swift

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(TarganSettings.self, from: data)
        XCTAssertEqual(decoded, settings)

        // Empty JSON object should cleanly fall back to sane defaults
        let fallback = try JSONDecoder().decode(TarganSettings.self, from: Data("{}".utf8))
        XCTAssertTrue(fallback.enableMedia)
        XCTAssertTrue(fallback.mouse.reverseWheel)
        XCTAssertEqual(fallback.mouse.glidePreset, .smooth)
        XCTAssertEqual(fallback.clipboardMaxItems, 50)
        XCTAssertEqual(fallback.externalIdleStyle, .floatingPill)
        XCTAssertEqual(fallback.externalFloatingTopOffset, 30.0, accuracy: 0.001)
    }

    func testMouseButtonRulesMutationAndLabels() {
        var mouse = TarganMouseSettings()
        XCTAssertEqual(mouse.buttonRules.count, 2)

        mouse.setAction(.missionControl, forButton: 2)
        XCTAssertEqual(mouse.buttonRules.first(where: { $0.buttonNumber == 2 })?.action, .missionControl)

        // Updating existing button overrides action without creating duplicates
        mouse.setAction(.spaceRight, forButton: 2)
        XCTAssertEqual(mouse.buttonRules.filter { $0.buttonNumber == 2 }.count, 1)
        XCTAssertEqual(mouse.buttonRules.first(where: { $0.buttonNumber == 2 })?.action, .spaceRight)

        // Removing action deletes the rule
        mouse.setAction(nil, forButton: 2)
        XCTAssertNil(mouse.buttonRules.first(where: { $0.buttonNumber == 2 }))

        XCTAssertEqual(TarganButtonRule.label(for: 2), "鼠标中键 (键 3)")
        XCTAssertEqual(TarganButtonRule.label(for: 3), "后退侧键 (键 4)")
        XCTAssertEqual(TarganButtonRule.label(for: 4), "前进侧键 (键 5)")
    }

    func testGlidePresetsMonotonicParameters() {
        let gentle = TarganGlidePreset.gentle.params
        let smooth = TarganGlidePreset.smooth.params
        let swift = TarganGlidePreset.swift.params

        XCTAssertLessThan(gentle.step, smooth.step)
        XCTAssertLessThan(smooth.step, swift.step)
        XCTAssertLessThan(gentle.speed, smooth.speed)
        XCTAssertLessThan(smooth.speed, swift.speed)
        XCTAssertGreaterThan(gentle.duration, 0)
    }

    @MainActor
    func testVisibleTabsAndSelectionValidation() {
        let store = TarganStore.shared
        let original = store.settings
        defer {
            store.settings = original
            store.selectedTab = .home
        }

        store.settings.enableMedia = true
        store.settings.enableAirDropShelf = false
        store.settings.enableClipboard = true
        store.settings.enableStats = false
        store.settings.enableDevices = true
        store.settings.enableTerminal = false

        XCTAssertEqual(store.visibleTabs, [.home, .clipboard, .devices])

        store.selectedTab = .terminal
        store.ensureValidSelectedTab()
        XCTAssertEqual(store.selectedTab, .home)
    }

    @MainActor
    func testClipboardTextClassificationAndBadges() {
        XCTAssertEqual(ClipboardEngine.classifyText("https://github.com/shitaojian-creator/TarganBar"), .link)
        XCTAssertEqual(ClipboardEngine.classifyText("http://localhost:8080/health"), .link)
        XCTAssertEqual(ClipboardEngine.classifyText("swift build -c release"), .code)
        XCTAssertEqual(ClipboardEngine.classifyText("func hello() { return }"), .code)
        XCTAssertEqual(ClipboardEngine.classifyText("今天下午三点开会"), .text)

        XCTAssertEqual(TarganClipboardKind.link.badge, "链接")
        XCTAssertEqual(TarganClipboardKind.code.badge, "代码")
        XCTAssertEqual(TarganClipboardKind.image.badge, "图片")
    }

    @MainActor
    func testSystemStatsRateAndAppUsageFormatting() {
        XCTAssertEqual(SystemStatsEngine.formatRate(512), "0 KB/s")
        XCTAssertEqual(SystemStatsEngine.formatRate(2048), "2 KB/s")
        XCTAssertEqual(SystemStatsEngine.formatRate(1_572_864), "1.5 MB/s")

        let item = TarganAppUsageItem(
            id: "/Applications/Test.app",
            name: "Test",
            memoryMB: 128.4,
            cpuPercent: 3.45,
            bundleIdentifier: "com.example.test",
            pid: 100
        )
        XCTAssertEqual(item.memoryText, "128 MB")
        XCTAssertEqual(item.cpuText, "3.5%")
    }

    func testDurationFormattingAndSparklineSafety() {
        XCTAssertEqual(formatDuration(-5), "00:00")
        XCTAssertEqual(formatDuration(65), "01:05")
        XCTAssertEqual(formatDuration(3661), "61:01")

        let rect = CGRect(x: 0, y: 0, width: 100, height: 40)
        XCTAssertFalse(SparklineShape(values: [], closed: false).path(in: rect).isEmpty)
        XCTAssertTrue(SparklineShape(values: [], closed: true).path(in: rect).isEmpty)
        XCTAssertFalse(SparklineShape(values: [10, 50, 120, -10], closed: true).path(in: rect).isEmpty)
        XCTAssertFalse(SparklineShape(values: [10, 50, 120, -10], closed: false).path(in: rect).isEmpty)
    }

    @MainActor
    func testAirDropHTMLEscapingAndShelfLifecycle() throws {
        XCTAssertEqual(
            AirDropShelfEngine.escapeHTML("<script>\"a&b\"</script>"),
            "&lt;script&gt;&quot;a&amp;b&quot;&lt;/script&gt;"
        )

        let shelf = AirDropShelfEngine.shared
        shelf.clearAll()

        let tmpFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("TarganBarTest-\(UUID().uuidString).txt")
        try Data("hello".utf8).write(to: tmpFile)
        defer {
            shelf.clearAll()
            try? FileManager.default.removeItem(at: tmpFile)
        }

        shelf.addFiles([tmpFile])
        XCTAssertEqual(shelf.items.count, 1)
        XCTAssertEqual(shelf.items.first?.name, tmpFile.lastPathComponent)

        // Adding the same file again should deduplicate
        shelf.addFiles([tmpFile])
        XCTAssertEqual(shelf.items.count, 1)

        if let first = shelf.items.first {
            shelf.remove(first)
        }
        XCTAssertTrue(shelf.items.isEmpty)
    }

    func testMediaLiveElapsedCalculation() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let fiveSecAgo = now.addingTimeInterval(-5.0)

        // Playing at 1x advances 5 seconds and clamps at duration
        XCTAssertEqual(
            MediaControlEngine.computeLiveElapsed(baseElapsed: 100, duration: 200, playbackRate: 1.0, timestamp: fiveSecAgo, now: now, isPlaying: true),
            105,
            accuracy: 0.001
        )
        XCTAssertEqual(
            MediaControlEngine.computeLiveElapsed(baseElapsed: 198, duration: 200, playbackRate: 1.0, timestamp: fiveSecAgo, now: now, isPlaying: true),
            200,
            accuracy: 0.001
        )

        // Paused does not advance
        XCTAssertEqual(
            MediaControlEngine.computeLiveElapsed(baseElapsed: 42, duration: 200, playbackRate: 1.0, timestamp: fiveSecAgo, now: now, isPlaying: false),
            42,
            accuracy: 0.001
        )

        // Negative values clamp to zero
        XCTAssertEqual(
            MediaControlEngine.computeLiveElapsed(baseElapsed: -10, duration: 0, playbackRate: 1.0, timestamp: nil, now: now, isPlaying: true),
            0,
            accuracy: 0.001
        )
    }

    func testHostAppBundlePathResolution() {
        let chromeHelper = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/132.0/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"
        XCTAssertEqual(
            MediaControlEngine.resolveAppBundlePath(fromExecutablePath: chromeHelper),
            "/Applications/Google Chrome.app"
        )

        let safariExec = "/Applications/Safari.app/Contents/MacOS/Safari"
        XCTAssertEqual(
            MediaControlEngine.resolveAppBundlePath(fromExecutablePath: safariExec),
            "/Applications/Safari.app"
        )

        XCTAssertNil(MediaControlEngine.resolveAppBundlePath(fromExecutablePath: "/usr/libexec/mediaremoted"))
    }

    @MainActor
    func testNotchScreenMetricsAdaptationFor14And16InchAndMalformedAux() {
        // 14-inch MacBook Pro (1512x982)
        let m14 = TarganPanelController.computeScreenMetrics(
            screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            safeAreaTop: 32,
            auxLeftWidth: 656,
            auxRightWidth: 656,
            statusBarHeight: 32
        )
        XCTAssertTrue(m14.hasNotch)
        XCTAssertEqual(m14.closedSize.width, 204, accuracy: 0.1)
        XCTAssertEqual(m14.closedSize.height, 32, accuracy: 0.1)

        // 16-inch MacBook Pro (1728x1117, 38pt notch height)
        let m16 = TarganPanelController.computeScreenMetrics(
            screenFrame: CGRect(x: 0, y: 0, width: 1728, height: 1117),
            safeAreaTop: 38,
            auxLeftWidth: 760,
            auxRightWidth: 760,
            statusBarHeight: 38
        )
        XCTAssertTrue(m16.hasNotch)
        XCTAssertEqual(m16.closedSize.width, 212, accuracy: 0.1)
        XCTAssertEqual(m16.closedSize.height, 38, accuracy: 0.1)

        // Malformed cold-start where auxLeft/auxRight report 0: must safely fall back to 196pt instead of full screen width
        let malformed16 = TarganPanelController.computeScreenMetrics(
            screenFrame: CGRect(x: 0, y: 0, width: 1728, height: 1117),
            safeAreaTop: 38,
            auxLeftWidth: 0,
            auxRightWidth: 0,
            statusBarHeight: 38
        )
        XCTAssertTrue(malformed16.hasNotch)
        XCTAssertEqual(malformed16.closedSize.width, 196, accuracy: 0.1)
        XCTAssertEqual(malformed16.closedSize.height, 38, accuracy: 0.1)

        // External display without physical notch
        let ext = TarganPanelController.computeScreenMetrics(
            screenFrame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
            safeAreaTop: 0,
            auxLeftWidth: 0,
            auxRightWidth: 0,
            statusBarHeight: 24
        )
        XCTAssertFalse(ext.hasNotch)
        XCTAssertEqual(ext.closedSize, CGSize(width: 192, height: 30))
    }

    func testMediaAudioPriorityFiltersRemoteDesktopAndPrefersMusicPlayer() {
        XCTAssertTrue(MediaControlEngine.isIgnoredAudioApp(bundleID: "com.netease.uu", appName: "UU远程"))
        XCTAssertTrue(MediaControlEngine.isIgnoredAudioApp(bundleID: "com.todesk.mac", appName: "ToDesk"))
        XCTAssertTrue(MediaControlEngine.isIgnoredAudioApp(bundleID: "tv.parsec.www", appName: "Parsec"))
        XCTAssertFalse(MediaControlEngine.isIgnoredAudioApp(bundleID: "com.netease.163music", appName: "网易云音乐"))

        // Only UU Remote active -> returns nil (idle media HUD stays clean)
        XCTAssertNil(MediaControlEngine.selectBestAudioCandidate([
            (name: "UU远程", bundleID: "com.netease.uu")
        ]))

        // UU Remote + Chrome + NetEase Cloud Music -> picks NetEase Cloud Music
        let best = MediaControlEngine.selectBestAudioCandidate([
            (name: "UU远程", bundleID: "com.netease.uu"),
            (name: "Google Chrome", bundleID: "com.google.Chrome"),
            (name: "网易云音乐", bundleID: "com.netease.163music")
        ])
        XCTAssertEqual(best?.bundleID, "com.netease.163music")
    }

    func testIslandShapeProducesValidPathInBothFloatingAndDockedModes() {
        let rect = CGRect(x: 0, y: 0, width: 220, height: 34)
        let floating = TarganIslandShape(isFloating: true, topCornerRadius: 0, bottomCornerRadius: 17)
        let docked = TarganIslandShape(isFloating: false, topCornerRadius: 8, bottomCornerRadius: 12)

        XCTAssertFalse(floating.path(in: rect).isEmpty)
        XCTAssertFalse(docked.path(in: rect).isEmpty)
        XCTAssertTrue(floating.path(in: .zero).isEmpty)
    }

    func testMediaBridgeSnapshotJSONParsing() {
        let pausedJSON = Data("""
        {"bundleID":"com.google.Chrome","clientName":"Google Chrome","title":"飞牛影视","artist":"","album":"","duration":3765.225,"elapsed":859.02,"rate":0,"isPlaying":false,"artworkBase64":""}
        """.utf8)
        let paused = MediaControlEngine.parseBridgeSnapshot(from: pausedJSON)
        XCTAssertEqual(paused?.title, "飞牛影视")
        XCTAssertEqual(paused?.isPlaying, false)
        XCTAssertEqual(paused?.rate ?? -1, 0, accuracy: 0.001)

        let playingJSON = Data("""
        {"bundleID":"com.netease.163music","clientName":"网易云音乐","title":"晴天","artist":"周杰伦","album":"叶惠美","duration":269,"elapsed":45,"rate":1,"isPlaying":true,"artworkBase64":""}
        """.utf8)
        let playing = MediaControlEngine.parseBridgeSnapshot(from: playingJSON)
        XCTAssertEqual(playing?.title, "晴天")
        XCTAssertEqual(playing?.isPlaying, true)
        XCTAssertEqual(playing?.artist, "周杰伦")

        XCTAssertNil(MediaControlEngine.parseBridgeSnapshot(from: Data("invalid".utf8)))
    }
}
