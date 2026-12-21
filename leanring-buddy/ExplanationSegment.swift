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

/// One shape Claude asked for. Coordinates are pixels in the screenshot of the
/// screen named by `screen` (1-based, matching the screenshot labels), with the
/// origin at the top-left. A nil `screen` means the screen the cursor is on.
nonisolated enum DrawingShape: Equatable {
    case point(at: CGPoint, label: String, screen: Int?)
    case ring(center: CGPoint, radius: CGFloat, screen: Int?)
    case highlight(rect: CGRect, screen: Int?)
    case arrow(from: CGPoint, to: CGPoint, screen: Int?)
    case line(points: [CGPoint], screen: Int?)
    case polygon(points: [CGPoint], screen: Int?)
    case label(at: CGPoint, text: String, screen: Int?)

    var screenNumber: Int? {
        switch self {
        case .point(_, _, let screen),
             .ring(_, _, let screen),
             .highlight(_, let screen),
             .arrow(_, _, let screen),
             .line(_, let screen),
             .polygon(_, let screen),
             .label(_, _, let screen):
            return screen
        }
    }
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

nonisolated extension ExplanationSegment: Decodable {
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
        self.shapes = try container.decodeIfPresent([DrawingShape].self, forKey: .shapes) ?? []
    }

    /// Decodes one line of Claude's reply. `screenCount` is the number of
    /// screenshots that were sent, so a shape naming a screen that does not
    /// exist is rejected here instead of failing later when it is drawn.
    static func decode(line: NumberedExplanationLine, screenCount: Int) throws -> ExplanationSegment {
        let segment: ExplanationSegment
        do {
            segment = try JSONDecoder().decode(ExplanationSegment.self, from: Data(line.text.utf8))
        } catch let decodingError as DecodingError {
            throw ExplanationLineDecodingError(
                lineNumber: line.lineNumber,
                rawLine: line.text,
                reason: describe(decodingError)
            )
        }

        for shape in segment.shapes {
            if let screenNumber = shape.screenNumber, screenNumber < 1 || screenNumber > screenCount {
                throw ExplanationLineDecodingError(
                    lineNumber: line.lineNumber,
                    rawLine: line.text,
                    reason: "a shape names screen \(screenNumber), but the screens are numbered 1 to \(screenCount)"
                )
            }
        }

        return segment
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

nonisolated extension DrawingShape: Decodable {
    private enum CodingKeys: String, CodingKey {
        case type
        case screen
        case at
        case label
        case center
        case radius
        case rect
        case from
        case to
        case points
        case text
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        let screen = try container.decodeIfPresent(Int.self, forKey: .screen)

        switch type {
        case "point":
            self = .point(
                at: try Self.decodePoint(forKey: .at, in: container),
                label: try container.decode(String.self, forKey: .label),
                screen: screen
            )
        case "ring":
            let radius = try container.decode(CGFloat.self, forKey: .radius)
            guard radius > 0 else {
                throw DecodingError.dataCorruptedError(
                    forKey: .radius,
                    in: container,
                    debugDescription: "a ring's radius must be greater than zero"
                )
            }
            self = .ring(center: try Self.decodePoint(forKey: .center, in: container), radius: radius, screen: screen)
        case "highlight":
            let rectNumbers = try container.decode([CGFloat].self, forKey: .rect)
            guard rectNumbers.count == 4, rectNumbers[2] > 0, rectNumbers[3] > 0 else {
                throw DecodingError.dataCorruptedError(
                    forKey: .rect,
                    in: container,
                    debugDescription: "a highlight's rect must be [x, y, width, height] with a positive width and height"
                )
            }
            self = .highlight(
                rect: CGRect(x: rectNumbers[0], y: rectNumbers[1], width: rectNumbers[2], height: rectNumbers[3]),
                screen: screen
            )
        case "arrow":
            self = .arrow(
                from: try Self.decodePoint(forKey: .from, in: container),
                to: try Self.decodePoint(forKey: .to, in: container),
                screen: screen
            )
        case "line":
            self = .line(
                points: try Self.decodePoints(forKey: .points, in: container, minimumPointCount: 2),
                screen: screen
            )
        case "polygon":
            self = .polygon(
                points: try Self.decodePoints(forKey: .points, in: container, minimumPointCount: 3),
                screen: screen
            )
        case "label":
            let text = try container.decode(String.self, forKey: .text)
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw DecodingError.dataCorruptedError(
                    forKey: .text,
                    in: container,
                    debugDescription: "a label's text must not be empty"
                )
            }
            self = .label(at: try Self.decodePoint(forKey: .at, in: container), text: text, screen: screen)
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type,
                in: container,
                debugDescription: "unknown shape type \"\(type)\""
            )
        }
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
nonisolated enum OverlayDrawingShape: Equatable {
    case ring(center: CGPoint, radius: CGFloat)
    case highlight(rect: CGRect)
    case arrow(from: CGPoint, to: CGPoint)
    case line(points: [CGPoint])
    case polygon(points: [CGPoint])
    case label(at: CGPoint, text: String)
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
        switch drawingShape {
        case .point(let location, let label, _):
            return .cursorTarget(
                globalAppKitLocation: globalAppKitPoint(forScreenshotPixelPoint: location),
                label: label
            )
        case .ring(let center, let radius, _):
            return .overlay(.ring(
                center: overlayPoint(forScreenshotPixelPoint: center),
                radius: overlayLength(forScreenshotPixelLength: radius)
            ))
        case .highlight(let rect, _):
            return .overlay(.highlight(rect: overlayRect(forScreenshotPixelRect: rect)))
        case .arrow(let startPoint, let endPoint, _):
            return .overlay(.arrow(
                from: overlayPoint(forScreenshotPixelPoint: startPoint),
                to: overlayPoint(forScreenshotPixelPoint: endPoint)
            ))
        case .line(let points, _):
            return .overlay(.line(points: points.map { point in overlayPoint(forScreenshotPixelPoint: point) }))
        case .polygon(let points, _):
            return .overlay(.polygon(points: points.map { point in overlayPoint(forScreenshotPixelPoint: point) }))
        case .label(let location, let text, _):
            return .overlay(.label(at: overlayPoint(forScreenshotPixelPoint: location), text: text))
        }
    }
}
