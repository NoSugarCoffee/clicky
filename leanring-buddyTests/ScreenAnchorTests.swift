//
//  ScreenAnchorTests.swift
//  leanring-buddyTests
//

import CoreGraphics
import Foundation
import Testing
@testable import Clicky

private func isClose(_ actualRect: CGRect?, _ expectedRect: CGRect) -> Bool {
    guard let actualRect else {
        return false
    }
    return abs(actualRect.minX - expectedRect.minX) < 0.000001
        && abs(actualRect.minY - expectedRect.minY) < 0.000001
        && abs(actualRect.width - expectedRect.width) < 0.000001
        && abs(actualRect.height - expectedRect.height) < 0.000001
}

private func controlCandidate(
    role: String,
    name: String,
    screenNumber: Int,
    frame: CGRect
) -> ScreenAnchorCandidate {
    ScreenAnchorCandidate(
        kind: .control(role: role),
        name: name,
        screenNumber: screenNumber,
        frameInScreenshotPixels: frame
    )
}

private func textCandidate(name: String, screenNumber: Int, frame: CGRect) -> ScreenAnchorCandidate {
    ScreenAnchorCandidate(kind: .text, name: name, screenNumber: screenNumber, frameInScreenshotPixels: frame)
}

/// Every test screen's screenshot has one pixel per point unless a test says otherwise.
private let onePixelPerPointOnTwoScreens: [Int: CGFloat] = [1: 1, 2: 1]

struct ScreenAnchorFrameConversionTests {

    /// A 2560×1440-point screen to the right of and above the primary display,
    /// captured as a 1280×720 screenshot.
    private let secondaryScreenFrameInGlobalTopLeftPoints = CGRect(x: 1512, y: -300, width: 2560, height: 1440)
    private let secondaryScreenshotSizeInPixels = CGSize(width: 1280, height: 720)

    @Test func accessibilityFrameOnAnOffsetScreenMapsIntoThatScreensPixels() {
        let screenshotFrame = ScreenAnchorFrameConversion.screenshotPixelFrame(
            forAccessibilityFrameInGlobalTopLeftPoints: CGRect(x: 1512 + 600, y: -300 + 200, width: 80, height: 40),
            screenFrameInGlobalTopLeftPoints: secondaryScreenFrameInGlobalTopLeftPoints,
            screenshotSizeInPixels: secondaryScreenshotSizeInPixels
        )

        #expect(isClose(screenshotFrame, CGRect(x: 300, y: 100, width: 40, height: 20)))
    }

    @Test func accessibilityFrameReachingOffTheScreenIsClippedToIt() {
        let screenshotFrame = ScreenAnchorFrameConversion.screenshotPixelFrame(
            forAccessibilityFrameInGlobalTopLeftPoints: CGRect(x: 1512 + 2520, y: -300 + 1420, width: 80, height: 40),
            screenFrameInGlobalTopLeftPoints: secondaryScreenFrameInGlobalTopLeftPoints,
            screenshotSizeInPixels: secondaryScreenshotSizeInPixels
        )

        #expect(isClose(screenshotFrame, CGRect(x: 1260, y: 710, width: 20, height: 10)))
    }

    @Test(arguments: [
        CGRect(x: 0, y: 0, width: 100, height: 100),
        CGRect(x: 1412, y: 0, width: 100, height: 100),
    ])
    func accessibilityFrameOffTheScreenHasNoScreenshotFrame(accessibilityFrame: CGRect) {
        let screenshotFrame = ScreenAnchorFrameConversion.screenshotPixelFrame(
            forAccessibilityFrameInGlobalTopLeftPoints: accessibilityFrame,
            screenFrameInGlobalTopLeftPoints: secondaryScreenFrameInGlobalTopLeftPoints,
            screenshotSizeInPixels: secondaryScreenshotSizeInPixels
        )

        #expect(screenshotFrame == nil)
    }

