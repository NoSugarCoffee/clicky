//
//  ScreenDrawingOverlayView.swift
//  leanring-buddy
//
//  Draws the shapes of the answer being spoken on one screen's overlay:
//  outlines are stroked on like a pen, labels pop in, and everything fades
//  out together when the shapes are cleared.
//
//  The view takes its shapes as a value and knows nothing about where they
//  come from, so it can be rendered on its own.
//

import SwiftUI

private enum ScreenDrawingStyle {
    static let strokeWidth: CGFloat = 3
    static let drawDurationSeconds: Double = 0.4
    /// Shapes of one segment start one after another so the eye can follow them.
    static let delayBetweenShapesOfOneSegmentSeconds: Double = 0.15
    static let fadeOutDurationSeconds: Double = 0.4
    static let highlightFillOpacity: Double = 0.14
    static let highlightCornerRadius: CGFloat = 8
    static let arrowheadLength: CGFloat = 14
    static let arrowheadHalfAngleRadians: CGFloat = .pi / 7
    static let labelFontSize: CGFloat = 13
    /// Keeps a label's capsule off the very edge of the screen.
    static let labelScreenEdgePadding: CGFloat = 6
    /// A dark halo keeps the blue stroke readable on light and on blue backgrounds.
    static let shadowColor = Color.black.opacity(0.45)
    static let shadowRadius: CGFloat = 3
    static let shadowVerticalOffset: CGFloat = 1
}

struct ScreenDrawingOverlayView: View {
    /// The shapes to draw, already filtered to the screen this view covers.
    /// Coordinates are points in this view, origin top-left.
    let visibleDrawingShapes: [VisibleDrawingShape]

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Makes the layer fill its screen even when it has nothing to draw,
            // so shape coordinates are always measured from the screen's corner.
            Color.clear

            ForEach(visibleDrawingShapes) { visibleDrawingShape in
                DrawnShapeView(visibleDrawingShape: visibleDrawingShape)
                    // A shape animates itself in; only its removal fades.
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
        }
        .animation(.easeOut(duration: ScreenDrawingStyle.fadeOutDurationSeconds), value: visibleDrawingShapes)
        .allowsHitTesting(false)
    }
}

private struct DrawnShapeView: View {
    let visibleDrawingShape: VisibleDrawingShape

    private var appearDelaySeconds: Double {
        Double(visibleDrawingShape.drawOrderWithinSegment) * ScreenDrawingStyle.delayBetweenShapesOfOneSegmentSeconds
    }

    var body: some View {
        switch visibleDrawingShape.shape {
        case .ring(let center, let radius):
            StrokedOutlineView(
                outline: Self.ringOutline(center: center, radius: radius),
                fillsInterior: false,
                appearDelaySeconds: appearDelaySeconds
            )
        case .highlight(let rect):
            StrokedOutlineView(
                outline: Path(
                    roundedRect: rect,
                    cornerRadius: min(ScreenDrawingStyle.highlightCornerRadius, min(rect.width, rect.height) / 2)
                ),
                fillsInterior: true,
                appearDelaySeconds: appearDelaySeconds
            )
        case .arrow(let startPoint, let endPoint):
            StrokedOutlineView(
                outline: Self.arrowOutline(from: startPoint, to: endPoint),
                fillsInterior: false,
                appearDelaySeconds: appearDelaySeconds
            )
        case .line(let points):
            StrokedOutlineView(
                outline: Self.outlineThroughPoints(points, isClosed: false),
                fillsInterior: false,
                appearDelaySeconds: appearDelaySeconds
            )
        case .polygon(let points):
            StrokedOutlineView(
                outline: Self.outlineThroughPoints(points, isClosed: true),
                fillsInterior: false,
                appearDelaySeconds: appearDelaySeconds
            )
        case .label(let center, let text):
            DrawnLabelView(
                requestedCenter: center,
                text: text,
                screenSize: visibleDrawingShape.displayFrame.size,
                appearDelaySeconds: appearDelaySeconds
            )
        }
    }

    /// Starts at the top of the circle so the ring is drawn like a hand would draw it.
    private static func ringOutline(center: CGPoint, radius: CGFloat) -> Path {
        var outline = Path()
        outline.addArc(
            center: center,
            radius: radius,
            startAngle: .degrees(-90),
            endAngle: .degrees(270),
            clockwise: false
        )
        return outline
    }

