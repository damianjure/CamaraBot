import Foundation
import CoreGraphics
import ImageIO

/// One window of a template: where it sits in the output picture and which part of which input
/// it shows. Nothing but plain data, so it can be tested without pictures or cameras.
struct TemplateCell: Codable, Hashable, Identifiable {
    var id = UUID()
    /// Where the cell sits in the output, 0 to 1, origin top left.
    var rect: CropRect
    /// The input, chosen the way a virtual camera chooses it: a capture device, an NDI source or a clip.
    var device = ""
    var deviceName: String?
    var ndiSource: String?
    var videoFile: String?
    var inputFormat: String?
    /// The part of the input shown, 0 to 1, origin top left. It fills the cell without distortion.
    var crop: CropRect = .full

    init(id: UUID = UUID(), rect: CropRect) {
        self.id = id
        self.rect = rect
    }

    private enum Keys: String, CodingKey { case id, rect, device, deviceName, ndiSource, videoFile, inputFormat, crop }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        rect = try c.decodeIfPresent(CropRect.self, forKey: .rect) ?? .full
        device = try c.decodeIfPresent(String.self, forKey: .device) ?? ""
        deviceName = try c.decodeIfPresent(String.self, forKey: .deviceName)
        ndiSource = try c.decodeIfPresent(String.self, forKey: .ndiSource)
        videoFile = try c.decodeIfPresent(String.self, forKey: .videoFile)
        inputFormat = try c.decodeIfPresent(String.self, forKey: .inputFormat)
        crop = try c.decodeIfPresent(CropRect.self, forKey: .crop) ?? .full
    }

    var inputSource: String? { ndiSource.flatMap { $0.isEmpty ? nil : $0 } }
    var hasInput: Bool { videoFile.map { !$0.isEmpty } == true || inputSource != nil || !device.isEmpty }

    /// What decides whether the cell's input must be opened again.
    var pipeline: String { [device, deviceName ?? "", ndiSource ?? "", videoFile ?? "", inputFormat ?? ""].joined(separator: "|") }
}

/// Several inputs laid out in windows and sent out as one NDI picture: a 2x2 or 4x4 grid, or the
/// windows of an imported PNG. It lives in the setup file under "templates".
struct OutputTemplate: Codable, Hashable, Identifiable {
    var id = UUID()
    var name = "Template"
    /// Off: it isn't composed or sent, and the setup is kept.
    var enabled = true
    var output: OutputSize = .p1080
    var ndiName: String
    var ndiGroups: String?
    var sendUYVY = false
    /// The picture drawn on top of the windows (a PNG with transparent windows), as a file name
    /// inside the templates folder. Nil for a plain grid.
    var overlay: String?
    /// A picture drawn behind the windows, the same way: a file name inside the templates folder.
    var background: String?
    var cells: [TemplateCell] = []

    init(id: UUID = UUID(), name: String = "Template", ndiName: String, cells: [TemplateCell] = []) {
        self.id = id
        self.name = name
        self.ndiName = ndiName
        self.cells = cells
    }

    private enum Keys: String, CodingKey { case id, name, enabled, output, ndiName, ndiGroups, sendUYVY, overlay, background, cells }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Template"
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        output = try c.decodeIfPresent(OutputSize.self, forKey: .output) ?? .p1080
        ndiName = try c.decodeIfPresent(String.self, forKey: .ndiName) ?? name
        ndiGroups = VirtualCamera.cleanGroups(try c.decodeIfPresent(String.self, forKey: .ndiGroups))
        sendUYVY = try c.decodeIfPresent(Bool.self, forKey: .sendUYVY) ?? false
        overlay = try c.decodeIfPresent(String.self, forKey: .overlay).flatMap { $0.isEmpty ? nil : $0 }
        background = try c.decodeIfPresent(String.self, forKey: .background).flatMap { $0.isEmpty ? nil : $0 }
        cells = try c.decodeIfPresent([TemplateCell].self, forKey: .cells) ?? []
    }

    /// What decides whether the template must be closed and opened again.
    var pipeline: String {
        ([output.rawValue, ndiName, ndiGroups ?? "", sendUYVY ? "u" : "b", overlay ?? "", background ?? ""] + cells.map { "\($0.id)\($0.rect)\($0.pipeline)" }).joined(separator: ";")
    }

    /// A grid of equal windows, row by row, left to right.
    static func grid(rows: Int, cols: Int) -> [TemplateCell] {
        let r = max(1, min(rows, 8)), c = max(1, min(cols, 8))
        return (0..<r).flatMap { row in
            (0..<c).map { col in
                TemplateCell(rect: CropRect(x: Double(col) / Double(c), y: Double(row) / Double(r), w: 1 / Double(c), h: 1 / Double(r)))
            }
        }
    }

    /// New windows laid out in a grid, keeping what each existing window shows, by position.
    mutating func useGrid(rows: Int, cols: Int) {
        let fresh = Self.grid(rows: rows, cols: cols)
        cells = fresh.enumerated().map { i, cell in
            guard i < cells.count else { return cell }
            var kept = cells[i]
            kept.rect = cell.rect
            return kept
        }
        overlay = nil
    }
}

