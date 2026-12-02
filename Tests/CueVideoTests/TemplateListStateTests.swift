import XCTest
@testable import CueVideo

/// The compact Templates page: which template is open, whether its Settings start open, and what
/// the short rows say. Plain values, no screen.
final class TemplateListStateTests: XCTestCase {
    override func setUp() { Lang.chosen = .en }
    override func tearDown() { Lang.chosen = nil }

    private func cell(_ x: Double = 0, _ y: Double = 0, _ w: Double = 0.5, _ h: Double = 0.5) -> TemplateCell {
        TemplateCell(rect: CropRect(x: x, y: y, w: w, h: h))
    }

    // MARK: Selection

    func testSelectionKeepsAChoiceThatStillExists() {
        let a = UUID(), b = UUID(), c = UUID()
        XCTAssertEqual(TemplateSelection.resolve(b, among: [a, b, c]), b)
    }

    func testSelectionFallsBackToTheFirstWhenTheChosenOneIsRemoved() {
        let a = UUID(), b = UUID()
        XCTAssertEqual(TemplateSelection.resolve(UUID(), among: [a, b]), a)
    }

    func testSelectionFallsBackToTheFirstWhenNothingWasChosen() {
        let a = UUID(), b = UUID()
        XCTAssertEqual(TemplateSelection.resolve(nil, among: [a, b]), a)
    }

    func testSelectionIsNilWithNoTemplates() {
        XCTAssertNil(TemplateSelection.resolve(UUID(), among: []))
        XCTAssertNil(TemplateSelection.resolve(nil, among: []))
    }

    // MARK: Compact list

    func testTheListShowsOnlyWithSeveralTemplates() {
        XCTAssertFalse(TemplateListLayout.showsList(count: 0))
        XCTAssertFalse(TemplateListLayout.showsList(count: 1))
        XCTAssertTrue(TemplateListLayout.showsList(count: 2))
        XCTAssertTrue(TemplateListLayout.showsList(count: 5))
    }

    func testWindowCountText() {
        XCTAssertEqual(TemplateListText.windowCount(0), "No windows")
        XCTAssertEqual(TemplateListText.windowCount(1), "1 window")
        XCTAssertEqual(TemplateListText.windowCount(4), "4 windows")
        Lang.chosen = .es
        XCTAssertEqual(TemplateListText.windowCount(0), "Sin ventanas")
        XCTAssertEqual(TemplateListText.windowCount(1), "1 ventana")
        XCTAssertEqual(TemplateListText.windowCount(4), "4 ventanas")
    }

    func testOnOffText() {
        XCTAssertEqual(TemplateListText.onOff(true), "On")
        XCTAssertEqual(TemplateListText.onOff(false), "Off")
        Lang.chosen = .es
        XCTAssertEqual(TemplateListText.onOff(true), "Activa")
        XCTAssertEqual(TemplateListText.onOff(false), "Apagada")
    }

    // MARK: Settings disclosure

    func testSettingsStartOpenWhenTheTemplateHasNoWindows() {
        XCTAssertTrue(TemplateSettingsDisclosure.defaultExpanded(windowCount: 0))
    }

    func testSettingsStartCollapsedOnceTheTemplateHasWindows() {
        XCTAssertFalse(TemplateSettingsDisclosure.defaultExpanded(windowCount: 1))
        XCTAssertFalse(TemplateSettingsDisclosure.defaultExpanded(windowCount: 4))
    }

    // MARK: Window summary line

    func testWindowSizeIsInOutputPixels() {
        XCTAssertEqual(TemplateWindowSummary.size(cell(0, 0, 0.5, 0.5), output: .p1080), "960×540")
        XCTAssertEqual(TemplateWindowSummary.size(cell(0, 0, 0.5, 0.5), output: .p720), "640×360")
        XCTAssertEqual(TemplateWindowSummary.size(cell(0, 0, 1, 1), output: .p1080), "1920×1080")
    }

    func testUSBSourceUsesTheDeviceNameOrSaysNone() {
        XCTAssertEqual(TemplateWindowSummary.source(cell(), deviceName: "Cam Link"), "USB: Cam Link")
        XCTAssertEqual(TemplateWindowSummary.source(cell(), deviceName: nil), "USB: no device")
    }

    func testNDISourceUsesItsNameOrSaysNone() {
        var c = cell()
        c.ndiSource = "MAC (Cam A)"
        XCTAssertEqual(TemplateWindowSummary.source(c, deviceName: nil), "NDI: MAC (Cam A)")
        c.ndiSource = ""
        XCTAssertEqual(TemplateWindowSummary.source(c, deviceName: nil), "NDI: no source")
    }

    func testFileSourceUsesTheFileNameOrSaysNone() {
        var c = cell()
        c.videoFile = "/Users/x/Movies/loop.mov"
        XCTAssertEqual(TemplateWindowSummary.source(c, deviceName: nil), "File: loop.mov")
        c.videoFile = ""
        XCTAssertEqual(TemplateWindowSummary.source(c, deviceName: nil), "File: no file")
    }

    func testAFileWinsOverAnNDISourceLikeTheRow() {
        var c = cell()
        c.ndiSource = "X"
        c.videoFile = "/a/b.mov"
        XCTAssertEqual(TemplateWindowSummary.source(c, deviceName: nil), "File: b.mov")
    }

    func testSummaryLineHasNumberSourceAndSize() {
        var c = cell(0, 0, 0.5, 0.5)
        c.ndiSource = "Cam A"
        XCTAssertEqual(TemplateWindowSummary.line(index: 1, cell: c, deviceName: nil, output: .p1080), "2 · NDI: Cam A · 960×540")
    }

    func testSummaryIsSpanishToo() {
        Lang.chosen = .es
        XCTAssertEqual(TemplateWindowSummary.source(cell(), deviceName: nil), "USB: sin dispositivo")
        var c = cell()
        c.ndiSource = ""
        XCTAssertEqual(TemplateWindowSummary.source(c, deviceName: nil), "NDI: sin fuente")
        c.videoFile = ""
        XCTAssertEqual(TemplateWindowSummary.source(c, deviceName: nil), "Archivo: sin archivo")
    }
}
