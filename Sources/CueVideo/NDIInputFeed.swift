import Foundation
import CoreVideo
import NDIBridge

/// A picture a virtual camera can be made from: a USB capture device or an NDI source.
protocol VideoInput: AnyObject {
    var live: Bool { get }
    /// Why there is no picture, when there isn't one.
    var problem: String? { get }
    /// Presentation-only version; `problem` stays in English for machine consumers.
    var displayProblem: String? { get }
    /// The input as it arrives, for Status: "1920x1080 @ 50.00".
    var shape: String { get }
    var frameRate: (n: Int32, d: Int32) { get }
    func subscribe(_ handler: @escaping (CVPixelBuffer) -> Void) -> UUID
    func unsubscribe(_ id: UUID)
}

extension VideoInput {
    var displayProblem: String? { nil }
}

/// The two versions are kept together so a language change does not change machine data.
struct InputProblem {
    let english: String
    let spanish: String
    init(_ english: String, es: String) { self.english = english; self.spanish = es }
    var display: String { tr(english, es: spanish) }
}

/// The full-size picture of an NDI source (the camera as vMix or a switcher sends it), handed to
/// whoever subscribed as BGRA pixel buffers, like `CaptureFeed` does for a USB device. This asks
/// for the sender's full stream, unlike `NDIFeed`, which takes the small preview for monitors.
final class NDIInputFeed: VideoInput, @unchecked Sendable {
    let source: String
    private let lock = NSLock()
    private var subscribers: [UUID: (CVPixelBuffer) -> Void] = [:]
    private var generation = 0
    private var _live = false
    private var _problem: InputProblem?
    private var _shape = ""
    private var _rate: (n: Int32, d: Int32) = (30000, 1001)
    private var pool: (w: Int, h: Int, pool: CVPixelBufferPool)?

    init(source: String) { self.source = source }

    var live: Bool { lock.lock(); defer { lock.unlock() }; return _live }
    var problem: String? { lock.lock(); defer { lock.unlock() }; return _problem?.english }
    var displayProblem: String? { lock.lock(); defer { lock.unlock() }; return _problem?.display }
    var shape: String { lock.lock(); defer { lock.unlock() }; return _shape }
    var frameRate: (n: Int32, d: Int32) { lock.lock(); defer { lock.unlock() }; return _rate }

    func subscribe(_ handler: @escaping (CVPixelBuffer) -> Void) -> UUID {
        let id = UUID()
        lock.lock(); subscribers[id] = handler; lock.unlock()
        return id
    }

    func unsubscribe(_ id: UUID) { lock.lock(); subscribers[id] = nil; lock.unlock() }

    func start() {
        lock.lock(); generation += 1; let gen = generation; lock.unlock()
        let t = Thread { [weak self] in self?.receive(gen) }
        t.name = "NDI input"
        t.qualityOfService = .userInteractive
        t.start()
    }

    func stop() {
        lock.lock(); generation += 1; _live = false; lock.unlock()
    }

    private func current(_ gen: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return generation == gen }

    /// Sets what the feed is doing. Logging only: the picture going away (with the reason the feed
    /// gives) and coming back is what people ask about afterwards, and AppLog drops repeats (one line
    /// a minute for each, per source).
    private func set(live: Bool? = nil, problem: InputProblem?? = nil) {
        lock.lock()
        let wasProblem = _problem?.english
        if let live { _live = live }
        if let problem { _problem = problem }
        let nowProblem = _problem?.english
        lock.unlock()
        if nowProblem != wasProblem, let nowProblem { AppLog.shared.sourceLost(source, nowProblem) }
    }

