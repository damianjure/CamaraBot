import Foundation

/// How bad a line is: `warning` for something still working, `error` for something that is not.
enum LogLevel: String {
    case info, warning, error
}

/// How a line reads: stamped in UTC, with what it is about and what happened. One event, one line.
enum LogFormat {
    /// `2026-11-29T01:34:48.512Z`, the same on every Mac whatever its clock is set to.
    static func text(_ date: Date) -> String {
        ISO8601DateFormatter.instance.string(from: date)
    }

    /// The whole line, as it goes into the file.
    static func line(at date: Date, level: LogLevel, category: String, message: String) -> String {
        "\(text(date)) \(level.rawValue) \(single(category)) \(single(message))"
    }

    /// A newline or a tab inside a message would break the file's one-event-a-line shape, so it goes
    /// in as `\n`, `\r` and `\t`; a secret never goes in at all.
    static func single(_ text: String) -> String {
        LogSecrets.scrub(text)
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\t", with: "\\t")
    }
}

private extension ISO8601DateFormatter {
    static let instance: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
}

/// Keeps secrets out of the log even when a message is built carelessly: a value written next to a
/// name that means a secret becomes `***`. What the log is meant to say (template and camera names,
/// NDI source names, paths) passes through as it is.
enum LogSecrets {
    /// `token: x`, `password = x`, `"controlToken":"x"`…: the name, its separator, and its value.
    private static let named = try? NSRegularExpression(pattern: #"(?i)\b(control[ _-]?token|x-cuevideo-token|token|password|passwd|secret|api[ _-]?key|apikey|authorization)\b"?\s*[:=]?\s*("[^"]*"|[^\s,;]+)"#)
    /// `Bearer x`.
    private static let bearer = try? NSRegularExpression(pattern: #"(?i)\bbearer\s+[A-Za-z0-9._~+/=-]+"#)

    static func scrub(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        // A pattern that didn't compile must hide the text, never let a secret through.
        guard let named, let bearer else { return "***" }
        // Only these complete fixed status messages bypass the credential scrubbers.
        if text == "the token expired" || text == "password reset requested" { return text }
        let once = bearer.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "Bearer ***")
        return named.stringByReplacingMatches(in: once, range: NSRange(once.startIndex..., in: once), withTemplate: "$1 ***")
    }
}

/// The log file's size limit and how many older files are kept beside it.
enum LogRotation {
    /// A megabyte a file, and three kept: a week of ordinary evenings, and small enough to send.
    static let limit = 1 << 20
    static let keep = 3

    /// Whether a file of `size` bytes with a line of `line` more bytes coming should be rotated first.
    /// An empty file is never rotated: the live file always holds the run that is happening.
    static func needed(size: Int, line: Int = 0, limit: Int = LogRotation.limit) -> Bool {
        limit > 0 && size > 0 && size + line > limit
    }

    /// The name of the file `index` rotations back: `cuevideo.1.log` is the one before the live one.
    static func archiveName(base: String, index: Int) -> String {
        let stem = base.hasSuffix(".log") ? String(base.dropLast(4)) : base
        return "\(stem).\(max(1, index)).log"
    }
}

/// Lets the same event be written at most once every `interval` seconds. Each key keeps its own clock,
/// so one camera falling behind doesn't hide another.
struct LogRateLimiter {
    let interval: TimeInterval
    private var last: [String: Date] = [:]

    init(interval: TimeInterval) { self.interval = interval }

    mutating func allow(_ key: String, now: Date = Date()) -> Bool {
        if let t = last[key], now.timeIntervalSince(t) < interval { return false }
        last[key] = now
        return true
    }
}

/// What a run writes down when it starts, so the next one can tell whether it ended the way it should.
struct RunState: Codable, Equatable {
    var started: Date
    /// Set false when the app quits cleanly: a marker still saying true means it didn't.
    var running: Bool

    /// Whether a run that left this behind was cut short. No marker at all is a first run, not a crash.
    static func endedUnexpectedly(_ previous: RunState?) -> Bool { previous?.running == true }
}

/// A crash report on disk: its file name and when it was written, never what is inside it.
struct CrashReport: Equatable {
    let name: String
    let modified: Date

    /// The newest report written after `start`, or nil when none is newer than that run began (and
    /// when there is no start to compare with).
    static func newest(_ reports: [CrashReport], after start: Date?) -> CrashReport? {
        guard let start else { return nil }
        return reports.filter { $0.modified > start }.max { $0.modified < $1.modified }
    }
}

/// The app's log: plain text in ~/Library/Logs/CueVideo/cuevideo.log, one line per event, a new file
/// once one passes a megabyte (three older ones kept). Writing happens on a queue of its own, so a
/// frame being rendered never waits for the disk, and nothing here throws or stops the app.
final class AppLog: @unchecked Sendable {
    // SwiftPM's XCTest runner loads XCTestCase even when no XCTest environment key is set.
    private static let isXCTest = NSClassFromString("XCTestCase") != nil
    static let sharedFolder = isXCTest
        ? FileManager.default.temporaryDirectory.appendingPathComponent("CueVideo-XCTest-\(UUID().uuidString)", isDirectory: true)
        : defaultFolder
    static let shared = AppLog(folder: sharedFolder, writesRunMarker: !isXCTest && !isSelfTest)

