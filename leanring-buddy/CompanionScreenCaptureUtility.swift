//
//  CompanionScreenCaptureUtility.swift
//  leanring-buddy
//
//  Standalone screenshot capture for the companion voice flow.
//  Decoupled from the legacy ScreenshotManager so the companion mode
//  can capture screenshots independently without session state.
//

import AppKit
import ScreenCaptureKit

/// Nonisolated and Sendable so screen anchor collection can read captures
/// off the main thread.
nonisolated struct CompanionScreenCapture: Sendable {
    /// The JPEG sent to the model, downscaled from `pointResolutionImage`.
    let imageData: Data
    let label: String
    /// 1-based, in the order the captures are sent.
    let screenNumber: Int
    let isCursorScreen: Bool
    let displayFrame: CGRect
    /// Global Quartz points (origin at the primary display's top-left), the
    /// space accessibility frames are reported in.
    let displayFrameInGlobalTopLeftPoints: CGRect
    /// One pixel per point of the display. Text recognition runs on this
    /// rather than on the smaller model image so small text is still legible.
    let pointResolutionImage: CGImage
    let screenshotWidthInPixels: Int
    let screenshotHeightInPixels: Int

    /// Maps coordinates Claude gives in this screenshot onto the screen.
    var screenshotDisplayGeometry: ScreenshotDisplayGeometry {
        ScreenshotDisplayGeometry(
            screenshotSizeInPixels: CGSize(width: screenshotWidthInPixels, height: screenshotHeightInPixels),
            displayFrame: displayFrame
        )
    }
}

/// What Clicky saw of the screens for one question: the screenshots and the
/// elements listed with them.
struct CompanionScreenContext {
    let screenCaptures: [CompanionScreenCapture]
    let screenAnchors: [ScreenAnchor]
}

@MainActor
enum CompanionScreenCaptureUtility {

