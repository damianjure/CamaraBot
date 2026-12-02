import SwiftUI

/// Operate page: a short list of the running virtual cameras (and templates) with its own scroll,
/// and below or beside it the one selected: the whole captured picture with the crop drawn on it
/// (what goes out over NDI), and the buttons to steer it: the shot to follow (Close, Waist, Full),
/// Follow, Wide and Hold. The list is bounded, so many cameras never push Next, Live and the
/// camera controls off the screen, and nothing runs off the right edge.
struct VirtualOperatorStrip: View {
    /// Large: Operate without a switcher, with room for a taller list and a big picture.
    /// Small: under the switcher's sources, where height is tight.
    var large = false
    @EnvironmentObject var store: ConfigStore
    @ObservedObject private var selection = VirtualCameraSelectionStore.shared

    var body: some View {
        let cams = store.config.virtualCameras.filter(\.enabled)
        let templates = store.config.templates.filter(\.enabled)
        let ids = cams.map(\.id) + templates.map(\.id)
        if !ids.isEmpty {
            let current = VirtualCameraSelection.resolve(selection.operate, among: ids)
            let list = VirtualCameraListBox(ids: ids, selected: current, maxHeight: large ? 320 : 132) { selection.operate = $0 } row: { id in
                if let cam = cams.first(where: { $0.id == id }) {
                    VirtualCameraOperateRow(cam: cam)
                } else if let t = templates.first(where: { $0.id == id }) {
                    HStack(spacing: T.s2) {
                        Text(t.name).font(.sans(13, .semibold)).foregroundStyle(T.ink).lineLimit(1)
                        TallyBadge(ndiName: t.ndiName)
                        Spacer(minLength: T.s2)
                        Text(tr("Template", es: "Plantilla")).font(.sans(12)).foregroundStyle(T.inkSubtle)
                    }
                }
            }
            let editor = Group {
                if let cam = cams.first(where: { $0.id == current }) {
                    VirtualOperatorTile(cam: cam, large: large)
                        .id(cam.id)
                } else if let t = templates.first(where: { $0.id == current }) {
                    TemplateOperatorTile(template: t, width: large ? 420 : 260)
                        .id(t.id)
                }
            }
            VStack(alignment: .leading, spacing: T.s3) {
                Picker("", selection: $selection.operateMode) {
                    ForEach(OperateViewMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 320)
                .help(tr("List: one camera to steer. All screens: every camera at once.", es: "Lista: una cámara para manejar. Todas las pantallas: todas las cámaras a la vez."))
                switch selection.operateMode {
                case .list:
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: T.s4) {
                            list.frame(width: large ? 300 : 260)
                            editor.frame(maxWidth: large ? 760 : .infinity, alignment: .leading)
                        }
                        VStack(alignment: .leading, spacing: T.s3) {
                            list
                            editor.frame(maxWidth: large ? 760 : .infinity, alignment: .leading)
                        }
                    }
                case .allScreens:
                    VirtualCameraAllScreens(cams: cams, templates: templates, selected: current, maxHeight: large ? 520 : 300) { id in
                        selection.operate = id
                        selection.operateMode = selection.operateMode.afterPickingATile
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Operate, "All screens": every enabled camera and template as a small tile in an adaptive grid.
/// The tiles shrink (down to a floor) so a handful fit without scrolling; the grid scrolls only past that.
/// A tile has no steering buttons: clicking it selects it.
struct VirtualCameraAllScreens: View {
    let cams: [VirtualCamera]
    let templates: [OutputTemplate]
    let selected: UUID?
    let maxHeight: CGFloat
    let onPick: (UUID) -> Void
    @State private var width: CGFloat = 0

    var body: some View {
        let count = cams.count + templates.count
        let l = VirtualCameraGrid.layout(width: width, count: count, maxHeight: maxHeight)
        let columns = Array(repeating: GridItem(.fixed(l.tileWidth), spacing: VirtualCameraGrid.spacing, alignment: .top), count: l.columns)
        ScrollView(.vertical) {
            LazyVGrid(columns: columns, alignment: .leading, spacing: VirtualCameraGrid.spacing) {
                ForEach(cams) { cam in
                    VirtualCameraScreenTile(cam: cam, selected: cam.id == selected, layout: l) { onPick(cam.id) }
                }
                ForEach(templates) { t in
                    TemplateScreenTile(template: t, selected: t.id == selected, layout: l) { onPick(t.id) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDisabled(!l.scrolls)
        .frame(height: min(l.contentHeight, maxHeight))
        .frame(maxWidth: .infinity)
        .background(GeometryReader { g in Color.clear.preference(key: GridWidth.self, value: g.size.width) })
        .onPreferenceChange(GridWidth.self) { if abs($0 - width) > 0.5 { width = $0 } }
    }
}

private struct GridWidth: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// The frame of one tile: the picture, then the name and the tally. The selected one is outlined.
struct ScreenTileFrame<Picture: View>: View {
    let name: String
    let ndiName: String
    let selected: Bool
    let layout: VirtualCameraGrid.Layout
    /// What is wrong, in amber: "No signal" and the like. Nil when nothing is.
    let warning: (text: String, tone: VirtualCameraTone)?
    let action: () -> Void
    @ViewBuilder let picture: () -> Picture

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    Color.black
                    picture()
                    if let warning {
                        VirtualCameraStatusText(text: warning.text, tone: warning.tone)
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(Color.black.opacity(0.7))
                    }
                }
                .frame(width: layout.tileWidth, height: layout.pictureHeight)
                .clipped()
                HStack(spacing: T.s1) {
                    Text(name).font(.sans(12, .semibold)).foregroundStyle(T.ink).lineLimit(1)
                    TallyBadge(ndiName: ndiName)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 6)
                .frame(width: layout.tileWidth, height: VirtualCameraGrid.labelHeight, alignment: .leading)
            }
            .background(selected ? T.accentSoft : T.surface)
            .overlay(Rectangle().stroke(selected ? T.accent : T.line, lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name + (warning.map { ", " + $0.text } ?? ""))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .help(tr("Select \(name) to steer it", es: "Elegir \(name) para manejarla"))
    }
}

struct VirtualCameraScreenTile: View {
    let cam: VirtualCamera
    let selected: Bool
    let layout: VirtualCameraGrid.Layout
    let action: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let runtime = VirtualCameras.shared.runtime(for: cam.id)
            let status = runtime?.status()
            let summary = VirtualCameraSummary.make(cam, deviceFound: nil, live: status.map(VirtualCameraLive.init))
            let warning: (text: String, tone: VirtualCameraTone)? = summary.needsAttention
                ? (summary.headline ?? summary.capture.text, .warning)
                : (status == nil ? (summary.capture.text, .neutral) : nil)
            ScreenTileFrame(name: cam.name, ndiName: cam.ndiName, selected: selected, layout: layout, warning: warning, action: action) {
                if let image = runtime?.preview() {
                    Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
                }
            }
        }
    }
}

struct TemplateScreenTile: View {
    let template: OutputTemplate
    let selected: Bool
    let layout: VirtualCameraGrid.Layout
    let action: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let status = Templates.shared.runtime(for: template.id)?.status()
            let warning: (text: String, tone: VirtualCameraTone)? = {
                guard let status else { return (tr("Starting…", es: "Iniciando…"), .neutral) }
                if status.runtimeMissing { return (tr("NDI not installed", es: "NDI no instalado"), .warning) }
                if status.cellsLive.contains(false) { return (tr("No signal", es: "Sin señal"), .warning) }
                return nil
            }()
            ScreenTileFrame(name: template.name, ndiName: template.ndiName, selected: selected, layout: layout, warning: warning, action: action) {
                // The same preview as the selected-editor mode, but a tile click selects instead of dragging a window.
                TemplatePreview(template: template, setCrop: { _, _ in }, maxWidth: layout.tileWidth)
                    .allowsHitTesting(false)
            }
        }
    }
}

struct VirtualOperatorTile: View {
    let cam: VirtualCamera
    var large = false
    @EnvironmentObject var store: ConfigStore

    var body: some View {
        // Refreshed a few times a second: the picture, the crop and the mode.
        TimelineView(.periodic(from: .now, by: 0.2)) { _ in
            let runtime = VirtualCameras.shared.runtime(for: cam.id)
            let status = runtime?.status()
            let info = VStack(alignment: .leading, spacing: T.s2) {
                HStack(spacing: T.s2) {
                    Text(cam.name).font(.sans(13, .semibold)).foregroundStyle(T.ink).lineLimit(1)
                    TallyBadge(ndiName: cam.ndiName)
                    Text(statusText(status)).font(.sans(12)).foregroundStyle(T.inkSubtle).lineLimit(1)
                }
                HStack(spacing: T.s2) {
                    ForEach(ShotSize.allCases) { size in
                        button(size.short, active: status?.mode == "follow" && status?.shot == size.rawValue) {
                            setShot(size)
                            runtime?.followPerson()
                        }
                    }
                    Rectangle().fill(T.line).frame(width: 1, height: 22)
                    button("Follow", active: status?.mode == "follow") { runtime?.followPerson() }
                    button("Wide", active: status?.mode == "wide") { runtime?.wide() }
                    button("Hold", active: status?.mode == "hold") { runtime?.hold() }
                }
                HStack(spacing: T.s2) {
                    button("Zoom +", active: false) { runtime?.zoomManually(by: 0.85) }
                    button("Zoom −", active: false) { runtime?.zoomManually(by: 1 / 0.85) }
                    button("Save shot", active: false) { saveShot(runtime) }
                        .help(tr("Saves the crop as it is now, to go back to with one click", es: "Guarda el recorte como está ahora, para volver con un clic"))
                    Text(tr("Drag on the picture to frame it by hand", es: "Arrastrá sobre la imagen para encuadrar a mano")).font(.sans(11)).foregroundStyle(T.inkSubtle).lineLimit(1)
                }
                if !cam.shots.isEmpty {
                    HStack(spacing: T.s2) {
                        ForEach(cam.shots) { shot in
                            button(shot.name, active: false) { runtime?.go(to: shot) }
                                .contextMenu { Button(tr("Remove \(shot.name)", es: "Quitar \(shot.name)"), role: .destructive) { removeShot(shot) } }
                        }
                    }
                }
            }
            if large {
                VStack(alignment: .leading, spacing: T.s3) {
                    picture(runtime, status)
                    info
                }
                .padding(T.s3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: T.rMD).fill(T.surface))
                .overlay(RoundedRectangle(cornerRadius: T.rMD).stroke(T.line))
            } else {
                // Beside the picture when there is room, under it when there isn't: never cut off at the right.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: T.s4) {
                        picture(runtime, status)
                        info
                    }
                    VStack(alignment: .leading, spacing: T.s3) {
                        picture(runtime, status)
                        info
                    }
                }
            }
        }
    }

