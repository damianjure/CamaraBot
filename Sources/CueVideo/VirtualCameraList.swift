import SwiftUI

// The compact list shared by Setup > Virtual cameras and Operate: one short row per camera and
// one expanded editor for the selected one, so many cameras don't make a long scroll.
// The logic (selection, what a row says) is plain values so it can be tested without a screen.

/// Which camera is selected, kept apart from the setup file: it only lives while the app is open.
enum VirtualCameraSelection {
    /// The chosen one while it still exists; otherwise (removed, or nothing chosen yet) the first.
    static func resolve(_ selected: UUID?, among ids: [UUID]) -> UUID? {
        if let selected, ids.contains(selected) { return selected }
        return ids.first
    }
}

/// Remembers the selection while the app is open, so leaving a page and coming back keeps it.
/// Nothing here is saved to the setup file.
@MainActor
final class VirtualCameraSelectionStore: ObservableObject {
    static let shared = VirtualCameraSelectionStore()
    @Published var setup: UUID?
    @Published var operate: UUID?
    /// Operate's view: the list with the selected camera (default), or every screen at once.
    @Published var operateMode: OperateViewMode = .default
}

/// Operate's two views of the virtual cameras. Only lives while the app is open: not in the setup file.
enum OperateViewMode: String, CaseIterable, Identifiable {
    case list, allScreens

    static let `default`: OperateViewMode = .list
    var id: String { rawValue }

    var label: String {
        switch self {
        case .list: return tr("List", es: "Lista")
        case .allScreens: return tr("All screens", es: "Todas las pantallas")
        }
    }

    /// The grid has no steering buttons, so picking a tile goes back to the list with that camera
    /// selected, ready to steer.
    var afterPickingATile: OperateViewMode { .list }
}

/// How the "All screens" tiles are laid out. Plain numbers so it can be tested without a screen.
enum VirtualCameraGrid {
    static let spacing: CGFloat = 8
    /// Tiles shrink down to this and no further; past it the grid scrolls.
    static let minTileWidth: CGFloat = 120
    /// A lone camera is not stretched across the whole width.
    static let maxTileWidth: CGFloat = 320
    /// Room under each picture for the name and the badge.
    static let labelHeight: CGFloat = 26

    struct Layout: Equatable {
        var columns: Int
        var rows: Int
        var tileWidth: CGFloat
        var contentHeight: CGFloat
        /// True only when even the narrowest tiles do not fit in `maxHeight`.
        var scrolls: Bool
        var pictureHeight: CGFloat { tileWidth * 9 / 16 }
        var tileHeight: CGFloat { pictureHeight + VirtualCameraGrid.labelHeight }
    }

    /// The fewest columns (so the biggest tiles) that make all `count` tiles fit in `maxHeight` for a
    /// grid `width` wide. If even the narrowest tiles don't fit, as many columns as fit, and it scrolls.
    static func layout(width: CGFloat, count: Int, maxHeight: CGFloat) -> Layout {
        let w = max(width, 0)
        guard count > 0 else {
            return Layout(columns: 1, rows: 0, tileWidth: min(max(w, minTileWidth), maxTileWidth), contentHeight: 0, scrolls: false)
        }
        let widest = max(1, Int(((w + spacing) / (minTileWidth + spacing)).rounded(.down)))
        let fewest = max(1, Int(((w + spacing) / (maxTileWidth + spacing)).rounded(.up)))
        let top = min(count, widest)
        let start = min(fewest, top)

        func make(_ columns: Int) -> Layout {
            let tile = min(maxTileWidth, max(minTileWidth, (w - spacing * CGFloat(columns - 1)) / CGFloat(columns)))
            let rows = (count + columns - 1) / columns
            let tileHeight = tile * 9 / 16 + labelHeight
            let height = CGFloat(rows) * tileHeight + spacing * CGFloat(rows - 1)
            return Layout(columns: columns, rows: rows, tileWidth: tile, contentHeight: height, scrolls: height > maxHeight)
        }
        for c in start...top {
            let l = make(c)
            if !l.scrolls { return l }
        }
        return make(top)
    }
}

/// Where a virtual camera's picture comes from.
enum VirtualCameraInputKind: Hashable {
    case usb, ndi, file

    /// Same order as the camera card: a video file wins, then an NDI source, otherwise USB.
    init(_ cam: VirtualCamera) {
        self = cam.videoFile != nil ? .file : (cam.ndiSource == nil ? .usb : .ndi)
    }

    var label: String {
        switch self {
        case .usb: return tr("USB capture", es: "Capturadora USB")
        case .ndi: return tr("NDI source", es: "Fuente NDI")
        case .file: return tr("Video file", es: "Archivo de video")
        }
    }
}

enum VirtualCameraTone: Equatable { case neutral, ok, warning }

/// What a running camera reports, reduced to what a list row needs. Nil where there is no runtime yet.
struct VirtualCameraLive: Equatable {
    var captureLive: Bool
    var input: String
    var problem: String?
    var outputLive: Bool
    var runtimeMissing: Bool

