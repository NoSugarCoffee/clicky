//
//  ExplanationSegment.swift
//  leanring-buddy
//
//  The reply protocol for answers that are spoken and drawn at the same time.
//  Claude replies in JSON Lines: each line is one explanation segment, a
//  sentence to say plus the shapes to draw on screen while it is said.
//
//  Everything here is pure logic with no AppKit or SwiftUI dependency, so it
//  also builds in the Swift package that runs the unit tests.
//

import CoreGraphics
import Foundation

// MARK: - Protocol Types

nonisolated struct ExplanationSegment: Equatable {
    let say: String
    let shapes: [DrawingShape]
}

/// One shape Claude asked for, with any element it targets already resolved
/// into pixel geometry. Coordinates are pixels in the screenshot of the screen
/// named by `screenNumber` (1-based, matching the screenshot labels), with the
/// origin at the top-left. A nil `screenNumber` means the screen the cursor
/// is on.
nonisolated struct DrawingShape: Equatable {
    let geometry: DrawingShapeGeometry
    let screenNumber: Int?
    let tone: DrawingTone
}

nonisolated enum DrawingShapeGeometry: Equatable {
    case point(at: CGPoint, label: String)
    case ring(around: CGRect)
    case highlight(rect: CGRect)
    case underline(rect: CGRect)
    case spotlight(rect: CGRect)
    case badge(number: Int, placement: DrawingPlacement)
    case arrow(from: CGPoint, to: CGPoint)
    case line(points: [CGPoint])
    case polygon(points: [CGPoint])
    case label(text: String, placement: DrawingPlacement)
}

nonisolated enum DrawingPlacement: Equatable {
    /// Centered on a spot.
    case at(CGPoint)
    /// Next to a frame; the overlay picks the side that fits.
    case beside(CGRect)
}

/// `accent` marks the thing to act on, `context` things named only for
/// orientation.
nonisolated enum DrawingTone: String, Equatable {
    case accent
    case context
}

// MARK: - Decoding

nonisolated struct NumberedExplanationLine: Equatable {
    /// 1-based position of the line in Claude's reply, counting blank lines.
    let lineNumber: Int
    let text: String
}

nonisolated struct ExplanationLineDecodingError: LocalizedError, Equatable {
    let lineNumber: Int
    let rawLine: String
    let reason: String

    var errorDescription: String? {
        "Line \(lineNumber) of the reply is not a valid explanation segment: \(reason). "
            + "The reply must be JSON Lines as described in the companion system prompt. Raw line: \(rawLine)"
    }
}

nonisolated extension ExplanationSegment {
    /// Decodes one line of Claude's reply and resolves the element ids its
    /// shapes target against `anchors`, the elements listed in the request.
    /// `screenCount` is the number of screenshots that were sent. A shape
    /// naming a screen or an element that does not exist is rejected here
    /// instead of failing later when it is drawn.
    static func decode(
        line: NumberedExplanationLine,
        screenCount: Int,
        anchors: [ScreenAnchor]
    ) throws -> ExplanationSegment {
        func lineDecodingError(reason: String) -> ExplanationLineDecodingError {
            ExplanationLineDecodingError(lineNumber: line.lineNumber, rawLine: line.text, reason: reason)
        }

        let segmentWireFormat: ExplanationSegmentWireFormat
        do {
            segmentWireFormat = try JSONDecoder().decode(ExplanationSegmentWireFormat.self, from: Data(line.text.utf8))
        } catch let decodingError as DecodingError {
            throw lineDecodingError(reason: describe(decodingError))
        }

        let shapes: [DrawingShape]
        do {
            shapes = try segmentWireFormat.shapes.map { shapeWireFormat in
                try shapeWireFormat.resolved(anchors: anchors)
            }
        } catch let resolutionError as DrawingShapeResolutionError {
            throw lineDecodingError(reason: resolutionError.reason)
        }

        for shape in shapes {
            if let screenNumber = shape.screenNumber, screenNumber < 1 || screenNumber > screenCount {
                throw lineDecodingError(
                    reason: "a shape names screen \(screenNumber), but the screens are numbered 1 to \(screenCount)"
                )
            }
        }

        return ExplanationSegment(say: segmentWireFormat.say, shapes: shapes)
    }

    /// The form an answer takes in the conversation history: the same JSON
    /// Lines protocol with the shapes left out. Keeping the protocol's format
    /// stops old replies from pulling Claude back to plain text, and the
    /// coordinates are dropped because the screenshot they refer to is not
    /// part of the history.
    static func sayOnlyJSONLines(for segments: [ExplanationSegment]) -> String {
        struct SayOnlyLine: Encodable {
            let say: String
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]

        return segments
            .map { segment in
                // Encoding a struct that holds one string cannot fail.
                let lineData = try! encoder.encode(SayOnlyLine(say: segment.say))
                return String(decoding: lineData, as: UTF8.self)
            }
            .joined(separator: "\n")
    }

    private static func describe(_ decodingError: DecodingError) -> String {
        func location(_ context: DecodingError.Context) -> String {
            let path = context.codingPath.reduce(into: "") { path, codingKey in
                if let arrayIndex = codingKey.intValue {
                    path += "[\(arrayIndex)]"
                } else {
                    path += path.isEmpty ? codingKey.stringValue : ".\(codingKey.stringValue)"
                }
            }
            return path.isEmpty ? "at the top level" : "at \(path)"
        }

        switch decodingError {
        case .keyNotFound(let missingKey, let context):
            return "\"\(missingKey.stringValue)\" is missing (\(location(context)))"
        case .valueNotFound(_, let context), .typeMismatch(_, let context), .dataCorrupted(let context):
            return "\(context.debugDescription) (\(location(context)))"
        @unknown default:
            return String(describing: decodingError)
        }
    }
}

