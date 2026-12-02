import Foundation

// The logic of the compact Templates page: which template is open, whether its Settings start
// open, and what the short rows say. Plain values, so it can be tested without a screen.

/// Which template is open, kept apart from the setup file: it only lives while the app is open.
enum TemplateSelection {
    /// The chosen one while it still exists; otherwise (removed, or nothing chosen yet) the first.
    static func resolve(_ selected: UUID?, among ids: [UUID]) -> UUID? {
        if let selected, ids.contains(selected) { return selected }
        return ids.first
    }
}

/// Remembers the open template while the app is open, so leaving the page and coming back keeps it.
@MainActor
final class TemplateSelectionStore: ObservableObject {
    static let shared = TemplateSelectionStore()
    @Published var selected: UUID?
}

enum TemplateListLayout {
    /// One template needs no list above its own card.
    static func showsList(count: Int) -> Bool { count > 1 }
}

enum TemplateSettingsDisclosure {
    /// Layout, background, size and NDI name start open on an empty template (they are what it needs
    /// first) and folded away once it has windows.
    static func defaultExpanded(windowCount: Int) -> Bool { windowCount == 0 }
}

/// Words for a row of the template list.
enum TemplateListText {
    static func windowCount(_ n: Int) -> String {
        switch n {
        case 0: return tr("No windows", es: "Sin ventanas")
        case 1: return tr("1 window", es: "1 ventana")
        default: return tr("\(n) windows", es: "\(n) ventanas")
        }
    }

    static func onOff(_ enabled: Bool) -> String {
        enabled ? tr("On", es: "Activa") : tr("Off", es: "Apagada")
    }
}

/// The one line a window shows while it isn't the selected one: number, source and size.
enum TemplateWindowSummary {
    /// Same order as the window row: a video file wins, then an NDI source, otherwise USB.
    static func source(_ cell: TemplateCell, deviceName: String?) -> String {
        func named(_ s: String?) -> String? { s.flatMap { $0.isEmpty ? nil : $0 } }
        if let file = cell.videoFile {
            return "\(tr("File", es: "Archivo")): " + (named(file).map { ($0 as NSString).lastPathComponent } ?? tr("no file", es: "sin archivo"))
        }
        if let ndi = cell.ndiSource {
            return "NDI: " + (named(ndi) ?? tr("no source", es: "sin fuente"))
        }
        return "USB: " + (named(deviceName) ?? tr("no device", es: "sin dispositivo"))
    }

    /// The window's size in pixels of the output picture.
    static func size(_ cell: TemplateCell, output: OutputSize) -> String {
        "\(Int((cell.rect.w * Double(output.width)).rounded()))×\(Int((cell.rect.h * Double(output.height)).rounded()))"
    }

    /// `index` counts from 0; the line says it from 1.
    static func line(index: Int, cell: TemplateCell, deviceName: String?, output: OutputSize) -> String {
        "\(index + 1) · \(source(cell, deviceName: deviceName)) · \(size(cell, output: output))"
    }
}