    init(captureLive: Bool, input: String, problem: String?, outputLive: Bool, runtimeMissing: Bool) {
        self.captureLive = captureLive
        self.input = input
        self.problem = problem
        self.outputLive = outputLive
        self.runtimeMissing = runtimeMissing
    }

    init(_ s: VirtualCameraRuntime.Status) {
        self.init(captureLive: s.captureLive, input: s.input, problem: s.problem, outputLive: s.outputLive, runtimeMissing: s.runtimeMissing)
    }
}

/// The capture box's side of a camera.
enum CaptureSignal: Equatable {
    case off
    case missingInput(VirtualCameraInputKind)
    case starting
    case noSignal(String?)
    case receiving(String)

    var tone: VirtualCameraTone {
        switch self {
        case .receiving: return .ok
        case .missingInput, .noSignal: return .warning
        case .off, .starting: return .neutral
        }
    }

    var text: String {
        switch self {
        case .off: return tr("Off", es: "Apagada")
        case .missingInput(.usb): return tr("Missing input: capture device not found", es: "Falta la entrada: no se encuentra la capturadora")
        case .missingInput(.ndi): return tr("Missing input: no NDI source chosen", es: "Falta la entrada: no se eligió una fuente NDI")
        case .missingInput(.file): return tr("Missing input: no video file chosen", es: "Falta la entrada: no se eligió un archivo de video")
        case .starting: return tr("Starting…", es: "Iniciando…")
        case .noSignal(let why):
            if let why, !why.isEmpty { return tr("No signal: \(why)", es: "Sin señal: \(why)") }
            return tr("No signal", es: "Sin señal")
        case .receiving(let input): return tr("Receiving \(input)", es: "Recibiendo \(input)")
        }
    }
}

/// The NDI output's side of a camera.
enum OutputSignal: Equatable {
    case off
    case starting
    case sending
    /// Frames still go out, but the capture has no picture: not healthy.
    case sendingNoPicture
    case notSending
    case ndiMissing

    var tone: VirtualCameraTone {
        switch self {
        case .sending: return .ok
        case .sendingNoPicture, .notSending, .ndiMissing: return .warning
        case .off, .starting: return .neutral
        }
    }

    var text: String {
        switch self {
        case .off: return tr("Off", es: "Apagada")
        case .starting: return tr("Starting…", es: "Iniciando…")
        case .sending: return tr("Sending", es: "Enviando")
        case .sendingNoPicture: return tr("Sending, no picture", es: "Enviando, sin imagen")
        case .notSending: return tr("Not sending", es: "Sin enviar")
        case .ndiMissing: return tr("NDI not installed", es: "NDI no instalado")
        }
    }
}

/// One row of the list: the input, and the state of the capture and of the NDI output.
struct VirtualCameraSummary: Equatable {
    var kind: VirtualCameraInputKind
    var capture: CaptureSignal
    var output: OutputSignal

