//
//  ExplanationSegmentTests.swift
//  leanring-buddyTests
//

import CoreGraphics
import Foundation
import Testing
@testable import Clicky

private func decodeSegment(
    _ lineText: String,
    lineNumber: Int = 1,
    screenCount: Int = 1
) throws -> ExplanationSegment {
    try ExplanationSegment.decode(
        line: NumberedExplanationLine(lineNumber: lineNumber, text: lineText),
        screenCount: screenCount
    )
}

private func isClose(_ actualPoint: CGPoint, _ expectedPoint: CGPoint) -> Bool {
    abs(actualPoint.x - expectedPoint.x) < 0.000001 && abs(actualPoint.y - expectedPoint.y) < 0.000001
}

private func isClose(_ actualRect: CGRect, _ expectedRect: CGRect) -> Bool {
    isClose(actualRect.origin, expectedRect.origin)
        && abs(actualRect.width - expectedRect.width) < 0.000001
        && abs(actualRect.height - expectedRect.height) < 0.000001
}

struct ExplanationSegmentDecodingTests {

    @Test func segmentWithSayAndShapesDecodes() throws {
        let segment = try decodeSegment(
            #"{"say":"see that source control menu up top?","shapes":[{"type":"ring","center":[285,11],"radius":18},{"type":"label","at":[285,44],"text":"source control"}]}"#
        )

        #expect(segment == ExplanationSegment(
            say: "see that source control menu up top?",
            shapes: [
                .ring(center: CGPoint(x: 285, y: 11), radius: 18, screen: nil),
                .label(at: CGPoint(x: 285, y: 44), text: "source control", screen: nil),
            ]
        ))
    }

    @Test func omittedShapesMeanNoShapes() throws {
        let segment = try decodeSegment(#"{"say":"click it and hit commit."}"#)

        #expect(segment == ExplanationSegment(say: "click it and hit commit.", shapes: []))
    }

    @Test(arguments: [
        (
            #"{"type":"point","at":[1100,42],"label":"color inspector"}"#,
            DrawingShape.point(at: CGPoint(x: 1100, y: 42), label: "color inspector", screen: nil)
        ),
        (
            #"{"type":"ring","center":[285.5,11],"radius":18.25}"#,
            DrawingShape.ring(center: CGPoint(x: 285.5, y: 11), radius: 18.25, screen: nil)
        ),
        (
            #"{"type":"highlight","rect":[400,300,480,120]}"#,
            DrawingShape.highlight(rect: CGRect(x: 400, y: 300, width: 480, height: 120), screen: nil)
        ),
        (
            #"{"type":"arrow","from":[300,200],"to":[640,400]}"#,
            DrawingShape.arrow(from: CGPoint(x: 300, y: 200), to: CGPoint(x: 640, y: 400), screen: nil)
        ),
        (
            #"{"type":"line","points":[[100,500],[400,500]]}"#,
            DrawingShape.line(points: [CGPoint(x: 100, y: 500), CGPoint(x: 400, y: 500)], screen: nil)
        ),
        (
            #"{"type":"polygon","points":[[200,200],[500,220],[420,480]]}"#,
            DrawingShape.polygon(
                points: [CGPoint(x: 200, y: 200), CGPoint(x: 500, y: 220), CGPoint(x: 420, y: 480)],
                screen: nil
            )
        ),
        (
            #"{"type":"label","at":[640,440],"text":"timeline"}"#,
            DrawingShape.label(at: CGPoint(x: 640, y: 440), text: "timeline", screen: nil)
        ),
    ])
    func everyShapeTypeDecodes(shapeJSON: String, expectedShape: DrawingShape) throws {
        let segment = try decodeSegment(#"{"say":"look here.","shapes":[\#(shapeJSON)]}"#)

        #expect(segment.shapes == [expectedShape])
    }

    @Test func shapeCarriesItsScreenNumber() throws {
        let segment = try decodeSegment(
            #"{"say":"that's on your other monitor.","shapes":[{"type":"ring","center":[400,300],"radius":30,"screen":2}]}"#,
            screenCount: 2
        )

        #expect(segment.shapes == [.ring(center: CGPoint(x: 400, y: 300), radius: 30, screen: 2)])
        #expect(segment.shapes.first?.screenNumber == 2)
    }

    @Test(arguments: [
        #"{"say":"","shapes":[]}"#,
        #"{"say":"   ","shapes":[]}"#,
        #"{"shapes":[]}"#,
        #"{"say":"look.","shapes":[{"type":"ring","center":[285,11]}]}"#,
        #"{"say":"look.","shapes":[{"type":"point","at":[285,11]}]}"#,
        #"{"say":"look.","shapes":[{"type":"label","at":[285,11]}]}"#,
        #"{"say":"look.","shapes":[{"type":"label","at":[285,11],"text":""}]}"#,
        #"{"say":"look.","shapes":[{"type":"arrow","from":[285,11]}]}"#,
        #"{"say":"look.","shapes":[{"center":[285,11],"radius":18}]}"#,
        #"{"say":"look.","shapes":[{"type":"sparkle","at":[285,11]}]}"#,
        #"{"say":"look.","shapes":[{"type":"line","points":[[100,500]]}]}"#,
        #"{"say":"look.","shapes":[{"type":"polygon","points":[[200,200],[500,220]]}]}"#,
        #"{"say":"look.","shapes":[{"type":"ring","center":[285],"radius":18}]}"#,
        #"{"say":"look.","shapes":[{"type":"ring","center":[285,11,3],"radius":18}]}"#,
        #"{"say":"look.","shapes":[{"type":"ring","center":[285,11],"radius":0}]}"#,
        #"{"say":"look.","shapes":[{"type":"highlight","rect":[400,300,480]}]}"#,
        #"{"say":"look.","shapes":[{"type":"highlight","rect":[400,300,-480,120]}]}"#,
        #"{"say":"look.","shapes":[{"type":"ring","center":[285,11],"radius":18,"screen":0}]}"#,
        #"{"say":"look.","shapes":[{"type":"ring","center":[285,11],"radius":18,"screen":2}]}"#,
        #"{"say":"see that source control menu"#,
        #"see that source control menu up top?"#,
        "```json",
    ])
    func invalidLineFailsToDecode(lineText: String) {
        #expect(throws: ExplanationLineDecodingError.self) {
            try decodeSegment(lineText, screenCount: 1)
        }
    }

    @Test func shapeNamingAScreenFailsToDecodeWhenNoScreenshotWasSent() {
        #expect(throws: ExplanationLineDecodingError.self) {
            try decodeSegment(
                #"{"say":"look.","shapes":[{"type":"ring","center":[285,11],"radius":18,"screen":1}]}"#,
                screenCount: 0
            )
        }
    }

    @Test func decodingErrorCarriesLineNumberAndRawLine() {
        let rawLine = #"{"say":"look.","shapes":[{"type":"sparkle"}]}"#

        do {
            _ = try decodeSegment(rawLine, lineNumber: 3)
            Issue.record("decoding an unknown shape type succeeded")
        } catch let decodingError as ExplanationLineDecodingError {
            #expect(decodingError.lineNumber == 3)
            #expect(decodingError.rawLine == rawLine)
        } catch {
            Issue.record("unexpected error type: \(error)")
        }
    }

    @Test func historyKeepsOnlyWhatWasSaid() throws {
        let segments = [
            ExplanationSegment(
                say: "see that \"source control\" menu up top?",
                shapes: [.ring(center: CGPoint(x: 285, y: 11), radius: 18, screen: nil)]
            ),
            ExplanationSegment(say: "click it and hit commit.", shapes: []),
        ]

        let historyText = ExplanationSegment.sayOnlyJSONLines(for: segments)

        let historyLines = historyText.split(separator: "\n").map(String.init)
        #expect(historyLines.count == 2)
        #expect(!historyText.contains("shapes"))
        #expect(!historyText.contains("\"type\""))
        let decodedSegments = try historyLines.map { historyLine in try decodeSegment(historyLine) }
        #expect(decodedSegments == [
            ExplanationSegment(say: "see that \"source control\" menu up top?", shapes: []),
            ExplanationSegment(say: "click it and hit commit.", shapes: []),
        ])
    }
}