    private func receive(_ gen: Int) {
        while current(gen) {
            guard ndi_load() != nil else {
                set(live: false, problem: InputProblem("NDI isn't installed on this Mac. Install NDI Tools.", es: "NDI no está instalado en esta Mac. Instalá NDI Tools."))
                Thread.sleep(forTimeInterval: 2)
                continue
            }
            let opened = NDIFeed.resolve(source, wait: 800)
            guard let recv = opened.withCString({ ndi_recv_open($0) }) else {
                set(live: false, problem: InputProblem("The NDI source \"\(source)\" can't be opened.", es: "No se puede abrir la fuente NDI \"\(source)\"."))
                Thread.sleep(forTimeInterval: 2)
                continue
            }
            var lastFrame = Date(), lastLook = Date()
            while current(gen) {
                var data: UnsafePointer<UInt8>?
                var w: Int32 = 0, h: Int32 = 0, stride: Int32 = 0
                var alpha = false
                var frame: UnsafeMutableRawPointer?
                guard ndi_recv_frame_alpha(recv, 250, &data, &w, &h, &stride, &alpha, &frame), let data else {
                    let quiet = Date().timeIntervalSince(lastFrame)
                    if quiet > 2 { set(live: false) }
                    if quiet > 3 { set(problem: InputProblem("No picture from the NDI source \"\(source)\". Check that it is on the network and sending.", es: "No hay imagen de la fuente NDI \"\(source)\". Comprobá que esté en la red y enviando.")) }
                    // The sender may be back under another computer name (see NDIFeed.resolve).
                    if quiet > 4, Date().timeIntervalSince(lastLook) > 3 {
                        lastLook = Date()
                        if NDIFeed.resolve(source, wait: 0) != opened { break }
                    }
                    continue
                }
                lastFrame = Date()
                var n: Int32 = 0, d: Int32 = 0
                ndi_frame_rate(frame, &n, &d)
                // This thread never returns to a run loop, so nothing drains its autorelease pool:
                // without a pool per frame, every frame's buffer stays alive (about 8 MB each).
                autoreleasepool {
                    if let pixels = copy(data, Int(w), Int(h), Int(stride)) {
                        lock.lock()
                        if n > 0, d > 0 { _rate = (n, d) }
                        let line = String(format: "%dx%d @ %.2f", w, h, Double(_rate.n) / Double(max(1, _rate.d)))
                        if _shape != line { _shape = line }
                        let cameBack = !_live
                        _live = true
                        _problem = nil
                        let handlers = Array(subscribers.values)
                        lock.unlock()
                        if cameBack { AppLog.shared.sourceBack(source) }
                        for handler in handlers { handler(pixels) }
                    }
                }
                ndi_recv_release(recv, frame)
            }
            ndi_recv_close(recv)
        }
    }

    /// The frame copied into a pixel buffer of its own: the NDI frame goes back to the receiver
    /// at once, and every row is copied as far as the picture goes, whatever the stride.
    private func copy(_ src: UnsafePointer<UInt8>, _ w: Int, _ h: Int, _ stride: Int) -> CVPixelBuffer? {
        lock.lock()
        if pool?.w != w || pool?.h != h {
            var p: CVPixelBufferPool?
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            ]
            CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &p)
            pool = p.map { (w, h, $0) }
        }
        let pool = self.pool?.pool
        lock.unlock()
        guard let pool else { return nil }
        var out: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) == kCVReturnSuccess, let buffer = out else { return nil }
        return Self.fill(buffer, from: src, w, h, stride) ? buffer : nil
    }

    /// Row by row, since the buffer's rows and the NDI frame's rows can have different strides.
    static func fill(_ buffer: CVPixelBuffer, from src: UnsafePointer<UInt8>, _ w: Int, _ h: Int, _ stride: Int) -> Bool {
        guard CVPixelBufferGetWidth(buffer) == w, CVPixelBufferGetHeight(buffer) == h, stride >= w * 4 else { return false }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let dst = CVPixelBufferGetBaseAddress(buffer) else { return false }
        let dstStride = CVPixelBufferGetBytesPerRow(buffer)
        for row in 0..<h { memcpy(dst + row * dstStride, src + row * stride, w * 4) }
        return true
    }
}

/// One receiver per NDI source, running only while a virtual camera uses it.
final class NDIInputHub {
    static let shared = NDIInputHub()
    private var feeds: [String: NDIInputFeed] = [:]
    private var users: [ObjectIdentifier: Int] = [:]

    func feed(_ source: String) -> NDIInputFeed {
        if let f = feeds[source] { return f }
        let f = NDIInputFeed(source: source)
        feeds[source] = f
        return f
    }

    func retain(_ feed: NDIInputFeed) {
        users[ObjectIdentifier(feed), default: 0] += 1
        if users[ObjectIdentifier(feed)] == 1 { feed.start() }
    }

    func release(_ feed: NDIInputFeed) {
        let k = ObjectIdentifier(feed)
        guard let n = users[k] else { return }
        if n > 1 { users[k] = n - 1; return }
        users[k] = nil
        feed.stop()
        if let key = feeds.first(where: { $0.value === feed })?.key { feeds[key] = nil }
    }
}
