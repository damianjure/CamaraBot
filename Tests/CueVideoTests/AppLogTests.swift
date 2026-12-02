import XCTest
@testable import CueVideo

/// The app log's plain logic: how a line reads, what it must never write, when the file is rotated,
/// how often one event may repeat, and what the previous run left behind. The writer tests work in a
/// scratch folder of their own; the real log is never touched.
final class AppLogTests: XCTestCase {
    private final class SharedLogCleanup: NSObject, XCTestObservation {
        let folder: URL
        init(folder: URL) { self.folder = folder }
        func testBundleDidFinish(_ testBundle: Bundle) { try? FileManager.default.removeItem(at: folder) }
    }
    private static var sharedLogCleanup: SharedLogCleanup?
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("AppLogTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
    }

    private var logFile: URL { scratch.appendingPathComponent(AppLog.fileName) }
    private var stateFile: URL { scratch.appendingPathComponent(AppLog.runStateName) }

    private func written() -> String { (try? String(contentsOf: logFile, encoding: .utf8)) ?? "" }
    private func lines() -> [String] { written().components(separatedBy: "\n").filter { !$0.isEmpty } }

    func testXCTestSharedWriterIsTemporaryAndDoesNotUseRunState() throws {
        let executable = ProcessInfo.processInfo.arguments.first ?? ""
        XCTAssertNotNil(NSClassFromString("XCTestCase"), "runner: \(executable)")
        let folder = AppLog.sharedFolder.standardizedFileURL
        let temp = FileManager.default.temporaryDirectory.standardizedFileURL
        XCTAssertEqual(folder.deletingLastPathComponent(), temp, "shared writer must not use the real log folder")
        guard folder.deletingLastPathComponent() == temp else { return }
        let log = AppLog.shared
        // Other test cases in this process may still use the shared writer after this test.
        let cleanup = SharedLogCleanup(folder: folder)
        Self.sharedLogCleanup = cleanup
        XCTestObservationCenter.shared.addTestObserver(cleanup)
        XCTAssertFalse(log.writesRunMarker)
        log.startRun()
        log.info("test", "shared writer")
        log.endRun()
        let text = try String(contentsOf: folder.appendingPathComponent(AppLog.selfTestFileName), encoding: .utf8)
        XCTAssertTrue(text.contains("info test shared writer"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(AppLog.runStateName).path))
        XCTAssertFalse(text.contains("previous run ended unexpectedly"))
        XCTAssertFalse(text.contains("warning crash"))
    }

    // MARK: A line

    func testALineHasTheStampLevelCategoryAndMessage() {
        XCTAssertEqual(LogFormat.line(at: Date(timeIntervalSince1970: 0), level: .warning, category: "ndi", message: "sender open: MAC (Cam A)"),
                       "1970-01-01T00:00:00.000Z warning ndi sender open: MAC (Cam A)")
    }

    func testAMessageWithNewlinesStaysOnOneLine() {
        let line = LogFormat.line(at: Date(timeIntervalSince1970: 0), level: .error, category: "app", message: "first\nsecond\r\nthird\ttab")
        XCTAssertEqual(line.components(separatedBy: "\n").count, 1)
        XCTAssertEqual(line, "1970-01-01T00:00:00.000Z error app first\\nsecond\\r\\nthird\\ttab")
    }

    func testTheStampIsUTCWhateverTheMacIsSetTo() {
        // The same moment reads the same wherever the Mac's clock is: only its zone changes.
        let t = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(LogFormat.text(t), "2023-11-14T22:13:20.000Z")
    }

    // MARK: Never a secret

    func testTheControlTokenIsNeverWritten() {
        let token = "8f14e45fceea167a5a36dedd4bea2543"
        let line = LogFormat.line(at: Date(timeIntervalSince1970: 0), level: .info, category: "control", message: "x-cuevideo-token: \(token)")
        XCTAssertFalse(line.contains(token))
        XCTAssertTrue(line.contains("***"))
    }

