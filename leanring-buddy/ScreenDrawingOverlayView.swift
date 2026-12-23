//
//  ScreenDrawingOverlayView.swift
//  leanring-buddy
//
//  Draws the shapes of the answer being spoken on one screen's overlay:
//  outlines are stroked on like a pen, labels and badges pop in, a spotlight
//  fades in, and everything fades out together when the shapes are cleared.
//
//  The view takes its shapes as a value and knows nothing about where they
//  come from, so it can be rendered on its own.
//

import SwiftUI

private enum ScreenDrawingStyle {
    static let accentStrokeWidth: CGFloat = 3
    static let contextStrokeWidth: CGFloat = 2
    static let contextColor = Color.white.opacity(0.75)
    static let drawDurationSeconds: Double = 0.4
    /// Shapes of one segment start one after another so the eye can follow them.
    static let delayBetweenShapesOfOneSegmentSeconds: Double = 0.15
    static let fadeOutDurationSeconds: Double = 0.4
    static let highlightFillOpacity: Double = 0.14
    static let highlightCornerRadius: CGFloat = 8
    /// Keeps a ring off the outline of the frame it circles.
    static let ringPaddingAroundFrame: CGFloat = 4
    static let underlineGapBelowFrame: CGFloat = 3
    static let spotlightDimOpacity: Double = 0.45
    static let spotlightCutoutPadding: CGFloat = 6
    static let spotlightCutoutCornerRadius: CGFloat = 10
    static let spotlightFadeInDurationSeconds: Double = 0.4
    static let badgeDiameter: CGFloat = 24
    static let badgeFontSize: CGFloat = 13
    /// Space between a frame and a label or badge placed beside it.
    static let tagGapBesideFrame: CGFloat = 6
    static let arrowheadLength: CGFloat = 14
    static let arrowheadHalfAngleRadians: CGFloat = .pi / 7
    static let labelFontSize: CGFloat = 13
    /// Keeps a label's capsule off the very edge of the screen.
    static let labelScreenEdgePadding: CGFloat = 6
    /// A dark halo keeps the blue stroke readable on light and on blue backgrounds.
    static let shadowColor = Color.black.opacity(0.45)
    static let shadowRadius: CGFloat = 3
    static let shadowVerticalOffset: CGFloat = 1

    static func strokeColor(for tone: DrawingTone) -> Color {
        switch tone {
        case .accent: return DS.Colors.overlayCursorBlue
        case .context: return contextColor
        }
    }

    static func strokeWidth(for tone: DrawingTone) -> CGFloat {
        switch tone {
        case .accent: return accentStrokeWidth
        case .context: return contextStrokeWidth
        }
    }