// MARK: - Wire Format

/// A reply line as Claude writes it, before element ids are looked up.
private nonisolated struct ExplanationSegmentWireFormat: Decodable {
    let say: String
    let shapes: [DrawingShapeWireFormat]

    private enum CodingKeys: String, CodingKey {
        case say
        case shapes
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        let say = try container.decode(String.self, forKey: .say)
        guard !say.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DecodingError.dataCorruptedError(
                forKey: .say,
                in: container,
                debugDescription: "\"say\" must not be empty"
            )
        }

        self.say = say
        self.shapes = try container.decodeIfPresent([DrawingShapeWireFormat].self, forKey: .shapes) ?? []
    }
}

/// An arrow end as Claude writes it: `[x, y]` or the id of a listed element.
private nonisolated enum ArrowEndWireFormat: Decodable {
    case spot(CGPoint)
    case anchor(id: String)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let anchorID = try? container.decode(String.self) {
            self = .anchor(id: anchorID)
            return
        }
        if let coordinates = try? container.decode([CGFloat].self), coordinates.count == 2 {
            self = .spot(CGPoint(x: coordinates[0], y: coordinates[1]))
            return
        }
        throw DecodingError.dataCorruptedError(
            in: container,
            debugDescription: "an arrow end must be [x, y] or the id of a listed element"
        )
    }
}

private nonisolated enum DrawingShapeGeometryWireFormat {
    case coordinates(DrawingShapeGeometry)
    /// The geometry is built from the frame of the element `anchorID` once
    /// that id is looked up.
    case targeted(anchorID: String, geometryForAnchorFrame: (CGRect) -> DrawingShapeGeometry)
    case arrow(from: ArrowEndWireFormat, to: ArrowEndWireFormat)
}