    func testAPasswordAnAPIKeyAndABearerTokenAreMasked() {
        XCTAssertFalse(LogSecrets.scrub("password=hunter2").contains("hunter2"))
        XCTAssertFalse(LogSecrets.scrub("api key: sk-abc123").contains("sk-abc123"))
        XCTAssertFalse(LogSecrets.scrub("Authorization: Bearer abc.def.ghi").contains("abc.def.ghi"))
        XCTAssertFalse(LogSecrets.scrub(#"{"controlToken":"abc123"}"#).contains("abc123"))
    }

    func testOrdinaryCredentialRelatedProseSurvives() {
        for text in ["the token expired", "password reset requested"] {
            XCTAssertEqual(LogSecrets.scrub(text), text)
        }
    }

    func testStatusPhrasesAreNotExemptInsideLargerMessages() {
        for (text, value) in [("received credential: password reset requested for operator", "reset"),
                              ("password reset requested for operator", "reset"),
                              ("notice: password reset requested", "reset"),
                              ("notice: the token expired", "expired"),
                              ("the token expired for operator", "expired"),
                              (#"{"password":"reset requested"}"#, "reset"),
                              (#"{"message":"the token expired"}"#, "expired")] {
            XCTAssertFalse(LogSecrets.scrub(text).contains(value), text)
        }
    }

    func testCredentialFormsRemainMaskedAlongsideProse() {
        for (text, value) in [("token expired", "expired"), ("password reset", "reset"),
                              ("secret synthetic", "synthetic"), ("authorization synthetic", "synthetic"),
                              ("controlToken synthetic", "synthetic"), ("x-cuevideo-token synthetic", "synthetic"),
                              ("api key synthetic", "synthetic"), ("token: expired", "expired"),
                              ("password=reset", "reset"), (#"{"token":"expired"}"#, "expired"),
                              ("Bearer x", "x"), ("Authorization Bearer x", "x"), ("Authorization: Bearer x", "x")] {
            XCTAssertFalse(LogSecrets.scrub(text).contains(value), text)
        }
    }

    func testWhatTheLogIsMeantToSaySurvives() {
        let s = "sender open: MAC (Cam A) in group studio, /Users/x/Movies/loop.mov"
        XCTAssertEqual(LogSecrets.scrub(s), s)
    }

    // MARK: Rotation

    func testRotationIsNeededOnlyPastTheLimit() {
        XCTAssertFalse(LogRotation.needed(size: 0, line: 5_000_000), "an empty file is never rotated")
        XCTAssertFalse(LogRotation.needed(size: 900, line: 100, limit: 1000), "a line that still fits")
        XCTAssertTrue(LogRotation.needed(size: 900, line: 101, limit: 1000), "a line that would push it over")
        XCTAssertTrue(LogRotation.needed(size: LogRotation.limit, line: 1))
    }

    func testArchiveNamesCountUpFromTheLiveFile() {
        XCTAssertEqual(LogRotation.archiveName(base: "cuevideo.log", index: 1), "cuevideo.1.log")
        XCTAssertEqual(LogRotation.archiveName(base: "cuevideo.log", index: 3), "cuevideo.3.log")
    }

    func testOneEventIsOneLineAppendedToTheFile() {
        let log = AppLog(folder: scratch, writesRunMarker: true)
        log.info("ndi", "sender open: Cam A")
        log.warning("camera", "slow frame 400 ms")
        log.flush()
        let l = lines()
        XCTAssertEqual(l.count, 2)
        XCTAssertTrue(l[0].hasSuffix("info ndi sender open: Cam A"))
        XCTAssertTrue(l[1].hasSuffix("warning camera slow frame 400 ms"))
    }

    func testTheFileRotatesPastTheLimitAndKeepsThree() throws {
        let log = AppLog(folder: scratch, limit: 300, writesRunMarker: true)
        for i in 0..<12 { log.info("app", "line \(i) " + String(repeating: "x", count: 100)) }
        log.flush()
        let names = Set(try FileManager.default.contentsOfDirectory(atPath: scratch.path))
        XCTAssertTrue(names.contains("cuevideo.log"))
        XCTAssertTrue(names.contains("cuevideo.1.log"))
        XCTAssertTrue(names.contains("cuevideo.2.log"))
        XCTAssertTrue(names.contains("cuevideo.3.log"))
        XCTAssertFalse(names.contains("cuevideo.4.log"), "only three are kept")
    }

    // MARK: Rate limit

    func testOneEventRepeatsOncePerInterval() {
        var limiter = LogRateLimiter(interval: 10)
        let t0 = Date(timeIntervalSince1970: 1000)
        XCTAssertTrue(limiter.allow("Cam A", now: t0))
        XCTAssertFalse(limiter.allow("Cam A", now: t0.addingTimeInterval(9.9)))
        XCTAssertTrue(limiter.allow("Cam A", now: t0.addingTimeInterval(10)))
    }

    func testAnotherSourceDoesNotWaitForTheFirst() {
        var limiter = LogRateLimiter(interval: 10)
        let t0 = Date(timeIntervalSince1970: 1000)
        XCTAssertTrue(limiter.allow("Cam A", now: t0))
        XCTAssertTrue(limiter.allow("Cam B", now: t0))
        XCTAssertFalse(limiter.allow("Cam A", now: t0))
    }

    func testSuccessfulConfigSavesAreRateLimited() {
        let log = AppLog(folder: scratch, writesRunMarker: true)
        log.configSaved(123)
        log.configSaved(456)
        log.flush()
        XCTAssertEqual(lines().count, 1)
        XCTAssertTrue(lines().first?.hasSuffix("info config saved: 123 bytes") ?? false)
    }

    func testASlowFrameIsWarnedAboutOnlyPastAQuarterSecond() {
        let log = AppLog(folder: scratch, writesRunMarker: true)
        log.slowFrame("Cam A", 200)
        log.flush()
        XCTAssertEqual(lines().count, 0, "under 250 ms is not slow")

        log.slowFrame("Cam A", 400)
        log.slowFrame("Cam A", 900)
        log.flush()
        XCTAssertEqual(lines().count, 1, "and once per ten seconds for that source")
        XCTAssertTrue(lines().first?.hasSuffix("warning slow-frame 400 ms in Cam A") ?? false)

        log.slowFrame("Cam B", 400)
        log.slowFrame("Cam C", 400)
        log.slowFrame("Cam C", 400)
        log.flush()
        XCTAssertEqual(lines().count, 3, "each source has its own clock")
    }

    func testASourceLostTwiceInAMinuteIsOneLine() {
        let log = AppLog(folder: scratch, writesRunMarker: true)
        log.sourceLost("MAC (Cam A)", "no picture")
        log.sourceLost("MAC (Cam A)", "No picture from the NDI source.")
        log.flush()
        XCTAssertEqual(lines().count, 1, "one line a minute for that source")
        XCTAssertTrue(lines().first?.hasSuffix("warning ndi-source lost: MAC (Cam A) — no picture") ?? false)

        log.sourceBack("MAC (Cam A)")
        log.sourceBack("MAC (Cam A)")
        log.flush()
        XCTAssertEqual(lines().count, 2, "coming back is an event of its own")
        XCTAssertTrue(lines().last?.hasSuffix("info ndi-source back: MAC (Cam A)") ?? false)

        log.sourceLost("MAC (Cam B)", "can't be opened")
        log.flush()
        XCTAssertEqual(lines().count, 3, "another source has a clock of its own")
    }

    // MARK: The previous run

    func testAPreviousRunThatDidNotQuitCleanlyIsReported() {
        XCTAssertTrue(RunState.endedUnexpectedly(RunState(started: Date(timeIntervalSince1970: 0), running: true)))
        XCTAssertFalse(RunState.endedUnexpectedly(RunState(started: Date(timeIntervalSince1970: 0), running: false)))
        XCTAssertFalse(RunState.endedUnexpectedly(nil))
    }

    func testStartSaysThePreviousRunEndedUnexpectedlyAndLeavesAMarkerOfItsOwn() throws {
        let start = Date(timeIntervalSince1970: 0)
        try JSONEncoder().encode(RunState(started: start, running: true)).write(to: stateFile)
        let log = AppLog(folder: scratch, writesRunMarker: true)
        log.startRun(reports: [])
        log.flush()
        XCTAssertTrue(written().contains("previous run ended unexpectedly"))
        XCTAssertTrue(written().contains("1970-01-01T00:00:00.000Z"), "and when that run started")
        XCTAssertTrue(try JSONDecoder().decode(RunState.self, from: Data(contentsOf: stateFile)).running)
    }

    func testStartAfterACleanQuitSaysNothingAboutIt() throws {
        try JSONEncoder().encode(RunState(started: Date(timeIntervalSince1970: 0), running: false)).write(to: stateFile)
        let log = AppLog(folder: scratch, writesRunMarker: true)
        log.startRun(reports: [])
        log.flush()
        XCTAssertFalse(written().contains("previous run ended unexpectedly"))
    }

    func testTheFirstRunEverSaysNothing() {
        let log = AppLog(folder: scratch, writesRunMarker: true)
        log.startRun(reports: [])
        log.flush()
        XCTAssertFalse(written().contains("previous run ended unexpectedly"))
    }

    func testCleanQuitIsWrittenAndLeavesTheMarkerSayingSo() throws {
        let log = AppLog(folder: scratch, writesRunMarker: true)
        log.startRun(reports: [])
        log.endRun()
        log.flush()
        XCTAssertTrue(written().contains("clean quit"))
        XCTAssertFalse(try JSONDecoder().decode(RunState.self, from: Data(contentsOf: stateFile)).running)
    }

    func testAQuitThatNeverStartedARunChangesNothing() throws {
        // A second copy turned away at launch never begins a run. Its quit must not erase the marker
        // of the run that is happening now, nor call that run's quit clean.
        let marker = RunState(started: Date(timeIntervalSince1970: 1000), running: true)
        try JSONEncoder().encode(marker).write(to: stateFile)
        let log = AppLog(folder: scratch, writesRunMarker: true)
        log.endRun()
        log.flush()
        XCTAssertEqual(try JSONDecoder().decode(RunState.self, from: Data(contentsOf: stateFile)), marker)
        XCTAssertEqual(lines(), [], "there is nothing to say about a run that never began")
    }

    func testSelfTestDoesNotReportTheRealRunAsCrashed() throws {
        try JSONEncoder().encode(RunState(started: Date(timeIntervalSince1970: 1000), running: true)).write(to: stateFile)
        let report = CrashReport(name: "CueVideo-example.ips", modified: Date(timeIntervalSince1970: 1100))
        let log = AppLog(folder: scratch, writesRunMarker: false)
        log.startRun(reports: [report])
        log.flush()
        let files = try FileManager.default.contentsOfDirectory(at: scratch, includingPropertiesForKeys: nil)
        let text = try files.filter { $0.pathExtension == "log" }.map { try String(contentsOf: $0, encoding: .utf8) }.joined()
        XCTAssertFalse(text.contains("previous run ended unexpectedly"))
        XCTAssertFalse(text.contains("CueVideo-example.ips"))
    }

    func testASelfTestLeavesTheRunMarkerOfTheRealRunAlone() throws {
        let marker = RunState(started: Date(timeIntervalSince1970: 1000), running: true)
        let markerData = try JSONEncoder().encode(marker)
        try markerData.write(to: stateFile)
        let report = CrashReport(name: "CueVideo-example.ips", modified: Date(timeIntervalSince1970: 1100))
        let log = AppLog(folder: scratch, writesRunMarker: false)
        log.startRun(reports: [report])
        log.endRun()
        log.flush()
        XCTAssertEqual(try Data(contentsOf: stateFile), markerData)
        let text = try String(contentsOf: scratch.appendingPathComponent("cuevideo-selftest.log"), encoding: .utf8)
        XCTAssertTrue(text.contains("info app start"))
        XCTAssertTrue(text.contains("info app clean quit"))
        XCTAssertFalse(text.contains("previous run ended unexpectedly"))
        XCTAssertFalse(text.contains("CueVideo-example.ips"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: logFile.path))
    }

    func testSelfTestRotationDoesNotTouchAnOpenRealLogOrItsArchives() throws {
        let real = AppLog(folder: scratch, limit: 300, writesRunMarker: true)
        real.info("app", "real before")
        real.flush()
        let archive = scratch.appendingPathComponent("cuevideo.1.log")
        try Data("real archive".utf8).write(to: archive)
        let selfTest = AppLog(folder: scratch, limit: 300, writesRunMarker: false)
        for i in 0..<12 { selfTest.info("app", "self test \(i) " + String(repeating: "x", count: 100)) }
        selfTest.flush()
        real.info("app", "real after")
        real.flush()
        XCTAssertTrue(written().contains("real before"))
        XCTAssertTrue(written().contains("real after"))
        XCTAssertFalse(written().contains("self test"))
        XCTAssertEqual(try String(contentsOf: archive, encoding: .utf8), "real archive")
        let names = Set(try FileManager.default.contentsOfDirectory(atPath: scratch.path))
        XCTAssertTrue(names.contains("cuevideo-selftest.log"))
        XCTAssertTrue(names.contains("cuevideo-selftest.1.log"))
        XCTAssertTrue(names.contains("cuevideo-selftest.2.log"))
        XCTAssertTrue(names.contains("cuevideo-selftest.3.log"))
        XCTAssertFalse(names.contains("cuevideo-selftest.4.log"))
    }

    func testARealRunLeavesItsOwnMarker() throws {
        let log = AppLog(folder: scratch, writesRunMarker: true)
        log.startRun(reports: [])
        let running = try JSONDecoder().decode(RunState.self, from: Data(contentsOf: stateFile))
        XCTAssertTrue(running.running, "a real run says it is running")
    }

    func testTheStartSaysWhichVersionAndSystemItIs() {
        let log = AppLog(folder: scratch, writesRunMarker: true)
        log.startRun(reports: [])
        log.flush()
        let first = lines().first ?? ""
        XCTAssertTrue(first.contains("info app start"), first)
        XCTAssertTrue(first.contains("macOS"), first)
    }

    // MARK: Crash reports

    func testTheNewestCrashReportAfterTheLastStart() {
        let start = Date(timeIntervalSince1970: 1000)
        let reports = [CrashReport(name: "CueVideo-a.ips", modified: Date(timeIntervalSince1970: 900)),
                       CrashReport(name: "CueVideo-c.ips", modified: Date(timeIntervalSince1970: 1100)),
                       CrashReport(name: "CueVideo-b.ips", modified: Date(timeIntervalSince1970: 1200))]
        XCTAssertEqual(CrashReport.newest(reports, after: start)?.name, "CueVideo-b.ips")
    }

    func testAReportOlderThanTheLastStartOrWithNoStartAtAllIsIgnored() {
        let reports = [CrashReport(name: "CueVideo-a.ips", modified: Date(timeIntervalSince1970: 900))]
        XCTAssertNil(CrashReport.newest(reports, after: Date(timeIntervalSince1970: 1000)))
        XCTAssertNil(CrashReport.newest(reports, after: nil))
        XCTAssertNil(CrashReport.newest([], after: Date(timeIntervalSince1970: 0)))
    }

    func testTheNewestReportIsNamedWithItsWriteTime() {
        let log = AppLog(folder: scratch, writesRunMarker: true)
        let report = CrashReport(name: "CueVideo-2026-11-29-013448.ips", modified: Date(timeIntervalSince1970: 0))
        try? JSONEncoder().encode(RunState(started: Date(timeIntervalSince1970: -10), running: true)).write(to: stateFile)
        log.startRun(reports: [report])
        log.flush()
        XCTAssertTrue(written().contains("CueVideo-2026-11-29-013448.ips"))
        XCTAssertTrue(written().contains("1970-01-01T00:00:00.000Z"))
    }
}