    @Test func visionBoxIsFlippedIntoTopLeftPixels() {
        let screenshotFrame = ScreenAnchorFrameConversion.screenshotPixelFrame(
            forVisionNormalizedBoundingBox: CGRect(x: 0.25, y: 0.5, width: 0.5, height: 0.25),
            screenshotSizeInPixels: CGSize(width: 1280, height: 720)
        )

        #expect(isClose(screenshotFrame, CGRect(x: 320, y: 180, width: 640, height: 180)))
    }

    @Test func appKitPointOnAScreenBelowThePrimaryMapsIntoThatScreensPixels() {
        // A 1440×900-point screen below a 900-point-tall primary display,
        // captured as a 1280×800 screenshot.
        let screenshotPoint = ScreenAnchorFrameConversion.screenshotPixelPoint(
            forGlobalAppKitPoint: CGPoint(x: 360, y: -900 + 675),
            screenFrameInGlobalAppKitPoints: CGRect(x: 0, y: -900, width: 1440, height: 900),
            screenshotSizeInPixels: CGSize(width: 1280, height: 800)
        )

        #expect(abs(screenshotPoint.x - 320) < 0.000001)
        #expect(abs(screenshotPoint.y - 200) < 0.000001)
    }
}

struct ScreenAnchorAccessibilitySelectionTests {

    @Test func controlRolesAreListedWithOrWithoutAName() {
        #expect(ScreenAnchorAccessibilitySelection.listedRole(role: "AXButton", subrole: nil, name: "") == "AXButton")
        #expect(ScreenAnchorAccessibilitySelection.listedRole(role: "AXMenuBarItem", subrole: nil, name: "File") == "AXMenuBarItem")
    }

    @Test func imagesAndStaticTextAreListedOnlyWithAName() {
        #expect(ScreenAnchorAccessibilitySelection.listedRole(role: "AXStaticText", subrole: nil, name: "") == nil)
        #expect(ScreenAnchorAccessibilitySelection.listedRole(role: "AXImage", subrole: nil, name: "") == nil)
        #expect(ScreenAnchorAccessibilitySelection.listedRole(role: "AXStaticText", subrole: nil, name: "Inbox") == "AXStaticText")
        #expect(ScreenAnchorAccessibilitySelection.listedRole(role: "AXImage", subrole: nil, name: "Avatar") == "AXImage")
    }

    @Test func containersAreNotListed() {
        #expect(ScreenAnchorAccessibilitySelection.listedRole(role: "AXGroup", subrole: nil, name: "Sidebar") == nil)
        #expect(ScreenAnchorAccessibilitySelection.listedRole(role: "AXWindow", subrole: "AXStandardWindow", name: "Notes") == nil)
    }

    @Test func searchFieldsAndTabsAreListedUnderTheirSubrole() {
        #expect(ScreenAnchorAccessibilitySelection.listedRole(role: "AXTextField", subrole: "AXSearchField", name: "") == "AXSearchField")
        #expect(ScreenAnchorAccessibilitySelection.listedRole(role: "AXRadioButton", subrole: "AXTabButton", name: "General") == "AXTabButton")
        #expect(ScreenAnchorAccessibilitySelection.listedRole(role: "AXGroup", subrole: "AXTabButton", name: "General") == nil)
    }

    @Test func nameIsTheFirstNonBlankOfTitleDescriptionAndValue() {
        #expect(ScreenAnchorAccessibilitySelection.name(title: "Save", description: "Saves", stringValue: "x") == "Save")
        #expect(ScreenAnchorAccessibilitySelection.name(title: "  ", description: "Back", stringValue: nil) == "Back")
        #expect(ScreenAnchorAccessibilitySelection.name(title: nil, description: "", stringValue: " Inbox ") == "Inbox")
        #expect(ScreenAnchorAccessibilitySelection.name(title: nil, description: nil, stringValue: nil) == "")
    }

    private let windowFrame = CGRect(x: 100, y: 100, width: 800, height: 600)