private nonisolated struct DrawingShapeWireFormat: Decodable {
    let geometry: DrawingShapeGeometryWireFormat
    let screenNumber: Int?
    let tone: DrawingTone

    private enum CodingKeys: String, CodingKey {
        case type
        case screen
        case tone
        case target
        case at
        case label
        case center
        case radius
        case rect
        case number
        case from
        case to
        case points
        case text
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        screenNumber = try container.decodeIfPresent(Int.self, forKey: .screen)
        tone = try Self.decodeTone(in: container)

        switch type {
        case "point":
            let label = try container.decode(String.self, forKey: .label)
            geometry = try Self.decodeTargetOrCoordinates(
                shapeType: type,
                coordinateKeys: [.at],
                coordinateKeysDescription: "\"at\"",
                in: container,
                geometryForAnchorFrame: { anchorFrame in
                    .point(at: CGPoint(x: anchorFrame.midX, y: anchorFrame.midY), label: label)
                },
                geometryFromCoordinates: {
                    .point(at: try Self.decodePoint(forKey: .at, in: container), label: label)
                }
            )
        case "ring":
            geometry = try Self.decodeTargetOrCoordinates(
                shapeType: type,
                coordinateKeys: [.center, .radius],
                coordinateKeysDescription: "\"center\" and \"radius\"",
                in: container,
                geometryForAnchorFrame: { anchorFrame in .ring(around: anchorFrame) },
                geometryFromCoordinates: {
                    let radius = try container.decode(CGFloat.self, forKey: .radius)
                    guard radius > 0 else {
                        throw DecodingError.dataCorruptedError(
                            forKey: .radius,
                            in: container,
                            debugDescription: "a ring's radius must be greater than zero"
                        )
                    }
                    let center = try Self.decodePoint(forKey: .center, in: container)
                    return .ring(around: CGRect(
                        x: center.x - radius,
                        y: center.y - radius,
                        width: radius * 2,
                        height: radius * 2
                    ))
                }
            )
        case "highlight":
            geometry = try Self.decodeRectShape(shapeType: type, in: container, geometryForRect: DrawingShapeGeometry.highlight(rect:))
        case "underline":
            geometry = try Self.decodeRectShape(shapeType: type, in: container, geometryForRect: DrawingShapeGeometry.underline(rect:))
        case "spotlight":
            geometry = try Self.decodeRectShape(shapeType: type, in: container, geometryForRect: DrawingShapeGeometry.spotlight(rect:))
        case "badge":
            let number = try container.decode(Int.self, forKey: .number)
            guard number >= 1 else {
                throw DecodingError.dataCorruptedError(
                    forKey: .number,
                    in: container,
                    debugDescription: "a badge's number must be 1 or more"
                )
            }
            geometry = try Self.decodeTargetOrCoordinates(
                shapeType: type,
                coordinateKeys: [.at],
                coordinateKeysDescription: "\"at\"",
                in: container,
                geometryForAnchorFrame: { anchorFrame in .badge(number: number, placement: .beside(anchorFrame)) },
                geometryFromCoordinates: {
                    .badge(number: number, placement: .at(try Self.decodePoint(forKey: .at, in: container)))
                }
            )
        case "arrow":
            geometry = .arrow(
                from: try container.decode(ArrowEndWireFormat.self, forKey: .from),
                to: try container.decode(ArrowEndWireFormat.self, forKey: .to)
            )
        case "line":
            geometry = .coordinates(.line(
                points: try Self.decodePoints(forKey: .points, in: container, minimumPointCount: 2)
            ))
        case "polygon":
            geometry = .coordinates(.polygon(
                points: try Self.decodePoints(forKey: .points, in: container, minimumPointCount: 3)
            ))
        case "label":
            let text = try container.decode(String.self, forKey: .text)
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw DecodingError.dataCorruptedError(
                    forKey: .text,
                    in: container,
                    debugDescription: "a label's text must not be empty"
                )
            }
            geometry = try Self.decodeTargetOrCoordinates(
                shapeType: type,
                coordinateKeys: [.at],
                coordinateKeysDescription: "\"at\"",
                in: container,
                geometryForAnchorFrame: { anchorFrame in .label(text: text, placement: .beside(anchorFrame)) },
                geometryFromCoordinates: {
                    .label(text: text, placement: .at(try Self.decodePoint(forKey: .at, in: container)))
                }
            )
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type,
                in: container,
                debugDescription: "unknown shape type \"\(type)\""
            )
        }
    }

    private static func decodeTone(in container: KeyedDecodingContainer<CodingKeys>) throws -> DrawingTone {
        guard let toneName = try container.decodeIfPresent(String.self, forKey: .tone) else {
            return .accent
        }
        guard let tone = DrawingTone(rawValue: toneName) else {
            throw DecodingError.dataCorruptedError(
                forKey: .tone,
                in: container,
                debugDescription: "\"tone\" must be \"accent\" or \"context\", got \"\(toneName)\""
            )
        }
        return tone
    }

    /// A marking shape names its thing either by `target` or by its own
    /// coordinates. Exactly one of the two must be given, because a shape
    /// with both would leave it unclear which one Claude meant.
    private static func decodeTargetOrCoordinates(
        shapeType: String,
        coordinateKeys: [CodingKeys],
        coordinateKeysDescription: String,
        in container: KeyedDecodingContainer<CodingKeys>,
        geometryForAnchorFrame: @escaping (CGRect) -> DrawingShapeGeometry,
        geometryFromCoordinates: () throws -> DrawingShapeGeometry
    ) throws -> DrawingShapeGeometryWireFormat {
        let hasTarget = container.contains(.target)
        let hasCoordinates = coordinateKeys.contains { coordinateKey in container.contains(coordinateKey) }

        switch (hasTarget, hasCoordinates) {
        case (true, true):
            throw DecodingError.dataCorrupted(DecodingError.Context(
                codingPath: container.codingPath,
                debugDescription: "the \(shapeType) takes either \"target\" or \(coordinateKeysDescription), not both"
            ))
        case (false, false):
            throw DecodingError.dataCorrupted(DecodingError.Context(
                codingPath: container.codingPath,
                debugDescription: "the \(shapeType) needs \"target\" (the id of a listed element) or \(coordinateKeysDescription)"
            ))
        case (true, false):
            return .targeted(
                anchorID: try container.decode(String.self, forKey: .target),
                geometryForAnchorFrame: geometryForAnchorFrame
            )
        case (false, true):
            return .coordinates(try geometryFromCoordinates())
        }
    }

    private static func decodeRectShape(
        shapeType: String,
        in container: KeyedDecodingContainer<CodingKeys>,
        geometryForRect: @escaping (CGRect) -> DrawingShapeGeometry
    ) throws -> DrawingShapeGeometryWireFormat {
        try decodeTargetOrCoordinates(
            shapeType: shapeType,
            coordinateKeys: [.rect],
            coordinateKeysDescription: "\"rect\"",
            in: container,
            geometryForAnchorFrame: geometryForRect,
            geometryFromCoordinates: {
                let rectNumbers = try container.decode([CGFloat].self, forKey: .rect)
                guard rectNumbers.count == 4, rectNumbers[2] > 0, rectNumbers[3] > 0 else {
                    throw DecodingError.dataCorruptedError(
                        forKey: .rect,
                        in: container,
                        debugDescription: "a \(shapeType)'s rect must be [x, y, width, height] with a positive width and height"
                    )
                }
                return geometryForRect(
                    CGRect(x: rectNumbers[0], y: rectNumbers[1], width: rectNumbers[2], height: rectNumbers[3])
                )
            }
        )
    }

    private static func decodePoint(
        forKey key: CodingKeys,
        in container: KeyedDecodingContainer<CodingKeys>
    ) throws -> CGPoint {
        let coordinates = try container.decode([CGFloat].self, forKey: key)
        guard coordinates.count == 2 else {
            throw DecodingError.dataCorruptedError(
                forKey: key,
                in: container,
                debugDescription: "a point must be [x, y], got \(coordinates.count) numbers"
            )
        }
        return CGPoint(x: coordinates[0], y: coordinates[1])
    }

    private static func decodePoints(
        forKey key: CodingKeys,
        in container: KeyedDecodingContainer<CodingKeys>,
        minimumPointCount: Int
    ) throws -> [CGPoint] {
        let coordinatePairs = try container.decode([[CGFloat]].self, forKey: key)
        guard coordinatePairs.count >= minimumPointCount,
              coordinatePairs.allSatisfy({ coordinates in coordinates.count == 2 }) else {
            throw DecodingError.dataCorruptedError(
                forKey: key,
                in: container,
                debugDescription: "expected at least \(minimumPointCount) points, each [x, y]"
            )
        }
        return coordinatePairs.map { coordinates in CGPoint(x: coordinates[0], y: coordinates[1]) }
    }
}

