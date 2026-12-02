import XCTest
@testable import CueVideo

/// The compact virtual camera list (Setup and Operate): which camera is selected, and what each
/// row says about its input and signal. A missing signal is never shown as healthy.
final class VirtualCameraListTests: XCTestCase {
    override func setUp() { Lang.chosen = .en }
    override func tearDown() { Lang.chosen = nil }

    private func cam(_ name: String = "Cam", enabled: Bool = true, ndiSource: String? = nil, videoFile: String? = nil) -> VirtualCamera {
        var c = VirtualCamera(name: name, device: "dev-1", ndiName: name)
        c.enabled = enabled
        c.ndiSource = ndiSource
        c.videoFile = videoFile
        return c
    }

    private func live(capture: Bool = true, problem: String? = nil, output: Bool = true, runtimeMissing: Bool = false) -> VirtualCameraLive {
        VirtualCameraLive(captureLive: capture, input: "1920x1080", problem: problem, outputLive: output, runtimeMissing: runtimeMissing)
    }

    // MARK: Selection

    func testSelectionKeepsAChoiceThatStillExists() {
        let a = UUID(), b = UUID(), c = UUID()
        XCTAssertEqual(VirtualCameraSelection.resolve(b, among: [a, b, c]), b)
    }

    func testSelectionFallsBackToTheFirstWhenTheChosenOneIsRemoved() {
        let a = UUID(), b = UUID(), gone = UUID()
        XCTAssertEqual(VirtualCameraSelection.resolve(gone, among: [a, b]), a)
    }

    func testSelectionFallsBackToTheFirstWhenNothingWasChosen() {
        let a = UUID(), b = UUID()
        XCTAssertEqual(VirtualCameraSelection.resolve(nil, among: [a, b]), a)
    }

    func testSelectionIsNilWithNoCameras() {
        XCTAssertNil(VirtualCameraSelection.resolve(UUID(), among: []))
        XCTAssertNil(VirtualCameraSelection.resolve(nil, among: []))
    }

    // MARK: List height

    func testListHeightIsTheRowsTotalWhenItFitsUnderTheCap() {
        XCTAssertEqual(VirtualCameraListSizing.height(rowCount: 2, rowHeight: 60, cap: 220), 120)
        XCTAssertEqual(VirtualCameraListSizing.height(rowCount: 1, rowHeight: 60, cap: 220), 60)
    }

    func testListHeightStopsAtTheCapWhenRowsDoNotFit() {
        XCTAssertEqual(VirtualCameraListSizing.height(rowCount: 10, rowHeight: 60, cap: 220), 220)
        XCTAssertEqual(VirtualCameraListSizing.height(rowCount: 4, rowHeight: 55, cap: 220), 220)   // exactly the cap
    }

    func testListHeightIsZeroWithNoRowsAndNeverNegative() {
        XCTAssertEqual(VirtualCameraListSizing.height(rowCount: 0, rowHeight: 60, cap: 220), 0)
        XCTAssertEqual(VirtualCameraListSizing.height(rowCount: -1, rowHeight: 60, cap: 220), 0)
        XCTAssertEqual(VirtualCameraListSizing.height(rowCount: 2, rowHeight: -5, cap: 220), 0)
    }

    func testListHeightNeverExceedsTheContentEvenWithAHugeCap() {
        XCTAssertEqual(VirtualCameraListSizing.height(rowCount: 2, rowHeight: 60, cap: 10_000), 120)
    }

    // MARK: Input kind

    func testInputKindFollowsTheSetup() {
        XCTAssertEqual(VirtualCameraInputKind(cam()), .usb)
        XCTAssertEqual(VirtualCameraInputKind(cam(ndiSource: "MAC (Cam)")), .ndi)
        XCTAssertEqual(VirtualCameraInputKind(cam(ndiSource: "")), .ndi)
        XCTAssertEqual(VirtualCameraInputKind(cam(videoFile: "/tmp/a.mov")), .file)
        XCTAssertEqual(VirtualCameraInputKind(cam(ndiSource: "x", videoFile: "")), .file)   // same order as the card
    }

    func testInputKindLabels() {
        XCTAssertEqual(VirtualCameraInputKind.usb.label, "USB capture")
        XCTAssertEqual(VirtualCameraInputKind.ndi.label, "NDI source")
        XCTAssertEqual(VirtualCameraInputKind.file.label, "Video file")
    }

    // MARK: Missing input

    func testUSBWithoutItsDeviceIsMissingInput() {
        let s = VirtualCameraSummary.make(cam(), deviceFound: false, live: nil)
        XCTAssertEqual(s.capture, .missingInput(.usb))
        XCTAssertTrue(s.needsAttention)
        XCTAssertEqual(s.capture.tone, .warning)
    }

    func testUSBWhoseDeviceIsUnknownIsNotCalledMissing() {
        // Operate doesn't scan devices: it only knows what the running camera reports.
        let s = VirtualCameraSummary.make(cam(), deviceFound: nil, live: nil)
        XCTAssertEqual(s.capture, .starting)
        XCTAssertFalse(s.capture.tone == .ok)
    }

    func testNDIWithoutASourceIsMissingInput() {
        XCTAssertEqual(VirtualCameraSummary.make(cam(ndiSource: ""), deviceFound: true, live: nil).capture, .missingInput(.ndi))
        XCTAssertEqual(VirtualCameraSummary.make(cam(ndiSource: "  "), deviceFound: true, live: nil).capture, .missingInput(.ndi))
    }

