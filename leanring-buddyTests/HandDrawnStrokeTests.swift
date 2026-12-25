//
//  HandDrawnStrokeTests.swift
//  leanring-buddyTests
//

import CoreGraphics
import Foundation
import Testing
@testable import Clicky

private let wideFlatButtonFrame = CGRect(x: 400, y: 300, width: 220, height: 24)
private let squareIconFrame = CGRect(x: 80, y: 60, width: 28, height: 28)
private let textLineFrame = CGRect(x: 120, y: 500, width: 340, height: 18)
private let testSeeds: [UInt64] = Array(0..<200).map { UInt64($0) &* 0x9E37_79B9_7F4A_7C15 }

private func distance(_ firstPoint: CGPoint, _ secondPoint: CGPoint) -> CGFloat {
    hypot(firstPoint.x - secondPoint.x, firstPoint.y - secondPoint.y)
}

/// Total signed angle the polyline sweeps around `center`, in radians.
private func sweptAngleRadians(of polyline: [CGPoint], around center: CGPoint) -> CGFloat {
    var totalSweptAngle: CGFloat = 0
    for pointIndex in 1..<polyline.count {
        let previousAngle = atan2(polyline[pointIndex - 1].y - center.y, polyline[pointIndex - 1].x - center.x)
        let currentAngle = atan2(polyline[pointIndex].y - center.y, polyline[pointIndex].x - center.x)
        var angleStep = currentAngle - previousAngle
        if angleStep > .pi { angleStep -= 2 * .pi }
        if angleStep < -.pi { angleStep += 2 * .pi }
        totalSweptAngle += angleStep
    }
    return totalSweptAngle
}

/// Winding number of the polyline, closed back to its start, around `point`.
private func windingNumber(of polyline: [CGPoint], around point: CGPoint) -> Int {
    let closedPolyline = polyline + [polyline[0]]
    return Int((sweptAngleRadians(of: closedPolyline, around: point) / (2 * .pi)).rounded())
}

private func corners(of rect: CGRect) -> [CGPoint] {
    [
        CGPoint(x: rect.minX, y: rect.minY),
        CGPoint(x: rect.maxX, y: rect.minY),
        CGPoint(x: rect.maxX, y: rect.maxY),
        CGPoint(x: rect.minX, y: rect.maxY),
    ]
}

struct SeededRandomNumberGeneratorTests {

    @Test func sameSeedGivesSameSequence() {
        var firstGenerator = SeededRandomNumberGenerator(seed: 42)
        var secondGenerator = SeededRandomNumberGenerator(seed: 42)

        let firstSequence = (0..<8).map { _ in firstGenerator.next() }
        let secondSequence = (0..<8).map { _ in secondGenerator.next() }

        #expect(firstSequence == secondSequence)
    }

    @Test func seedFromUUIDIsStableAndDistinguishesUUIDs() {
        let firstUUID = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!
        let secondUUID = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FE")!

        #expect(HandDrawnStroke.seed(from: firstUUID) == HandDrawnStroke.seed(from: firstUUID))
        #expect(HandDrawnStroke.seed(from: firstUUID) != HandDrawnStroke.seed(from: secondUUID))
    }
}

struct HandDrawnStrokeTests {