// MARK: - Resolving Element Targets

private nonisolated struct DrawingShapeResolutionError: Error {
    let reason: String
}

private nonisolated extension DrawingShapeWireFormat {
    func resolved(anchors: [ScreenAnchor]) throws -> DrawingShape {
        switch geometry {
        case .coordinates(let coordinateGeometry):
            return DrawingShape(geometry: coordinateGeometry, screenNumber: screenNumber, tone: tone)
        case .targeted(let anchorID, let geometryForAnchorFrame):
            let targetAnchor = try Self.anchor(withID: anchorID, in: anchors)
            return DrawingShape(
                geometry: geometryForAnchorFrame(targetAnchor.frameInScreenshotPixels),
                screenNumber: try screenNumber(ofShapeOnAnchors: [targetAnchor]),
                tone: tone
            )
        case .arrow(let startWireFormat, let endWireFormat):
            let resolvedStart = try Self.resolvedArrowEnd(startWireFormat, anchors: anchors)
            let resolvedEnd = try Self.resolvedArrowEnd(endWireFormat, anchors: anchors)
            let clippedArrow = ArrowAnchorClipping.clippedArrow(from: resolvedStart.arrowEnd, to: resolvedEnd.arrowEnd)
            return DrawingShape(
                geometry: .arrow(from: clippedArrow.start, to: clippedArrow.end),
                screenNumber: try screenNumber(
                    ofShapeOnAnchors: [resolvedStart.anchor, resolvedEnd.anchor].compactMap { anchor in anchor }
                ),
                tone: tone
            )
        }
    }

    /// A shape on elements is drawn on their screen. It may repeat that screen
    /// in "screen" but not contradict it.
    private func screenNumber(ofShapeOnAnchors anchorsOfShape: [ScreenAnchor]) throws -> Int? {
        guard let firstAnchor = anchorsOfShape.first else {
            return screenNumber
        }
        if let anchorOnAnotherScreen = anchorsOfShape.first(where: { anchor in anchor.screenNumber != firstAnchor.screenNumber }) {
            throw DrawingShapeResolutionError(
                reason: "a shape joins element \"\(firstAnchor.id)\" on screen \(firstAnchor.screenNumber) "
                    + "and element \"\(anchorOnAnotherScreen.id)\" on screen \(anchorOnAnotherScreen.screenNumber), "
                    + "but a shape must stay on one screen"
            )
        }
        if let screenNumber, screenNumber != firstAnchor.screenNumber {
            throw DrawingShapeResolutionError(
                reason: "a shape targets element \"\(firstAnchor.id)\" on screen \(firstAnchor.screenNumber) "
                    + "but names screen \(screenNumber); leave \"screen\" out when a shape targets an element"
            )
        }
        return firstAnchor.screenNumber
    }

    private static func anchor(withID anchorID: String, in anchors: [ScreenAnchor]) throws -> ScreenAnchor {
        guard let matchingAnchor = anchors.first(where: { anchor in anchor.id == anchorID }) else {
            throw DrawingShapeResolutionError(
                reason: "a shape targets element \"\(anchorID)\", but no element with that id was listed with the screenshots"
            )
        }
        return matchingAnchor
    }

    private static func resolvedArrowEnd(
        _ arrowEndWireFormat: ArrowEndWireFormat,
        anchors: [ScreenAnchor]
    ) throws -> (arrowEnd: ArrowEndOnScreen, anchor: ScreenAnchor?) {
        switch arrowEndWireFormat {
        case .spot(let spot):
            return (arrowEnd: .spot(spot), anchor: nil)
        case .anchor(let anchorID):
            let endAnchor = try anchor(withID: anchorID, in: anchors)
            return (arrowEnd: .anchorFrame(endAnchor.frameInScreenshotPixels), anchor: endAnchor)
        }
    }
}

