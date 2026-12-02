import XCTest
import CoreGraphics
import CoreVideo
import ImageIO
import UniformTypeIdentifiers
@testable import CueVideo

final class FreeTemplateGeometryTests: XCTestCase {
    func testSmallWindowLeavesSeparateMoveAndCropTargets() {
        let width = 28.0, height = 15.75
        let controls = FreeTemplateGeometry.controls(width: width, height: height)
        XCTAssertGreaterThan(controls.barHeight, 0)
        XCTAssertLessThan(2 * controls.handleSize, width)
        XCTAssertLessThan(max(controls.barHeight, controls.handleSize) + controls.handleSize, height)
    }

    func testMoveClampsWithoutChangingSize() {
        let rect = CropRect(x: 0.25, y: 0.25, w: 0.5, h: 0.5)
        XCTAssertEqual(FreeTemplateGeometry.move(rect, dx: 1, dy: -1),
                       CropRect(x: 0.5, y: 0, w: 0.5, h: 0.5))
    }

    func testResizeAnchorsOppositeCornerAndStaysOnCanvas() {
        let rect = CropRect(x: 0.25, y: 0.25, w: 0.5, h: 0.5)
        XCTAssertEqual(FreeTemplateGeometry.resize(rect, dx: -1, dy: 1, left: true, top: false),
                       CropRect(x: 0, y: 0.25, w: 0.75, h: 0.75))
        let small = FreeTemplateGeometry.resize(rect, dx: -1, dy: -1, left: false, top: false)
        XCTAssertEqual(small.x, rect.x)
        XCTAssertEqual(small.y, rect.y)
        XCTAssertEqual(small.w, 0.05, accuracy: 0.0001)
        XCTAssertEqual(small.h, 0.05, accuracy: 0.0001)
    }
}

/// Templates: windows laid out on one output, each showing a crop of an input.
final class TemplateTests: XCTestCase {
    // MARK: Helpers