struct ExplanationLineSplitterTests {

    @Test func severalLinesInOneChunkAreAllReturned() {
        let accumulatedText = "{\"say\":\"one\"}\n{\"say\":\"two\"}\n{\"say\":\"thr"

        let result = ExplanationLineSplitter.newlyCompletedLines(
            inAccumulatedText: accumulatedText,
            after: ExplanationLineCursor()
        )

        #expect(result.lines == [
            NumberedExplanationLine(lineNumber: 1, text: "{\"say\":\"one\"}"),
            NumberedExplanationLine(lineNumber: 2, text: "{\"say\":\"two\"}"),
        ])
    }

    @Test func lineSplitAcrossChunksIsReturnedOnceWhenItsNewlineArrives() {
        let chunks = ["{\"say\":\"he", "llo\"}", "\n{\"say\":", "\"bye\"}\n"]
        var accumulatedText = ""
        var cursor = ExplanationLineCursor()
        var linesPerChunk: [[NumberedExplanationLine]] = []

        for chunk in chunks {
            accumulatedText += chunk
            let result = ExplanationLineSplitter.newlyCompletedLines(
                inAccumulatedText: accumulatedText,
                after: cursor
            )
            cursor = result.cursor
            linesPerChunk.append(result.lines)
        }

        #expect(linesPerChunk == [
            [],
            [],
            [NumberedExplanationLine(lineNumber: 1, text: "{\"say\":\"hello\"}")],
            [NumberedExplanationLine(lineNumber: 2, text: "{\"say\":\"bye\"}")],
        ])
    }

    @Test func finalLineWithoutNewlineIsReturnedOnlyAtStreamEnd() {
        let accumulatedText = "{\"say\":\"one\"}\n{\"say\":\"two\"}"

        let result = ExplanationLineSplitter.newlyCompletedLines(
            inAccumulatedText: accumulatedText,
            after: ExplanationLineCursor()
        )
        let finalLine = ExplanationLineSplitter.unterminatedFinalLine(
            inAccumulatedText: accumulatedText,
            after: result.cursor
        )

        #expect(result.lines == [NumberedExplanationLine(lineNumber: 1, text: "{\"say\":\"one\"}")])
        #expect(finalLine == NumberedExplanationLine(lineNumber: 2, text: "{\"say\":\"two\"}"))
    }

    @Test func textEndingInNewlineHasNoUnterminatedFinalLine() {
        let accumulatedText = "{\"say\":\"one\"}\n"

        let result = ExplanationLineSplitter.newlyCompletedLines(
            inAccumulatedText: accumulatedText,
            after: ExplanationLineCursor()
        )
        let finalLine = ExplanationLineSplitter.unterminatedFinalLine(
            inAccumulatedText: accumulatedText,
            after: result.cursor
        )

        #expect(result.lines.count == 1)
        #expect(finalLine == nil)
    }

    @Test func blankLinesAreSkippedButStillCounted() {
        let accumulatedText = "\n{\"say\":\"one\"}\r\n\n   \n{\"say\":\"two\"}\n  "

        let result = ExplanationLineSplitter.newlyCompletedLines(
            inAccumulatedText: accumulatedText,
            after: ExplanationLineCursor()
        )
        let finalLine = ExplanationLineSplitter.unterminatedFinalLine(
            inAccumulatedText: accumulatedText,
            after: result.cursor
        )

        #expect(result.lines == [
            NumberedExplanationLine(lineNumber: 2, text: "{\"say\":\"one\"}"),
            NumberedExplanationLine(lineNumber: 5, text: "{\"say\":\"two\"}"),
        ])
        #expect(finalLine == nil)
    }

    @Test func multiByteCharactersBeforeTheCursorDoNotShiftLaterLines() {
        var accumulatedText = "{\"say\":\"点这里 — café\"}\n"
        let firstResult = ExplanationLineSplitter.newlyCompletedLines(
            inAccumulatedText: accumulatedText,
            after: ExplanationLineCursor()
        )

        accumulatedText += "{\"say\":\"好的\"}\n"
        let secondResult = ExplanationLineSplitter.newlyCompletedLines(
            inAccumulatedText: accumulatedText,
            after: firstResult.cursor
        )

        #expect(firstResult.lines == [NumberedExplanationLine(lineNumber: 1, text: "{\"say\":\"点这里 — café\"}")])
        #expect(secondResult.lines == [NumberedExplanationLine(lineNumber: 2, text: "{\"say\":\"好的\"}")])
    }
}