    @Test func scrollAreaNarrowsTheClipOfItsChildren() {
        let clipForChildren = ScreenAnchorAccessibilitySelection.visibleClipForChildren(
            ofElementWithRole: "AXScrollArea",
            elementFrameInGlobalTopLeftPoints: CGRect(x: 300, y: 50, width: 400, height: 300),
            visibleClipOfElementInGlobalTopLeftPoints: windowFrame
        )

        #expect(clipForChildren == CGRect(x: 300, y: 100, width: 400, height: 250))
    }

    @Test(arguments: [
        ("AXGroup", CGRect(x: 300, y: 50, width: 400, height: 300) as CGRect?),
        ("AXWebArea", CGRect(x: 300, y: 50, width: 400, height: 300) as CGRect?),
        ("AXScrollArea", nil as CGRect?),
    ])
    func otherElementsAndUnknownFramesKeepTheClip(role: String, elementFrame: CGRect?) {
        let clipForChildren = ScreenAnchorAccessibilitySelection.visibleClipForChildren(
            ofElementWithRole: role,
            elementFrameInGlobalTopLeftPoints: elementFrame,
            visibleClipOfElementInGlobalTopLeftPoints: windowFrame
        )

        #expect(clipForChildren == windowFrame)
    }

    @Test func elementScrolledOutOfItsScrollAreaIsOutsideTheClip() {
        let scrollAreaClip = CGRect(x: 300, y: 100, width: 400, height: 250)

        #expect(ScreenAnchorAccessibilitySelection.isCenterInsideVisibleClip(
            elementFrameInGlobalTopLeftPoints: CGRect(x: 320, y: 300, width: 60, height: 20),
            visibleClipInGlobalTopLeftPoints: scrollAreaClip
        ))
        // Its frame still overlaps the window, but it sits below the viewport.
        #expect(!ScreenAnchorAccessibilitySelection.isCenterInsideVisibleClip(
            elementFrameInGlobalTopLeftPoints: CGRect(x: 320, y: 360, width: 60, height: 20),
            visibleClipInGlobalTopLeftPoints: scrollAreaClip
        ))
    }

    @Test func elementWhoseCenterIsJustOutsideTheClipIsOutside() {
        #expect(!ScreenAnchorAccessibilitySelection.isCenterInsideVisibleClip(
            elementFrameInGlobalTopLeftPoints: CGRect(x: 880, y: 120, width: 60, height: 20),
            visibleClipInGlobalTopLeftPoints: windowFrame
        ))
    }

    private let frontmostApplicationProcessIdentifier: Int32 = 501
    private let terminalProcessIdentifier: Int32 = 777

    @Test func pointOnTheFrontmostAppsTopmostWindowIsOnTheApp() {
        #expect(ScreenAnchorAccessibilitySelection.isPointOnFrontmostApplication(
            pointInGlobalTopLeftPoints: CGPoint(x: 150, y: 150),
            onScreenWindowsFrontToBack: [
                ScreenAnchorOnScreenWindow(ownerProcessIdentifier: terminalProcessIdentifier, boundsInGlobalTopLeftPoints: CGRect(x: 600, y: 400, width: 300, height: 300)),
                ScreenAnchorOnScreenWindow(ownerProcessIdentifier: frontmostApplicationProcessIdentifier, boundsInGlobalTopLeftPoints: windowFrame),
            ],
            frontmostApplicationProcessIdentifier: frontmostApplicationProcessIdentifier
        ))
    }

    @Test func pointUnderAnotherAppsWindowIsNotOnTheApp() {
        #expect(!ScreenAnchorAccessibilitySelection.isPointOnFrontmostApplication(
            pointInGlobalTopLeftPoints: CGPoint(x: 700, y: 500),
            onScreenWindowsFrontToBack: [
                ScreenAnchorOnScreenWindow(ownerProcessIdentifier: terminalProcessIdentifier, boundsInGlobalTopLeftPoints: CGRect(x: 600, y: 400, width: 300, height: 300)),
                ScreenAnchorOnScreenWindow(ownerProcessIdentifier: frontmostApplicationProcessIdentifier, boundsInGlobalTopLeftPoints: windowFrame),
            ],
            frontmostApplicationProcessIdentifier: frontmostApplicationProcessIdentifier
        ))
    }

    /// The Dock owns a transparent window over the whole screen, in front of
    /// every app. Counting it as a cover hid every window element.
    @Test func dockLayerWindowsDoNotCoverTheFrontmostApp() {
        let dockWindowLayer = 20
        #expect(!ScreenAnchorAccessibilitySelection.windowLayerCanCoverTheFrontmostApplication(
            windowLayer: dockWindowLayer,
            dockWindowLayer: dockWindowLayer
        ))
        #expect(!ScreenAnchorAccessibilitySelection.windowLayerCanCoverTheFrontmostApplication(
            windowLayer: 25,
            dockWindowLayer: dockWindowLayer
        ))
    }

    @Test func normalFloatingAndPanelWindowsCoverTheFrontmostApp() {
        for coveringWindowLayer in [0, 3, 8] {
            #expect(ScreenAnchorAccessibilitySelection.windowLayerCanCoverTheFrontmostApplication(
                windowLayer: coveringWindowLayer,
                dockWindowLayer: 20
            ))
        }
        #expect(!ScreenAnchorAccessibilitySelection.windowLayerCanCoverTheFrontmostApplication(
            windowLayer: -1,
            dockWindowLayer: 20
        ))
    }

    @Test func pointUnderTheAppsOwnFrontWindowIsOnTheApp() {
        // A second window of the same app covers the first; the point is on
        // the app either way, and the front window's own elements are listed.
        #expect(ScreenAnchorAccessibilitySelection.isPointOnFrontmostApplication(
            pointInGlobalTopLeftPoints: CGPoint(x: 150, y: 150),
            onScreenWindowsFrontToBack: [
                ScreenAnchorOnScreenWindow(ownerProcessIdentifier: frontmostApplicationProcessIdentifier, boundsInGlobalTopLeftPoints: CGRect(x: 120, y: 120, width: 200, height: 200)),
                ScreenAnchorOnScreenWindow(ownerProcessIdentifier: frontmostApplicationProcessIdentifier, boundsInGlobalTopLeftPoints: windowFrame),
            ],
            frontmostApplicationProcessIdentifier: frontmostApplicationProcessIdentifier
        ))
    }

    @Test func pointInsideNoListedWindowIsNotOnTheApp() {
        #expect(!ScreenAnchorAccessibilitySelection.isPointOnFrontmostApplication(
            pointInGlobalTopLeftPoints: CGPoint(x: 2000, y: 150),
            onScreenWindowsFrontToBack: [
                ScreenAnchorOnScreenWindow(ownerProcessIdentifier: frontmostApplicationProcessIdentifier, boundsInGlobalTopLeftPoints: windowFrame),
            ],
            frontmostApplicationProcessIdentifier: frontmostApplicationProcessIdentifier
        ))
    }
}

