import XCTest
import CoreVideo
@testable import CueVideo

final class TemplateOutputSendCloseTests: XCTestCase {
    private final class SharedLogCleanup: NSObject, XCTestObservation {
        func testBundleDidFinish(_ testBundle: Bundle) {
            AppLog.shared.flush()
            try? FileManager.default.removeItem(at: AppLog.sharedFolder)
        }
    }
    private static let cleanup = SharedLogCleanup()

    override class func setUp() {
        super.setUp()
        XCTestObservationCenter.shared.addTestObserver(cleanup)
    }

    func testFrameComposedBeforeCloseCannotOpenSender() throws {
        var calls: [String] = []
        let handle = UnsafeMutableRawPointer(bitPattern: 1)!
        let operations = TemplateOutput.SenderOperations(
            open: { _, _ in calls.append("open"); return handle },
            send: { _, _, _, _, _, _, _, _ in calls.append("send") },
            close: { _ in calls.append("close") }
        )
        let output = TemplateOutput(OutputTemplate(ndiName: "Fake"), senderOperations: operations)
        let pending = try XCTUnwrap(output.compose([:]))
        output.close()
        XCTAssertTrue(output.sendComposed(pending, fps: (30, 1), began: DispatchTime.now().uptimeNanoseconds) === pending)
        XCTAssertEqual(calls, [])
        XCTAssertEqual(output.stats.sent, 0)
        XCTAssertEqual(output.stats.composeMs, 0)
    }

    func testComposedFrameIsNotSentOrReopenedAfterClose() throws {
        var calls: [String] = []
        let handle = UnsafeMutableRawPointer(bitPattern: 1)!
        let operations = TemplateOutput.SenderOperations(
            open: { _, _ in calls.append("open"); return handle },
            send: { _, _, _, _, _, _, _, _ in calls.append("send") },
            close: { _ in calls.append("close") }
        )
        let output = TemplateOutput(OutputTemplate(ndiName: "Fake"), senderOperations: operations)
        _ = try XCTUnwrap(output.send([:]))
        XCTAssertEqual(calls, ["open", "send"])
        XCTAssertEqual(output.stats.sent, 1)
        let pending = try XCTUnwrap(output.compose([:]))
        output.close()
        let afterClose = output.stats
        XCTAssertTrue(output.sendComposed(pending, fps: (30, 1), began: DispatchTime.now().uptimeNanoseconds) === pending)
        XCTAssertEqual(calls, ["open", "send", "close"])
        XCTAssertEqual(output.stats.sent, afterClose.sent)
        XCTAssertEqual(output.stats.sent, 1)
        XCTAssertEqual(output.stats.composeMs, afterClose.composeMs)
        output.close()
        XCTAssertEqual(calls, ["open", "send", "close"])
    }

    /// Both SDK calls (send and destroy) must run with the output's send lock held. The fake driver
    /// probes the injected lock without blocking: if `try()` succeeds, nobody was holding it.
    func testSendAndDestroyRunWithTheSendLockHeld() throws {
        let sendLock = NSLock()
        var calls: [String] = []
        var heldDuring: [String: Bool] = [:]
        func probe(_ name: String) {
            calls.append(name)
            let acquired = sendLock.try()
            if acquired { sendLock.unlock() }
            heldDuring[name] = !acquired
        }
        let handle = UnsafeMutableRawPointer(bitPattern: 1)!
        let operations = TemplateOutput.SenderOperations(
            open: { _, _ in probe("open"); return handle },
            send: { _, _, _, _, _, _, _, _ in probe("send") },
            close: { _ in probe("close") }
        )
        let output = TemplateOutput(OutputTemplate(ndiName: "Fake"), senderOperations: operations, sendLock: sendLock)
        _ = try XCTUnwrap(output.send([:]))
        output.close()
        XCTAssertEqual(calls, ["open", "send", "close"])
        XCTAssertEqual(heldDuring["open"], true, "the sender is opened under the send lock")
        XCTAssertEqual(heldDuring["send"], true, "a frame is handed to NDI under the send lock")
        XCTAssertEqual(heldDuring["close"], true, "the sender is destroyed under the send lock")
        XCTAssertTrue(sendLock.try(), "the lock is released afterwards")
        sendLock.unlock()
    }
}
