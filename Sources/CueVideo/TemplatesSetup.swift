import SwiftUI
import UniformTypeIdentifiers

/// The Templates page (a tab next to Setup), with the capture devices its windows can use.
struct TemplatesSetup: View {
    @State private var devices: [CaptureDeviceInfo] = []

    var body: some View {
        Page(wide: true) {
            PageHeader(title: tr("Templates", es: "Plantillas"),
                       purpose: tr("Several cameras, or several crops of one, in a single NDI picture: a 2x2 or 4x4 grid, or your own PNG frame or background.",
                                   es: "Varias cámaras, o varios recortes de una, en una sola imagen NDI: una grilla 2x2 o 4x4, o tu propio marco o fondo PNG."),
                       help: nil)
            TemplatesSection(devices: devices)
                .frame(maxWidth: 860, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { devices = CaptureFeed.devices() }
    }
}

/// The templates list: several inputs laid out in windows (a grid, or the holes of a
/// PNG frame, over an optional background) and sent out as one NDI picture. Every choice takes
/// effect at once.
struct TemplatesSection: View {
    let devices: [CaptureDeviceInfo]
    @EnvironmentObject var store: ConfigStore
    @ObservedObject private var selection = TemplateSelectionStore.shared

    var body: some View {
        let templates = store.config.templates
        let openID = TemplateSelection.resolve(selection.selected, among: templates.map(\.id))
        VStack(alignment: .leading, spacing: T.s4) {
            // Add stays at the top, so it is reachable however tall the open template is.
            Button { add() } label: { Label(tr("Add a template", es: "Agregar una plantilla"), systemImage: "plus") }
                .buttonStyle(CueButton(kind: .primary))
            if templates.isEmpty {
                Card {
                    Text(tr("No templates yet. A template puts several pictures in one: a 2x2 or 4x4 grid, or your own PNG frame (made in Canva, for example), each window showing a crop of a camera.",
                            es: "Todavía no hay plantillas. Una plantilla junta varias imágenes en una: una grilla 2x2 o 4x4, o tu propio marco PNG (hecho en Canva, por ejemplo), y cada ventana muestra un recorte de una cámara."))
                        .font(.sans(13)).foregroundStyle(T.inkMuted)
                }
            }
            if TemplateListLayout.showsList(count: templates.count) {
                VirtualCameraListBox(ids: templates.map(\.id), selected: openID, maxHeight: 220, onSelect: { selection.selected = $0 }) { id in
                    if let t = templates.first(where: { $0.id == id }) { TemplateListRow(template: t) }
                }
            }
            if let t = templates.first(where: { $0.id == openID }) {
                TemplateCard(template: t, devices: devices).id(t.id)
            }
        }
    }

    private func add() {
        let n = store.config.templates.count + 1
        var t = OutputTemplate(name: "Template \(n)", ndiName: "Template \(n)", cells: OutputTemplate.grid(rows: 2, cols: 2))
        for i in t.cells.indices { t.cells[i].ndiSource = "" }
        let added = t
        store.update { $0.templates.append(added) }
        selection.selected = added.id
    }
}

/// One short row of the template list: name, on/off, how many windows, and what it is doing.
private struct TemplateListRow: View {
    let template: OutputTemplate

    var body: some View {
        HStack(spacing: T.s3) {
            Text(template.name).font(.sans(13, .semibold)).foregroundStyle(template.enabled ? T.ink : T.inkSubtle).lineLimit(1)
            Text(TemplateListText.onOff(template.enabled)).font(.sans(11, .semibold)).foregroundStyle(template.enabled ? T.success : T.inkSubtle)
            Text(TemplateListText.windowCount(template.cells.count)).font(.sans(11)).foregroundStyle(T.inkSubtle).lineLimit(1)
            Spacer(minLength: T.s2)
            TemplateStatus(id: template.id, ndiName: template.ndiName, compact: true)
        }
        .accessibilityElement(children: .combine)
    }
}

private enum CellInput: Hashable { case usb, ndi, file }

struct TemplateCard: View {
    let template: OutputTemplate
    let devices: [CaptureDeviceInfo]
    @EnvironmentObject var store: ConfigStore
    @State private var nameDraft = ""
    @State private var ndiDraft = ""
    @State private var message: String?
    @State private var selectedWindow: UUID?
    @State private var enlarged = false
    @State private var settingsOpen: Bool

    init(template: OutputTemplate, devices: [CaptureDeviceInfo]) {
        self.template = template
        self.devices = devices
        _settingsOpen = State(initialValue: TemplateSettingsDisclosure.defaultExpanded(windowCount: template.cells.count))
    }

    private var activeWindow: UUID? {
        template.cells.first { $0.id == selectedWindow }?.id ?? template.cells.first?.id
    }

    private func updateCrop(_ id: UUID, _ crop: CropRect) {
        edit { if let i = $0.cells.firstIndex(where: { $0.id == id }) { $0.cells[i].crop = crop } }
    }

    private func freeEditor(maxWidth: CGFloat) -> some View {
        FreeTemplateEditor(template: template, maxWidth: maxWidth, selection: $selectedWindow, setCrop: updateCrop) { id, rect in
            edit { t in
                guard t.overlay == nil, let i = t.cells.firstIndex(where: { $0.id == id }) else { return }
                t.cells[i].rect = rect
            }
        }
    }

    private func edit(_ change: @escaping (inout OutputTemplate) -> Void) {
        store.update { c in
            if let i = c.templates.firstIndex(where: { $0.id == template.id }) { change(&c.templates[i]) }
        }
    }

    private func labeled<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .center, spacing: T.s3) {
            Text(label).font(.sans(12, .semibold)).foregroundStyle(T.inkMuted).frame(width: 130, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }

    private func note(_ s: String) -> some View { Text(s).font(.sans(12)).foregroundStyle(T.inkSubtle) }

    /// Layout, background, output size and NDI name: set once, rarely touched again.
    @ViewBuilder private var settings: some View {
        labeled(tr("Layout", es: "Diseño")) {
            Button("2x2") { edit { $0.useGrid(rows: 2, cols: 2) } }.buttonStyle(CueButton())
            Button("4x4") { edit { $0.useGrid(rows: 4, cols: 4) } }.buttonStyle(CueButton())
            Button(tr("Import a PNG frame…", es: "Importar un marco PNG…")) { importFrame() }.buttonStyle(CueButton())
        }
        if template.overlay != nil {
            labeled("") {
                note(tr("\(template.cells.count) window\(template.cells.count == 1 ? "" : "s") found in the frame. The frame is drawn on top.",
                        es: "\(template.cells.count) ventana\(template.cells.count == 1 ? "" : "s") encontrada\(template.cells.count == 1 ? "" : "s") en el marco. El marco se dibuja encima."))
                Button(tr("Remove frame", es: "Quitar marco")) { edit { $0.overlay = nil } }.buttonStyle(CueButton())
            }
        }
        labeled(tr("Background", es: "Fondo")) {
            Button(template.background == nil ? tr("Choose a picture…", es: "Elegir una imagen…") : tr("Change picture…", es: "Cambiar imagen…")) { chooseBackground() }.buttonStyle(CueButton())
            if template.background != nil { Button(tr("Remove", es: "Quitar")) { edit { $0.background = nil } }.buttonStyle(CueButton()) }
        }
        labeled(tr("Output size", es: "Tamaño de salida")) {
            Segments(items: [("1080p", OutputSize.p1080), ("720p", OutputSize.p720)],
                     selection: Binding(get: { template.output }, set: { v in edit { $0.output = v } }))
        }
        labeled(tr("NDI name", es: "Nombre NDI")) {
            TextField(tr("NDI name", es: "Nombre NDI"), text: $ndiDraft).textFieldStyle(CueFieldStyle()).frame(width: 220).onSubmit { commitNDI() }
            note(tr("Seen in vMix and Zoom as \"<this Mac> (\(template.ndiName))\".", es: "Se ve en vMix y Zoom como \"<esta Mac> (\(template.ndiName))\"."))
        }
    }

    var body: some View {
        Card {
            HStack(spacing: T.s3) {
                Toggle("", isOn: Binding(get: { template.enabled }, set: { v in edit { $0.enabled = v } }))
                    .toggleStyle(.switch).controlSize(.small).labelsHidden()
                TextField(tr("Name", es: "Nombre"), text: $nameDraft).textFieldStyle(CueFieldStyle()).frame(width: 220).onSubmit { commitName() }
                Text(TemplateListText.onOff(template.enabled)).font(.sans(12, .semibold)).foregroundStyle(template.enabled ? T.success : T.inkSubtle)
                Spacer(minLength: 0)
                IconButton(icon: "trash", help: tr("Remove \(template.name)", es: "Quitar \(template.name)")) { store.update { $0.templates.removeAll { $0.id == template.id } } }
            }

            if template.overlay == nil {
                HStack {
                    note(tr("Drag the numbered bar to move, a corner to resize, or inside to frame the picture.",
                            es: "Arrastrá la barra numerada para mover, una esquina para cambiar el tamaño o adentro para encuadrar."))
                    Spacer(minLength: 0)
                    Button(tr("Enlarge", es: "Ampliar")) { enlarged = true }.buttonStyle(CueButton())
                }
                freeEditor(maxWidth: 560)
                    .sheet(isPresented: $enlarged) {
                        VStack(alignment: .leading, spacing: T.s3) {
                            HStack {
                                Text(template.name).font(.headline)
                                Spacer()
                                Button(tr("Done", es: "Listo")) { enlarged = false }.keyboardShortcut(.cancelAction)
                            }
                            if template.overlay == nil { freeEditor(maxWidth: 1000) }
                        }
                        .padding()
                        .frame(idealWidth: 1000)
                    }
            } else {
                TemplatePreview(template: template, setCrop: updateCrop)
            }
            TemplateStatus(id: template.id, ndiName: template.ndiName)

            DisclosureGroup(isExpanded: $settingsOpen) {
                VStack(alignment: .leading, spacing: T.s3) { settings }.padding(.top, T.s2)
            } label: {
                Text(tr("Settings", es: "Ajustes")).font(.sans(12, .semibold)).foregroundStyle(T.inkMuted)
            }
            // An import problem stays visible even with Settings folded away.
            if let message { note(message).foregroundStyle(T.warning) }

            Divider()
            ForEach(Array(template.cells.enumerated()), id: \.element.id) { index, cell in
                let open = cell.id == activeWindow
                CellRow(index: index, cell: cell, devices: devices, freePlacement: template.overlay == nil,
                        expanded: open, output: template.output,
                        showGeometry: template.overlay == nil && open,
                        select: { selectedWindow = cell.id },
                        edit: { change in edit { if let i = $0.cells.firstIndex(where: { $0.id == cell.id }) { change(&$0.cells[i]) } } },
                        remove: { edit { t in t.cells.removeAll { $0.id == cell.id } } })
            }
            if template.overlay == nil {
                Button { edit { $0.cells.append(TemplateCell(rect: CropRect(x: 0.3, y: 0.3, w: 0.4, h: 0.4))) } } label: {
                    Label(tr("Add a window", es: "Agregar una ventana"), systemImage: "plus")
                }.buttonStyle(CueButton())
            }
        }
        .onAppear { nameDraft = template.name; ndiDraft = template.ndiName }
        .onChange(of: template.name) { _, v in nameDraft = v }
        .onChange(of: template.ndiName) { _, v in ndiDraft = v }
    }

    private func commitName() {
        let n = nameDraft.trimmingCharacters(in: .whitespaces)
        if n.isEmpty { nameDraft = template.name } else if n != template.name { edit { $0.name = n } }
    }

    private func commitNDI() {
        let n = ndiDraft.trimmingCharacters(in: .whitespaces)
        if n.isEmpty { ndiDraft = template.ndiName } else if n != template.ndiName { edit { $0.ndiName = n } }
    }

    private func pickPicture(_ message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.canChooseDirectories = false
        panel.message = message
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// A PNG with transparent holes: each hole becomes a window, and the picture goes on top.
    private func importFrame() {
        guard let url = pickPicture("Choose a PNG frame with transparent windows") else { return }
        message = nil
        guard let found = TemplateWindows.detect(fileAt: url) else { message = tr("That picture couldn't be read.", es: "No se pudo leer esa imagen."); return }
        guard !found.isEmpty else {
            message = tr("No transparent windows found in that picture. Use it as a background instead, or make the windows transparent (PNG).",
                         es: "No se encontraron ventanas transparentes en esa imagen. Usala como fondo, o hacé las ventanas transparentes (PNG).")
            return
        }
        guard let name = try? TemplateFiles.importPicture(url) else { message = tr("The picture couldn't be copied.", es: "No se pudo copiar la imagen."); return }
        edit { t in
            let old = t.cells
            t.cells = found.enumerated().map { i, rect in
                var cell = i < old.count ? old[i] : TemplateCell(rect: rect)
                cell.rect = rect
                return cell
            }
            t.overlay = name
        }
    }

    private func chooseBackground() {
        guard let url = pickPicture("Choose a picture to put behind the windows") else { return }
        message = nil
        guard let name = try? TemplateFiles.importPicture(url) else { message = tr("The picture couldn't be copied.", es: "No se pudo copiar la imagen."); return }
        edit { $0.background = name }
    }
}

/// One window of a template: its input, the part of it shown, and (without a frame) where it sits.
private struct CellRow: View {
    let index: Int
    let cell: TemplateCell
    let devices: [CaptureDeviceInfo]
    let freePlacement: Bool
    /// Only the selected window shows its input and sliders; the others are one line that selects on click.
    let expanded: Bool
    let output: OutputSize
    let showGeometry: Bool
    let select: () -> Void
    let edit: (@escaping (inout TemplateCell) -> Void) -> Void
    let remove: () -> Void

    private var kind: CellInput { cell.videoFile != nil ? .file : (cell.ndiSource != nil ? .ndi : .usb) }
    private var device: CaptureDeviceInfo? {
        let id = CaptureFeed.resolve(id: cell.device, name: cell.deviceName, among: devices.map { ($0.id, $0.name) })
        return devices.first { $0.id == id }
    }

    /// Zoom and pan are how a person thinks of a crop; the crop is the square share of the picture they make.
    private var zoom: Double { 1 / max(0.05, cell.crop.w) }
    private var panX: Double { cell.crop.w >= 1 ? 0.5 : cell.crop.x / (1 - cell.crop.w) }
    private var panY: Double { cell.crop.h >= 1 ? 0.5 : cell.crop.y / (1 - cell.crop.h) }

    private func setCrop(zoom z: Double, panX px: Double, panY py: Double) {
        let size = 1 / max(1, z)
        edit { $0.crop = CropRect(x: px * (1 - size), y: py * (1 - size), w: size, h: size) }
    }

    var body: some View {
        if expanded { fullRow } else { summaryRow }
    }

    private var summaryRow: some View {
        HStack(spacing: T.s3) {
            Button(action: select) {
                HStack(spacing: T.s3) {
                    Text(TemplateWindowSummary.line(index: index, cell: cell, deviceName: device?.name, output: output))
                        .font(.sans(12)).foregroundStyle(T.inkMuted).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(tr("Select window \(index + 1)", es: "Elegir la ventana \(index + 1)"))
            if freePlacement { IconButton(icon: "trash", help: tr("Remove window \(index + 1)", es: "Quitar ventana \(index + 1)")) { remove() } }
        }
    }

    private var fullRow: some View {
        VStack(alignment: .leading, spacing: T.s2) {
            HStack(spacing: T.s3) {
                Text("\(index + 1)").font(.sans(12, .semibold)).foregroundStyle(T.inkMuted).frame(width: 24, alignment: .leading)
                Segments(items: [("USB", CellInput.usb), ("NDI", CellInput.ndi), (tr("File", es: "Archivo"), CellInput.file)],
                         selection: Binding(get: { kind }, set: { k in edit {
                            $0.ndiSource = k == .ndi ? ($0.ndiSource ?? "") : nil
                            $0.videoFile = k == .file ? ($0.videoFile ?? "") : nil
                            $0.inputFormat = nil
                         } }))
                switch kind {
                case .usb:
                    MenuField(text: device?.name ?? tr("Choose a device", es: "Elegir un dispositivo"), width: 220) {
                        ForEach(devices, id: \.id) { d in Button(d.name) { edit { $0.device = d.id; $0.deviceName = d.name } } }
                    }
                case .ndi:
                    NDIPicker(selection: cell.inputSource, none: tr("Choose a source", es: "Elegir una fuente")) { v in edit { $0.ndiSource = v ?? "" } }.frame(width: 220)
                case .file:
                    Button(cell.videoFile.flatMap { $0.isEmpty ? nil : ($0 as NSString).lastPathComponent } ?? tr("Choose a file…", es: "Elegir un archivo…")) { chooseFile() }
                        .buttonStyle(CueButton(kind: .secondary))
                }
                Spacer(minLength: 0)
                if freePlacement { IconButton(icon: "trash", help: tr("Remove window \(index + 1)", es: "Quitar ventana \(index + 1)")) { remove() } }
            }
            HStack(spacing: T.s3) {
                slider(tr("Zoom", es: "Zoom"), value: zoom, range: 1...6) { setCrop(zoom: $0, panX: panX, panY: panY) }
                slider(tr("Left–right", es: "Izq–der"), value: panX, range: 0...1) { setCrop(zoom: zoom, panX: $0, panY: panY) }
                slider(tr("Up–down", es: "Arriba–abajo"), value: panY, range: 0...1) { setCrop(zoom: zoom, panX: panX, panY: $0) }
            }.padding(.leading, 24)
            if showGeometry {
                HStack(spacing: T.s3) {
                    slider("X", value: cell.rect.x, range: 0...0.95) { v in edit { $0.rect.x = min(v, 1 - $0.rect.w) } }
                    slider("Y", value: cell.rect.y, range: 0...0.95) { v in edit { $0.rect.y = min(v, 1 - $0.rect.h) } }
                    slider(tr("Width", es: "Ancho"), value: cell.rect.w, range: 0.05...1) { v in edit { $0.rect.w = min(v, 1 - $0.rect.x) } }
                    slider(tr("Height", es: "Alto"), value: cell.rect.h, range: 0.05...1) { v in edit { $0.rect.h = min(v, 1 - $0.rect.y) } }
                }.padding(.leading, 24)
            }
        }
    }

    private func slider(_ label: String, value: Double, range: ClosedRange<Double>, _ set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: T.s2) {
            Text(label).font(.sans(11)).foregroundStyle(T.inkSubtle)
            Slider(value: Binding(get: { min(max(value, range.lowerBound), range.upperBound) }, set: set), in: range).frame(width: 110)
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie]
        panel.canChooseDirectories = false
        panel.message = "Choose a recorded clip to play in a loop in this window"
        if panel.runModal() == .OK, let url = panel.url { edit { $0.videoFile = url.path } }
    }
}

/// What a running template is doing, refreshed every second.
private struct TemplateStatus: View {
    let id: UUID
    let ndiName: String
    /// One line, for the template list.
    var compact = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            HStack(spacing: T.s2) {
                if let r = Templates.shared.runtime(for: id) {
                    let s = r.status()
                    let ok = s.live && !s.runtimeMissing
                    Circle().fill(ok ? T.success : T.inkSubtle).frame(width: 8, height: 8)
                    Text(s.runtimeMissing ? tr("NDI isn't installed on this Mac. Install NDI Tools.", es: "NDI no está instalado en esta Mac. Instalá NDI Tools.")
                         : (ok ? tr("Sending as \"\(ndiName)\", \(s.cellsLive.filter { $0 }.count) of \(s.cellsLive.count) windows live",
                                    es: "Enviando como \"\(ndiName)\", \(s.cellsLive.filter { $0 }.count) de \(s.cellsLive.count) ventanas en vivo")
                                : (s.problems.first ?? tr("Not sending", es: "Sin enviar"))))
                        .font(.sans(12)).foregroundStyle(T.inkSubtle).lineLimit(compact ? 1 : nil)
                } else {
                    Circle().fill(T.inkSubtle).frame(width: 8, height: 8)
                    Text(tr("Off", es: "Apagada")).font(.sans(12)).foregroundStyle(T.inkSubtle)
                }
            }
        }
    }
}

/// How the template looks: the live composed picture while it runs, and the numbered windows on top
/// (alone, on a dark board, while it is off), so the layout can be checked as it is built.
struct TemplatePreview: View {
    let template: OutputTemplate
    /// Dragging inside a window moves the camera's picture in it (the crop follows the mouse).
    let setCrop: (UUID, CropRect) -> Void
    let maxWidth: CGFloat
    @State private var dragStart: [UUID: CropRect] = [:]

    init(template: OutputTemplate, setCrop: @escaping (UUID, CropRect) -> Void, maxWidth: CGFloat = 560) {
        self.template = template
        self.setCrop = setCrop
        self.maxWidth = maxWidth
    }

    /// The crop moved by a drag of `dx`, `dy` points in a window `size` points big: the picture follows the mouse.
    static func dragged(_ crop: CropRect, dx: Double, dy: Double, size: CGSize) -> CropRect {
        guard size.width > 0, size.height > 0 else { return crop }
        var c = crop
        c.x = min(max(0, crop.x - dx / size.width * crop.w), 1 - crop.w)
        c.y = min(max(0, crop.y - dy / size.height * crop.h), 1 - crop.h)
        return c
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.2)) { _ in
            let live = template.enabled ? Templates.shared.runtime(for: template.id)?.preview() : nil
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    Rectangle().fill(Color.black)
                    if let live { Image(decorative: live, scale: 1).resizable() }
                    ForEach(Array(template.cells.enumerated()), id: \.element.id) { i, cell in
                        let r = CGRect(x: cell.rect.x * geo.size.width, y: cell.rect.y * geo.size.height,
                                       width: cell.rect.w * geo.size.width, height: cell.rect.h * geo.size.height)
                        ZStack(alignment: .topLeading) {
                            Rectangle().strokeBorder(Color.white.opacity(0.7), lineWidth: 1)
                            Text("\(i + 1)").font(.sans(11, .semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 4).background(Color.black.opacity(0.6)).padding(3)
                        }
                        .frame(width: r.width, height: r.height)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 2)
                            .onChanged { g in
                                let start = dragStart[cell.id] ?? cell.crop
                                if dragStart[cell.id] == nil { dragStart[cell.id] = start }
                                // Live while dragging (no file write per mouse move); saved once at the end.
                                Templates.shared.runtime(for: template.id)?.liveCrop(cell.id, Self.dragged(start, dx: g.translation.width, dy: g.translation.height, size: r.size))
                            }
                            .onEnded { g in
                                if let start = dragStart[cell.id] { setCrop(cell.id, Self.dragged(start, dx: g.translation.width, dy: g.translation.height, size: r.size)) }
                                dragStart[cell.id] = nil
                            })
                        .help(tr("Drag to move the camera in window \(i + 1). Zoom with the slider below.", es: "Arrastrá para mover la cámara en la ventana \(i + 1). El zoom, con el control de abajo."))
                        .offset(x: r.minX, y: r.minY)
                    }
                }
            }
            .aspectRatio(16.0 / 9, contentMode: .fit)
            .frame(maxWidth: maxWidth)
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }
}