struct ScreenAnchorListBuilderTests {

    private func buildAnchors(
        _ candidates: [ScreenAnchorCandidate],
        screenshotPixelsPerPointByScreenNumber: [Int: CGFloat] = onePixelPerPointOnTwoScreens,
        maximumAnchorCount: Int = 250,
        cursorLocation: ScreenAnchorCursorLocation? = nil
    ) -> [ScreenAnchor] {
        ScreenAnchorListBuilder.anchors(
            fromCandidates: candidates,
            screenshotPixelsPerPointByScreenNumber: screenshotPixelsPerPointByScreenNumber,
            maximumAnchorCount: maximumAnchorCount,
            cursorLocation: cursorLocation
        )
    }

    @Test func textMostlyInsideANamedControlOnTheSameScreenIsDropped() {
        let anchors = buildAnchors([
            controlCandidate(role: "AXButton", name: "Commit", screenNumber: 1, frame: CGRect(x: 30, y: 0, width: 200, height: 10)),
            textCandidate(name: "Commit", screenNumber: 1, frame: CGRect(x: 0, y: 0, width: 100, height: 10)),
            textCandidate(name: "Half Outside", screenNumber: 1, frame: CGRect(x: -10, y: 0, width: 100, height: 10)),
            textCandidate(name: "Other Screen", screenNumber: 2, frame: CGRect(x: 40, y: 0, width: 50, height: 10)),
        ])

        #expect(anchors.map(\.name) == ["Commit", "Half Outside", "Other Screen"])
        #expect(anchors.map(\.kind) == [.control(role: "AXButton"), .text, .text])
    }

