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
    static let accentStrokeWidth: CGFloat = 3.5
    static let contextStrokeWidth: CGFloat = 2
    static let contextStrokeColor = Color.white.opacity(0.85)
    static let contextTagFillColor = Color.white.opacity(0.92)
    static let contextTagTextColor = Color.black.opacity(0.85)
    static let drawDurationSeconds: Double = 0.4
    /// Shapes of one segment start one after another so the eye can follow them.
    static let delayBetweenShapesOfOneSegmentSeconds: Double = 0.15
    static let fadeOutDurationSeconds: Double = 0.4
    static let highlightFillOpacity: Double = 0.14
    static let spotlightDimOpacity: Double = 0.45
    static let spotlightCutoutPadding: CGFloat = 6
    static let spotlightCutoutCornerRadius: CGFloat = 10
    static let spotlightFadeInDurationSeconds: Double = 0.4
    static let badgeDiameter: CGFloat = 24
    static let badgeFontSize: CGFloat = 13
    /// How far a corner badge's center sits outside its frame's corner, as a
    /// share of the badge's diameter.
    static let badgeOutwardShareOfDiameter: CGFloat = 0.3
    /// Space between a frame and a label or badge placed beside it.
    static let tagGapBesideFrame: CGFloat = 6
    static let labelFontSize: CGFloat = 13
    /// Keeps a label's capsule off the very edge of the screen.
    static let labelScreenEdgePadding: CGFloat = 6
    /// A dark halo keeps the blue stroke readable on light and on blue backgrounds.
    static let shadowColor = Color.black.opacity(0.45)
    static let shadowRadius: CGFloat = 3
    static let shadowVerticalOffset: CGFloat = 1
    static let strokeEdgeColor = Color.black.opacity(0.4)
    /// Total over both sides, so the edge shows 1 pt beyond each side of the stroke.
    static let strokeEdgeExtraWidth: CGFloat = 2

    static func strokeColor(for tone: DrawingTone) -> Color {
        switch tone {
        case .accent: return DS.Colors.overlayCursorBlue
        case .context: return contextStrokeColor
        }
    }

    static func strokeWidth(for tone: DrawingTone) -> CGFloat {
        switch tone {
        case .accent: return accentStrokeWidth
        case .context: return contextStrokeWidth
        }
    }

    static func tagFillColor(for tone: DrawingTone) -> Color {
        switch tone {
        case .accent: return DS.Colors.overlayCursorBlue
        case .context: return contextTagFillColor
        }
    }

    /// Context tags are light, so their text is dark to stay readable.
    static func tagTextColor(for tone: DrawingTone) -> Color {
        switch tone {
        case .accent: return .white
        case .context: return contextTagTextColor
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

    /// Seeding from the id keeps a shape's hand-drawn irregularities the same
    /// every time SwiftUI re-renders it.
    private var handDrawnSeed: UInt64 {
        HandDrawnStroke.seed(from: visibleDrawingShape.id)
    }

    var body: some View {
        switch visibleDrawingShape.shape {
        case .ring(let frame):
            StrokedOutlineView(
                outline: Self.outline(throughEachOf: [HandDrawnStroke.ring(around: frame, seed: handDrawnSeed)]),
                fillsInterior: false,
                tone: visibleDrawingShape.tone,
                appearDelaySeconds: appearDelaySeconds
            )
        case .highlight(let rect):
            StrokedOutlineView(
                outline: Self.outline(throughEachOf: [HandDrawnStroke.highlight(around: rect, seed: handDrawnSeed)]),
                fillsInterior: true,
                tone: visibleDrawingShape.tone,
                appearDelaySeconds: appearDelaySeconds
            )
        case .underline(let rect):
            StrokedOutlineView(
                outline: Self.outline(throughEachOf: [HandDrawnStroke.underline(below: rect, seed: handDrawnSeed)]),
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
                sideOfFrame: .onTopLeftCorner,
                screenSize: visibleDrawingShape.displayFrame.size,
                appearDelaySeconds: appearDelaySeconds
            ) {
                Text("\(number)")
                    .font(.system(size: ScreenDrawingStyle.badgeFontSize, weight: .bold, design: .rounded))
                    .foregroundColor(ScreenDrawingStyle.tagTextColor(for: visibleDrawingShape.tone))
                    .frame(width: ScreenDrawingStyle.badgeDiameter, height: ScreenDrawingStyle.badgeDiameter)
                    .background(
                        Circle()
                            .fill(ScreenDrawingStyle.tagFillColor(for: visibleDrawingShape.tone))
                            .shadow(
                                color: ScreenDrawingStyle.shadowColor,
                                radius: ScreenDrawingStyle.shadowRadius,
                                x: 0,
                                y: ScreenDrawingStyle.shadowVerticalOffset
                            )
                    )
            }
        case .arrow(let startPoint, let endPoint):
            let arrowStrokes = HandDrawnStroke.arrow(from: startPoint, to: endPoint, seed: handDrawnSeed)
            StrokedOutlineView(
                // The shaft comes first so the stroke animation draws it before the head.
                outline: Self.outline(throughEachOf: [arrowStrokes.shaft] + arrowStrokes.headStrokes),
                fillsInterior: false,
                tone: visibleDrawingShape.tone,
                appearDelaySeconds: appearDelaySeconds
            )
        case .line(let points):
            StrokedOutlineView(
                outline: Self.outline(throughEachOf: [HandDrawnStroke.line(through: points, seed: handDrawnSeed)]),
                fillsInterior: false,
                tone: visibleDrawingShape.tone,
                appearDelaySeconds: appearDelaySeconds
            )
        case .polygon(let points):
            StrokedOutlineView(
                outline: Self.outline(throughEachOf: [HandDrawnStroke.polygon(through: points, seed: handDrawnSeed)]),
                fillsInterior: false,
                tone: visibleDrawingShape.tone,
                appearDelaySeconds: appearDelaySeconds
            )
        case .label(let text, let placement):
            PlacedTagView(
                placement: placement,
                sideOfFrame: .belowOrAbove,
                screenSize: visibleDrawingShape.displayFrame.size,
                appearDelaySeconds: appearDelaySeconds
            ) {
                Text(text)
                    .font(.system(size: ScreenDrawingStyle.labelFontSize, weight: .semibold, design: .rounded))
                    .foregroundColor(ScreenDrawingStyle.tagTextColor(for: visibleDrawingShape.tone))
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule()
                            .fill(ScreenDrawingStyle.tagFillColor(for: visibleDrawingShape.tone))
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

    private static func outline(throughEachOf polylines: [[CGPoint]]) -> Path {
        var outline = Path()
        for polyline in polylines {
            outline.addLines(polyline)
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

            // A thin dark edge under the stroke: the soft shadow alone washes
            // out on white, where the translucent white context stroke vanishes.
            outline
                .trim(from: 0, to: drawnFraction)
                .stroke(
                    ScreenDrawingStyle.strokeEdgeColor,
                    style: StrokeStyle(
                        lineWidth: ScreenDrawingStyle.strokeWidth(for: tone) + ScreenDrawingStyle.strokeEdgeExtraWidth,
                        lineCap: .round,
                        lineJoin: .round
                    )
                )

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

/// Where a tag placed beside a frame goes. Controls usually sit in rows, so
/// a tag to the side of one covers its neighbour; below a control there is
/// usually room, and a badge on a corner marks its own control only.
private enum TagSideOfFrame {
    case belowOrAbove
    case onTopLeftCorner
}

/// A label or badge that pops in at its placement: centered on a spot, or
/// beside a frame on the side its kind calls for. Either way it is kept
/// inside the screen.
private struct PlacedTagView<TagContent: View>: View {
    let placement: DrawingPlacement
    let sideOfFrame: TagSideOfFrame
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
            switch sideOfFrame {
            case .belowOrAbove:
                let centerYBelowFrame = frame.maxY + ScreenDrawingStyle.tagGapBesideFrame + tagSize.height / 2
                let fitsBelowFrame = centerYBelowFrame + tagSize.height / 2
                    <= screenSize.height - ScreenDrawingStyle.labelScreenEdgePadding
                let centerYAboveFrame = frame.minY - ScreenDrawingStyle.tagGapBesideFrame - tagSize.height / 2
                return CGPoint(x: frame.midX, y: fitsBelowFrame ? centerYBelowFrame : centerYAboveFrame)
            case .onTopLeftCorner:
                // Mostly outside the frame, so the badge covers only the
                // corner of its own control.
                let outwardOffset = tagSize.width * ScreenDrawingStyle.badgeOutwardShareOfDiameter
                return CGPoint(x: frame.minX - outwardOffset, y: frame.minY - outwardOffset)
            }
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