    /// The shaft comes first in the path so the stroke animation draws it
    /// before the arrowhead.
    private static func arrowOutline(from startPoint: CGPoint, to endPoint: CGPoint) -> Path {
        let shaftLength = hypot(endPoint.x - startPoint.x, endPoint.y - startPoint.y)
        let shaftAngleRadians = atan2(endPoint.y - startPoint.y, endPoint.x - startPoint.x)
        let arrowheadLength = min(ScreenDrawingStyle.arrowheadLength, shaftLength / 2)

        func arrowheadBarbEnd(angleOffsetRadians: CGFloat) -> CGPoint {
            let barbAngleRadians = shaftAngleRadians + .pi + angleOffsetRadians
            return CGPoint(
                x: endPoint.x + cos(barbAngleRadians) * arrowheadLength,
                y: endPoint.y + sin(barbAngleRadians) * arrowheadLength
            )
        }

        var outline = Path()
        outline.move(to: startPoint)
        outline.addLine(to: endPoint)
        outline.move(to: arrowheadBarbEnd(angleOffsetRadians: ScreenDrawingStyle.arrowheadHalfAngleRadians))
        outline.addLine(to: endPoint)
        outline.addLine(to: arrowheadBarbEnd(angleOffsetRadians: -ScreenDrawingStyle.arrowheadHalfAngleRadians))
        return outline
    }

    private static func outlineThroughPoints(_ points: [CGPoint], isClosed: Bool) -> Path {
        var outline = Path()
        outline.addLines(points)
        if isClosed {
            outline.closeSubpath()
        }
        return outline
    }
}

/// An outline that is stroked on from its start to its end.
private struct StrokedOutlineView: View {
    let outline: Path
    let fillsInterior: Bool
    let appearDelaySeconds: Double

    @State private var drawnFraction: CGFloat = 0

    var body: some View {
        ZStack {
            if fillsInterior {
                outline
                    .fill(DS.Colors.overlayCursorBlue.opacity(ScreenDrawingStyle.highlightFillOpacity))
                    .opacity(Double(drawnFraction))
            }

            outline
                .trim(from: 0, to: drawnFraction)
                .stroke(
                    DS.Colors.overlayCursorBlue,
                    style: StrokeStyle(lineWidth: ScreenDrawingStyle.strokeWidth, lineCap: .round, lineJoin: .round)
                )
                .shadow(
                    color: ScreenDrawingStyle.shadowColor,
                    radius: ScreenDrawingStyle.shadowRadius,
                    x: 0,
                    y: ScreenDrawingStyle.shadowVerticalOffset
                )
        }
        .onAppear {
            withAnimation(
                .easeInOut(duration: ScreenDrawingStyle.drawDurationSeconds).delay(appearDelaySeconds)
            ) {
                drawnFraction = 1
            }
        }
    }
}

/// A blue capsule with white text, centered on the requested spot unless
/// that would push part of it off the screen.
private struct DrawnLabelView: View {
    let requestedCenter: CGPoint
    let text: String
    let screenSize: CGSize
    let appearDelaySeconds: Double

    @State private var labelSize: CGSize = .zero
    @State private var hasAppeared = false

    private var centerKeptInsideScreen: CGPoint {
        let horizontalInset = labelSize.width / 2 + ScreenDrawingStyle.labelScreenEdgePadding
        let verticalInset = labelSize.height / 2 + ScreenDrawingStyle.labelScreenEdgePadding

        return CGPoint(
            x: max(horizontalInset, min(requestedCenter.x, screenSize.width - horizontalInset)),
            y: max(verticalInset, min(requestedCenter.y, screenSize.height - verticalInset))
        )
    }

    var body: some View {
        Text(text)
            .font(.system(size: ScreenDrawingStyle.labelFontSize, weight: .semibold))
            .foregroundColor(.white)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(DS.Colors.overlayCursorBlue)
                    .shadow(
                        color: ScreenDrawingStyle.shadowColor,
                        radius: ScreenDrawingStyle.shadowRadius,
                        x: 0,
                        y: ScreenDrawingStyle.shadowVerticalOffset
                    )
            )
            .fixedSize()
            .onGeometryChange(for: CGSize.self) { geometry in
                geometry.size
            } action: { measuredLabelSize in
                labelSize = measuredLabelSize
            }
            .scaleEffect(hasAppeared ? 1 : 0.6)
            .opacity(hasAppeared ? 1 : 0)
            .position(centerKeptInsideScreen)
            .onAppear {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7).delay(appearDelaySeconds)) {
                    hasAppeared = true
                }
            }
    }
}