    func solid(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ w: Int = 640, _ h: Int = 360) -> CVPixelBuffer {
        var buf: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buf)
        let out = buf!
        CVPixelBufferLockBaseAddress(out, [])
        let base = CVPixelBufferGetBaseAddress(out)!.assumingMemoryBound(to: UInt8.self), stride = CVPixelBufferGetBytesPerRow(out)
        for y in 0..<h { for x in 0..<w { let p = base + y * stride + x * 4; p[0] = b; p[1] = g; p[2] = r; p[3] = 255 } }
        CVPixelBufferUnlockBaseAddress(out, [])
        return out
    }

    /// Red top left, green top right, blue bottom left, white bottom right.
    func quarters(_ w: Int = 640, _ h: Int = 360) -> CVPixelBuffer {
        let out = solid(0, 0, 0, w, h)
        CVPixelBufferLockBaseAddress(out, [])
        let base = CVPixelBufferGetBaseAddress(out)!.assumingMemoryBound(to: UInt8.self), stride = CVPixelBufferGetBytesPerRow(out)
        for y in 0..<h { for x in 0..<w {
            let top = y < h / 2, left = x < w / 2
            let (r, g, b): (UInt8, UInt8, UInt8) = top ? (left ? (255, 0, 0) : (0, 255, 0)) : (left ? (0, 0, 255) : (255, 255, 255))
            let p = base + y * stride + x * 4; p[0] = b; p[1] = g; p[2] = r
        } }
        CVPixelBufferUnlockBaseAddress(out, [])
        return out
    }

    func pixel(_ b: CVPixelBuffer, _ fx: Double, _ fy: Double) -> (Int, Int, Int) {
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b)
        let p = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self)
            + Int(fy * Double(h - 1)) * CVPixelBufferGetBytesPerRow(b) + Int(fx * Double(w - 1)) * 4
        return (Int(p[2]), Int(p[1]), Int(p[0]))
    }

    func assertColor(_ p: (Int, Int, Int), _ c: (Int, Int, Int), _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(p.0, c.0, accuracy: 4, "red: \(message)", file: file, line: line)
        XCTAssertEqual(p.1, c.1, accuracy: 4, "green: \(message)", file: file, line: line)
        XCTAssertEqual(p.2, c.2, accuracy: 4, "blue: \(message)", file: file, line: line)
    }

    /// A PNG of `w`x`h` filled with a color, with the given rectangles (pixels, top left origin) cut out transparent.
    func png(_ dir: URL, name: String, _ w: Int, _ h: Int, color: (UInt8, UInt8, UInt8), holes: [CGRect] = []) -> URL {
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let inHole = holes.contains { $0.contains(CGPoint(x: x, y: y)) }
            let p = (y * w + x) * 4
            if !inHole { bytes[p] = color.0; bytes[p + 1] = color.1; bytes[p + 2] = color.2; bytes[p + 3] = 255 }
        } }
        let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let url = dir.appendingPathComponent(name)
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url
    }

    func scratch() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("templates-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    // MARK: Layout

    func testGridsHaveTheRightWindowsRowByRow() {
        let two = OutputTemplate.grid(rows: 2, cols: 2)
        XCTAssertEqual(two.count, 4)
        XCTAssertEqual(two[1].rect, CropRect(x: 0.5, y: 0, w: 0.5, h: 0.5))
        XCTAssertEqual(two[2].rect, CropRect(x: 0, y: 0.5, w: 0.5, h: 0.5))
        let four = OutputTemplate.grid(rows: 4, cols: 4)
        XCTAssertEqual(four.count, 16)
        XCTAssertEqual(four[15].rect, CropRect(x: 0.75, y: 0.75, w: 0.25, h: 0.25))
    }

    func testChangingTheGridKeepsWhatEachWindowShows() {
        var t = OutputTemplate(ndiName: "T", cells: OutputTemplate.grid(rows: 2, cols: 2))
        t.cells[0].ndiSource = "PC (Cam)"
        t.cells[0].crop = CropRect(x: 0.1, y: 0.1, w: 0.5, h: 0.5)
        t.overlay = "frame.png"
        t.useGrid(rows: 4, cols: 4)
        XCTAssertEqual(t.cells.count, 16)
        XCTAssertEqual(t.cells[0].ndiSource, "PC (Cam)")
        XCTAssertEqual(t.cells[0].crop, CropRect(x: 0.1, y: 0.1, w: 0.5, h: 0.5))
        XCTAssertEqual(t.cells[0].rect, CropRect(x: 0, y: 0, w: 0.25, h: 0.25))
        XCTAssertNil(t.overlay, "a plain grid has no frame on top")
    }

    func testACropFillsAWindowWithoutDistortion() {
        // A full 16:9 picture in a square window: the middle square of it.
        let sq = TemplateGeometry.fill(.full, sourceAspect: 16.0 / 9, cellAspect: 1)
        XCTAssertEqual(sq.h, 1, accuracy: 1e-9)
        XCTAssertEqual(sq.w * 16.0 / 9, 1, accuracy: 1e-9, "square in pixels")
        XCTAssertEqual(sq.x, (1 - sq.w) / 2, accuracy: 1e-9, "centered")
        // A tall window from a 16:9 picture the other way round.
        let tall = TemplateGeometry.fill(.full, sourceAspect: 1, cellAspect: 2)
        XCTAssertEqual(tall.w, 1, accuracy: 1e-9)
        XCTAssertEqual(tall.h, 0.5, accuracy: 1e-9)
        XCTAssertEqual(tall.y, 0.25, accuracy: 1e-9)
        // Already the right shape (a 16:9 crop of a 16:9 picture into a 16:9 window): untouched.
        let same = CropRect(x: 0.2, y: 0.2, w: 0.4, h: 0.4)
        XCTAssertEqual(TemplateGeometry.fill(same, sourceAspect: 16.0 / 9, cellAspect: 16.0 / 9), same)
    }

    // MARK: Setup file

    func testASetupWithoutTemplatesStillLoadsAndTemplatesRoundTrip() throws {
        let old = try JSONDecoder().decode(CueConfig.self, from: Data("{\"me\":1}".utf8))
        XCTAssertEqual(old.templates, [])
        var t = OutputTemplate(name: "Quad", ndiName: "Quad", cells: OutputTemplate.grid(rows: 2, cols: 2))
        t.background = "bg.png"
        t.cells[3].videoFile = "/tmp/clip.mov"
        var c = CueConfig()
        c.templates = [t]
        let back = try JSONDecoder().decode(CueConfig.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back.templates, [t])
        let bare = try JSONDecoder().decode(OutputTemplate.self, from: Data("{\"ndiName\":\"X\"}".utf8))
        XCTAssertEqual(bare.cells, [])
        XCTAssertEqual(bare.output, .p1080)
    }

    func testOnlyAChangeThatNeedsTheInputsReopenedChangesThePipeline() {
        var a = OutputTemplate(ndiName: "T", cells: OutputTemplate.grid(rows: 2, cols: 2))
        let before = a.pipeline
        a.name = "Another name"
        a.enabled = false
        XCTAssertEqual(a.pipeline, before)
        a.cells[0].ndiSource = "PC (Cam)"
        XCTAssertNotEqual(a.pipeline, before)
    }

    // MARK: Composing

    func testTwoByTwoPutsEachInputInItsWindowAndLeavesMissingOnesBlack() {
        let t = OutputTemplate(ndiName: "T", cells: OutputTemplate.grid(rows: 2, cols: 2))
        let out = TemplateOutput(t)
        let frames: [UUID: CVPixelBuffer] = [t.cells[0].id: solid(255, 0, 0), t.cells[1].id: solid(0, 255, 0), t.cells[2].id: solid(0, 0, 255)]
        guard let b = out.compose(frames) else { return XCTFail("nothing rendered") }
        XCTAssertEqual(CVPixelBufferGetWidth(b), 1920)
        XCTAssertEqual(CVPixelBufferGetHeight(b), 1080)
        assertColor(pixel(b, 0.25, 0.25), (255, 0, 0), "top left")
        assertColor(pixel(b, 0.75, 0.25), (0, 255, 0), "top right")
        assertColor(pixel(b, 0.25, 0.75), (0, 0, 255), "bottom left")
        assertColor(pixel(b, 0.75, 0.75), (0, 0, 0), "bottom right has no input yet")
    }

    func testEachWindowShowsItsOwnCropTheRightWayUp() {
        // The same picture in all four windows, a different quarter in each.
        var t = OutputTemplate(ndiName: "T", cells: OutputTemplate.grid(rows: 2, cols: 2))
        let crops = [CropRect(x: 0.05, y: 0.05, w: 0.4, h: 0.4), CropRect(x: 0.55, y: 0.05, w: 0.4, h: 0.4),
                     CropRect(x: 0.05, y: 0.55, w: 0.4, h: 0.4), CropRect(x: 0.55, y: 0.55, w: 0.4, h: 0.4)]
        for i in 0..<4 { t.cells[i].crop = crops[i] }
        let shared = quarters()
        let frames = Dictionary(uniqueKeysWithValues: t.cells.map { ($0.id, shared) })
        guard let b = TemplateOutput(t).compose(frames) else { return XCTFail("nothing rendered") }
        assertColor(pixel(b, 0.25, 0.25), (255, 0, 0), "red quarter in the top left window")
        assertColor(pixel(b, 0.75, 0.25), (0, 255, 0), "green quarter in the top right window")
        assertColor(pixel(b, 0.25, 0.75), (0, 0, 255), "blue quarter in the bottom left window")
        assertColor(pixel(b, 0.75, 0.75), (255, 255, 255), "white quarter in the bottom right window")
    }

    func testABackgroundShowsAroundFreelyPlacedWindows() throws {
        let dir = try scratch()
        _ = png(dir, name: "bg.png", 192, 108, color: (0, 0, 200))
        var t = OutputTemplate(ndiName: "T", cells: [TemplateCell(rect: CropRect(x: 0.1, y: 0.1, w: 0.4, h: 0.4))])
        t.background = "bg.png"
        guard let b = TemplateOutput(t, overlayFolder: dir).compose([t.cells[0].id: solid(255, 0, 0)]) else { return XCTFail("nothing rendered") }
        assertColor(pixel(b, 0.3, 0.3), (255, 0, 0), "the window is on top of the background")
        assertColor(pixel(b, 0.8, 0.8), (0, 0, 200), "the background shows around it")
    }

    func testAFrameOnTopHidesWhatIsUnderItAndShowsTheWindows() throws {
        let dir = try scratch()
        // A frame with one hole in the left half.
        _ = png(dir, name: "frame.png", 400, 200, color: (250, 250, 0), holes: [CGRect(x: 40, y: 40, width: 120, height: 120)])
        var t = OutputTemplate(ndiName: "T", cells: [TemplateCell(rect: CropRect(x: 0, y: 0, w: 0.5, h: 1))])
        t.overlay = "frame.png"
        guard let b = TemplateOutput(t, overlayFolder: dir).compose([t.cells[0].id: solid(255, 0, 0)]) else { return XCTFail("nothing rendered") }
        assertColor(pixel(b, 0.20, 0.5), (255, 0, 0), "through the hole")
        assertColor(pixel(b, 0.05, 0.5), (250, 250, 0), "the frame covers the window outside the hole")
        assertColor(pixel(b, 0.75, 0.5), (250, 250, 0), "the frame covers the rest")
    }

    // MARK: PNG windows

    func testTheHolesOfAPNGBecomeWindowsRowByRow() throws {
        let dir = try scratch()
        // Holes listed out of order: bottom right, top right, top left, bottom left.
        let holes = [CGRect(x: 220, y: 170, width: 160, height: 100), CGRect(x: 220, y: 30, width: 160, height: 100),
                     CGRect(x: 20, y: 30, width: 160, height: 100), CGRect(x: 20, y: 170, width: 160, height: 100)]
        let url = png(dir, name: "quad.png", 400, 300, color: (30, 30, 30), holes: holes)
        guard let found = TemplateWindows.detect(fileAt: url) else { return XCTFail("the picture didn't load") }
        XCTAssertEqual(found.count, 4)
        let expected = [CGRect(x: 20, y: 30, width: 160, height: 100), CGRect(x: 220, y: 30, width: 160, height: 100),
                        CGRect(x: 20, y: 170, width: 160, height: 100), CGRect(x: 220, y: 170, width: 160, height: 100)]
        for (r, e) in zip(found, expected) {
            XCTAssertEqual(r.x, e.minX / 400, accuracy: 0.01)
            XCTAssertEqual(r.y, e.minY / 300, accuracy: 0.01)
            XCTAssertEqual(r.w, e.width / 400, accuracy: 0.01)
            XCTAssertEqual(r.h, e.height / 300, accuracy: 0.01)
        }
    }

    func testAPictureWithNoHolesHasNoWindowsAndSpecksAreIgnored() throws {
        let dir = try scratch()
        XCTAssertEqual(TemplateWindows.detect(fileAt: png(dir, name: "plain.png", 200, 100, color: (9, 9, 9)))?.count, 0)
        XCTAssertEqual(TemplateWindows.detect(fileAt: png(dir, name: "speck.png", 200, 100, color: (9, 9, 9), holes: [CGRect(x: 10, y: 10, width: 3, height: 3)]))?.count, 0)
        XCTAssertNil(TemplateWindows.detect(fileAt: dir.appendingPathComponent("missing.png")))
    }

    func testImportingAPictureCopiesItUnderANameOfItsOwn() throws {
        let dir = try scratch(), folder = try scratch()
        let source = png(dir, name: "mine.png", 20, 20, color: (1, 2, 3))
        let name = try TemplateFiles.importPicture(source, into: folder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path))
        try FileManager.default.removeItem(at: source)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path), "still there when the original is gone")
    }
}

final class TemplateUpdateTests: XCTestCase {
    func testANewCropReachesARunningOutputWithoutReopeningIt() {
        let helper = TemplateTests()
        var t = OutputTemplate(ndiName: "T", cells: [TemplateCell(rect: .full)])
        let out = TemplateOutput(t)
        let frame = helper.quarters()
        t.cells[0].crop = CropRect(x: 0.55, y: 0.55, w: 0.4, h: 0.4)
        out.update(t)
        guard let b = out.compose([t.cells[0].id: frame]) else { return XCTFail("nothing rendered") }
        helper.assertColor(helper.pixel(b, 0.5, 0.5), (255, 255, 255), "the new crop (bottom right quarter) is shown")
    }
}
