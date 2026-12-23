//
//  ExplanationSegmentTests.swift
//  leanring-buddyTests
//

import CoreGraphics
import Foundation
import Testing
@testable import Clicky

private let commitButtonAnchor = ScreenAnchor(
    id: "a1",
    kind: .control(role: "AXButton"),
    name: "Commit",
    screenNumber: 1,
    frameInScreenshotPixels: CGRect(x: 285, y: 4, width: 40, height: 14)
)

private let sourceControlTextAnchor = ScreenAnchor(
    id: "a2",
    kind: .text,
    name: "Source Control",
    screenNumber: 1,
    frameInScreenshotPixels: CGRect(x: 260, y: 30, width: 90, height: 14)
)

private let branchPopUpAnchorOnSecondScreen = ScreenAnchor(
    id: "a3",
    kind: .control(role: "AXPopUpButton"),
    name: "Branch",
    screenNumber: 2,
    frameInScreenshotPixels: CGRect(x: 100, y: 200, width: 80, height: 20)
)

private let anchorsInDecodingTests = [commitButtonAnchor, sourceControlTextAnchor, branchPopUpAnchorOnSecondScreen]

private func decodeSegment(
    _ lineText: String,
    lineNumber: Int = 1,
    screenCount: Int = 1,
    anchors: [ScreenAnchor] = anchorsInDecodingTests
) throws -> ExplanationSegment {
    try ExplanationSegment.decode(
        line: NumberedExplanationLine(lineNumber: lineNumber, text: lineText),
        screenCount: screenCount,
        anchors: anchors
    )
}

private func decodeSingleShape(
    _ shapeJSON: String,
    screenCount: Int = 2,
    anchors: [ScreenAnchor] = anchorsInDecodingTests
) throws -> DrawingShape? {
    try decodeSegment(
        #"{"say":"look here.","shapes":[\#(shapeJSON)]}"#,
        screenCount: screenCount,
        anchors: anchors
    ).shapes.first
}

private func accentShape(_ geometry: DrawingShapeGeometry, screenNumber: Int?) -> DrawingShape {
    DrawingShape(geometry: geometry, screenNumber: screenNumber, tone: .accent)
}

private func isClose(_ actualPoint: CGPoint, _ expectedPoint: CGPoint) -> Bool {
    abs(actualPoint.x - expectedPoint.x) < 0.000001 && abs(actualPoint.y - expectedPoint.y) < 0.000001
}

private func isClose(_ actualRect: CGRect, _ expectedRect: CGRect) -> Bool {
    isClose(actualRect.origin, expectedRect.origin)
        && abs(actualRect.width - expectedRect.width) < 0.000001
        && abs(actualRect.height - expectedRect.height) < 0.000001
}

private func decodingFailureReason(_ lineText: String, screenCount: Int = 2) -> String? {
    do {
        _ = try decodeSegment(lineText, screenCount: screenCount)
        return nil
    } catch let decodingError as ExplanationLineDecodingError {
        return decodingError.reason
    } catch {
        return "unexpected error type: \(error)"
    }
}

struct ExplanationSegmentDecodingTests {