    @Test func sameSeedGivesIdenticalStrokes() {
        #expect(HandDrawnStroke.ring(around: wideFlatButtonFrame, seed: 7) == HandDrawnStroke.ring(around: wideFlatButtonFrame, seed: 7))
        #expect(HandDrawnStroke.highlight(around: wideFlatButtonFrame, seed: 7) == HandDrawnStroke.highlight(around: wideFlatButtonFrame, seed: 7))
        #expect(HandDrawnStroke.underline(below: textLineFrame, seed: 7) == HandDrawnStroke.underline(below: textLineFrame, seed: 7))
        #expect(
            HandDrawnStroke.arrow(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 300, y: 200), seed: 7)
                == HandDrawnStroke.arrow(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 300, y: 200), seed: 7)
        )
    }

    @Test func differentSeedsGiveDifferentStrokes() {
        #expect(HandDrawnStroke.ring(around: wideFlatButtonFrame, seed: 1) != HandDrawnStroke.ring(around: wideFlatButtonFrame, seed: 2))
        #expect(HandDrawnStroke.highlight(around: wideFlatButtonFrame, seed: 1) != HandDrawnStroke.highlight(around: wideFlatButtonFrame, seed: 2))
        #expect(HandDrawnStroke.underline(below: textLineFrame, seed: 1) != HandDrawnStroke.underline(below: textLineFrame, seed: 2))
        #expect(
            HandDrawnStroke.arrow(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 300, y: 200), seed: 1)
                != HandDrawnStroke.arrow(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 300, y: 200), seed: 2)
        )
    }

    @Test(arguments: [wideFlatButtonFrame, squareIconFrame, textLineFrame])
    func ringEnclosesEveryCornerWithPaddingAndOvershootsItsStart(frame: CGRect) {
        for seed in testSeeds {
            let ring = HandDrawnStroke.ring(around: frame, seed: seed)

            #expect(ring.count >= 100)
            #expect(sweptAngleRadians(of: ring, around: CGPoint(x: frame.midX, y: frame.midY)).magnitude > 2 * .pi)
            for corner in corners(of: frame) {
                #expect(windingNumber(of: ring, around: corner).magnitude == 1)
                let closestRingDistance = ring.map { distance($0, corner) }.min()!
                #expect(closestRingDistance >= 3)
            }
        }
    }

    @Test func ringAroundAWideFlatControlHugsItsEnds() {
        for seed in testSeeds {
            let ring = HandDrawnStroke.ring(around: wideFlatButtonFrame, seed: seed)

            #expect(ring.map(\.x).min()! > wideFlatButtonFrame.minX - 40)
            #expect(ring.map(\.x).max()! < wideFlatButtonFrame.maxX + 40)
        }
    }

    @Test(arguments: [wideFlatButtonFrame, squareIconFrame])
    func highlightStaysCloseToThePaddedFrameAndOverlapsItsStart(frame: CGRect) {
        let paddedFrame = frame.insetBy(dx: -HandDrawnStroke.highlightPadding, dy: -HandDrawnStroke.highlightPadding)
        let tolerance: CGFloat = 4

        for seed in testSeeds {
            let highlight = HandDrawnStroke.highlight(around: frame, seed: seed)

            for point in highlight {
                #expect(paddedFrame.insetBy(dx: -tolerance, dy: -tolerance).contains(point))
                #expect(!paddedFrame.insetBy(dx: tolerance, dy: tolerance).contains(point))
            }
            let paddedFrameCenter = CGPoint(x: paddedFrame.midX, y: paddedFrame.midY)
            #expect(sweptAngleRadians(of: highlight, around: paddedFrameCenter).magnitude > 2 * .pi)
        }
    }

    @Test func underlineLiesBelowTheFrameAndSpansItsWidth() {
        for seed in testSeeds {
            let underline = HandDrawnStroke.underline(below: textLineFrame, seed: seed)

            #expect(underline.count >= 10)
            #expect(underline.allSatisfy { $0.y > textLineFrame.maxY })
            #expect(underline.allSatisfy { $0.y < textLineFrame.maxY + 10 })
            #expect(underline.first!.x < textLineFrame.minX)
            #expect(underline.last!.x > textLineFrame.maxX)
        }
    }

    @Test func arrowStartsAtItsStartAndEveryStrokeEndsAtTheEndPoint() {
        let startPoint = CGPoint(x: 100, y: 400)
        let endPoint = CGPoint(x: 420, y: 180)

        for seed in testSeeds {
            let arrow = HandDrawnStroke.arrow(from: startPoint, to: endPoint, seed: seed)

            #expect(distance(arrow.shaft.first!, startPoint) < 0.001)
            #expect(distance(arrow.shaft.last!, endPoint) < 0.001)
            #expect(arrow.shaft.count >= 10)
            #expect(arrow.headStrokes.count == 2)
            for headStroke in arrow.headStrokes {
                #expect(distance(headStroke.last!, endPoint) < 0.001)
                let headStrokeLength = distance(headStroke.first!, endPoint)
                #expect(headStrokeLength >= HandDrawnStroke.minimumArrowheadLength - 0.001)
                #expect(headStrokeLength <= HandDrawnStroke.maximumArrowheadLength + 0.001)
            }
        }
    }

    @Test func arrowheadOfAShortArrowStaysShorterThanTheArrow() {
        let arrow = HandDrawnStroke.arrow(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 12, y: 0), seed: 3)

        for headStroke in arrow.headStrokes {
            #expect(distance(headStroke.first!, headStroke.last!) <= 6.001)
        }
    }

    @Test func lineJittersEachPointByAtMostItsJitterLimit() {
        let points = [CGPoint(x: 10, y: 10), CGPoint(x: 200, y: 40), CGPoint(x: 260, y: 300)]

        for seed in testSeeds {
            let line = HandDrawnStroke.line(through: points, seed: seed)

            #expect(line.count == points.count)
            for (jitteredPoint, originalPoint) in zip(line, points) {
                #expect(distance(jitteredPoint, originalPoint) <= HandDrawnStroke.pointJitter * 2.squareRoot() + 0.001)
            }
        }
    }

    @Test func polygonIsClosedAndJitterIsBounded() {
        let points = [CGPoint(x: 10, y: 10), CGPoint(x: 200, y: 40), CGPoint(x: 260, y: 300)]

        for seed in testSeeds {
            let polygon = HandDrawnStroke.polygon(through: points, seed: seed)

            #expect(polygon.count == points.count + 1)
            #expect(polygon.first == polygon.last)
            for (jitteredPoint, originalPoint) in zip(polygon, points) {
                #expect(distance(jitteredPoint, originalPoint) <= HandDrawnStroke.pointJitter * 2.squareRoot() + 0.001)
            }
        }
    }
}
