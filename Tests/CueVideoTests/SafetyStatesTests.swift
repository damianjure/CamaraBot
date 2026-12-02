import XCTest
import CueATEM
@testable import CueVideo

/// Safety and status wording: Stage Scan never moves a camera whose live state is unknown, and a
/// switcher that doesn't report something is never shown as if it reported "stopped" or "healthy".
final class SafetyStatesTests: XCTestCase {
    override func setUp() { Lang.chosen = .en }
    override func tearDown() { Lang.chosen = nil }

    private func why(atem: Bool = true, canon: Bool = true, input: Int? = 3, tally: [Int: UInt8] = [3: 0],
                     tracking: Bool = false, control: Bool = true) -> StageScanEligibility.Reason? {
        StageScanEligibility.reason(atemConnected: atem, reportsPosition: canon, atemInput: input, tally: tally, autoTracking: tracking, hasControl: control)
    }

    // MARK: Stage Scan

    func testAFreeLinkedCameraWithControlMayMove() {
        XCTAssertNil(why())
    }

    func testNothingMovesWhileTheSwitcherIsNotConnected() {
        XCTAssertEqual(why(atem: false), .switcherNotConnected)
        // Even a camera that looks free, and one whose last tally said it was off Live.
        XCTAssertEqual(why(atem: false, tally: [3: 0]), .switcherNotConnected)
        XCTAssertEqual(StageScanEligibility.Reason.switcherNotConnected.text,
                       "the switcher isn't connected, so there's no way to tell which cameras are on Live")
    }

    func testACameraWithNoLinkedInputIsLeftOutNotTreatedAsFree() {
        XCTAssertEqual(why(input: nil), .noLinkedInput)
        XCTAssertEqual(StageScanEligibility.Reason.noLinkedInput.text,
                       "it has no switcher input set, so it can't be known whether it's on Live")
    }

    func testMissingLinkedInputTallyIsUnknownNotFree() {
        let reason = why(tally: [4: 0])
        XCTAssertNotNil(reason)
        XCTAssertEqual(reason?.text, "the switcher hasn't reported whether it's on Live")
        Lang.chosen = .es
        XCTAssertEqual(reason?.text, "el switcher no ha informado si está en Live")
    }

    func testLiveCamerasStayExcluded() {
        XCTAssertEqual(why(tally: [3: 1]), .live)
        XCTAssertEqual(why(tally: [3: 3]), .live)
        XCTAssertEqual(StageScanEligibility.Reason.live.text, "it's on Live")
    }

    func testPreviewOnlyIsNotLive() {
        XCTAssertNil(why(tally: [3: 2]))
    }

    func testTheOtherExistingReasonsAreKept() {
        XCTAssertEqual(why(canon: false), .cannotReportPosition)
        XCTAssertEqual(StageScanEligibility.Reason.cannotReportPosition.text, "only Canon cameras report where they point")
        XCTAssertEqual(why(tracking: true), .autoTracking)
        XCTAssertEqual(StageScanEligibility.Reason.autoTracking.text, "it's auto tracking")
        XCTAssertEqual(why(control: false), .noControl)
        XCTAssertEqual(StageScanEligibility.Reason.noControl.text, "Churchfront Video doesn't have control of it")
    }

    func testReasonsAreInSpanishToo() {
        Lang.chosen = .es
        XCTAssertEqual(StageScanEligibility.Reason.switcherNotConnected.text,
                       "el switcher no está conectado, así que no se sabe qué cámaras están en Live")
        XCTAssertEqual(StageScanEligibility.Reason.noLinkedInput.text,
                       "no tiene entrada del switcher asignada, así que no se sabe si está en Live")
    }

    // MARK: Stream and record

    func testNotReportedIsNeverStopped() {
        XCTAssertEqual(StreamRecordStatus.text(hasStreaming: false, streaming: false, hasRecording: false, recording: false),
                       "Streaming: not reported, recording: not reported")
    }

    func testReportedStatesStayPlain() {
        XCTAssertEqual(StreamRecordStatus.text(hasStreaming: true, streaming: true, hasRecording: true, recording: false),
                       "Streaming: on, recording: off")
        XCTAssertEqual(StreamRecordStatus.text(hasStreaming: true, streaming: false, hasRecording: false, recording: false),
                       "Streaming: off, recording: not reported")
        XCTAssertEqual(StreamRecordStatus.text(hasStreaming: false, streaming: true, hasRecording: true, recording: true),
                       "Streaming: not reported, recording: on")
    }

    // MARK: Setup > Sources

    func testConnectedWithNoSourcesIsNotPlainOnline() {
        XCTAssertEqual(SourcesStatus.emptyWarning(link: .online, configured: 0), "No sources set up yet")
    }

    func testNoWarningWhenSourcesExistOrTheSwitcherIsNotConnected() {
        XCTAssertNil(SourcesStatus.emptyWarning(link: .online, configured: 2))
        XCTAssertNil(SourcesStatus.emptyWarning(link: .connecting, configured: 0))
        XCTAssertNil(SourcesStatus.emptyWarning(link: .offline("no answer"), configured: 0))
        XCTAssertNil(SourcesStatus.emptyWarning(link: .idle, configured: 0))
    }

    func testWarningInSpanish() {
        Lang.chosen = .es
        XCTAssertEqual(SourcesStatus.emptyWarning(link: .online, configured: 0), "Todavía no hay fuentes configuradas")
    }

    func testAStaleConfiguredInputKeepsAVisibleLabel() {
        XCTAssertEqual(SourcesStatus.inputName(7, known: nil, switcherReportsInputs: true), "Input 7 (not on the switcher)")
        XCTAssertEqual(SourcesStatus.inputName(7, known: "Camera 7", switcherReportsInputs: true), "Camera 7")
    }

    func testWithoutAnySwitcherInputsNothingIsCalledStale() {
        XCTAssertEqual(SourcesStatus.inputName(7, known: nil, switcherReportsInputs: false), "Input 7")
    }
}
