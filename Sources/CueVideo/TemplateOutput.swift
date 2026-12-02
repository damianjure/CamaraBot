import Foundation
import CoreImage
import CoreVideo
import VideoToolbox
import NDIBridge

/// The templates folder inside the app's support folder: imported PNG frames are copied here, so a
/// template keeps working when the original file moves.
enum TemplateFiles {
    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CueVideo", isDirectory: true).appendingPathComponent("templates", isDirectory: true)
    }

    /// Copies a picture into the folder under a name of its own. Returns the file name to store in the template.
    static func importPicture(_ source: URL, into folder: URL = TemplateFiles.folder) throws -> String {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = UUID().uuidString + ".png"
        try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(name))
        return name
    }
}

/// Composes a template's windows into one picture and sends it out over NDI. Each window shows a
/// crop of its input, filled without distortion; the template's PNG, when there is one, goes on top.
/// All the windows are drawn by one Core Image render per picture, not one per window.
final class TemplateOutput: @unchecked Sendable {
    struct SenderOperations {
        var open: (UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> UnsafeMutableRawPointer?
        var send: (UnsafeMutableRawPointer?, UnsafePointer<UInt8>?, Int32, Int32, Int32, Int32, Int32, Int32) -> Void
        var close: (UnsafeMutableRawPointer?) -> Void

        static let ndi = SenderOperations(open: ndi_send_open_groups, send: ndi_send_frame_format, close: ndi_send_close)
    }

    private let senderOperations: SenderOperations
    private var current: OutputTemplate
    /// The setup it composes; changes that don't reopen it (crops, names) arrive through `update`.
    var template: OutputTemplate { lock.lock(); defer { lock.unlock() }; return current }
    private let lock = NSLock()
    /// Held while a frame is handed to NDI, and while the sender is destroyed: a frame is never sent
    /// on a sender being closed, which crashed the app inside libndi.
    private let sendLock: NSLock
    private var sender: UnsafeMutableRawPointer?
    private var pool: CVPixelBufferPool?
    private var yuvPool: CVPixelBufferPool?
    private var transfer: VTPixelTransferSession?
    private var triedAt = Date.distantPast
    private var closed = false
    private var sentCount = 0
    private var lastSent = Date.distantPast
    private var runtimeMissing = false
    private var composeMs = 0.0
    /// The PNG frame, drawn once at the output size.
    private let overlay: CIImage?
    /// The picture behind the windows, drawn once at the output size.
    private let background: CIImage?

    init(_ template: OutputTemplate, overlayFolder: URL = TemplateFiles.folder, senderOperations: SenderOperations = .ndi, sendLock: NSLock = NSLock()) {
        self.senderOperations = senderOperations
        self.sendLock = sendLock
        current = template
        overlay = template.overlay.flatMap { Self.loadOverlay(overlayFolder.appendingPathComponent($0), size: template.output) }
        background = template.background.flatMap { Self.loadOverlay(overlayFolder.appendingPathComponent($0), size: template.output) }
    }

    struct Stats {
        var sent = 0
        var live = false
        var runtimeMissing = false
        var composeMs = 0.0
    }

    var stats: Stats {
        lock.lock(); defer { lock.unlock() }
        return Stats(sent: sentCount, live: Date().timeIntervalSince(lastSent) < 2, runtimeMissing: runtimeMissing, composeMs: composeMs)
    }

    /// The PNG scaled to the output size once, so each picture only has to lay it on top.
    static func loadOverlay(_ url: URL, size: OutputSize) -> CIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let w = size.width, h = size.height
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let scaled = context.makeImage() else { return nil }
        return CIImage(cgImage: scaled, options: [.colorSpace: NSNull()])
    }

    /// Takes a changed setup that keeps the same windows, inputs and output (a new crop, a name).
    func update(_ template: OutputTemplate) {
        lock.lock(); current = template; lock.unlock()
    }

    /// Closes the sender. A frame being sent finishes first: the sender is destroyed after it, never
    /// during it (that raced the render with the close and crashed inside libndi).
    func close() {
        sendLock.lock()
        defer { sendLock.unlock() }
        lock.lock()
        closed = true
        let s = sender
        sender = nil
        let t = transfer
        transfer = nil
        let name = current.ndiName
        pool = nil
        yuvPool = nil
        lock.unlock()
        if let t { VTPixelTransferSessionInvalidate(t) }
        guard let s else { return }
        senderOperations.close(s)
        AppLog.shared.info("ndi", "sender closed: \(name)")
    }

    /// Composes the latest picture of each window (nil: nothing from that input yet, left black) and sends it.
    @discardableResult
    func send(_ frames: [UUID: CVPixelBuffer], fps: (n: Int32, d: Int32) = (30, 1)) -> CVPixelBuffer? {
        let began = DispatchTime.now().uptimeNanoseconds
        guard let composed = compose(frames) else { return nil }
        return sendComposed(composed, fps: fps, began: began)
    }