enum TemplateGeometry {
    /// The part of `crop` that fills a cell without distortion: the widest or tallest piece of the
    /// crop with the cell's shape, centered in it. Aspects are width over height, in pixels.
    static func fill(_ crop: CropRect, sourceAspect: Double, cellAspect: Double) -> CropRect {
        guard sourceAspect > 0, cellAspect > 0, crop.w > 0, crop.h > 0 else { return crop }
        let cropAspect = (crop.w * sourceAspect) / crop.h
        if abs(cropAspect - cellAspect) < 0.0001 { return crop }
        if cropAspect > cellAspect {
            let w = crop.w * cellAspect / cropAspect
            return CropRect(x: crop.x + (crop.w - w) / 2, y: crop.y, w: w, h: crop.h)
        }
        let h = crop.h * cropAspect / cellAspect
        return CropRect(x: crop.x, y: crop.y + (crop.h - h) / 2, w: crop.w, h: h)
    }
}

/// Finds the transparent windows of an imported picture, so a PNG made in a design tool (a frame
/// with holes in it) becomes a template: one cell per hole, rows first, left to right.
enum TemplateWindows {
    static let maxCells = 16

    static func detect(_ image: CGImage) -> [CropRect] {
        let scale = min(1, 480.0 / Double(max(1, image.width)))
        let w = max(1, Int((Double(image.width) * scale).rounded())), h = max(1, Int((Double(image.height) * scale).rounded()))
        var alpha = [UInt8](repeating: 0, count: w * h)
        // Only the alpha channel is read, so the picture is drawn into an alpha-only bitmap.
        guard let context = CGContext(data: &alpha, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return [] }
        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        // CGContext rows count up from the bottom; flip so row 0 is the top of the picture.
        var hole = [Bool](repeating: false, count: w * h)
        for y in 0..<h { for x in 0..<w { hole[y * w + x] = alpha[(h - 1 - y) * w + x] < 32 } }
        var seen = [Bool](repeating: false, count: w * h)
        var boxes: [(minX: Int, minY: Int, maxX: Int, maxY: Int, area: Int)] = []
        var stack: [Int] = []
        for start in 0..<(w * h) where hole[start] && !seen[start] {
            var box = (minX: w, minY: h, maxX: 0, maxY: 0, area: 0)
            seen[start] = true
            stack.append(start)
            while let p = stack.popLast() {
                let x = p % w, y = p / w
                box.minX = min(box.minX, x); box.maxX = max(box.maxX, x)
                box.minY = min(box.minY, y); box.maxY = max(box.maxY, y)
                box.area += 1
                if x > 0, hole[p - 1], !seen[p - 1] { seen[p - 1] = true; stack.append(p - 1) }
                if x < w - 1, hole[p + 1], !seen[p + 1] { seen[p + 1] = true; stack.append(p + 1) }
                if y > 0, hole[p - w], !seen[p - w] { seen[p - w] = true; stack.append(p - w) }
                if y < h - 1, hole[p + w], !seen[p + w] { seen[p + w] = true; stack.append(p + w) }
            }
            // Specks of transparency (soft edges, anti-aliasing) are not windows.
            if Double(box.area) >= Double(w * h) * 0.004 { boxes.append(box) }
        }
        let biggest = boxes.sorted { $0.area > $1.area }.prefix(maxCells)
        let rects = biggest.map { CropRect(x: Double($0.minX) / Double(w), y: Double($0.minY) / Double(h),
                                           w: Double($0.maxX - $0.minX + 1) / Double(w), h: Double($0.maxY - $0.minY + 1) / Double(h)) }
        return ordered(rects)
    }

    /// Rows first (windows whose tops are within a few percent share a row), then left to right.
    static func ordered(_ rects: [CropRect]) -> [CropRect] {
        var rows: [[CropRect]] = []
        for r in rects.sorted(by: { $0.y < $1.y }) {
            if let last = rows.last, let top = last.first, abs(r.y - top.y) < max(0.03, top.h * 0.25) {
                rows[rows.count - 1].append(r)
            } else {
                rows.append([r])
            }
        }
        return rows.flatMap { $0.sorted { $0.x < $1.x } }
    }

    static func detect(fileAt url: URL) -> [CropRect]? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return detect(image)
    }
}