    @Test func segmentWithSayAndShapesDecodes() throws {
        let segment = try decodeSegment(
            #"{"say":"see that source control menu up top?","shapes":[{"type":"ring","center":[285,30],"radius":18},{"type":"label","at":[285,64],"text":"source control"}]}"#
        )

        #expect(segment == ExplanationSegment(
            say: "see that source control menu up top?",
            shapes: [
                accentShape(.ring(around: CGRect(x: 267, y: 12, width: 36, height: 36)), screenNumber: nil),
                accentShape(.label(text: "source control", placement: .at(CGPoint(x: 285, y: 64))), screenNumber: nil),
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
            DrawingShapeGeometry.point(at: CGPoint(x: 1100, y: 42), label: "color inspector")
        ),
        (
            #"{"type":"ring","center":[285.5,11],"radius":18.25}"#,
            DrawingShapeGeometry.ring(around: CGRect(x: 267.25, y: -7.25, width: 36.5, height: 36.5))
        ),
        (
            #"{"type":"highlight","rect":[400,300,480,120]}"#,
            DrawingShapeGeometry.highlight(rect: CGRect(x: 400, y: 300, width: 480, height: 120))
        ),
        (
            #"{"type":"underline","rect":[400,300,120,18]}"#,
            DrawingShapeGeometry.underline(rect: CGRect(x: 400, y: 300, width: 120, height: 18))
        ),
        (
            #"{"type":"spotlight","rect":[400,300,480,120]}"#,
            DrawingShapeGeometry.spotlight(rect: CGRect(x: 400, y: 300, width: 480, height: 120))
        ),
        (
            #"{"type":"badge","number":2,"at":[640,400]}"#,
            DrawingShapeGeometry.badge(number: 2, placement: .at(CGPoint(x: 640, y: 400)))
        ),
        (
            #"{"type":"arrow","from":[300,200],"to":[640,400]}"#,
            DrawingShapeGeometry.arrow(from: CGPoint(x: 300, y: 200), to: CGPoint(x: 640, y: 400))
        ),
        (
            #"{"type":"line","points":[[100,500],[400,500]]}"#,
            DrawingShapeGeometry.line(points: [CGPoint(x: 100, y: 500), CGPoint(x: 400, y: 500)])
        ),
        (
            #"{"type":"polygon","points":[[200,200],[500,220],[420,480]]}"#,
            DrawingShapeGeometry.polygon(points: [CGPoint(x: 200, y: 200), CGPoint(x: 500, y: 220), CGPoint(x: 420, y: 480)])
        ),
        (
            #"{"type":"label","at":[640,440],"text":"timeline"}"#,
            DrawingShapeGeometry.label(text: "timeline", placement: .at(CGPoint(x: 640, y: 440)))
        ),
    ])
    func everyShapeTypeDecodesFromCoordinates(shapeJSON: String, expectedGeometry: DrawingShapeGeometry) throws {
        let shape = try decodeSingleShape(shapeJSON)

        #expect(shape == accentShape(expectedGeometry, screenNumber: nil))
    }

    @Test(arguments: [
        (
            #"{"type":"point","target":"a1","label":"commit"}"#,
            DrawingShapeGeometry.point(at: CGPoint(x: 305, y: 11), label: "commit")
        ),
        (
            #"{"type":"ring","target":"a1"}"#,
            DrawingShapeGeometry.ring(around: CGRect(x: 285, y: 4, width: 40, height: 14))
        ),
        (
            #"{"type":"highlight","target":"a1"}"#,
            DrawingShapeGeometry.highlight(rect: CGRect(x: 285, y: 4, width: 40, height: 14))
        ),
        (
            #"{"type":"underline","target":"a2"}"#,
            DrawingShapeGeometry.underline(rect: CGRect(x: 260, y: 30, width: 90, height: 14))
        ),
        (
            #"{"type":"spotlight","target":"a2"}"#,
            DrawingShapeGeometry.spotlight(rect: CGRect(x: 260, y: 30, width: 90, height: 14))
        ),
        (
            #"{"type":"badge","number":1,"target":"a1"}"#,
            DrawingShapeGeometry.badge(number: 1, placement: .beside(CGRect(x: 285, y: 4, width: 40, height: 14)))
        ),
        (
            #"{"type":"label","target":"a2","text":"source control"}"#,
            DrawingShapeGeometry.label(
                text: "source control",
                placement: .beside(CGRect(x: 260, y: 30, width: 90, height: 14))
            )
        ),
    ])
    func everyMarkingShapeDecodesFromATarget(shapeJSON: String, expectedGeometry: DrawingShapeGeometry) throws {
        let shape = try decodeSingleShape(shapeJSON)

        #expect(shape == accentShape(expectedGeometry, screenNumber: 1))
    }

    @Test func targetedShapeTakesItsScreenFromTheAnchor() throws {
        let shape = try decodeSingleShape(#"{"type":"ring","target":"a3"}"#)

        #expect(shape == accentShape(.ring(around: branchPopUpAnchorOnSecondScreen.frameInScreenshotPixels), screenNumber: 2))
    }

    @Test func targetedShapeMayRepeatTheAnchorsScreen() throws {
        let shape = try decodeSingleShape(#"{"type":"ring","target":"a3","screen":2}"#)

        #expect(shape?.screenNumber == 2)
    }

    @Test func shapeCarriesItsScreenNumber() throws {
        let segment = try decodeSegment(
            #"{"say":"that's on your other monitor.","shapes":[{"type":"ring","center":[400,300],"radius":30,"screen":2}]}"#,
            screenCount: 2
        )

        #expect(segment.shapes == [
            accentShape(.ring(around: CGRect(x: 370, y: 270, width: 60, height: 60)), screenNumber: 2),
        ])
        #expect(segment.shapes.first?.screenNumber == 2)
    }

    @Test(arguments: [
        (#"{"type":"highlight","rect":[400,300,480,120]}"#, DrawingTone.accent),
        (#"{"type":"highlight","rect":[400,300,480,120],"tone":"accent"}"#, DrawingTone.accent),
        (#"{"type":"highlight","rect":[400,300,480,120],"tone":"context"}"#, DrawingTone.context),
        (#"{"type":"arrow","from":"a2","to":"a1","tone":"context"}"#, DrawingTone.context),
    ])
    func toneDefaultsToAccent(shapeJSON: String, expectedTone: DrawingTone) throws {
        let shape = try decodeSingleShape(shapeJSON)

        #expect(shape?.tone == expectedTone)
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
        #"{"say":"look.","shapes":[{"type":"underline","rect":[400,300,0,18]}]}"#,
        #"{"say":"look.","shapes":[{"type":"ring","center":[285,11],"radius":18,"screen":0}]}"#,
        #"{"say":"look.","shapes":[{"type":"ring","center":[285,11],"radius":18,"screen":2}]}"#,
        #"{"say":"look.","shapes":[{"type":"ring","target":"a1","center":[285,11],"radius":18}]}"#,
        #"{"say":"look.","shapes":[{"type":"ring","target":"a1","radius":18}]}"#,
        #"{"say":"look.","shapes":[{"type":"ring"}]}"#,
        #"{"say":"look.","shapes":[{"type":"point","target":"a1","at":[285,11],"label":"commit"}]}"#,
        #"{"say":"look.","shapes":[{"type":"point","label":"commit"}]}"#,
        #"{"say":"look.","shapes":[{"type":"point","target":"a1"}]}"#,
        #"{"say":"look.","shapes":[{"type":"highlight","target":"a1","rect":[400,300,480,120]}]}"#,
        #"{"say":"look.","shapes":[{"type":"underline"}]}"#,
        #"{"say":"look.","shapes":[{"type":"spotlight"}]}"#,
        #"{"say":"look.","shapes":[{"type":"spotlight","target":"a1","rect":[400,300,480,120]}]}"#,
        #"{"say":"look.","shapes":[{"type":"badge","number":1}]}"#,
        #"{"say":"look.","shapes":[{"type":"badge","target":"a1"}]}"#,
        #"{"say":"look.","shapes":[{"type":"badge","number":0,"target":"a1"}]}"#,
        #"{"say":"look.","shapes":[{"type":"badge","number":1,"target":"a1","at":[1,2]}]}"#,
        #"{"say":"look.","shapes":[{"type":"label","text":"commit","target":"a1","at":[1,2]}]}"#,
        #"{"say":"look.","shapes":[{"type":"label","text":"commit"}]}"#,
        #"{"say":"look.","shapes":[{"type":"ring","target":1}]}"#,
        #"{"say":"look.","shapes":[{"type":"arrow","from":5,"to":"a1"}]}"#,
        #"{"say":"look.","shapes":[{"type":"arrow","from":[1,2,3],"to":"a1"}]}"#,
        #"{"say":"look.","shapes":[{"type":"highlight","rect":[400,300,480,120],"tone":"loud"}]}"#,
        #"{"say":"look.","shapes":[{"type":"ring","target":"a99"}]}"#,
        #"{"say":"see that source control menu"#,
        #"see that source control menu up top?"#,
        "```json",
    ])
    func invalidLineFailsToDecode(lineText: String) {
        #expect(throws: ExplanationLineDecodingError.self) {
            try decodeSegment(lineText, screenCount: 1)
        }
    }

    @Test func targetAndGeometryTogetherAreRejectedWithAClearReason() throws {
        let reason = try #require(decodingFailureReason(
            #"{"say":"look.","shapes":[{"type":"ring","target":"a1","center":[285,11],"radius":18}]}"#
        ))

        #expect(reason.contains("not both"))
    }

    @Test func neitherTargetNorGeometryIsRejectedWithAClearReason() throws {
        let reason = try #require(decodingFailureReason(#"{"say":"look.","shapes":[{"type":"underline"}]}"#))

        #expect(reason.contains("\"target\""))
        #expect(reason.contains("\"rect\""))
    }

    @Test func unknownAnchorIDIsRejectedNamingTheID() throws {
        let reason = try #require(decodingFailureReason(#"{"say":"look.","shapes":[{"type":"ring","target":"a99"}]}"#))

        #expect(reason.contains("\"a99\""))
    }

    @Test func targetWithADifferentScreenIsRejected() throws {
        let reason = try #require(decodingFailureReason(
            #"{"say":"look.","shapes":[{"type":"ring","target":"a1","screen":2}]}"#
        ))

        #expect(reason.contains("\"a1\""))
        #expect(reason.contains("screen 2"))
    }

    @Test func arrowBetweenAnchorsOnDifferentScreensIsRejected() throws {
        let reason = try #require(decodingFailureReason(
            #"{"say":"look.","shapes":[{"type":"arrow","from":"a1","to":"a3"}]}"#
        ))

        #expect(reason.contains("\"a1\""))
        #expect(reason.contains("\"a3\""))
    }

    @Test func arrowWithAPointAndAnAnchorOnAnotherScreenThanItsScreenIsRejected() {
        #expect(decodingFailureReason(
            #"{"say":"look.","shapes":[{"type":"arrow","from":[10,10],"to":"a3","screen":1}]}"#
        ) != nil)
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
                shapes: [accentShape(.ring(around: CGRect(x: 267, y: 12, width: 36, height: 36)), screenNumber: nil)]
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