    @discardableResult
    func sendComposed(_ composed: CVPixelBuffer, fps: (n: Int32, d: Int32), began: UInt64) -> CVPixelBuffer {
        // Composing may take as long as it likes; sending may not overlap a close.
        sendLock.lock()
        defer { sendLock.unlock() }
        // Skipped when the output was closed while this frame was being composed.
        guard let sender = openSender() else { return composed }
        let out = template.sendUYVY ? (convertToUYVY(composed) ?? composed) : composed
        let uyvy = out !== composed
        CVPixelBufferLockBaseAddress(out, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(out, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(out) else { return composed }
        senderOperations.send(sender, base.assumingMemoryBound(to: UInt8.self), Int32(template.output.width), Int32(template.output.height),
                              Int32(CVPixelBufferGetBytesPerRow(out)), fps.n, fps.d, uyvy ? 1 : 0)
        let spent = Double(DispatchTime.now().uptimeNanoseconds - began) / 1e6
        lock.lock()
        sentCount += 1; lastSent = Date()
        composeMs = VirtualCameraRuntime.smoothed(composeMs, spent)
        let name = current.ndiName
        lock.unlock()
        if spent > AppLog.slowFrameMs { AppLog.shared.slowFrame(name, spent) }
        return composed
    }

    /// The template's picture as BGRA. Apart from `send` so it can be tested without NDI.
    func compose(_ frames: [UUID: CVPixelBuffer]) -> CVPixelBuffer? {
        let template = self.template
        guard let out = buffer(&pool, kCVPixelFormatType_32BGRA) else { return nil }
        let size = template.output
        let full = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        var picture = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 1)).cropped(to: full)
        if let background { picture = background.composited(over: picture) }
        for cell in template.cells {
            guard let frame = frames[cell.id] else { continue }
            let sw = Double(CVPixelBufferGetWidth(frame)), sh = Double(CVPixelBufferGetHeight(frame))
            // The cell on the output, in whole pixels; Core Image counts up from the bottom.
            let dest = CGRect(x: (cell.rect.x * Double(size.width)).rounded(), y: ((1 - cell.rect.y - cell.rect.h) * Double(size.height)).rounded(),
                              width: max(1, (cell.rect.w * Double(size.width)).rounded()), height: max(1, (cell.rect.h * Double(size.height)).rounded()))
            let part = TemplateGeometry.fill(cell.crop, sourceAspect: sw / sh, cellAspect: dest.width / dest.height)
            let box = CGRect(x: (part.x * sw).rounded(), y: ((1 - part.y - part.h) * sh).rounded(),
                             width: max(1, (part.w * sw).rounded()), height: max(1, (part.h * sh).rounded()))
            var image = CIImage(cvPixelBuffer: frame).cropped(to: box).transformed(by: CGAffineTransform(translationX: -box.minX, y: -box.minY))
            let sx = dest.width / box.width, sy = dest.height / box.height
            if abs(sx - 1) > 0.001 || abs(sy - 1) > 0.001 {
                let f = CIFilter.lanczosScaleTransform()
                f.inputImage = image
                f.scale = Float(sy)
                f.aspectRatio = Float(sx / sy)
                image = f.outputImage ?? image.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            }
            picture = image.transformed(by: CGAffineTransform(translationX: dest.minX, y: dest.minY)).cropped(to: dest).composited(over: picture)
        }
        if let overlay { picture = overlay.composited(over: picture) }
        FrameTools.context.render(picture, to: out, bounds: full, colorSpace: nil)
        return out
    }

    private func openSender() -> UnsafeMutableRawPointer? {
        lock.lock(); defer { lock.unlock() }
        if closed { return nil }
        if let sender { return sender }
        guard Date().timeIntervalSince(triedAt) > 5 else { return nil }
        triedAt = Date()
        let name = current.ndiName
        let s = name.withCString { n in (current.ndiGroups ?? "").withCString { senderOperations.open(n, $0) } }
        runtimeMissing = s == nil
        sender = s
        // AppLog escribe en disco de forma asíncrona; senderFailed puede esperar brevemente el lock de su rate limiter.
        if s != nil {
            AppLog.shared.info("ndi", "sender open: \(name)")
        } else {
            AppLog.shared.senderFailed(name, "the NDI runtime could not open it (NDI Tools not installed?)")
        }
        return s
    }

    private func buffer(_ pool: inout CVPixelBufferPool?, _ format: OSType) -> CVPixelBuffer? {
        lock.lock(); defer { lock.unlock() }
        if closed { return nil }
        if pool == nil {
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: format,
                kCVPixelBufferWidthKey as String: current.output.width,
                kCVPixelBufferHeightKey as String: current.output.height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
                kCVPixelBufferMetalCompatibilityKey as String: true,
            ]
            CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool)
        }
        guard let pool else { return nil }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        return out
    }

    private func convertToUYVY(_ bgra: CVPixelBuffer) -> CVPixelBuffer? {
        lock.lock()
        if transfer == nil { VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &transfer) }
        let t = transfer
        lock.unlock()
        guard let t, let yuv = buffer(&yuvPool, kCVPixelFormatType_422YpCbCr8) else { return nil }
        CVBufferSetAttachment(yuv, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(yuv, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(yuv, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        guard VTPixelTransferSessionTransferImage(t, from: bgra, to: yuv) == noErr else { return nil }
        return yuv
    }
}
