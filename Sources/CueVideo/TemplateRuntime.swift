import Foundation
import Combine
import CoreVideo

/// One template running: it opens the input of each window (sharing a device or NDI source that
/// several windows use), keeps the latest picture of each, and composes and sends them about 30
/// times a second, but only when something changed (and once a second otherwise, so receivers
/// keep seeing it live).
final class TemplateRuntime: @unchecked Sendable {
    private(set) var template: OutputTemplate
    private let output: TemplateOutput
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "cuevideo.template", qos: .userInteractive)
    private struct Input {
        let feed: VideoInput
        let acquire: () -> Void
        let relinquish: () -> Void
        var subscription: UUID?
    }
    private var inputs: [UUID: Input] = [:]
    private var frames: [UUID: CVPixelBuffer] = [:]
    private var changed = false
    private var lastSend = Date.distantPast
    private var timer: DispatchSourceTimer?
    private var started = false
    private var previewImage: CGImage?
    private var previewAsked = Date.distantPast
    private var previewMade = Date.distantPast
    static let tick = 1.0 / 30

    init(_ template: OutputTemplate) {
        self.template = template
        output = TemplateOutput(template)
        for cell in template.cells where cell.hasInput {
            let (feed, acquire, relinquish) = Self.open(cell)
            inputs[cell.id] = Input(feed: feed, acquire: acquire, relinquish: relinquish, subscription: nil)
        }
    }

    /// The input of a window, the way a virtual camera opens its own.
    private static func open(_ cell: TemplateCell) -> (VideoInput, () -> Void, () -> Void) {
        if let file = cell.videoFile, !file.isEmpty {
            let f = VideoFileFeed(path: file)
            return (f, { f.start() }, { f.stop() })
        }
        if let source = cell.inputSource {
            let f = NDIInputHub.shared.feed(source)
            return (f, { NDIInputHub.shared.retain(f) }, { NDIInputHub.shared.release(f) })
        }
        let f = CaptureFeedHub.shared.feed(cell.device, name: cell.deviceName, preferred: cell.inputFormat)
        return (f, { CaptureFeedHub.shared.retain(f) }, { CaptureFeedHub.shared.release(f) })
    }

    /// A changed setup with the same pipeline: new crops reach the picture at once.
    func update(_ template: OutputTemplate) {
        lock.lock(); self.template = template; lock.unlock()
        output.update(template)
    }

    /// Moves one window's crop at once, without saving: for dragging with the mouse. The setup is
    /// saved when the drag ends, and that save arrives here again through `update`.
    func liveCrop(_ cellID: UUID, _ crop: CropRect) {
        lock.lock()
        if let i = template.cells.firstIndex(where: { $0.id == cellID }) { template.cells[i].crop = crop }
        let t = template
        changed = true
        lock.unlock()
        output.update(t)
    }

    func start() {
        guard !started else { return }
        started = true
        for (id, input) in inputs {
            input.acquire()
            let sub = input.feed.subscribe { [weak self] pixels in self?.receive(id, pixels) }
            lock.lock(); inputs[id]?.subscription = sub; lock.unlock()
        }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + Self.tick, repeating: Self.tick, leeway: .milliseconds(2))
        t.setEventHandler { [weak self] in self?.step() }
        timer = t
        t.resume()
        AppLog.shared.info("template", "start \(template.name): \(template.cells.count) windows, \(template.output.width)×\(template.output.height), NDI \(template.ndiName)")
    }

    func stop() {
        guard started else { return }
        started = false
        AppLog.shared.info("template", "stop \(template.name)")
        timer?.cancel()
        timer = nil
        for (_, input) in inputs {
            if let sub = input.subscription { input.feed.unsubscribe(sub) }
            input.relinquish()
        }
        lock.lock(); frames.removeAll(); lock.unlock()
        output.close()
    }

    /// Called on the input's thread: only the latest picture is kept.
    private func receive(_ id: UUID, _ pixels: CVPixelBuffer) {
        lock.lock()
        frames[id] = pixels
        changed = true
        lock.unlock()
    }

    private func step() {
        // The timer queue runs a pool per event, but a pool per picture keeps the buffers short-lived.
        autoreleasepool {
            let now = Date()
            lock.lock()
            let due = changed || now.timeIntervalSince(lastSend) >= 1
            let snapshot = frames
            changed = false
            if due { lastSend = now }
            lock.unlock()
            guard due else { return }
            let composed = output.send(snapshot)
            lock.lock()
            let wanted = now.timeIntervalSince(previewAsked) < 2 && now.timeIntervalSince(previewMade) >= 0.2
            if wanted { previewMade = now }
            lock.unlock()
            if wanted, let composed, let image = FrameTools.thumbnail(composed, width: 640) {
                lock.lock(); previewImage = image; lock.unlock()
            }
        }
    }

    /// The latest small copy of the composed picture. Asking for it turns the preview on (about five a second).
    func preview() -> CGImage? {
        lock.lock(); defer { lock.unlock() }
        previewAsked = Date()
        return previewImage
    }

    /// For status and the control API.
    struct Status {
        var sent = 0
        var live = false
        var runtimeMissing = false
        var composeMs = 0.0
        /// One entry per window: its input is delivering pictures.
        var cellsLive: [Bool] = []
        var problems: [String] = []
    }

    func status() -> Status {
        let s = output.stats
        var st = Status(sent: s.sent, live: s.live, runtimeMissing: s.runtimeMissing, composeMs: s.composeMs)
        for cell in template.cells {
            guard let input = inputs[cell.id] else { st.cellsLive.append(false); continue }
            st.cellsLive.append(input.feed.live)
            if let p = input.feed.problem { st.problems.append(p) }
        }
        return st
    }
}

/// Starts and stops the templates to match the setup file, like VirtualCameras does for the
/// virtual cameras: editing "templates" takes effect within a second, with no restart.
final class Templates {
    static let shared = Templates()
    private var runtimes: [UUID: TemplateRuntime] = [:]
    private var subscription: AnyCancellable?
    /// The templates running before the last change, so a change is one line and a re-read is none.
    private var running: [String] = []

    func attach(_ store: ConfigStore) {
        subscription = store.$config
            .receive(on: DispatchQueue.main)
            .sink { [weak self] config in self?.apply(config) }
    }

    func runtime(for id: UUID) -> TemplateRuntime? { runtimes[id] }
    var all: [TemplateRuntime] { Array(runtimes.values).sorted { $0.template.name < $1.template.name } }

    private func apply(_ config: CueConfig) {
        let wanted = Dictionary(config.templates.filter(\.enabled).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for (id, r) in runtimes where wanted[id]?.pipeline != r.template.pipeline {
            r.stop()
            runtimes[id] = nil
        }
        for (id, t) in wanted {
            if let r = runtimes[id] {
                r.update(t)
            } else {
                let r = TemplateRuntime(t)
                runtimes[id] = r
                r.start()
            }
        }
        let names = all.map(\.template.name)
        if names != running {
            running = names
            AppLog.shared.info("template", "running: " + (names.isEmpty ? "none" : names.joined(separator: ", ")))
        }
    }

    func stopAll() {
        for r in runtimes.values { r.stop() }
        runtimes.removeAll()
    }
}