    @Test func textInsideAnUnnamedControlIsKept() {
        let anchors = buildAnchors([
            controlCandidate(role: "AXGroup", name: "  ", screenNumber: 1, frame: CGRect(x: 0, y: 0, width: 400, height: 400)),
            textCandidate(name: "Inside", screenNumber: 1, frame: CGRect(x: 10, y: 10, width: 50, height: 10)),
        ])

        #expect(anchors.map(\.name) == ["", "Inside"])
    }

    @Test func framesSmallerThanFourPointsAreDropped() {
        let anchors = buildAnchors(
            [
                controlCandidate(role: "AXButton", name: "Tiny", screenNumber: 1, frame: CGRect(x: 0, y: 0, width: 6, height: 20)),
                controlCandidate(role: "AXButton", name: "Big Enough", screenNumber: 1, frame: CGRect(x: 0, y: 30, width: 8, height: 8)),
                textCandidate(name: "Short", screenNumber: 1, frame: CGRect(x: 0, y: 60, width: 40, height: 7)),
            ],
            screenshotPixelsPerPointByScreenNumber: [1: 2]
        )

        #expect(anchors.map(\.name) == ["Big Enough"])
    }

    @Test func textWithoutANameIsDropped() {
        let anchors = buildAnchors([textCandidate(name: " \n ", screenNumber: 1, frame: CGRect(x: 0, y: 0, width: 40, height: 10))])

        #expect(anchors.isEmpty)
    }

    @Test func idsGoToControlsThenTextEachInReadingOrder() {
        let anchors = buildAnchors([
            textCandidate(name: "Text Top", screenNumber: 1, frame: CGRect(x: 500, y: 0, width: 40, height: 10)),
            controlCandidate(role: "AXButton", name: "Right", screenNumber: 1, frame: CGRect(x: 300, y: 10, width: 20, height: 20)),
            controlCandidate(role: "AXButton", name: "Second Screen", screenNumber: 2, frame: CGRect(x: 5, y: 5, width: 20, height: 20)),
            controlCandidate(role: "AXButton", name: "Lower", screenNumber: 1, frame: CGRect(x: 0, y: 50, width: 20, height: 20)),
            controlCandidate(role: "AXButton", name: "Left", screenNumber: 1, frame: CGRect(x: 10, y: 10, width: 20, height: 20)),
        ])

        #expect(anchors.map(\.id) == ["a1", "a2", "a3", "a4", "a5"])
        #expect(anchors.map(\.name) == ["Left", "Right", "Lower", "Second Screen", "Text Top"])
    }

    @Test func overTheCapTheAnchorsNearestTheCursorAreKept() {
        let anchors = buildAnchors(
            [
                controlCandidate(role: "AXButton", name: "Far", screenNumber: 1, frame: CGRect(x: 0, y: 0, width: 20, height: 20)),
                controlCandidate(role: "AXButton", name: "Near", screenNumber: 1, frame: CGRect(x: 490, y: 490, width: 20, height: 20)),
                controlCandidate(role: "AXButton", name: "Other Screen", screenNumber: 2, frame: CGRect(x: 490, y: 490, width: 20, height: 20)),
                textCandidate(name: "Close Text", screenNumber: 1, frame: CGRect(x: 400, y: 495, width: 60, height: 10)),
                textCandidate(name: "Distant Text", screenNumber: 1, frame: CGRect(x: 1000, y: 900, width: 60, height: 10)),
            ],
            maximumAnchorCount: 2,
            cursorLocation: ScreenAnchorCursorLocation(screenNumber: 1, locationInScreenshotPixels: CGPoint(x: 500, y: 500))
        )

        #expect(anchors.map(\.name) == ["Near", "Close Text"])
        #expect(anchors.map(\.id) == ["a1", "a2"])
    }