    /// - Parameters:
    ///   - deviceFound: whether the USB capture device is present; nil when not known (Operate doesn't scan devices).
    ///   - live: the running camera's status, nil when it isn't running yet.
    static func make(_ cam: VirtualCamera, deviceFound: Bool?, live: VirtualCameraLive?) -> VirtualCameraSummary {
        let kind = VirtualCameraInputKind(cam)
        guard cam.enabled else { return VirtualCameraSummary(kind: kind, capture: .off, output: .off) }

        let missing: Bool
        switch kind {
        case .usb: missing = deviceFound == false
        case .ndi: missing = (cam.ndiSource ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        case .file: missing = (cam.videoFile ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        }

        let capture: CaptureSignal
        if missing { capture = .missingInput(kind) }
        else if let live { capture = live.captureLive ? .receiving(live.input) : .noSignal(live.problem) }
        else { capture = .starting }

        let output: OutputSignal
        if let live {
            if live.runtimeMissing { output = .ndiMissing }
            else if !live.outputLive { output = .notSending }
            else if case .receiving = capture { output = .sending }
            else { output = .sendingNoPicture }
        } else {
            output = missing ? .notSending : .starting
        }
        return VirtualCameraSummary(kind: kind, capture: capture, output: output)
    }

    /// Anything the operator should look at: never true for a camera that is simply switched off or starting.
    var needsAttention: Bool { capture.tone == .warning || output.tone == .warning }

    /// A short label for what is wrong, nil when nothing is.
    var headline: String? {
        switch capture {
        case .missingInput: return tr("Missing input", es: "Falta la entrada")
        case .noSignal: return tr("No signal", es: "Sin señal")
        default: break
        }
        switch output {
        case .ndiMissing: return tr("NDI not installed", es: "NDI no instalado")
        case .notSending: return tr("Not sending", es: "Sin enviar")
        default: return nil
        }
    }
}

/// How tall the bounded list is: as tall as its rows, and no taller than `cap`. Never a fixed height.
enum VirtualCameraListSizing {
    /// A guess at one row (name line, status line and padding) used only until the real rows are measured.
    static let estimatedRowHeight: CGFloat = 56

    static func height(rowCount: Int, rowHeight: CGFloat, cap: CGFloat) -> CGFloat {
        min(CGFloat(max(rowCount, 0)) * max(rowHeight, 0), max(cap, 0))
    }
}

// MARK: - Views

/// A bounded list with its own scroll area: it never grows past `maxHeight`, however many cameras
/// there are. The selected row is marked and read out as selected.
struct VirtualCameraListBox<Row: View>: View {
    let ids: [UUID]
    let selected: UUID?
    var maxHeight: CGFloat
    let onSelect: (UUID) -> Void
    @ViewBuilder let row: (UUID) -> Row
    /// The rows' own height, so a short list is as short as it is and a long one stops at `maxHeight`.
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        ScrollView(.vertical) {
            VStack(spacing: 0) {
                ForEach(ids, id: \.self) { id in
                    let on = id == selected
                    Button { onSelect(id) } label: {
                        row(id)
                            .padding(.horizontal, T.s3).padding(.vertical, T.s2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(on ? T.accentSoft : Color.clear)
                            .overlay(alignment: .leading) { Rectangle().fill(on ? T.accent : Color.clear).frame(width: 3) }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    if id != ids.last { Rectangle().fill(T.line).frame(height: 1) }
                }
            }
            .background(GeometryReader { g in Color.clear.preference(key: ListContentHeight.self, value: g.size.height) })
        }
        .onPreferenceChange(ListContentHeight.self) { contentHeight = $0 }
        .frame(height: VirtualCameraListSizing.height(rowCount: ids.count,
                                                      rowHeight: contentHeight > 0 ? contentHeight / CGFloat(max(ids.count, 1)) : VirtualCameraListSizing.estimatedRowHeight,
                                                      cap: maxHeight))
        .background(RoundedRectangle(cornerRadius: T.rMD).fill(T.surface))
        .clipShape(RoundedRectangle(cornerRadius: T.rMD))
        .overlay(RoundedRectangle(cornerRadius: T.rMD).stroke(T.line))
    }
}

private struct ListContentHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// A status in words, with a mark for a warning, so it is never told by colour alone.
struct VirtualCameraStatusText: View {
    let text: String
    let tone: VirtualCameraTone

    var body: some View {
        HStack(spacing: 4) {
            if tone == .warning { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)) }
            Text(text).lineLimit(1)
        }
        .font(.sans(12, tone == .warning ? .semibold : .regular))
        .foregroundStyle(tone == .warning ? T.warning : (tone == .ok ? T.success : T.inkSubtle))
        .help(text)
    }
}

/// A Setup row: name, input kind, and the capture and NDI output states.
struct VirtualCameraSetupRow: View {
    let cam: VirtualCamera
    let devices: [CaptureDeviceInfo]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let summary = VirtualCameraSummary.make(cam, deviceFound: deviceFound, live: VirtualCameras.shared.runtime(for: cam.id).map { VirtualCameraLive($0.status()) })
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: T.s2) {
                    Text(cam.name).font(.sans(13, .semibold)).foregroundStyle(cam.enabled ? T.ink : T.inkSubtle).lineLimit(1)
                    Text(summary.kind.label).font(.sans(11)).foregroundStyle(T.inkSubtle).lineLimit(1)
                    Spacer(minLength: 0)
                    if let h = summary.headline { Badge(text: h, tone: .warning) }
                }
                HStack(spacing: T.s4) {
                    status("Capture", summary.capture.text, summary.capture.tone)
                    status("NDI output", summary.output.text, summary.output.tone)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var deviceFound: Bool? {
        guard VirtualCameraInputKind(cam) == .usb else { return nil }
        let id = CaptureFeed.resolve(id: cam.device, name: cam.deviceName, among: devices.map { ($0.id, $0.name) })
        return devices.contains { $0.id == id }
    }

    private func status(_ label: String, _ text: String, _ tone: VirtualCameraTone) -> some View {
        HStack(spacing: 4) {
            Text(label).font(.sans(11, .semibold)).foregroundStyle(T.inkMuted)
            VirtualCameraStatusText(text: text, tone: tone)
        }
    }
}

/// An Operate row: name, tally, and what the camera is doing (or what is wrong with it).
struct VirtualCameraOperateRow: View {
    let cam: VirtualCamera

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let status = VirtualCameras.shared.runtime(for: cam.id)?.status()
            let summary = VirtualCameraSummary.make(cam, deviceFound: nil, live: status.map(VirtualCameraLive.init))
            HStack(spacing: T.s2) {
                Text(cam.name).font(.sans(13, .semibold)).foregroundStyle(T.ink).lineLimit(1)
                TallyBadge(ndiName: cam.ndiName)
                Spacer(minLength: T.s2)
                if summary.needsAttention || status == nil {
                    VirtualCameraStatusText(text: summary.needsAttention ? (summary.headline ?? summary.capture.text) : summary.capture.text,
                                            tone: summary.needsAttention ? .warning : .neutral)
                } else if let status {
                    VirtualCameraStatusText(text: status.steeringText, tone: .neutral)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