    func testVideoFileWithoutAFileIsMissingInput() {
        XCTAssertEqual(VirtualCameraSummary.make(cam(videoFile: ""), deviceFound: true, live: nil).capture, .missingInput(.file))
    }

    func testMissingInputWinsOverAStaleRunningStatus() {
        let s = VirtualCameraSummary.make(cam(), deviceFound: false, live: live())
        XCTAssertEqual(s.capture, .missingInput(.usb))
        XCTAssertTrue(s.needsAttention)
    }

    // MARK: Signal

    func testNoSignalIsAmberAndNeedsAttention() {
        let s = VirtualCameraSummary.make(cam(), deviceFound: true, live: live(capture: false, problem: "Device busy"))
        XCTAssertEqual(s.capture, .noSignal("Device busy"))
        XCTAssertEqual(s.capture.tone, .warning)
        XCTAssertTrue(s.needsAttention)
        XCTAssertEqual(s.capture.text, "No signal: Device busy")
        XCTAssertEqual(s.headline, "No signal")
    }

    func testNoSignalWithoutAReasonStillSaysNoSignal() {
        let s = VirtualCameraSummary.make(cam(), deviceFound: true, live: live(capture: false))
        XCTAssertEqual(s.capture.text, "No signal")
    }

    func testNoSignalIsNeverHealthyEvenIfTheOutputIsStillSending() {
        let s = VirtualCameraSummary.make(cam(), deviceFound: true, live: live(capture: false, output: true))
        XCTAssertEqual(s.output, .sendingNoPicture)
        XCTAssertEqual(s.output.tone, .warning)
        XCTAssertTrue(s.output.text.contains("no picture"))
        XCTAssertTrue(s.needsAttention)
    }

    func testAllWellIsTheOnlyHealthyState() {
        let s = VirtualCameraSummary.make(cam(), deviceFound: true, live: live())
        XCTAssertEqual(s.capture, .receiving("1920x1080"))
        XCTAssertEqual(s.capture.tone, .ok)
        XCTAssertEqual(s.output, .sending)
        XCTAssertEqual(s.output.tone, .ok)
        XCTAssertFalse(s.needsAttention)
        XCTAssertNil(s.headline)
    }

    func testPictureButNoNDIOutputNeedsAttention() {
        let s = VirtualCameraSummary.make(cam(), deviceFound: true, live: live(output: false))
        XCTAssertEqual(s.output, .notSending)
        XCTAssertEqual(s.output.tone, .warning)
        XCTAssertEqual(s.output.text, "Not sending")
        XCTAssertEqual(s.headline, "Not sending")
    }

    func testMissingNDIRuntimeIsSaid() {
        let s = VirtualCameraSummary.make(cam(), deviceFound: true, live: live(output: false, runtimeMissing: true))
        XCTAssertEqual(s.output, .ndiMissing)
        XCTAssertEqual(s.output.tone, .warning)
        XCTAssertTrue(s.needsAttention)
    }

    func testNotYetRunningIsNeutralNotHealthy() {
        let s = VirtualCameraSummary.make(cam(), deviceFound: true, live: nil)
        XCTAssertEqual(s.capture, .starting)
        XCTAssertEqual(s.output, .starting)
        XCTAssertEqual(s.capture.tone, .neutral)
        XCTAssertEqual(s.output.tone, .neutral)
        XCTAssertFalse(s.needsAttention)
    }

    func testSwitchedOffIsNeutralAndNotAFault() {
        let s = VirtualCameraSummary.make(cam(enabled: false), deviceFound: false, live: nil)
        XCTAssertEqual(s.capture, .off)
        XCTAssertEqual(s.output, .off)
        XCTAssertEqual(s.capture.text, "Off")
        XCTAssertFalse(s.needsAttention)
        XCTAssertNil(s.headline)
    }

    func testMissingInputHeadline() {
        XCTAssertEqual(VirtualCameraSummary.make(cam(), deviceFound: false, live: nil).headline, "Missing input")
    }

    // MARK: Reading the live status

    func testLiveReadsTheRuntimeStatus() {
        var s = VirtualCameraRuntime.Status(name: "Cam", ndiName: "Cam", input: "3840x2160", captureLive: false, problem: "x",
                                            outputLive: true, sent: 1, dropped: 0, runtimeMissing: false, mode: "follow",
                                            shot: "waist", phase: "", zoomLimited: false, maxZoom: nil, crop: .full)
        var l = VirtualCameraLive(s)
        XCTAssertFalse(l.captureLive)
        XCTAssertEqual(l.problem, "x")
        XCTAssertEqual(l.input, "3840x2160")
        s.captureLive = true
        l = VirtualCameraLive(s)
        XCTAssertTrue(l.captureLive)
        XCTAssertTrue(l.outputLive)
    }

    func testStatusWordsAreAlsoInSpanish() {
        Lang.chosen = .es
        XCTAssertEqual(CaptureSignal.noSignal(nil).text, "Sin señal")
        XCTAssertEqual(OutputSignal.notSending.text, "Sin enviar")
        XCTAssertEqual(VirtualCameraSummary.make(cam(), deviceFound: false, live: nil).headline, "Falta la entrada")
    }
}
