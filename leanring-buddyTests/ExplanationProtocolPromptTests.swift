//
//  ExplanationProtocolPromptTests.swift
//  leanring-buddyTests
//
//  The prompt teaches Claude the reply protocol by example. These tests run
//  every example through the real decoder so the prompt and the decoder
//  cannot drift apart.
//

import Foundation
import Testing
@testable import Clicky

private let promptLines: [String] = ExplanationProtocolPrompt.companionVoiceResponseSystemPrompt
    .split(separator: "\n")
    .map { promptLine in promptLine.trimmingCharacters(in: .whitespaces) }

/// The prompt's examples mention a second screen, so they are decoded as a
/// reply to a request that sent two screenshots.
private let screenCountInPromptExamples = 2

/// The prompt's examples use coordinates only, so no element list is needed
/// to decode them.
private let anchorsInPromptExamples: [ScreenAnchor] = []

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
        let exampleReplyLines = promptLines.filter { promptLine in promptLine.hasPrefix("{") }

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
            "point", "ring", "highlight", "arrow", "line", "polygon", "label",
        ])
    }
}
