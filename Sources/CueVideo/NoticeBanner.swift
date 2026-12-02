import SwiftUI

/// Collapsing a list of problems into a few lines, so a notice never grows past a small, fixed height.
enum NoticeLines {
    /// The first `maxLines` messages in order, and how many were left out.
    static func collapse(_ messages: [String], maxLines: Int) -> (visible: [String], more: Int) {
        let visible = Array(messages.prefix(max(0, maxLines)))
        return (visible, messages.count - visible.count)
    }
}

/// The red line on the main screens when a virtual camera that should be sending has stopped. It sits
/// in the page layout, above the content, so it never covers a page title, and each problem wraps on
/// its own line instead of running off the edge. The full text is in the tooltip and for VoiceOver.
struct VirtualCameraNotice: View {
    static let maxLines = 3
    /// Space around the bar; zero when the parent already pads its content.
    var edgeInset: CGFloat = T.s4

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let faults = VirtualCameras.shared.all.compactMap { r -> String? in
                let p = VirtualHealth.problems(r.status(), age: r.age)
                return p.isEmpty ? nil : "\(r.camera.name): \(p.joined(separator: ", "))"
            }
            if !faults.isEmpty {
                let shown = NoticeLines.collapse(faults, maxLines: Self.maxLines)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(shown.visible.enumerated()), id: \.offset) { _, line in
                        Text(line).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                    if shown.more > 0 {
                        Text(tr("+\(shown.more) more", es: "+\(shown.more) más"))
                    }
                }
                .font(.sans(13, .semibold)).foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, T.s4).padding(.vertical, T.s2)
                .background(RoundedRectangle(cornerRadius: 10).fill(T.danger))
                .padding(.horizontal, edgeInset).padding(.top, T.s3)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(faults.joined(separator: ". "))
                .help(faults.joined(separator: "\n") + "\n\n"
                      + tr("A virtual camera isn't sending. Details are in Status.", es: "Una cámara virtual no está enviando. El detalle está en Status."))
            }
        }
    }
}