    /// Captures all connected displays as JPEG data, labeling each with
    /// whether the user's cursor is on that screen. This gives the AI
    /// full context across multiple monitors.
    static func captureAllScreensAsJPEG() async throws -> [CompanionScreenCapture] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)

        guard !content.displays.isEmpty else {
            throw NSError(domain: "CompanionScreenCapture", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "No display available for capture"])
        }

        let mouseLocation = NSEvent.mouseLocation

        // Exclude all windows belonging to this app so the AI sees
        // only the user's content, not our overlays or panels.
        let ownBundleIdentifier = Bundle.main.bundleIdentifier
        let ownAppWindows = content.windows.filter { window in
            window.owningApplication?.bundleIdentifier == ownBundleIdentifier
        }

        // Build a lookup from display ID to NSScreen so we can use AppKit-coordinate
        // frames instead of CG-coordinate frames. NSEvent.mouseLocation and NSScreen.frame
        // both use AppKit coordinates (bottom-left origin), while SCDisplay.frame uses
        // Core Graphics coordinates (top-left origin). On multi-display setups, the Y
        // origins differ for secondary displays, which breaks cursor-contains checks
        // and downstream coordinate conversions.
        var nsScreenByDisplayID: [CGDirectDisplayID: NSScreen] = [:]
        for screen in NSScreen.screens {
            if let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID {
                nsScreenByDisplayID[screenNumber] = screen
            }
        }

        // Sort displays so the cursor screen is always first
        let sortedDisplays = content.displays.sorted { displayA, displayB in
            let frameA = nsScreenByDisplayID[displayA.displayID]?.frame ?? displayA.frame
            let frameB = nsScreenByDisplayID[displayB.displayID]?.frame ?? displayB.frame
            let aContainsCursor = frameA.contains(mouseLocation)
            let bContainsCursor = frameB.contains(mouseLocation)
            if aContainsCursor != bContainsCursor { return aContainsCursor }
            return false
        }

        var capturedScreens: [CompanionScreenCapture] = []

        for (displayIndex, display) in sortedDisplays.enumerated() {
            // Use NSScreen.frame (AppKit coordinates, bottom-left origin) so
            // displayFrame is in the same coordinate system as NSEvent.mouseLocation
            // and the overlay window's screenFrame in BlueCursorView.
            let displayFrame = nsScreenByDisplayID[display.displayID]?.frame
                ?? CGRect(x: display.frame.origin.x, y: display.frame.origin.y,
                          width: CGFloat(display.width), height: CGFloat(display.height))
            let isCursorScreen = displayFrame.contains(mouseLocation)

            let filter = SCContentFilter(display: display, excludingWindows: ownAppWindows)

            // SCDisplay reports its width and height in points.
            let configuration = SCStreamConfiguration()
            configuration.width = display.width
            configuration.height = display.height

            let pointResolutionImage = try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: configuration
            )

            let maxDimension = 1280
            let modelImageWidthInPixels: Int
            let modelImageHeightInPixels: Int
            let aspectRatio = CGFloat(display.width) / CGFloat(display.height)
            if display.width >= display.height {
                modelImageWidthInPixels = maxDimension
                modelImageHeightInPixels = Int(CGFloat(maxDimension) / aspectRatio)
            } else {
                modelImageHeightInPixels = maxDimension
                modelImageWidthInPixels = Int(CGFloat(maxDimension) * aspectRatio)
            }

            let modelImage = try downscaledImage(
                pointResolutionImage,
                toWidthInPixels: modelImageWidthInPixels,
                heightInPixels: modelImageHeightInPixels,
                screenNumber: displayIndex + 1
            )

            guard let jpegData = NSBitmapImageRep(cgImage: modelImage)
                    .representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else {
                throw NSError(domain: "CompanionScreenCapture", code: -3,
                              userInfo: [NSLocalizedDescriptionKey: "Could not encode the screenshot of screen \(displayIndex + 1) as JPEG"])
            }

            let screenLabel: String
            if sortedDisplays.count == 1 {
                // "screen 1" matches the header of the screen's element listing.
                screenLabel = "screen 1 of 1 — the user's screen (cursor is here)"
            } else if isCursorScreen {
                screenLabel = "screen \(displayIndex + 1) of \(sortedDisplays.count) — cursor is on this screen (primary focus)"
            } else {
                screenLabel = "screen \(displayIndex + 1) of \(sortedDisplays.count) — secondary screen"
            }

            capturedScreens.append(CompanionScreenCapture(
                imageData: jpegData,
                label: screenLabel,
                screenNumber: displayIndex + 1,
                isCursorScreen: isCursorScreen,
                displayFrame: displayFrame,
                displayFrameInGlobalTopLeftPoints: display.frame,
                pointResolutionImage: pointResolutionImage,
                screenshotWidthInPixels: modelImageWidthInPixels,
                screenshotHeightInPixels: modelImageHeightInPixels
            ))
        }

        guard !capturedScreens.isEmpty else {
            throw NSError(domain: "CompanionScreenCapture", code: -2,
                          userInfo: [NSLocalizedDescriptionKey: "Failed to capture any screen"])
        }

        return capturedScreens
    }

    private static func downscaledImage(
        _ pointResolutionImage: CGImage,
        toWidthInPixels widthInPixels: Int,
        heightInPixels: Int,
        screenNumber: Int
    ) throws -> CGImage {
        let colorSpace = pointResolutionImage.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let drawingContext = CGContext(
            data: nil,
            width: widthInPixels,
            height: heightInPixels,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "CompanionScreenCapture", code: -4,
                          userInfo: [NSLocalizedDescriptionKey: "Could not create a \(widthInPixels)x\(heightInPixels) drawing context to downscale the screenshot of screen \(screenNumber)"])
        }
        drawingContext.interpolationQuality = .high
        drawingContext.draw(pointResolutionImage, in: CGRect(x: 0, y: 0, width: widthInPixels, height: heightInPixels))

        guard let downscaledImage = drawingContext.makeImage() else {
            throw NSError(domain: "CompanionScreenCapture", code: -5,
                          userInfo: [NSLocalizedDescriptionKey: "Could not downscale the screenshot of screen \(screenNumber)"])
        }
        return downscaledImage
    }
}