private nonisolated enum ArrowEndOnScreen {
    case spot(CGPoint)
    case anchorFrame(CGRect)

    /// An end on an element aims at the element's center before clipping.
    var unclippedPoint: CGPoint {
        switch self {
        case .spot(let spot):
            return spot
        case .anchorFrame(let anchorFrame):
            return CGPoint(x: anchorFrame.midX, y: anchorFrame.midY)
        }
    }

    var anchorFrame: CGRect? {
        switch self {
        case .spot:
            return nil
        case .anchorFrame(let anchorFrame):
            return anchorFrame
        }
    }
}

/// An arrow that ends on an element stops just outside the element's frame,
/// so its head does not cover the element.
private nonisolated enum ArrowAnchorClipping {
    static let gapOutsideAnchorFrameInScreenshotPixels: CGFloat = 4

    /// The arrow runs along the straight line between its unclipped ends.
    /// Each end on an element moves to where that line crosses the element's
    /// frame, then the gap further out. When the clipped ends would meet or
    /// cross, which happens when one end lies inside the other's frame, the
    /// arrow keeps its unclipped ends.
    static func clippedArrow(
        from startEnd: ArrowEndOnScreen,
        to endEnd: ArrowEndOnScreen
    ) -> (start: CGPoint, end: CGPoint) {
        let unclippedStart = startEnd.unclippedPoint
        let unclippedEnd = endEnd.unclippedPoint
        let arrowLength = hypot(unclippedEnd.x - unclippedStart.x, unclippedEnd.y - unclippedStart.y)
        guard arrowLength > 0 else {
            return (start: unclippedStart, end: unclippedEnd)
        }

        let gapAsFractionOfArrow = gapOutsideAnchorFrameInScreenshotPixels / arrowLength
        var startFraction: CGFloat = 0
        var endFraction: CGFloat = 1
        if let startAnchorFrame = startEnd.anchorFrame {
            startFraction = fractionsOfArrowLineInside(startAnchorFrame, from: unclippedStart, to: unclippedEnd).upperBound
                + gapAsFractionOfArrow
        }
        if let endAnchorFrame = endEnd.anchorFrame {
            endFraction = fractionsOfArrowLineInside(endAnchorFrame, from: unclippedStart, to: unclippedEnd).lowerBound
                - gapAsFractionOfArrow
        }
        guard startFraction < endFraction else {
            return (start: unclippedStart, end: unclippedEnd)
        }

        func pointOnArrowLine(atFraction fraction: CGFloat) -> CGPoint {
            CGPoint(
                x: unclippedStart.x + (unclippedEnd.x - unclippedStart.x) * fraction,
                y: unclippedStart.y + (unclippedEnd.y - unclippedStart.y) * fraction
            )
        }
        return (start: pointOnArrowLine(atFraction: startFraction), end: pointOnArrowLine(atFraction: endFraction))
    }

    /// The fractions f for which start + f × (end − start) lies inside
    /// `frame`, by intersecting the frame's horizontal and vertical slabs
    /// (Liang–Barsky). The line always passes through the frame's center,
    /// because an end on an element starts out at that center, so the range
    /// is never empty, and a line parallel to an axis lies inside that axis's
    /// slab.
    private static func fractionsOfArrowLineInside(
        _ frame: CGRect,
        from unclippedStart: CGPoint,
        to unclippedEnd: CGPoint
    ) -> ClosedRange<CGFloat> {
        func fractionsInsideSlab(startCoordinate: CGFloat, coordinateChange: CGFloat, slabMinimum: CGFloat, slabMaximum: CGFloat) -> ClosedRange<CGFloat> {
            guard coordinateChange != 0 else {
                return -CGFloat.infinity...CGFloat.infinity
            }
            let fractionAtSlabMinimum = (slabMinimum - startCoordinate) / coordinateChange
            let fractionAtSlabMaximum = (slabMaximum - startCoordinate) / coordinateChange
            return min(fractionAtSlabMinimum, fractionAtSlabMaximum)...max(fractionAtSlabMinimum, fractionAtSlabMaximum)
        }

        let horizontalSlabFractions = fractionsInsideSlab(
            startCoordinate: unclippedStart.x,
            coordinateChange: unclippedEnd.x - unclippedStart.x,
            slabMinimum: frame.minX,
            slabMaximum: frame.maxX
        )
        let verticalSlabFractions = fractionsInsideSlab(
            startCoordinate: unclippedStart.y,
            coordinateChange: unclippedEnd.y - unclippedStart.y,
            slabMinimum: frame.minY,
            slabMaximum: frame.maxY
        )
        let firstFractionInside = max(horizontalSlabFractions.lowerBound, verticalSlabFractions.lowerBound)
        let lastFractionInside = min(horizontalSlabFractions.upperBound, verticalSlabFractions.upperBound)
        return firstFractionInside...lastFractionInside
    }
}