    /// The full picture with the crop drawn on it, and the people found in it: click one to follow them.
    private func picture(_ runtime: VirtualCameraRuntime?, _ status: VirtualCameraRuntime.Status?) -> some View {
        ZStack {
            Color.black
            if let image = runtime?.preview() {
                GeometryReader { g in
                    let imageSize = CGSize(width: image.width, height: image.height)
                    let area = PictureGeometry.fitted(imageSize, in: g.size)
                    let people: (all: [CGRect], followed: CGRect?) = runtime?.peopleSeen() ?? (all: [], followed: nil)
                    ZStack(alignment: .topLeading) {
                        Image(decorative: image, scale: 1).resizable().frame(width: area.width, height: area.height)
                            .position(x: area.midX, y: area.midY)
                        if let c = status?.crop { CropOutline(crop: c, area: area) }
                        PeopleOutlines(people: people.all, followed: people.followed, area: area)
                    }
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { tap in
                        if let p = PictureGeometry.normalized(tap.location, image: imageSize, in: g.size) { runtime?.followPerson(at: p) }
                    })
                    // Dragging puts the crop where the pointer is, and holds it there.
                    .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { drag in
                        if let p = PictureGeometry.normalized(drag.location, image: imageSize, in: g.size) {
                            runtime?.frameManually(centerX: p.x, centerY: p.y)
                        }
                    })
                    .help(tr("Click a person to follow them. Drag to frame by hand.", es: "Clic en una persona para seguirla. Arrastrá para encuadrar a mano."))
                }
            } else {
                Text(runtime == nil ? "Starting…" : "Waiting for the picture").font(.sans(11)).foregroundStyle(T.inkSubtle)
            }
        }
        .frame(width: large ? nil : 192, height: large ? nil : 108)
        .frame(maxWidth: large ? .infinity : nil)
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(Rectangle())
        .overlay(Rectangle().stroke(T.line))
    }

    private func statusText(_ s: VirtualCameraRuntime.Status?) -> String {
        guard let s else { return "Starting…" }
        if !s.captureLive { return s.problem ?? "No picture" }
        return s.steeringText
    }

    private func saveShot(_ runtime: VirtualCameraRuntime?) {
        guard let runtime else { return }
        let crop = runtime.currentCrop()
        store.update { c in
            guard let i = c.virtualCameras.firstIndex(where: { $0.id == cam.id }) else { return }
            c.virtualCameras[i].shots.append(CropShot(name: c.virtualCameras[i].nextShotName, crop: crop))
        }
    }

    private func removeShot(_ shot: CropShot) {
        store.update { c in
            guard let i = c.virtualCameras.firstIndex(where: { $0.id == cam.id }) else { return }
            c.virtualCameras[i].shots.removeAll { $0.id == shot.id }
        }
    }

    private func setShot(_ size: ShotSize) {
        store.update { c in
            if let i = c.virtualCameras.firstIndex(where: { $0.id == cam.id }) { c.virtualCameras[i].shotSize = size.rawValue }
        }
    }

    private func button(_ title: String, active: Bool, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(CueButton(kind: active ? .primary : .secondary))
    }
}