    /// ~/Library/Logs/CueVideo
    static let defaultFolder = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Logs", isDirectory: true).appendingPathComponent("CueVideo", isDirectory: true)
    static let fileName = "cuevideo.log"
    static let selfTestFileName = "cuevideo-selftest.log"
    /// The marker of a run in progress: one file, so a missing or unreadable one is just a first run.
    static let runStateName = "run-state.json"
    /// ~/Library/Logs/DiagnosticReports, where macOS writes the reports of a crash.
    static let crashFolder = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Logs", isDirectory: true).appendingPathComponent("DiagnosticReports", isDirectory: true)

    /// A frame this slow is worth a line: the output is not keeping up with the input.
    static let slowFrameMs = 250.0
    /// …but only this often for one source.
    static let slowFrameInterval: TimeInterval = 10
    /// A sender that keeps failing is a line a minute, not one every five seconds.
    static let failureInterval: TimeInterval = 60
    /// A source that keeps dropping out says so once a minute, not once a second.
    static let sourceInterval: TimeInterval = 60

    /// Whether this process is one of the app's self-tests (any `CUEVIDEO_` setting names one). A
    /// self-test runs beside the real app on purpose, so it has its own log and no run marker.
    static let isSelfTest = ProcessInfo.processInfo.environment.keys.contains { $0.hasPrefix("CUEVIDEO_") }

    let folder: URL
    /// Whether a run in this process may write the marker. A self-test may not: the marker belongs to
    /// the real app, and spelling "running" then "clean quit" over it hides the run that is happening.
    let writesRunMarker: Bool
    private let limit: Int
    private let queue = DispatchQueue(label: "cuevideo.log", qos: .utility)
    /// Only touched on `queue`.
    private var handle: FileHandle?
    private var size = 0
    /// The repeat clocks, read by render threads.
    private let rates = NSLock()
    private var slow: LogRateLimiter
    private var failures: LogRateLimiter
    private var sources: LogRateLimiter
    private var configSaves: LogRateLimiter
    /// When this process began its run; nil until `startRun`, so a copy that never began one quits without
    /// saying anything about a run.
    private var started: Date?