// MARK: - Splitting Streamed Text Into Lines

/// How much of a reply's streamed text has already been handed out as lines.
nonisolated struct ExplanationLineCursor: Equatable {
    fileprivate var consumedUTF8ByteCount = 0
    fileprivate var consumedLineCount = 0

    init() {}
}

nonisolated enum ExplanationLineSplitter {
    private static let newlineByte = UInt8(ascii: "\n")

    /// Returns the lines that became complete (their newline arrived) since
    /// `cursor`, skipping blank ones, and the cursor to pass next time.
    /// `accumulatedText` is the whole reply so far, which only ever grows.
    static func newlyCompletedLines(
        inAccumulatedText accumulatedText: String,
        after cursor: ExplanationLineCursor
    ) -> (lines: [NumberedExplanationLine], cursor: ExplanationLineCursor) {
        let unconsumedBytes = accumulatedText.utf8.dropFirst(cursor.consumedUTF8ByteCount)
        var advancedCursor = cursor
        var completedLines: [NumberedExplanationLine] = []
        var lineStartIndex = unconsumedBytes.startIndex

        while let newlineIndex = unconsumedBytes[lineStartIndex...].firstIndex(of: newlineByte) {
            let lineBytes = unconsumedBytes[lineStartIndex..<newlineIndex]
            advancedCursor.consumedUTF8ByteCount += lineBytes.count + 1
            advancedCursor.consumedLineCount += 1

            let lineText = String(decoding: lineBytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if !lineText.isEmpty {
                completedLines.append(
                    NumberedExplanationLine(lineNumber: advancedCursor.consumedLineCount, text: lineText)
                )
            }

            lineStartIndex = unconsumedBytes.index(after: newlineIndex)
        }

        return (lines: completedLines, cursor: advancedCursor)
    }

    /// Returns the text after the last newline, for when the stream has ended
    /// and no newline will arrive to complete it. Nil when that text is blank.
    static func unterminatedFinalLine(
        inAccumulatedText accumulatedText: String,
        after cursor: ExplanationLineCursor
    ) -> NumberedExplanationLine? {
        let unconsumedBytes = accumulatedText.utf8.dropFirst(cursor.consumedUTF8ByteCount)
        let completedLinesSinceCursor = unconsumedBytes.split(
            separator: newlineByte,
            omittingEmptySubsequences: false
        )

        guard let finalLineBytes = completedLinesSinceCursor.last else {
            return nil
        }

        let finalLineText = String(decoding: finalLineBytes, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !finalLineText.isEmpty else {
            return nil
        }

        return NumberedExplanationLine(
            lineNumber: cursor.consumedLineCount + completedLinesSinceCursor.count,
            text: finalLineText
        )
    }
}

// MARK: - Placing Shapes On A Screen

/// A shape ready to draw: coordinates are points in the overlay that covers
/// one screen, with the origin at the top-left.
/// A placement's spot or frame is in overlay points too.
nonisolated enum OverlayDrawingShape: Equatable {
    case ring(around: CGRect)
    case highlight(rect: CGRect)
    case underline(rect: CGRect)
    case spotlight(rect: CGRect)
    case badge(number: Int, placement: DrawingPlacement)
    case arrow(from: CGPoint, to: CGPoint)
    case line(points: [CGPoint])
    case polygon(points: [CGPoint])
    case label(text: String, placement: DrawingPlacement)
}

/// Where a `DrawingShape` ends up. A `point` moves the cursor buddy, which
/// follows its own flight and return timing, so it never joins the shapes
/// drawn on the overlay.
nonisolated enum PlacedDrawingShape: Equatable {
    case cursorTarget(globalAppKitLocation: CGPoint, label: String)
    case overlay(OverlayDrawingShape)
}

/// A shape currently drawn on one screen's overlay.
nonisolated struct VisibleDrawingShape: Identifiable, Equatable {
    let id: UUID
    let shape: OverlayDrawingShape
    let tone: DrawingTone
    /// Frame of the screen the shape belongs to, in global AppKit coordinates.
    let displayFrame: CGRect
    /// Position among the drawn shapes of its explanation segment, so shapes
    /// of one segment can be drawn one after another.
    let drawOrderWithinSegment: Int
}

/// Maps coordinates in one screen's screenshot onto that screen.
nonisolated struct ScreenshotDisplayGeometry: Equatable {
    let screenshotSizeInPixels: CGSize
    /// Frame of the screen in global AppKit coordinates (origin bottom-left).
    /// The overlay covering the screen has the same size.
    let displayFrame: CGRect

    /// Coordinates outside the screenshot are clamped to its edges before
    /// scaling, so a slightly-off coordinate still lands on the screen.
    func overlayPoint(forScreenshotPixelPoint screenshotPixelPoint: CGPoint) -> CGPoint {
        let clampedX = max(0, min(screenshotPixelPoint.x, screenshotSizeInPixels.width))
        let clampedY = max(0, min(screenshotPixelPoint.y, screenshotSizeInPixels.height))

        return CGPoint(
            x: clampedX * (displayFrame.width / screenshotSizeInPixels.width),
            y: clampedY * (displayFrame.height / screenshotSizeInPixels.height)
        )
    }

    /// The screenshot keeps the screen's aspect ratio, so one factor scales
    /// every length. The horizontal factor is the exact one: the screenshot's
    /// height is rounded down to a whole pixel when it is captured.
    func overlayLength(forScreenshotPixelLength screenshotPixelLength: CGFloat) -> CGFloat {
        screenshotPixelLength * (displayFrame.width / screenshotSizeInPixels.width)
    }

    func overlayRect(forScreenshotPixelRect screenshotPixelRect: CGRect) -> CGRect {
        let topLeftCorner = overlayPoint(
            forScreenshotPixelPoint: CGPoint(x: screenshotPixelRect.minX, y: screenshotPixelRect.minY)
        )
        let bottomRightCorner = overlayPoint(
            forScreenshotPixelPoint: CGPoint(x: screenshotPixelRect.maxX, y: screenshotPixelRect.maxY)
        )

        return CGRect(
            x: topLeftCorner.x,
            y: topLeftCorner.y,
            width: bottomRightCorner.x - topLeftCorner.x,
            height: bottomRightCorner.y - topLeftCorner.y
        )
    }

    /// The screenshot's origin is top-left and AppKit's is bottom-left, so the
    /// vertical position is flipped before adding the screen's origin.
    func globalAppKitPoint(forScreenshotPixelPoint screenshotPixelPoint: CGPoint) -> CGPoint {
        let pointInOverlay = overlayPoint(forScreenshotPixelPoint: screenshotPixelPoint)

        return CGPoint(
            x: displayFrame.origin.x + pointInOverlay.x,
            y: displayFrame.origin.y + (displayFrame.height - pointInOverlay.y)
        )
    }

    func placed(_ drawingShape: DrawingShape) -> PlacedDrawingShape {
        switch drawingShape.geometry {
        case .point(let location, let label):
            return .cursorTarget(
                globalAppKitLocation: globalAppKitPoint(forScreenshotPixelPoint: location),
                label: label
            )
        case .ring(let frame):
            return .overlay(.ring(around: overlayRect(forScreenshotPixelRect: frame)))
        case .highlight(let rect):
            return .overlay(.highlight(rect: overlayRect(forScreenshotPixelRect: rect)))
        case .underline(let rect):
            return .overlay(.underline(rect: overlayRect(forScreenshotPixelRect: rect)))
        case .spotlight(let rect):
            return .overlay(.spotlight(rect: overlayRect(forScreenshotPixelRect: rect)))
        case .badge(let number, let placement):
            return .overlay(.badge(number: number, placement: overlayPlacement(forScreenshotPixelPlacement: placement)))
        case .arrow(let startPoint, let endPoint):
            return .overlay(.arrow(
                from: overlayPoint(forScreenshotPixelPoint: startPoint),
                to: overlayPoint(forScreenshotPixelPoint: endPoint)
            ))
        case .line(let points):
            return .overlay(.line(points: points.map { point in overlayPoint(forScreenshotPixelPoint: point) }))
        case .polygon(let points):
            return .overlay(.polygon(points: points.map { point in overlayPoint(forScreenshotPixelPoint: point) }))
        case .label(let text, let placement):
            return .overlay(.label(text: text, placement: overlayPlacement(forScreenshotPixelPlacement: placement)))
        }
    }

    private func overlayPlacement(forScreenshotPixelPlacement screenshotPixelPlacement: DrawingPlacement) -> DrawingPlacement {
        switch screenshotPixelPlacement {
        case .at(let spot):
            return .at(overlayPoint(forScreenshotPixelPoint: spot))
        case .beside(let frame):
            return .beside(overlayRect(forScreenshotPixelRect: frame))
        }
    }
}
