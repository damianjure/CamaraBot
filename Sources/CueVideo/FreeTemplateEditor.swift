import SwiftUI

/// The template canvas uses normalized coordinates, independently of preview size.
enum FreeTemplateGeometry {
    static func controls(width: CGFloat, height: CGFloat) -> (barHeight: CGFloat, handleSize: CGFloat) {
        // Keep a central strip free for the existing crop gesture, even at minimum size.
        (min(20, height / 3), min(16, width / 4, height / 4))
    }

    static func move(_ rect: CropRect, dx: Double, dy: Double) -> CropRect {
        CropRect(x: min(max(rect.x + dx, 0), 1 - rect.w),
                 y: min(max(rect.y + dy, 0), 1 - rect.h), w: rect.w, h: rect.h)
    }

    static func resize(_ rect: CropRect, dx: Double, dy: Double, left: Bool, top: Bool) -> CropRect {
        let farX = left ? rect.x + rect.w : rect.x
        let farY = top ? rect.y + rect.h : rect.y
        let x = left ? max(0, min(farX - min(0.05, rect.w), rect.x + dx))
                     : min(1, max(farX + min(0.05, rect.w), rect.x + rect.w + dx))
        let y = top ? max(0, min(farY - min(0.05, rect.h), rect.y + dy))
                    : min(1, max(farY + min(0.05, rect.h), rect.y + rect.h + dy))
        return CropRect(x: min(x, farX), y: min(y, farY), w: abs(x - farX), h: abs(y - farY))
    }
}

/// Geometry controls for free layouts only. The shared preview still owns camera pan.
struct FreeTemplateEditor: View {
    let template: OutputTemplate
    let maxWidth: CGFloat
    @Binding var selection: UUID?
    let setCrop: (UUID, CropRect) -> Void
    let setRect: (UUID, CropRect) -> Void
    @GestureState private var draft: CropRect?
    @Namespace private var canvasSpace

    private var selectedID: UUID? {
        template.cells.first { $0.id == selection }?.id ?? template.cells.first?.id
    }

    var body: some View {
        TemplatePreview(template: template, setCrop: setCrop, maxWidth: maxWidth)
            .overlay {
                GeometryReader { geo in
                    let size = geo.size
                    ForEach(Array(template.cells.enumerated()), id: \.element.id) { index, cell in
                        let rect = cell.rect
                        let barHeight = FreeTemplateGeometry.controls(width: rect.w * size.width, height: rect.h * size.height).barHeight
                        Text("\(index + 1) · ↔")
                            .font(.sans(11, .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .frame(width: rect.w * size.width, height: barHeight, alignment: .leading)
                            .clipped()
                            .background(cell.id == selectedID ? Color.accentColor : Color.black.opacity(0.8))
                            .contentShape(Rectangle())
                            .position(x: (rect.x + rect.w / 2) * size.width,
                                      y: rect.y * size.height + barHeight / 2)
                            .help(tr("Drag the bar to move window \(index + 1)", es: "Arrastrá la barra para mover la ventana \(index + 1)"))
                            .gesture(editGesture(cell, size: size))
                            .simultaneousGesture(TapGesture().onEnded { selection = cell.id })
                    }
                    if let cell = template.cells.first(where: { $0.id == selectedID }) {
                        ForEach(0..<4) { corner in
                            let left = corner % 2 == 0, top = corner < 2
                            let rect = cell.rect
                            let handle = FreeTemplateGeometry.controls(width: rect.w * size.width, height: rect.h * size.height).handleSize
                            let inset = handle / 2
                            Color.clear.frame(width: handle, height: handle)
                                .overlay { Rectangle().fill(.white).frame(width: min(7, handle), height: min(7, handle)).allowsHitTesting(false) }
                                .contentShape(Rectangle())
                                .position(x: left ? rect.x * size.width + inset : (rect.x + rect.w) * size.width - inset,
                                          y: top ? rect.y * size.height + inset : (rect.y + rect.h) * size.height - inset)
                                .help(tr("Drag to resize the window", es: "Arrastrá para cambiar el tamaño de la ventana"))
                                .gesture(editGesture(cell, size: size, corner: (left, top)))
                        }
                    }
                    if let draft {
                        Rectangle().strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                            .frame(width: draft.w * size.width, height: draft.h * size.height)
                            .position(x: (draft.x + draft.w / 2) * size.width, y: (draft.y + draft.h / 2) * size.height)
                            .allowsHitTesting(false)
                    }
                }
                .coordinateSpace(name: canvasSpace)
            }
    }

    private func editGesture(_ cell: TemplateCell, size: CGSize, corner: (left: Bool, top: Bool)? = nil) -> some Gesture {
        func updated(_ translation: CGSize) -> CropRect {
            let dx = translation.width / max(1, size.width), dy = translation.height / max(1, size.height)
            if let corner { return FreeTemplateGeometry.resize(cell.rect, dx: dx, dy: dy, left: corner.left, top: corner.top) }
            return FreeTemplateGeometry.move(cell.rect, dx: dx, dy: dy)
        }
        return DragGesture(minimumDistance: 2, coordinateSpace: .named(canvasSpace))
            .updating($draft) { value, frame, _ in frame = updated(value.translation) }
            .onEnded { value in
                selection = cell.id
                let rect = updated(value.translation)
                if rect != cell.rect { setRect(cell.id, rect) }
            }
    }
}