    init(folder: URL = AppLog.defaultFolder, limit: Int = LogRotation.limit, writesRunMarker: Bool = !AppLog.isSelfTest) {
        self.folder = folder
        self.limit = limit
        self.writesRunMarker = writesRunMarker
        slow = LogRateLimiter(interval: AppLog.slowFrameInterval)
        failures = LogRateLimiter(interval: AppLog.failureInterval)
        sources = LogRateLimiter(interval: AppLog.sourceInterval)
        configSaves = LogRateLimiter(interval: AppLog.sourceInterval)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    // MARK: Writing

    func info(_ category: String, _ message: String) { log(.info, category, message) }
    func warning(_ category: String, _ message: String) { log(.warning, category, message) }
    func error(_ category: String, _ message: String) { log(.error, category, message) }
    /// Save activity is useful, but repeated edits should not bury other events.
    func configSaved(_ bytes: Int) {
        rates.lock()
        let allowed = configSaves.allow("saved")
        rates.unlock()
        if allowed { info("config", "saved: \(bytes) bytes") }
    }

    /// Appends one line and returns at once: the line is built and written on the log's own queue,
    /// after the caller has gone back to what it was doing.
    func log(_ level: LogLevel, _ category: String, _ message: String) {
        let now = Date()
        let limit = limit
        queue.async { [self] in
            let line = LogFormat.line(at: now, level: level, category: category, message: message) + "\n"
            let bytes = line.utf8.count
            if handle == nil { open() }
            if LogRotation.needed(size: size, line: bytes, limit: limit) { rotate() }
            guard let handle else { return }
            do {
                try handle.write(contentsOf: Data(line.utf8))
                size += bytes
            } catch {
                // A log that can't be written must not take the app down with it: drop the handle and
                // try a fresh one on the next line.
                try? handle.close()
                self.handle = nil
                size = 0
            }
        }
    }

    /// Waits until everything written so far is in the file: for quitting, and for tests.
    func flush() { queue.sync {} }

    /// A frame over a quarter of a second, once every ten seconds for that source: enough to see the
    /// output falling behind, not enough to bury the rest of the log.
    func slowFrame(_ source: String, _ ms: Double) {
        guard ms > Self.slowFrameMs else { return }
        rates.lock()
        let allowed = slow.allow(source)
        rates.unlock()
        guard allowed else { return }
        warning("slow-frame", "\(Int(ms.rounded())) ms in \(source)")
    }

    /// An NDI source that couldn't be opened. The app tries again every few seconds, so this is one
    /// line a minute for that source.
    func senderFailed(_ source: String, _ why: String) {
        rates.lock()
        let allowed = failures.allow(source)
        rates.unlock()
        guard allowed else { return }
        warning("ndi", "sender \(source) failed: \(why)")
    }

    /// An NDI source whose picture went away, and the same source delivering again: one line a minute
    /// for each, per source, so a source that flaps can't bury the rest of the log.
    func sourceLost(_ source: String, _ why: String) {
        rates.lock()
        let allowed = sources.allow("lost \(source)")
        rates.unlock()
        guard allowed else { return }
        warning("ndi-source", "lost: \(source) — \(why)")
    }

    func sourceBack(_ source: String) {
        rates.lock()
        let allowed = sources.allow("back \(source)")
        rates.unlock()
        guard allowed else { return }
        info("ndi-source", "back: \(source)")
    }

    // MARK: A run

    /// The first lines of a run: what version, on what Mac, and what the last run left behind.
    func startRun(reports: [CrashReport]? = nil) {
        let now = Date()
        let previous = writesRunMarker ? readRunState() : nil
        started = now
        if writesRunMarker { writeRunState(RunState(started: now, running: true)) }
        info("app", "start \(Self.version) build \(Self.build) on macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        if RunState.endedUnexpectedly(previous) {
            let at = previous.map { " (started \(LogFormat.text($0.started)))" } ?? ""
            warning("app", "previous run ended unexpectedly\(at)")
        }
        if writesRunMarker, let report = CrashReport.newest(reports ?? Self.crashReports(), after: previous?.started) {
            warning("crash", "newest report \(report.name), written \(LogFormat.text(report.modified))")
        }
    }

    /// The last line of a run that quits the way it should: next time, nothing is assumed to have crashed.
    /// A copy that never started a run of its own — a second launch turned away at startup — has nothing
    /// to end: writing here would erase the marker of the run that is happening now.
    func endRun() {
        guard let started else { return }
        info("app", "clean quit")
        if writesRunMarker { writeRunState(RunState(started: started, running: false)) }
        flush()
    }

    /// The reports macOS keeps for this app, by file name and write time only.
    static func crashReports() -> [CrashReport] {
        guard let items = try? FileManager.default.contentsOfDirectory(at: crashFolder, includingPropertiesForKeys: [.contentModificationDateKey],
                                                                      options: [.skipsHiddenFiles]) else { return [] }
        return items.compactMap { url in
            let name = url.lastPathComponent
            guard name.hasPrefix("CueVideo-"), url.pathExtension == "ips" else { return nil }
            guard let at = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return nil }
            return CrashReport(name: name, modified: at)
        }
    }

    // MARK: The file (on `queue`)

    private var activeFileName: String { writesRunMarker ? Self.fileName : Self.selfTestFileName }
    private var fileURL: URL { folder.appendingPathComponent(activeFileName) }

    private func open() {
        let url = fileURL
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        guard let h = try? FileHandle(forWritingTo: url) else { return }
        _ = try? h.seekToEnd()
        size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int ?? 0
        handle = h
    }

    /// The oldest file goes, the others step back one, and the live file becomes `cuevideo.1.log`.
    private func rotate() {
        try? handle?.close()
        handle = nil
        size = 0
        let fm = FileManager.default
        if let oldest = archive(LogRotation.keep) { try? fm.removeItem(at: oldest) }
        for i in stride(from: LogRotation.keep - 1, through: 1, by: -1) {
            guard let from = archive(i), let to = archive(i + 1) else { continue }
            if fm.fileExists(atPath: from.path) { try? fm.moveItem(at: from, to: to) }
        }
        if let first = archive(1) { try? fm.moveItem(at: fileURL, to: first) }
        open()
    }

    private func archive(_ index: Int) -> URL? {
        guard index >= 1, index <= LogRotation.keep else { return nil }
        return folder.appendingPathComponent(LogRotation.archiveName(base: activeFileName, index: index))
    }

    // MARK: The run marker

    private var stateURL: URL { folder.appendingPathComponent(Self.runStateName) }

    private func readRunState() -> RunState? {
        guard let data = try? Data(contentsOf: stateURL) else { return nil }
        return try? JSONDecoder().decode(RunState.self, from: data)
    }

    private func writeRunState(_ state: RunState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: stateURL, options: .atomic)
    }

    // MARK: What it says it is

    private static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev" }
    private static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0" }
}