    /// Context tags are light, so their text is dark to stay readable.
    static func tagTextColor(for tone: DrawingTone) -> Color {
        switch tone {
        case .accent: return .white
        case .context: return .black
        }
    }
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
        case .ring(let frame):
            StrokedOutlineView(
                outline: Path(ellipseIn: frame.insetBy(
                    dx: -ScreenDrawingStyle.ringPaddingAroundFrame,
                    dy: -ScreenDrawingStyle.ringPaddingAroundFrame
                )),
                fillsInterior: false,
                tone: visibleDrawingShape.tone,
                appearDelaySeconds: appearDelaySeconds
            )
        case .highlight(let rect):
            StrokedOutlineView(
                outline: Path(
                    roundedRect: rect,
                    cornerRadius: min(ScreenDrawingStyle.highlightCornerRadius, min(rect.width, rect.height) / 2)
                ),
                fillsInterior: true,
                tone: visibleDrawingShape.tone,
                appearDelaySeconds: appearDelaySeconds
            )
        case .underline(let rect):
            StrokedOutlineView(
                outline: Self.outlineThroughPoints(
                    [
                        CGPoint(x: rect.minX, y: rect.maxY + ScreenDrawingStyle.underlineGapBelowFrame),
                        CGPoint(x: rect.maxX, y: rect.maxY + ScreenDrawingStyle.underlineGapBelowFrame),
                    ],
                    isClosed: false
                ),
                fillsInterior: false,
                tone: visibleDrawingShape.tone,
                appearDelaySeconds: appearDelaySeconds
            )
        case .spotlight(let rect):
            SpotlightView(
                cutoutRect: rect,
                screenSize: visibleDrawingShape.displayFrame.size,
                appearDelaySeconds: appearDelaySeconds
            )
        case .badge(let number, let placement):
            PlacedTagView(
                placement: placement,
                screenSize: visibleDrawingShape.displayFrame.size,
                appearDelaySeconds: appearDelaySeconds
            ) {
                Text("\(number)")
                    .font(.system(size: ScreenDrawingStyle.badgeFontSize, weight: .bold))
                    .foregroundColor(ScreenDrawingStyle.tagTextColor(for: visibleDrawingShape.tone))
                    .frame(width: ScreenDrawingStyle.badgeDiameter, height: ScreenDrawingStyle.badgeDiameter)
                    .background(
                        Circle()
                            .fill(ScreenDrawingStyle.strokeColor(for: visibleDrawingShape.tone))
                            .shadow(
                                color: ScreenDrawingStyle.shadowColor,
                                radius: ScreenDrawingStyle.shadowRadius,
                                x: 0,
                                y: ScreenDrawingStyle.shadowVerticalOffset
                            )
                    )
            }
        case .arrow(let startPoint, let endPoint):
            StrokedOutlineView(
                outline: Self.arrowOutline(from: startPoint, to: endPoint),
                fillsInterior: false,
                tone: visibleDrawingShape.tone,
                appearDelaySeconds: appearDelaySeconds
            )
        case .line(let points):
            StrokedOutlineView(
                outline: Self.outlineThroughPoints(points, isClosed: false),
                fillsInterior: false,
                tone: visibleDrawingShape.tone,
                appearDelaySeconds: appearDelaySeconds
            )
        case .polygon(let points):
            StrokedOutlineView(
                outline: Self.outlineThroughPoints(points, isClosed: true),
                fillsInterior: false,
                tone: visibleDrawingShape.tone,
                appearDelaySeconds: appearDelaySeconds
            )
        case .label(let text, let placement):
            PlacedTagView(
                placement: placement,
                screenSize: visibleDrawingShape.displayFrame.size,
                appearDelaySeconds: appearDelaySeconds
            ) {
                Text(text)
                    .font(.system(size: ScreenDrawingStyle.labelFontSize, weight: .semibold))
                    .foregroundColor(ScreenDrawingStyle.tagTextColor(for: visibleDrawingShape.tone))
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule()
                            .fill(ScreenDrawingStyle.strokeColor(for: visibleDrawingShape.tone))
                            .shadow(
                                color: ScreenDrawingStyle.shadowColor,
                                radius: ScreenDrawingStyle.shadowRadius,
                                x: 0,
                                y: ScreenDrawingStyle.shadowVerticalOffset
                            )
                    )
            }
        }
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
    let tone: DrawingTone
    let appearDelaySeconds: Double

    @State private var drawnFraction: CGFloat = 0

    var body: some View {
        ZStack {
            if fillsInterior {
                outline
                    .fill(ScreenDrawingStyle.strokeColor(for: tone).opacity(ScreenDrawingStyle.highlightFillOpacity))
                    .opacity(Double(drawnFraction))
            }

            outline
                .trim(from: 0, to: drawnFraction)
                .stroke(
                    ScreenDrawingStyle.strokeColor(for: tone),
                    style: StrokeStyle(
                        lineWidth: ScreenDrawingStyle.strokeWidth(for: tone),
                        lineCap: .round,
                        lineJoin: .round
                    )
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

/// Dims the whole screen except a rounded cutout around the area that
/// matters. It fades in instead of stroking on, because it has no outline.
private struct SpotlightView: View {
    let cutoutRect: CGRect
    let screenSize: CGSize
    let appearDelaySeconds: Double

    @State private var hasAppeared = false

    private var dimmedAreaWithCutout: Path {
        var dimmedArea = Path()
        dimmedArea.addRect(CGRect(origin: .zero, size: screenSize))
        dimmedArea.addRoundedRect(
            in: cutoutRect.insetBy(
                dx: -ScreenDrawingStyle.spotlightCutoutPadding,
                dy: -ScreenDrawingStyle.spotlightCutoutPadding
            ),
            cornerSize: CGSize(
                width: ScreenDrawingStyle.spotlightCutoutCornerRadius,
                height: ScreenDrawingStyle.spotlightCutoutCornerRadius
            )
        )
        return dimmedArea
    }

    var body: some View {
        dimmedAreaWithCutout
            // Even-odd filling leaves the inner rounded rect unfilled, which
            // is what cuts the hole.
            .fill(Color.black.opacity(ScreenDrawingStyle.spotlightDimOpacity), style: FillStyle(eoFill: true))
            .opacity(hasAppeared ? 1 : 0)
            .onAppear {
                withAnimation(
                    .easeOut(duration: ScreenDrawingStyle.spotlightFadeInDurationSeconds).delay(appearDelaySeconds)
                ) {
                    hasAppeared = true
                }
            }
    }
}

/// A label or badge that pops in at its placement: centered on a spot, or
/// beside a frame, to its right unless that would leave the screen, then to
/// its left. Either way it is kept inside the screen.
private struct PlacedTagView<TagContent: View>: View {
    let placement: DrawingPlacement
    let screenSize: CGSize
    let appearDelaySeconds: Double
    @ViewBuilder let tagContent: () -> TagContent

    @State private var tagSize: CGSize = .zero
    @State private var hasAppeared = false

    private var requestedCenter: CGPoint {
        switch placement {
        case .at(let spot):
            return spot
        case .beside(let frame):
            let centerXRightOfFrame = frame.maxX + ScreenDrawingStyle.tagGapBesideFrame + tagSize.width / 2
            let fitsRightOfFrame = centerXRightOfFrame + tagSize.width / 2
                <= screenSize.width - ScreenDrawingStyle.labelScreenEdgePadding
            let centerXLeftOfFrame = frame.minX - ScreenDrawingStyle.tagGapBesideFrame - tagSize.width / 2
            return CGPoint(x: fitsRightOfFrame ? centerXRightOfFrame : centerXLeftOfFrame, y: frame.midY)
        }
    }

    private var centerKeptInsideScreen: CGPoint {
        let horizontalInset = tagSize.width / 2 + ScreenDrawingStyle.labelScreenEdgePadding
        let verticalInset = tagSize.height / 2 + ScreenDrawingStyle.labelScreenEdgePadding

        return CGPoint(
            x: max(horizontalInset, min(requestedCenter.x, screenSize.width - horizontalInset)),
            y: max(verticalInset, min(requestedCenter.y, screenSize.height - verticalInset))
        )
    }

    var body: some View {
        tagContent()
            .fixedSize()
            .onGeometryChange(for: CGSize.self) { geometry in
                geometry.size
            } action: { measuredTagSize in
                tagSize = measuredTagSize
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