/// Where a picture of any shape sits inside a box that shows it whole (letterboxed), and how a
/// click in the box maps back onto the picture.
enum PictureGeometry {
    static func fitted(_ image: CGSize, in box: CGSize) -> CGRect {
        guard image.width > 0, image.height > 0, box.width > 0, box.height > 0 else { return CGRect(origin: .zero, size: box) }
        let scale = min(box.width / image.width, box.height / image.height)
        let w = image.width * scale, h = image.height * scale
        return CGRect(x: (box.width - w) / 2, y: (box.height - h) / 2, width: w, height: h)
    }

    /// A point in the box as 0 to 1 across the picture from its top left, or nil when it falls outside the picture.
    static func normalized(_ point: CGPoint, image: CGSize, in box: CGSize) -> CGPoint? {
        let r = fitted(image, in: box)
        guard r.width > 0, r.height > 0, r.contains(point) else { return nil }
        return CGPoint(x: (point.x - r.minX) / r.width, y: (point.y - r.minY) / r.height)
    }
}

/// The crop (0 to 1, from the top left of the picture) drawn over it, with the rest dimmed.
struct CropOutline: View {
    let crop: CropRect
    let area: CGRect

    var body: some View {
        let r = CGRect(x: area.minX + crop.x * area.width, y: area.minY + crop.y * area.height,
                       width: crop.w * area.width, height: crop.h * area.height)
        ZStack {
            Path { p in
                p.addRect(area)
                p.addRect(r)
            }
            .fill(Color.black.opacity(0.45), style: FillStyle(eoFill: true))
            Rectangle().stroke(T.accent, lineWidth: 2).frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY)
        }
        .allowsHitTesting(false)
    }
}

