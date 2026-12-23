//
//  ExplanationProtocolPromptTests.swift
//  leanring-buddyTests
//
//  The prompt teaches Claude the reply protocol by example. These tests run
//  every example through the real decoder so the prompt and the decoder
//  cannot drift apart.
//

import CoreGraphics
import Foundation
import Testing
@testable import Clicky

private let promptLines: [String] = ExplanationProtocolPrompt.companionVoiceResponseSystemPrompt
    .split(separator: "\n")
    .map { promptLine in promptLine.trimmingCharacters(in: .whitespaces) }

/// The prompt's examples mention a second screen, so they are decoded as a
/// reply to a request that sent two screenshots.
private let screenCountInPromptExamples = 2

/// The prompt's examples target made-up element ids. This list stands in for
/// the element list a real request carries, so the examples resolve the way a
/// real reply would. a10 is on the second screen, as its example says.
private let anchorsInPromptExamples: [ScreenAnchor] = (1...10).map { anchorNumber in
    ScreenAnchor(
        id: "a\(anchorNumber)",
        kind: .control(role: "AXButton"),
        name: "example element \(anchorNumber)",
        screenNumber: anchorNumber == 10 ? 2 : 1,
        frameInScreenshotPixels: CGRect(x: 100 * anchorNumber, y: 40 * anchorNumber, width: 60, height: 20)
    )
}

private let exampleReplyLines: [String] = promptLines.filter { promptLine in promptLine.hasPrefix("{") }

private func typeName(of shape: DrawingShape) -> String {
    switch shape.geometry {
    case .point: return "point"
    case .ring: return "ring"
    case .highlight: return "highlight"
    case .underline: return "underline"
    case .spotlight: return "spotlight"
    case .badge: return "badge"
    case .arrow: return "arrow"
    case .line: return "line"
    case .polygon: return "polygon"
    case .label: return "label"
    }
}

struct ExplanationProtocolPromptTests {

    @Test func everyExampleReplyLineDecodesAsAnExplanationSegment() throws {
        #expect(exampleReplyLines.count >= 6)
        for (exampleIndex, exampleReplyLine) in exampleReplyLines.enumerated() {
            _ = try ExplanationSegment.decode(
                line: NumberedExplanationLine(lineNumber: exampleIndex + 1, text: exampleReplyLine),
                screenCount: screenCountInPromptExamples,
                anchors: anchorsInPromptExamples
            )
        }
    }

    @Test func examplesShowBothDrawingAndNotDrawing() throws {
        let exampleSegments = try promptLines
            .filter { promptLine in promptLine.hasPrefix("{") }
            .map { exampleReplyLine in
                try ExplanationSegment.decode(
                    line: NumberedExplanationLine(lineNumber: 1, text: exampleReplyLine),
                    screenCount: screenCountInPromptExamples,
                    anchors: anchorsInPromptExamples
                )
            }

        #expect(exampleSegments.contains { exampleSegment in exampleSegment.shapes.isEmpty })
        #expect(exampleSegments.contains { exampleSegment in !exampleSegment.shapes.isEmpty })
        #expect(exampleSegments.contains { exampleSegment in
            exampleSegment.shapes.contains { shape in shape.screenNumber == 2 }
        })
    }

    @Test func shapeReferenceShowsEveryShapeTypeInAFormTheDecoderAccepts() throws {
        let shapeReferenceJSONTexts: [String] = promptLines.compactMap { promptLine in
            guard !promptLine.hasPrefix("{"),
                  promptLine.hasSuffix("}"),
                  let shapeJSONStart = promptLine.range(of: #"{"type""#) else {
                return nil
            }
            return String(promptLine[shapeJSONStart.lowerBound...])
        }

        let referencedShapes = try shapeReferenceJSONTexts.flatMap { shapeJSONText in
            try ExplanationSegment.decode(
                line: NumberedExplanationLine(
                    lineNumber: 1,
                    text: #"{"say":"look here.","shapes":[\#(shapeJSONText)]}"#
                ),
                screenCount: screenCountInPromptExamples,
                anchors: anchorsInPromptExamples
            ).shapes
        }

        #expect(Set(referencedShapes.map(typeName(of:))) == [
            "point", "ring", "highlight", "underline", "spotlight", "badge", "arrow", "line", "polygon", "label",
        ])
    }

    /// Targets are what make a mark land on the real element, so the examples
    /// must lead with them rather than with coordinates.
    @Test func examplesMarkListedElementsByTarget() {
        let exampleShapeJSONTexts = exampleReplyLines.flatMap { exampleReplyLine in
            exampleReplyLine.components(separatedBy: #"{"type""#).dropFirst()
        }
        let shapesWithTarget = exampleShapeJSONTexts.filter { shapeJSONText in
            shapeJSONText.contains(#""target""#) || shapeJSONText.contains(#""from":"a"#)
        }

        #expect(shapesWithTarget.count * 2 > exampleShapeJSONTexts.count)
    }

    /// The examples show the marks chosen by intent, not only boxes and rings.
    @Test func examplesUseMarksBeyondRingsAndBoxes() throws {
        let exampleShapes = try exampleReplyLines.flatMap { exampleReplyLine in
            try ExplanationSegment.decode(
                line: NumberedExplanationLine(lineNumber: 1, text: exampleReplyLine),
                screenCount: screenCountInPromptExamples,
                anchors: anchorsInPromptExamples
            ).shapes
        }
        let exampleShapeTypeNames = Set(exampleShapes.map(typeName(of:)))

        #expect(exampleShapeTypeNames.isSuperset(of: ["underline", "badge", "arrow", "label", "point"]))
        #expect(exampleShapes.contains { shape in shape.tone == .context })
    }
}
