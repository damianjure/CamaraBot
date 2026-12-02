import XCTest
@testable import CueVideo

/// Operate's "All screens" view: how many columns the tiles get for a width and a number of
/// cameras, when the grid has to scroll, and what the mode switch does. Plain numbers, no screen.
final class VirtualCameraGridTests: XCTestCase {
    private func layout(_ width: CGFloat, _ count: Int, maxHeight: CGFloat = 520) -> VirtualCameraGrid.Layout {
        VirtualCameraGrid.layout(width: width, count: count, maxHeight: maxHeight)
    }

    // MARK: Columns

    func testOneCameraIsOneColumnAndNotStretchedAcrossTheWholeWidth() {
        let l = layout(1000, 1)
        XCTAssertEqual(l.columns, 1)
        XCTAssertEqual(l.rows, 1)
        XCTAssertLessThanOrEqual(l.tileWidth, VirtualCameraGrid.maxTileWidth)
    }

    func testNeverMoreColumnsThanCameras() {
        for count in 1...6 { XCTAssertLessThanOrEqual(layout(3000, count).columns, count) }
    }

    func testAlwaysAtLeastOneColumnEvenWhenTheWidthIsTiny() {
        XCTAssertEqual(layout(40, 5).columns, 1)
        XCTAssertEqual(layout(0, 5).columns, 1)
        XCTAssertEqual(layout(-10, 5).columns, 1)
    }

    func testNoCamerasIsAnEmptyGridNotACrash() {
        let l = layout(800, 0)
        XCTAssertEqual(l.rows, 0)
        XCTAssertEqual(l.contentHeight, 0)
        XCTAssertFalse(l.scrolls)
    }

    func testAWiderAreaNeverGivesFewerColumns() {
        var last = 0
        for w in stride(from: 200.0, through: 2400.0, by: 50.0) {
            let c = layout(CGFloat(w), 8, maxHeight: 300).columns
            XCTAssertGreaterThanOrEqual(c, last, "width \(w)")
            last = c
        }
    }

    // MARK: Shrinking to fit

    func testEightCamerasFitWithoutScrollingInABigArea() {
        let l = layout(1000, 8)
        XCTAssertFalse(l.scrolls)
        XCTAssertLessThanOrEqual(l.contentHeight, 520)
    }

    func testEightCamerasShrinkToFitAShorterAreaInsteadOfScrolling() {
        let tall = layout(640, 8, maxHeight: 520)
        let short = layout(640, 8, maxHeight: 320)
        XCTAssertFalse(short.scrolls)
        XCTAssertGreaterThan(short.columns, tall.columns - 1)
        XCTAssertLessThan(short.tileWidth, tall.tileWidth)
        XCTAssertGreaterThanOrEqual(short.tileWidth, VirtualCameraGrid.minTileWidth)
    }

    func testEightCamerasFitInANarrowColumnToo() {
        XCTAssertFalse(layout(300, 8).scrolls)
    }

    func testTilesNeverShrinkBelowTheMinimumSoManyCamerasScroll() {
        let l = layout(300, 40)
        XCTAssertTrue(l.scrolls)
        XCTAssertGreaterThanOrEqual(l.tileWidth, VirtualCameraGrid.minTileWidth)
    }

    func testTheGridDoesNotScrollWhenEverythingFits() {
        XCTAssertFalse(layout(1200, 4).scrolls)
        XCTAssertFalse(layout(1200, 2).scrolls)
    }

    func testTilesFitInsideTheWidthAndTheRowsHoldEveryCamera() {
        for width in [250.0, 400, 640, 900, 1600] as [CGFloat] {
            for count in 1...12 {
                let l = layout(width, count)
                let used = CGFloat(l.columns) * l.tileWidth + CGFloat(l.columns - 1) * VirtualCameraGrid.spacing
                XCTAssertLessThanOrEqual(used, max(width, VirtualCameraGrid.minTileWidth) + 0.5, "w\(width) n\(count)")
                XCTAssertGreaterThanOrEqual(l.columns * l.rows, count, "w\(width) n\(count)")
            }
        }
    }

    func testTileHeightKeepsTheSixteenByNinePictureAndRoomForTheLabel() {
        let l = layout(1000, 4)
        XCTAssertEqual(l.pictureHeight, l.tileWidth * 9 / 16, accuracy: 0.01)
        XCTAssertEqual(l.tileHeight, l.pictureHeight + VirtualCameraGrid.labelHeight, accuracy: 0.01)
    }

    // MARK: Mode

    func testTheDefaultModeIsTheListWithTheSelectedCamera() {
        XCTAssertEqual(OperateViewMode.default, .list)
    }

    func testClickingATileGoesBackToTheListWithThatCameraToSteerIt() {
        XCTAssertEqual(OperateViewMode.allScreens.afterPickingATile, .list)
        XCTAssertEqual(OperateViewMode.list.afterPickingATile, .list)
    }

    @MainActor
    func testTheModeIsKeptOnlyInMemoryAndStartsAsTheList() {
        let store = VirtualCameraSelectionStore()
        XCTAssertEqual(store.operateMode, .list)
    }

    func testBothModesHaveALabelInBothLanguages() {
        Lang.chosen = .en
        XCTAssertEqual(OperateViewMode.list.label, "List")
        XCTAssertEqual(OperateViewMode.allScreens.label, "All screens")
        Lang.chosen = .es
        XCTAssertEqual(OperateViewMode.list.label, "Lista")
        XCTAssertEqual(OperateViewMode.allScreens.label, "Todas las pantallas")
        Lang.chosen = nil
    }
}