    @Test func overTheCapWithoutACursorTheFirstInReadingOrderAreKept() {
        let anchors = buildAnchors(
            [
                textCandidate(name: "Text", screenNumber: 1, frame: CGRect(x: 0, y: 0, width: 40, height: 10)),
                controlCandidate(role: "AXButton", name: "Second", screenNumber: 1, frame: CGRect(x: 0, y: 100, width: 20, height: 20)),
                controlCandidate(role: "AXButton", name: "First", screenNumber: 1, frame: CGRect(x: 0, y: 50, width: 20, height: 20)),
            ],
            maximumAnchorCount: 2
        )

        #expect(anchors.map(\.name) == ["First", "Second"])
    }

    @Test func namesAreCollapsedTrimmedAndTruncated() {
        let longName = String(repeating: "abcdefghij", count: 8)

        let anchors = buildAnchors([
            controlCandidate(role: "AXButton", name: "  Save\n  As…\t ", screenNumber: 1, frame: CGRect(x: 0, y: 0, width: 20, height: 20)),
            controlCandidate(role: "AXButton", name: longName, screenNumber: 1, frame: CGRect(x: 0, y: 30, width: 20, height: 20)),
        ])

        #expect(anchors.map(\.name) == ["Save As…", String(longName.prefix(60))])
    }
}

struct ScreenAnchorRequestListingTests {

    @Test func screensAnchorsAreListedInTheRequestFormat() {
        let anchors = [
            ScreenAnchor(
                id: "a1",
                kind: .control(role: "AXButton"),
                name: "Commit",
                screenNumber: 1,
                frameInScreenshotPixels: CGRect(x: 285.4, y: 3.6, width: 39.7, height: 14.2)
            ),
            ScreenAnchor(
                id: "a2",
                kind: .control(role: "AXPopUpButton"),
                name: "Branch",
                screenNumber: 2,
                frameInScreenshotPixels: CGRect(x: 10, y: 10, width: 80, height: 20)
            ),
            ScreenAnchor(
                id: "a3",
                kind: .control(role: "AXMenuBarItem"),
                name: #"Say "hi" \ now"#,
                screenNumber: 1,
                frameInScreenshotPixels: CGRect(x: 0, y: 0, width: 30, height: 12)
            ),
            ScreenAnchor(
                id: "a7",
                kind: .text,
                name: "Source Control",
                screenNumber: 1,
                frameInScreenshotPixels: CGRect(x: 260, y: 4, width: 90, height: 14)
            ),
        ]

        let listing = ScreenAnchorRequestListing.elementListing(forScreenNumber: 1, anchors: anchors)

        #expect(listing == """
        elements on screen 1 you can target (id, kind, name, x,y,w,h in this image's pixels):
        a1 button "Commit" 285,4,40,14
        a3 menu bar item "Say \\"hi\\" \\\\ now" 0,0,30,12
        a7 text "Source Control" 260,4,90,14
        """)
    }

    @Test func screenWithoutAnchorsHasNoListing() {
        let listing = ScreenAnchorRequestListing.elementListing(forScreenNumber: 2, anchors: [])

        #expect(listing == nil)
    }

    @Test(arguments: [
        ("AXButton", "button"),
        ("AXMenuBarItem", "menu bar item"),
        ("AXPopUpButton", "pop up button"),
        ("AXDisclosureTriangle", "disclosure triangle"),
    ])
    func controlRolesReadAsLowercaseWords(role: String, expectedKindName: String) {
        #expect(ScreenAnchorRequestListing.readableKindName(for: .control(role: role)) == expectedKindName)
    }
}