/// A thin box around each person found, the followed one brighter.
struct PeopleOutlines: View {
    let people: [CGRect]
    let followed: CGRect?
    let area: CGRect

    var body: some View {
        ZStack {
            ForEach(people.indices, id: \.self) { i in
                let b = people[i]
                let on = followed.map { $0 == b } ?? false
                let r = CGRect(x: area.minX + b.minX * area.width, y: area.minY + b.minY * area.height,
                               width: b.width * area.width, height: b.height * area.height)
                Rectangle().stroke(on ? T.success : Color.white.opacity(0.55), lineWidth: on ? 2 : 1)
                    .frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY)
            }
        }
        .allowsHitTesting(false)
    }
}

/// "ON AIR" or "NEXT" beside a camera's name when vMix says its picture is the one on air or ready.
struct TallyBadge: View {
    let ndiName: String
    @ObservedObject private var vmix = VMixLink.shared

    var body: some View {
        switch vmix.tally(ndiName: ndiName) {
        case .program?:
            Text("ON AIR").font(.sans(10, .bold)).foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 2)
                .background(Capsule().fill(T.program))
                .help(tr("vMix has this camera on air", es: "vMix tiene esta cámara al aire"))
        case .preview?:
            Text("NEXT").font(.sans(10, .bold)).foregroundStyle(T.onAction).padding(.horizontal, 6).padding(.vertical, 2)
                .background(Capsule().fill(T.preview))
                .help(tr("vMix has this camera ready in preview", es: "vMix tiene esta cámara lista en preview"))
        default:
            EmptyView()
        }
    }
}

/// Operate page: a running template, its composed picture, and dragging a window to move its camera.
struct TemplateOperatorTile: View {
    let template: OutputTemplate
    let width: CGFloat
    @EnvironmentObject var store: ConfigStore

    var body: some View {
        VStack(alignment: .leading, spacing: T.s2) {
            HStack(spacing: T.s2) {
                Text(template.name).font(.sans(13, .semibold)).foregroundStyle(T.ink).lineLimit(1)
                TallyBadge(ndiName: template.ndiName)
            }
            TemplatePreview(template: template) { id, crop in
                store.update { c in
                    guard let t = c.templates.firstIndex(where: { $0.id == template.id }),
                          let i = c.templates[t].cells.firstIndex(where: { $0.id == id }) else { return }
                    c.templates[t].cells[i].crop = crop
                }
            }
            .frame(width: width)
        }
    }
}