struct ScreenshotDisplayGeometryTests {

    private let laptopGeometry = ScreenshotDisplayGeometry(
        screenshotSizeInPixels: CGSize(width: 1280, height: 831),
        displayFrame: CGRect(x: 0, y: 0, width: 1512, height: 982)
    )

    private let secondaryDisplayGeometry = ScreenshotDisplayGeometry(
        screenshotSizeInPixels: CGSize(width: 1280, height: 831),
        displayFrame: CGRect(x: 1512, y: -200, width: 1512, height: 982)
    )

    @Test(arguments: [
        (CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 0)),
        (CGPoint(x: 1280, y: 0), CGPoint(x: 1512, y: 0)),
        (CGPoint(x: 0, y: 831), CGPoint(x: 0, y: 982)),
        (CGPoint(x: 1280, y: 831), CGPoint(x: 1512, y: 982)),
        (CGPoint(x: 640, y: 415.5), CGPoint(x: 756, y: 491)),
    ])
    func screenshotCornersAndCentreMapToOverlayCornersAndCentre(
        screenshotPixelPoint: CGPoint,
        expectedOverlayPoint: CGPoint
    ) {
        let overlayPoint = laptopGeometry.overlayPoint(forScreenshotPixelPoint: screenshotPixelPoint)

        #expect(isClose(overlayPoint, expectedOverlayPoint))
    }

    @Test(arguments: [
        (CGPoint(x: -50, y: 2000), CGPoint(x: 0, y: 982)),
        (CGPoint(x: 5000, y: -3), CGPoint(x: 1512, y: 0)),
    ])
    func pointsOutsideTheScreenshotAreClampedToItsEdges(
        screenshotPixelPoint: CGPoint,
        expectedOverlayPoint: CGPoint
    ) {
        let overlayPoint = laptopGeometry.overlayPoint(forScreenshotPixelPoint: screenshotPixelPoint)

        #expect(isClose(overlayPoint, expectedOverlayPoint))
    }

    @Test func lengthsScaleByTheSameFactorAsHorizontalPositions() {
        let overlayLength = laptopGeometry.overlayLength(forScreenshotPixelLength: 100)

        #expect(abs(overlayLength - 118.125) < 0.000001)
    }

    @Test func rectsScaleWithTheirOriginAndSize() {
        let overlayRect = laptopGeometry.overlayRect(
            forScreenshotPixelRect: CGRect(x: 320, y: 207.75, width: 640, height: 415.5)
        )

        #expect(isClose(overlayRect, CGRect(x: 378, y: 245.5, width: 756, height: 491)))
    }

    @Test func rectsReachingOutsideTheScreenshotAreCutAtItsEdges() {
        let overlayRect = laptopGeometry.overlayRect(
            forScreenshotPixelRect: CGRect(x: 1180, y: -100, width: 300, height: 300)
        )

        #expect(isClose(overlayRect, CGRect(x: 1393.875, y: 0, width: 118.125, height: 200.0 * 982.0 / 831.0)))
    }

    @Test(arguments: [
        (CGPoint(x: 0, y: 0), CGPoint(x: 1512, y: 782)),
        (CGPoint(x: 1280, y: 831), CGPoint(x: 3024, y: -200)),
        (CGPoint(x: 640, y: 415.5), CGPoint(x: 2268, y: 291)),
        (CGPoint(x: -10, y: 9000), CGPoint(x: 1512, y: -200)),
    ])
    func screenshotPointsMapToGlobalAppKitCoordinatesWithFlippedY(
        screenshotPixelPoint: CGPoint,
        expectedGlobalPoint: CGPoint
    ) {
        let globalPoint = secondaryDisplayGeometry.globalAppKitPoint(forScreenshotPixelPoint: screenshotPixelPoint)

        #expect(isClose(globalPoint, expectedGlobalPoint))
    }

    @Test func pointShapeIsPlacedForTheCursorInGlobalCoordinates() {
        let placedShape = secondaryDisplayGeometry.placed(
            .point(at: CGPoint(x: 640, y: 415.5), label: "save button", screen: 2)
        )

        guard case .cursorTarget(let globalAppKitLocation, let label) = placedShape else {
            Issue.record("point was not placed as a cursor target: \(placedShape)")
            return
        }
        #expect(isClose(globalAppKitLocation, CGPoint(x: 2268, y: 291)))
        #expect(label == "save button")
    }

    @Test func drawnShapesArePlacedInOverlayPoints() {
        let placedRing = laptopGeometry.placed(.ring(center: CGPoint(x: 640, y: 415.5), radius: 100, screen: nil))
        let placedPolygon = laptopGeometry.placed(
            .polygon(
                points: [CGPoint(x: 0, y: 0), CGPoint(x: 1280, y: 0), CGPoint(x: 1280, y: 831)],
                screen: nil
            )
        )
        let placedLabel = laptopGeometry.placed(.label(at: CGPoint(x: 1280, y: 831), text: "timeline", screen: nil))

        guard case .overlay(.ring(let ringCenter, let ringRadius)) = placedRing else {
            Issue.record("ring was not placed on the overlay: \(placedRing)")
            return
        }
        #expect(isClose(ringCenter, CGPoint(x: 756, y: 491)))
        #expect(abs(ringRadius - 118.125) < 0.000001)

        guard case .overlay(.polygon(let polygonPoints)) = placedPolygon else {
            Issue.record("polygon was not placed on the overlay: \(placedPolygon)")
            return
        }
        #expect(polygonPoints.count == 3)
        #expect(isClose(polygonPoints[2], CGPoint(x: 1512, y: 982)))

        guard case .overlay(.label(let labelCenter, let labelText)) = placedLabel else {
            Issue.record("label was not placed on the overlay: \(placedLabel)")
            return
        }
        #expect(isClose(labelCenter, CGPoint(x: 1512, y: 982)))
        #expect(labelText == "timeline")
    }
}
