import Foundation
import CueATEM

// Safety and status wording that must not read as healthy when nothing is known. Pure, so it
// can be tested without a switcher or a camera.

/// Whether Stage Scan may move a camera. A camera is only free when the switcher is connected
/// and says it isn't on Live: with no connection, linked input, or tally for that input,
/// its live state is unknown, and unknown is never treated as free.
enum StageScanEligibility {
    enum Reason: Equatable {
        case switcherNotConnected, cannotReportPosition, noLinkedInput, unknownTally, live, autoTracking, noControl

        var text: String {
            switch self {
            case .switcherNotConnected:
                return tr("the switcher isn't connected, so there's no way to tell which cameras are on Live",
                          es: "el switcher no está conectado, así que no se sabe qué cámaras están en Live")
            case .cannotReportPosition:
                return tr("only Canon cameras report where they point", es: "solo las cámaras Canon informan hacia dónde apuntan")
            case .noLinkedInput:
                return tr("it has no switcher input set, so it can't be known whether it's on Live",
                          es: "no tiene entrada del switcher asignada, así que no se sabe si está en Live")
            case .unknownTally:
                return tr("the switcher hasn't reported whether it's on Live",
                          es: "el switcher no ha informado si está en Live")
            case .live: return tr("it's on Live", es: "está en Live")
            case .autoTracking: return tr("it's auto tracking", es: "está en seguimiento automático")
            case .noControl: return tr("Churchfront Video doesn't have control of it", es: "Churchfront Video no tiene el control de la cámara")
            }
        }
    }

    /// Why a camera can't be scanned, or nil if it can. `tally` is the switcher's tally by input
    /// (bit 0 is program).
    static func reason(atemConnected: Bool, reportsPosition: Bool, atemInput: Int?, tally: [Int: UInt8],
                       autoTracking: Bool, hasControl: Bool) -> Reason? {
        if !atemConnected { return .switcherNotConnected }
        if !reportsPosition { return .cannotReportPosition }
        guard let input = atemInput else { return .noLinkedInput }
        guard let inputTally = tally[input] else { return .unknownTally }
        if inputTally & 1 != 0 { return .live }
        if autoTracking { return .autoTracking }
        if !hasControl { return .noControl }
        return nil
    }
}

/// The Status page's recording and streaming row. A switcher without an encoder or recorder
/// doesn't report them, which is not the same as stopped.
enum StreamRecordStatus {
    static func text(hasStreaming: Bool, streaming: Bool, hasRecording: Bool, recording: Bool) -> String {
        func part(_ has: Bool, _ on: Bool) -> String {
            has ? (on ? tr("on", es: "activo") : tr("off", es: "apagado")) : tr("not reported", es: "sin datos")
        }
        return tr("Streaming: \(part(hasStreaming, streaming)), recording: \(part(hasRecording, recording))",
                  es: "Transmisión: \(part(hasStreaming, streaming)), grabación: \(part(hasRecording, recording))")
    }
}

/// Setup > Sources states that need more than a green Online.
enum SourcesStatus {
    /// Amber text for a connected switcher with no sources set up, otherwise nil.
    static func emptyWarning(link: ATEMLink, configured: Int) -> String? {
        guard link == .online, configured == 0 else { return nil }
        return tr("No sources set up yet", es: "Todavía no hay fuentes configuradas")
    }

    /// The name shown for a configured input. One the connected switcher no longer lists keeps a
    /// visible label that says so; with no inputs reported at all (not connected) nothing is called stale.
    static func inputName(_ input: Int, known: String?, switcherReportsInputs: Bool) -> String {
        if let known { return known }
        return switcherReportsInputs
            ? tr("Input \(input) (not on the switcher)", es: "Entrada \(input) (no está en el switcher)")
            : tr("Input \(input)", es: "Entrada \(input)")
    }
}