/// An arrow that ends on an element stops a few pixels outside the element's
/// frame, on the straight line between the two ends.
struct ArrowAnchorClippingTests {

    private let topLeftBoxAnchor = ScreenAnchor(
        id: "a1",
        kind: .control(role: "AXButton"),
        name: "Top Left",
        screenNumber: 1,
        frameInScreenshotPixels: CGRect(x: 0, y: 0, width: 20, height: 20)
    )

    private let lowerRightBoxAnchor = ScreenAnchor(
        id: "a2",
        kind: .control(role: "AXButton"),
        name: "Lower Right",
        screenNumber: 1,
        frameInScreenshotPixels: CGRect(x: 100, y: 100, width: 20, height: 20)
    )

    private func decodeArrow(_ shapeJSON: String) throws -> (from: CGPoint, to: CGPoint, screenNumber: Int?) {
        let shape = try #require(try decodeSingleShape(
            shapeJSON,
            screenCount: 1,
            anchors: [topLeftBoxAnchor, lowerRightBoxAnchor]
        ))
        guard case .arrow(let startPoint, let endPoint) = shape.geometry else {
            Issue.record("shape is not an arrow: \(shape)")
            return (.zero, .zero, nil)
        }
        return (startPoint, endPoint, shape.screenNumber)
    }

    @Test func arrowFromASpotStopsBeforeTheTargetsNearEdge() throws {
        let arrow = try decodeArrow(#"{"type":"arrow","from":[110,300],"to":"a2"}"#)

        #expect(isClose(arrow.from, CGPoint(x: 110, y: 300)))
        #expect(isClose(arrow.to, CGPoint(x: 110, y: 124)))
        #expect(arrow.screenNumber == 1)
    }

    @Test func arrowFromAnAnchorStartsJustOutsideItsFarEdge() throws {
        let arrow = try decodeArrow(#"{"type":"arrow","from":"a1","to":[300,10]}"#)

        #expect(isClose(arrow.from, CGPoint(x: 24, y: 10)))
        #expect(isClose(arrow.to, CGPoint(x: 300, y: 10)))
    }

    @Test func arrowBetweenTwoAnchorsIsClippedAtBothEnds() throws {
        let arrow = try decodeArrow(#"{"type":"arrow","from":"a1","to":"a2"}"#)

        let gapAlongEachAxis = 4 / CGFloat(2).squareRoot()
        #expect(isClose(arrow.from, CGPoint(x: 20 + gapAlongEachAxis, y: 20 + gapAlongEachAxis)))
        #expect(isClose(arrow.to, CGPoint(x: 100 - gapAlongEachAxis, y: 100 - gapAlongEachAxis)))
    }

    @Test func arrowRunningBackwardsIsClippedOnTheSidesFacingEachOther() throws {
        let arrow = try decodeArrow(#"{"type":"arrow","from":"a2","to":"a1"}"#)

        let gapAlongEachAxis = 4 / CGFloat(2).squareRoot()
        #expect(isClose(arrow.from, CGPoint(x: 100 - gapAlongEachAxis, y: 100 - gapAlongEachAxis)))
        #expect(isClose(arrow.to, CGPoint(x: 20 + gapAlongEachAxis, y: 20 + gapAlongEachAxis)))
    }

    @Test func arrowStartingInsideItsTargetPointsAtTheTargetsCenter() throws {
        let arrow = try decodeArrow(#"{"type":"arrow","from":[104,104],"to":"a2"}"#)

        #expect(isClose(arrow.from, CGPoint(x: 104, y: 104)))
        #expect(isClose(arrow.to, CGPoint(x: 110, y: 110)))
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

    /// A screenshot rect and where it lands on the laptop's overlay.
    private let centralScreenshotRect = CGRect(x: 320, y: 207.75, width: 640, height: 415.5)
    private let centralOverlayRect = CGRect(x: 378, y: 245.5, width: 756, height: 491)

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
        let overlayRect = laptopGeometry.overlayRect(forScreenshotPixelRect: centralScreenshotRect)

        #expect(isClose(overlayRect, centralOverlayRect))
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
            accentShape(.point(at: CGPoint(x: 640, y: 415.5), label: "save button"), screenNumber: 2)
        )

        guard case .cursorTarget(let globalAppKitLocation, let label) = placedShape else {
            Issue.record("point was not placed as a cursor target: \(placedShape)")
            return
        }
        #expect(isClose(globalAppKitLocation, CGPoint(x: 2268, y: 291)))
        #expect(label == "save button")
    }

    @Test func drawnShapesArePlacedInOverlayPoints() {
        let placedPolygon = laptopGeometry.placed(accentShape(
            .polygon(points: [CGPoint(x: 0, y: 0), CGPoint(x: 1280, y: 0), CGPoint(x: 1280, y: 831)]),
            screenNumber: nil
        ))

        guard case .overlay(.polygon(let polygonPoints)) = placedPolygon else {
            Issue.record("polygon was not placed on the overlay: \(placedPolygon)")
            return
        }
        #expect(polygonPoints.count == 3)
        #expect(isClose(polygonPoints[2], CGPoint(x: 1512, y: 982)))
    }

    @Test(arguments: ["ring", "highlight", "underline", "spotlight"])
    func rectShapesArePlacedAsOverlayRects(shapeTypeName: String) {
        let geometryForShapeType: [String: DrawingShapeGeometry] = [
            "ring": .ring(around: centralScreenshotRect),
            "highlight": .highlight(rect: centralScreenshotRect),
            "underline": .underline(rect: centralScreenshotRect),
            "spotlight": .spotlight(rect: centralScreenshotRect),
        ]
        let placedShape = laptopGeometry.placed(accentShape(geometryForShapeType[shapeTypeName]!, screenNumber: nil))

        let placedOverlayRect: CGRect?
        switch placedShape {
        case .overlay(.ring(let rect)) where shapeTypeName == "ring",
             .overlay(.highlight(let rect)) where shapeTypeName == "highlight",
             .overlay(.underline(let rect)) where shapeTypeName == "underline",
             .overlay(.spotlight(let rect)) where shapeTypeName == "spotlight":
            placedOverlayRect = rect
        default:
            placedOverlayRect = nil
        }
        guard let placedOverlayRect else {
            Issue.record("\(shapeTypeName) was not placed as the same shape on the overlay: \(placedShape)")
            return
        }
        #expect(isClose(placedOverlayRect, centralOverlayRect))
    }

    @Test func badgeBesideAFrameIsPlacedBesideTheOverlayFrame() {
        let placedBadge = laptopGeometry.placed(
            accentShape(.badge(number: 3, placement: .beside(centralScreenshotRect)), screenNumber: nil)
        )

        guard case .overlay(.badge(let number, .beside(let overlayFrame))) = placedBadge else {
            Issue.record("badge was not placed beside a frame on the overlay: \(placedBadge)")
            return
        }
        #expect(number == 3)
        #expect(isClose(overlayFrame, centralOverlayRect))
    }

    @Test func labelAtASpotIsPlacedAtTheOverlaySpot() {
        let placedLabel = laptopGeometry.placed(
            accentShape(.label(text: "timeline", placement: .at(CGPoint(x: 1280, y: 831))), screenNumber: nil)
        )

        guard case .overlay(.label(let labelText, .at(let labelCenter))) = placedLabel else {
            Issue.record("label was not placed at a spot on the overlay: \(placedLabel)")
            return
        }
        #expect(isClose(labelCenter, CGPoint(x: 1512, y: 982)))
        #expect(labelText == "timeline")
    }
}
