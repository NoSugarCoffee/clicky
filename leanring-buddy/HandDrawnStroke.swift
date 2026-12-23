//
//  HandDrawnStroke.swift
//  leanring-buddy
//
//  Builds the polylines the overlay strokes for each drawn shape, with the
//  small irregularities of a pen: rings that overshoot their start, boxes
//  whose stroke overlaps itself, bowed arrows. Every irregularity comes from
//  a generator seeded by the shape's id, so a shape looks the same on every
//  redraw and tests can pin its output.
//
//  Everything here is pure logic with no AppKit or SwiftUI dependency, so it
//  also builds in the Swift package that runs the unit tests.
//

import CoreGraphics
import Foundation

/// SplitMix64. The standard library's generator cannot be seeded, and a
/// shape must draw identically every time SwiftUI re-renders it.
nonisolated struct SeededRandomNumberGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixedValue = state
        mixedValue = (mixedValue ^ (mixedValue >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixedValue = (mixedValue ^ (mixedValue >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixedValue ^ (mixedValue >> 31)
    }
}

/// The strokes of one arrow, in drawing order: the shaft, then each half of
/// the head drawn toward the tip.
nonisolated struct HandDrawnArrowStrokes: Equatable {
    let shaft: [CGPoint]
    let headStrokes: [[CGPoint]]
}

nonisolated enum HandDrawnStroke {
    /// Space between a ring and the corners of the frame it circles.
    static let ringPaddingBeyondCorners: CGFloat = 5
    static let ringMaximumTiltRadians: CGFloat = 3 * .pi / 180
    static let ringSecondHarmonicWobble: CGFloat = 0.02
    static let ringThirdHarmonicWobble: CGFloat = 0.012
    /// How much larger the ring is at the end of its sweep than at its start,
    /// so the overshoot runs just outside the start instead of retracing it.
    static let ringOutwardDriftOverSweep: CGFloat = 0.04
    static let ringSweepTurns: CGFloat = 1.1
    static let ringPointCount = 140

    static let highlightPadding: CGFloat = 4
    static let highlightMaximumCornerRadius: CGFloat = 6
    static let highlightCornerJitter: CGFloat = 1.5
    static let highlightMaximumOvershootLength: CGFloat = 24
    /// The overshoot drifts off the line it already drew, like a pen does.
    static let highlightOvershootOutwardOffset: CGFloat = 1.5
    static let highlightPointsPerCorner = 8

    static let underlineGapBelowFrame: CGFloat = 4
    static let underlineMinimumExtension: CGFloat = 3
    static let underlineMaximumExtension: CGFloat = 8
    static let underlineExtensionFractionOfWidth: CGFloat = 0.04
    static let underlineMaximumBow: CGFloat = 1.8
    static let underlineMaximumEndHeightDifference: CGFloat = 1.2
    static let underlinePointCount = 40

    static let arrowMinimumBowFractionOfLength: CGFloat = 0.04
    static let arrowMaximumBowFractionOfLength: CGFloat = 0.08
    static let arrowMaximumBow: CGFloat = 20
    static let arrowheadFractionOfLength: CGFloat = 0.2
    static let minimumArrowheadLength: CGFloat = 10
    static let maximumArrowheadLength: CGFloat = 20
    static let arrowheadHalfAngleRadians: CGFloat = 28 * .pi / 180
    static let arrowheadHalfAngleJitterRadians: CGFloat = 4 * .pi / 180
    static let arrowShaftPointCount = 40

    /// Largest shift of a line or polygon vertex along each axis.
    static let pointJitter: CGFloat = 1

    static func seed(from uuid: UUID) -> UInt64 {
        let uuidBytes = withUnsafeBytes(of: uuid.uuid) { Array($0) }
        var seed: UInt64 = 0
        for (byteIndex, uuidByte) in uuidBytes.enumerated() {
            seed ^= UInt64(uuidByte) << (UInt64(byteIndex % 8) * 8)
        }
        return seed
    }

    /// A tilted, slightly wobbly ellipse around `rect`, swept a little more
    /// than one turn so its end overshoots its start.
    static func ring(around rect: CGRect, seed: UInt64) -> [CGPoint] {
        var generator = SeededRandomNumberGenerator(seed: seed)
        let tiltRadians = CGFloat.random(in: -ringMaximumTiltRadians...ringMaximumTiltRadians, using: &generator)
        let secondHarmonicPhase = CGFloat.random(in: 0...(2 * .pi), using: &generator)
        let thirdHarmonicPhase = CGFloat.random(in: 0...(2 * .pi), using: &generator)
        // Starts near the top-left, where a right-handed pen usually begins a loop.
        let startAngleRadians = CGFloat.random(in: (-0.85 * .pi)...(-0.55 * .pi), using: &generator)

        // The corners of `rect`, seen in the tilted frame of the ellipse, fit
        // in a box of these half extents. The ellipse passes through that
        // box's corners, so it holds the rect's corners too; a wobble can only
        // shrink it by the summed wobble amplitudes, which the divisor gives back.
        let tiltedHalfWidth = rect.width / 2 * abs(cos(tiltRadians)) + rect.height / 2 * abs(sin(tiltRadians))
        let tiltedHalfHeight = rect.width / 2 * abs(sin(tiltRadians)) + rect.height / 2 * abs(cos(tiltRadians))
        let cornerMargin = equalMarginOfEllipseThroughCorners(halfWidth: tiltedHalfWidth, halfHeight: tiltedHalfHeight)
        let largestWobbleShrink = ringSecondHarmonicWobble + ringThirdHarmonicWobble
        let semiAxisX = (tiltedHalfWidth + cornerMargin + ringPaddingBeyondCorners) / (1 - largestWobbleShrink)
        let semiAxisY = (tiltedHalfHeight + cornerMargin + ringPaddingBeyondCorners) / (1 - largestWobbleShrink)

        let sweepRadians = ringSweepTurns * 2 * .pi
        return (0...ringPointCount).map { pointIndex in
            let sweepFraction = CGFloat(pointIndex) / CGFloat(ringPointCount)
            let angleRadians = startAngleRadians + sweepFraction * sweepRadians
            let radiusScale = 1
                + ringSecondHarmonicWobble * sin(2 * angleRadians + secondHarmonicPhase)
                + ringThirdHarmonicWobble * sin(3 * angleRadians + thirdHarmonicPhase)
                + ringOutwardDriftOverSweep * sweepFraction
            let untiltedX = semiAxisX * radiusScale * cos(angleRadians)
            let untiltedY = semiAxisY * radiusScale * sin(angleRadians)
            return CGPoint(
                x: rect.midX + untiltedX * cos(tiltRadians) - untiltedY * sin(tiltRadians),
                y: rect.midY + untiltedX * sin(tiltRadians) + untiltedY * cos(tiltRadians)
            )
        }
    }

    /// A rounded rectangle around `rect` with slightly displaced corners,
    /// starting on the top edge and running past its start when it closes.
    static func highlight(around rect: CGRect, seed: UInt64) -> [CGPoint] {
        var generator = SeededRandomNumberGenerator(seed: seed)
        let paddedFrame = rect.insetBy(dx: -highlightPadding, dy: -highlightPadding)
        let jitteredCorners = [
            CGPoint(x: paddedFrame.minX, y: paddedFrame.minY),
            CGPoint(x: paddedFrame.maxX, y: paddedFrame.minY),
            CGPoint(x: paddedFrame.maxX, y: paddedFrame.maxY),
            CGPoint(x: paddedFrame.minX, y: paddedFrame.maxY),
        ].map { corner in
            CGPoint(
                x: corner.x + CGFloat.random(in: -highlightCornerJitter...highlightCornerJitter, using: &generator),
                y: corner.y + CGFloat.random(in: -highlightCornerJitter...highlightCornerJitter, using: &generator)
            )
        }
        let cornerRadius = min(highlightMaximumCornerRadius, min(paddedFrame.width, paddedFrame.height) / 2)
        let startFractionAlongTopEdge = CGFloat.random(in: 0.1...0.35, using: &generator)

        let topLeftCorner = jitteredCorners[0]
        let topRightCorner = jitteredCorners[1]
        let topEdgeDirection = unitVector(from: topLeftCorner, to: topRightCorner)
        let topEdgeStraightStart = offset(topLeftCorner, along: topEdgeDirection, by: cornerRadius)
        let topEdgeStraightLength = max(0, distance(topLeftCorner, topRightCorner) - 2 * cornerRadius)
        let strokeStart = offset(topEdgeStraightStart, along: topEdgeDirection, by: startFractionAlongTopEdge * topEdgeStraightLength)

        var loop: [CGPoint] = [strokeStart]
        // Corners in drawing order after the start: top-right, bottom-right,
        // bottom-left, then top-left to come back to the top edge.
        for cornerIndex in [1, 2, 3, 0] {
            let corner = jitteredCorners[cornerIndex]
            let previousCorner = jitteredCorners[(cornerIndex + 3) % 4]
            let nextCorner = jitteredCorners[(cornerIndex + 1) % 4]
            let arcEntry = offset(corner, along: unitVector(from: corner, to: previousCorner), by: cornerRadius)
            let arcExit = offset(corner, along: unitVector(from: corner, to: nextCorner), by: cornerRadius)
            for pointIndex in 0...highlightPointsPerCorner {
                let curveFraction = CGFloat(pointIndex) / CGFloat(highlightPointsPerCorner)
                loop.append(quadraticBezierPoint(from: arcEntry, control: corner, to: arcExit, at: curveFraction))
            }
        }
        loop.append(strokeStart)

        let overshootLength = min(highlightMaximumOvershootLength, 0.4 * topEdgeStraightLength)
        // Outward from a clockwise loop is the tangent turned a quarter to the left.
        let outwardNormal = CGPoint(x: topEdgeDirection.y, y: -topEdgeDirection.x)
        let overshootPointCount = 6
        let overshoot = (1...overshootPointCount).map { pointIndex in
            let overshootFraction = CGFloat(pointIndex) / CGFloat(overshootPointCount)
            let alongTopEdge = offset(strokeStart, along: topEdgeDirection, by: overshootFraction * overshootLength)
            return offset(alongTopEdge, along: outwardNormal, by: overshootFraction * highlightOvershootOutwardOffset)
        }
        return loop + overshoot
    }

    /// A gently curved stroke just under `rect`, reaching a little past both
    /// of its ends.
    static func underline(below rect: CGRect, seed: UInt64) -> [CGPoint] {
        var generator = SeededRandomNumberGenerator(seed: seed)
        let fullExtension = min(underlineMaximumExtension, max(underlineMinimumExtension, rect.width * underlineExtensionFractionOfWidth))
        let leftExtension = fullExtension * CGFloat.random(in: 0.6...1, using: &generator)
        let rightExtension = fullExtension * CGFloat.random(in: 0.6...1, using: &generator)
        let bow = CGFloat.random(in: -underlineMaximumBow...underlineMaximumBow, using: &generator)
        let endHeightDifference = CGFloat.random(
            in: -underlineMaximumEndHeightDifference...underlineMaximumEndHeightDifference,
            using: &generator
        )

        let startX = rect.minX - leftExtension
        let endX = rect.maxX + rightExtension
        let baselineY = rect.maxY + underlineGapBelowFrame
        return (0...underlinePointCount).map { pointIndex in
            let progress = CGFloat(pointIndex) / CGFloat(underlinePointCount)
            return CGPoint(
                x: startX + (endX - startX) * progress,
                y: baselineY + endHeightDifference * (progress - 0.5) + bow * sin(.pi * progress)
            )
        }
    }

    /// A slightly bowed shaft from `startPoint` to `endPoint` and a two-stroke
    /// head that follows the shaft's direction where it arrives.
    static func arrow(from startPoint: CGPoint, to endPoint: CGPoint, seed: UInt64) -> HandDrawnArrowStrokes {
        var generator = SeededRandomNumberGenerator(seed: seed)
        let shaftLength = distance(startPoint, endPoint)
        let shaftDirection = shaftLength > 0 ? unitVector(from: startPoint, to: endPoint) : CGPoint(x: 1, y: 0)
        let shaftNormal = CGPoint(x: -shaftDirection.y, y: shaftDirection.x)
        let bowSign: CGFloat = Bool.random(using: &generator) ? 1 : -1
        let bowFraction = CGFloat.random(in: arrowMinimumBowFractionOfLength...arrowMaximumBowFractionOfLength, using: &generator)
        let bow = bowSign * min(arrowMaximumBow, shaftLength * bowFraction)

        let shaft = (0...arrowShaftPointCount).map { pointIndex in
            let progress = CGFloat(pointIndex) / CGFloat(arrowShaftPointCount)
            let onStraightShaft = offset(startPoint, along: shaftDirection, by: shaftLength * progress)
            return offset(onStraightShaft, along: shaftNormal, by: bow * sin(.pi * progress))
        }

        // Derivative of the bowed shaft at its end, so the head lines up with
        // the curve instead of with the straight chord.
        let arrivalTangent = CGPoint(
            x: shaftDirection.x * shaftLength - shaftNormal.x * bow * .pi,
            y: shaftDirection.y * shaftLength - shaftNormal.y * bow * .pi
        )
        let arrivalAngleRadians = atan2(arrivalTangent.y, arrivalTangent.x)
        let headStrokes = [CGFloat(1), CGFloat(-1)].map { barbSide -> [CGPoint] in
            let lengthJitter = CGFloat.random(in: 0.9...1, using: &generator)
            let headLength = min(
                shaftLength / 2,
                min(maximumArrowheadLength, max(minimumArrowheadLength, shaftLength * arrowheadFractionOfLength * lengthJitter))
            )
            let halfAngleRadians = arrowheadHalfAngleRadians
                + CGFloat.random(in: -arrowheadHalfAngleJitterRadians...arrowheadHalfAngleJitterRadians, using: &generator)
            let barbAngleRadians = arrivalAngleRadians + .pi + barbSide * halfAngleRadians
            let barbEnd = CGPoint(
                x: endPoint.x + cos(barbAngleRadians) * headLength,
                y: endPoint.y + sin(barbAngleRadians) * headLength
            )
            return [barbEnd, endPoint]
        }
        return HandDrawnArrowStrokes(shaft: shaft, headStrokes: headStrokes)
    }

    static func line(through points: [CGPoint], seed: UInt64) -> [CGPoint] {
        var generator = SeededRandomNumberGenerator(seed: seed)
        return jittered(points, using: &generator)
    }

    /// The jittered points, closed by returning to the first one.
    static func polygon(through points: [CGPoint], seed: UInt64) -> [CGPoint] {
        var generator = SeededRandomNumberGenerator(seed: seed)
        let jitteredPoints = jittered(points, using: &generator)
        guard let firstJitteredPoint = jitteredPoints.first else {
            return []
        }
        return jitteredPoints + [firstJitteredPoint]
    }

    /// The margin `margin` for which an ellipse with semi-axes
    /// `halfWidth + margin` and `halfHeight + margin` passes through the
    /// corners of a box with these half extents. The smallest-area enclosing
    /// ellipse (semi-axes √2 times the half extents) puts most of its slack at
    /// the ends of a wide flat control, far out over its neighbours; an equal
    /// margin on every side hugs the control instead. There is no simple
    /// closed form, so the margin is found by bisection: the corner's ellipse
    /// equation falls steadily as the margin grows.
    private static func equalMarginOfEllipseThroughCorners(halfWidth: CGFloat, halfHeight: CGFloat) -> CGFloat {
        guard halfWidth > 0, halfHeight > 0 else {
            return 0
        }
        func cornerEllipseValue(margin: CGFloat) -> CGFloat {
            let horizontalRatio = halfWidth / (halfWidth + margin)
            let verticalRatio = halfHeight / (halfHeight + margin)
            return horizontalRatio * horizontalRatio + verticalRatio * verticalRatio
        }
        var marginTooSmall: CGFloat = 0
        // At this margin both ratios are at most 1/√2, so the corner is inside.
        var marginLargeEnough = max(halfWidth, halfHeight) * (2.squareRoot() - 1)
        for _ in 0..<50 {
            let middleMargin = (marginTooSmall + marginLargeEnough) / 2
            if cornerEllipseValue(margin: middleMargin) > 1 {
                marginTooSmall = middleMargin
            } else {
                marginLargeEnough = middleMargin
            }
        }
        return marginLargeEnough
    }

    private static func jittered(_ points: [CGPoint], using generator: inout SeededRandomNumberGenerator) -> [CGPoint] {
        points.map { point in
            CGPoint(
                x: point.x + CGFloat.random(in: -pointJitter...pointJitter, using: &generator),
                y: point.y + CGFloat.random(in: -pointJitter...pointJitter, using: &generator)
            )
        }
    }

    private static func distance(_ firstPoint: CGPoint, _ secondPoint: CGPoint) -> CGFloat {
        hypot(secondPoint.x - firstPoint.x, secondPoint.y - firstPoint.y)
    }

    private static func unitVector(from startPoint: CGPoint, to endPoint: CGPoint) -> CGPoint {
        let length = distance(startPoint, endPoint)
        return CGPoint(x: (endPoint.x - startPoint.x) / length, y: (endPoint.y - startPoint.y) / length)
    }

    private static func offset(_ point: CGPoint, along direction: CGPoint, by length: CGFloat) -> CGPoint {
        CGPoint(x: point.x + direction.x * length, y: point.y + direction.y * length)
    }

    private static func quadraticBezierPoint(from startPoint: CGPoint, control: CGPoint, to endPoint: CGPoint, at fraction: CGFloat) -> CGPoint {
        let remainingFraction = 1 - fraction
        return CGPoint(
            x: remainingFraction * remainingFraction * startPoint.x + 2 * remainingFraction * fraction * control.x + fraction * fraction * endPoint.x,
            y: remainingFraction * remainingFraction * startPoint.y + 2 * remainingFraction * fraction * control.y + fraction * fraction * endPoint.y
        )
    }
}
