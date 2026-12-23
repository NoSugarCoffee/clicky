//
//  ScreenAnchorCollector.swift
//  leanring-buddy
//
//  Collects the screen anchors listed in a request: controls read from the
//  frontmost app's accessibility tree and lines of text recognized in each
//  screen's capture. Both calls block for up to a few hundred milliseconds,
//  so they run side by side off the main thread.
//

import AppKit
import ApplicationServices
import Vision

enum ScreenAnchorCollector {
    static let maximumAnchorCount = 250

    /// Never throws: a part that cannot run contributes no anchors and the
    /// printed summary says why. Cancelling the calling task stops the
    /// accessibility walk early; text recognition runs to its end.
    static func collectAnchors(forScreenCaptures screenCaptures: [CompanionScreenCapture]) async -> [ScreenAnchor] {
        let collectionStartTime = ContinuousClock.now
        let cursorLocation = cursorLocationInScreenshotPixels(screenCaptures: screenCaptures)
        let controlSource = currentControlSource()

        async let pendingControlCollection = ScreenAnchorAccessibilityWalk.collectControlCandidates(
            from: controlSource,
            screenCaptures: screenCaptures
        )
        async let pendingTextCollection = ScreenAnchorTextRecognition.collectTextCandidates(
            onScreenCaptures: screenCaptures
        )
        let controlCollection = await pendingControlCollection
        let textCollection = await pendingTextCollection

        var screenshotPixelsPerPointByScreenNumber: [Int: CGFloat] = [:]
        for screenCapture in screenCaptures {
            screenshotPixelsPerPointByScreenNumber[screenCapture.screenNumber] =
                CGFloat(screenCapture.screenshotWidthInPixels) / screenCapture.displayFrameInGlobalTopLeftPoints.width
        }

        let anchors = ScreenAnchorListBuilder.anchors(
            fromCandidates: controlCollection.candidates + textCollection.candidates,
            screenshotPixelsPerPointByScreenNumber: screenshotPixelsPerPointByScreenNumber,
            maximumAnchorCount: maximumAnchorCount,
            cursorLocation: cursorLocation
        )

        let totalMilliseconds = wholeMilliseconds(of: ContinuousClock.now - collectionStartTime)
        print(
            "⚓️ Screen anchors: \(controlCollection.candidates.count) controls \(controlCollection.description); "
                + "\(textCollection.candidates.count) text lines \(textCollection.description); "
                + "\(anchors.count) anchors listed (cap \(maximumAnchorCount)) in \(totalMilliseconds) ms total"
        )
        return anchors
    }

    private static func currentControlSource() -> ScreenAnchorControlSource {
        guard WindowPositionManager.hasAccessibilityPermission() else {
            return .skipped(reason: "Accessibility permission is not granted")
        }
        guard let frontmostApplication = NSWorkspace.shared.frontmostApplication else {
            return .skipped(reason: "no app is frontmost")
        }
        guard frontmostApplication.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            return .skipped(reason: "the frontmost app is Clicky itself")
        }
        let applicationName = frontmostApplication.localizedName
            ?? frontmostApplication.bundleIdentifier
            ?? "pid \(frontmostApplication.processIdentifier)"
        return .application(processIdentifier: frontmostApplication.processIdentifier, name: applicationName)
    }

    private static func cursorLocationInScreenshotPixels(
        screenCaptures: [CompanionScreenCapture]
    ) -> ScreenAnchorCursorLocation? {
        guard let cursorScreenCapture = screenCaptures.first(where: { screenCapture in screenCapture.isCursorScreen }) else {
            return nil
        }
        let locationInScreenshotPixels = ScreenAnchorFrameConversion.screenshotPixelPoint(
            forGlobalAppKitPoint: NSEvent.mouseLocation,
            screenFrameInGlobalAppKitPoints: cursorScreenCapture.displayFrame,
            screenshotSizeInPixels: CGSize(
                width: cursorScreenCapture.screenshotWidthInPixels,
                height: cursorScreenCapture.screenshotHeightInPixels
            )
        )
        return ScreenAnchorCursorLocation(
            screenNumber: cursorScreenCapture.screenNumber,
            locationInScreenshotPixels: locationInScreenshotPixels
        )
    }
}

private nonisolated func wholeMilliseconds(of duration: Duration) -> Int {
    let (seconds, attoseconds) = duration.components
    return Int(seconds) * 1000 + Int(attoseconds / 1_000_000_000_000_000)
}

nonisolated enum ScreenAnchorControlSource: Sendable {
    case application(processIdentifier: pid_t, name: String)
    case skipped(reason: String)
}

nonisolated struct ScreenAnchorCandidateCollection: Sendable {
    let candidates: [ScreenAnchorCandidate]
    /// How the part went, for the summary line.
    let description: String
}

// MARK: - Controls From The Accessibility Tree

nonisolated enum ScreenAnchorAccessibilityWalk {
    static let timeBudget: Duration = .milliseconds(300)
    static let maximumVisitedElementCount = 4000
    /// The default is 6 seconds per call, which a busy app can hit on every
    /// element. The timeout is set on each element: setting it on one only
    /// applies to that element object, not to the elements read through it.
    static let messagingTimeoutInSeconds: Float = 0.1

    private static let batchedAttributeNames: [String] = [
        kAXRoleAttribute,
        kAXSubroleAttribute,
        kAXTitleAttribute,
        kAXDescriptionAttribute,
        kAXValueAttribute,
        kAXPositionAttribute,
        kAXSizeAttribute,
        kAXVisibleChildrenAttribute,
        kAXChildrenAttribute,
    ]

    private struct ElementAttributes {
        let role: String?
        let subrole: String?
        let title: String?
        let description: String?
        let stringValue: String?
        let frameInGlobalTopLeftPoints: CGRect?
        /// Visible children when the element reports them, else all children.
        let children: [AXUIElement]
    }

    private struct PendingElement {
        let element: AXUIElement
        /// Where the element can be seen: its window's frame narrowed by its
        /// scroll area ancestors. Nil for menu bar items, which are always seen.
        let visibleClipInGlobalTopLeftPoints: CGRect?
    }

    private enum WalkEnd {
        case complete
        case timeBudgetSpent
        case elementCapReached
        case cancelled
    }

    @concurrent
    static func collectControlCandidates(
        from controlSource: ScreenAnchorControlSource,
        screenCaptures: [CompanionScreenCapture]
    ) async -> ScreenAnchorCandidateCollection {
        switch controlSource {
        case .skipped(let reason):
            return ScreenAnchorCandidateCollection(candidates: [], description: "(skipped: \(reason))")
        case .application(let processIdentifier, let applicationName):
            return walkAccessibilityTree(
                ofApplicationWithProcessIdentifier: processIdentifier,
                applicationName: applicationName,
                screenCaptures: screenCaptures
            )
        }
    }

    private static func walkAccessibilityTree(
        ofApplicationWithProcessIdentifier processIdentifier: pid_t,
        applicationName: String,
        screenCaptures: [CompanionScreenCapture]
    ) -> ScreenAnchorCandidateCollection {
        let walkStartTime = ContinuousClock.now
        let walkDeadline = walkStartTime + timeBudget
        var problemDescriptions: [String] = []

        let onScreenWindowsFrontToBack = currentOnScreenWindowsFrontToBack()
        if onScreenWindowsFrontToBack.isEmpty {
            problemDescriptions.append("on-screen window list empty, so no window elements can be listed")
        }

        let applicationElement = AXUIElementCreateApplication(processIdentifier)
        AXUIElementSetMessagingTimeout(applicationElement, messagingTimeoutInSeconds)

        var menuBarItemElements: [AXUIElement] = []
        switch copyAttributeValue(kAXMenuBarAttribute, of: applicationElement) {
        case .success(let menuBarValue) where CFGetTypeID(menuBarValue) == AXUIElementGetTypeID():
            let menuBarElement = menuBarValue as! AXUIElement
            AXUIElementSetMessagingTimeout(menuBarElement, messagingTimeoutInSeconds)
            switch copyAttributeValue(kAXChildrenAttribute, of: menuBarElement) {
            case .success(let menuBarChildrenValue):
                menuBarItemElements = menuBarChildrenValue as? [AXUIElement] ?? []
            case .failure(let accessibilityError):
                problemDescriptions.append("menu bar items unreadable (AXError \(accessibilityError.rawValue))")
            }
        case .success:
            problemDescriptions.append("menu bar unreadable (not an accessibility element)")
        case .failure(let accessibilityError):
            problemDescriptions.append("menu bar unreadable (AXError \(accessibilityError.rawValue))")
        }

        var windowElements: [AXUIElement] = []
        switch copyAttributeValue(kAXWindowsAttribute, of: applicationElement) {
        case .success(let windowsValue):
            windowElements = windowsValue as? [AXUIElement] ?? []
        case .failure(let accessibilityError):
            problemDescriptions.append("windows unreadable (AXError \(accessibilityError.rawValue))")
        }

        // Front to back, as kAXWindowsAttribute lists them.
        var onScreenWindows: [(element: AXUIElement, frameInGlobalTopLeftPoints: CGRect)] = []
        var minimizedWindowCount = 0
        var unreadableWindowCount = 0
        for windowElement in windowElements {
            AXUIElementSetMessagingTimeout(windowElement, messagingTimeoutInSeconds)
            if case .success(let minimizedValue) = copyAttributeValue(kAXMinimizedAttribute, of: windowElement),
               minimizedValue as? Bool == true {
                minimizedWindowCount += 1
                continue
            }
            guard let windowAttributes = batchedAttributes(of: windowElement),
                  let windowFrame = windowAttributes.frameInGlobalTopLeftPoints else {
                unreadableWindowCount += 1
                continue
            }
            onScreenWindows.append((element: windowElement, frameInGlobalTopLeftPoints: windowFrame))
        }

        // Depth-first with an explicit stack. Roots are pushed in reverse so
        // the menu bar and then the frontmost window are walked first: when
        // the budget runs out, what is left unvisited is what is furthest back.
        var pendingElements: [PendingElement] = []
        for onScreenWindow in onScreenWindows.reversed() {
            pendingElements.append(PendingElement(
                element: onScreenWindow.element,
                visibleClipInGlobalTopLeftPoints: onScreenWindow.frameInGlobalTopLeftPoints
            ))
        }
        for menuBarItemElement in menuBarItemElements.reversed() {
            pendingElements.append(PendingElement(element: menuBarItemElement, visibleClipInGlobalTopLeftPoints: nil))
        }

        var candidates: [ScreenAnchorCandidate] = []
        var visitedElementCount = 0
        var unreadableElementCount = 0
        var walkEnd = WalkEnd.complete

        while let pendingElement = pendingElements.popLast() {
            if visitedElementCount >= maximumVisitedElementCount {
                walkEnd = .elementCapReached
                break
            }
            if ContinuousClock.now >= walkDeadline {
                walkEnd = .timeBudgetSpent
                break
            }
            if Task.isCancelled {
                walkEnd = .cancelled
                break
            }

            visitedElementCount += 1
            AXUIElementSetMessagingTimeout(pendingElement.element, messagingTimeoutInSeconds)
            guard let elementAttributes = batchedAttributes(of: pendingElement.element) else {
                unreadableElementCount += 1
                continue
            }

            // A menu bar item's only child is its menu, which is off screen
            // while closed.
            if elementAttributes.role != kAXMenuBarItemRole {
                let visibleClipForChildren = pendingElement.visibleClipInGlobalTopLeftPoints.map { visibleClipOfElement in
                    ScreenAnchorAccessibilitySelection.visibleClipForChildren(
                        ofElementWithRole: elementAttributes.role,
                        elementFrameInGlobalTopLeftPoints: elementAttributes.frameInGlobalTopLeftPoints,
                        visibleClipOfElementInGlobalTopLeftPoints: visibleClipOfElement
                    )
                }
                for childElement in elementAttributes.children.reversed() {
                    pendingElements.append(PendingElement(
                        element: childElement,
                        visibleClipInGlobalTopLeftPoints: visibleClipForChildren
                    ))
                }
            }

            if let candidate = controlCandidate(
                forElementAttributes: elementAttributes,
                visibleClipInGlobalTopLeftPoints: pendingElement.visibleClipInGlobalTopLeftPoints,
                onScreenWindowsFrontToBack: onScreenWindowsFrontToBack,
                frontmostApplicationProcessIdentifier: processIdentifier,
                screenCaptures: screenCaptures
            ) {
                candidates.append(candidate)
            }
        }

        let walkMilliseconds = wholeMilliseconds(of: ContinuousClock.now - walkStartTime)
        let walkEndDescription: String
        switch walkEnd {
        case .complete:
            walkEndDescription = "walk complete"
        case .timeBudgetSpent:
            walkEndDescription = "walk stopped by the \(wholeMilliseconds(of: timeBudget)) ms budget, at least \(pendingElements.count + 1) elements unvisited"
        case .elementCapReached:
            walkEndDescription = "walk stopped at the \(maximumVisitedElementCount)-element cap, at least \(pendingElements.count + 1) elements unvisited"
        case .cancelled:
            walkEndDescription = "walk stopped because the answer was cancelled"
        }

        let walkDetails = [
            walkEndDescription,
            "\(visitedElementCount) elements visited",
            "\(unreadableElementCount) unreadable",
            "\(menuBarItemElements.count) menu bar items",
            "\(onScreenWindows.count) windows walked (\(minimizedWindowCount) minimized, \(unreadableWindowCount) unreadable)",
            "\(onScreenWindowsFrontToBack.count) on-screen windows checked for overlap",
        ] + problemDescriptions

        return ScreenAnchorCandidateCollection(
            candidates: candidates,
            description: "from \"\(applicationName)\" in \(walkMilliseconds) ms (\(walkDetails.joined(separator: ", ")))"
        )
    }

    private static func controlCandidate(
        forElementAttributes elementAttributes: ElementAttributes,
        visibleClipInGlobalTopLeftPoints: CGRect?,
        onScreenWindowsFrontToBack: [ScreenAnchorOnScreenWindow],
        frontmostApplicationProcessIdentifier: pid_t,
        screenCaptures: [CompanionScreenCapture]
    ) -> ScreenAnchorCandidate? {
        guard let role = elementAttributes.role,
              let elementFrame = elementAttributes.frameInGlobalTopLeftPoints else {
            return nil
        }

        let name = ScreenAnchorAccessibilitySelection.name(
            title: elementAttributes.title,
            description: elementAttributes.description,
            stringValue: elementAttributes.stringValue
        )
        guard let listedRole = ScreenAnchorAccessibilitySelection.listedRole(
            role: role,
            subrole: elementAttributes.subrole,
            name: name
        ) else {
            return nil
        }

        let elementCenter = CGPoint(x: elementFrame.midX, y: elementFrame.midY)
        if let visibleClipInGlobalTopLeftPoints {
            let isVisible = ScreenAnchorAccessibilitySelection.isCenterInsideVisibleClip(
                elementFrameInGlobalTopLeftPoints: elementFrame,
                visibleClipInGlobalTopLeftPoints: visibleClipInGlobalTopLeftPoints
            ) && ScreenAnchorAccessibilitySelection.isPointOnFrontmostApplication(
                pointInGlobalTopLeftPoints: elementCenter,
                onScreenWindowsFrontToBack: onScreenWindowsFrontToBack,
                frontmostApplicationProcessIdentifier: frontmostApplicationProcessIdentifier
            )
            guard isVisible else {
                return nil
            }
        }

        guard let screenCapture = screenCaptures.first(where: { screenCapture in
            screenCapture.displayFrameInGlobalTopLeftPoints.contains(elementCenter)
        }), let frameInScreenshotPixels = ScreenAnchorFrameConversion.screenshotPixelFrame(
            forAccessibilityFrameInGlobalTopLeftPoints: elementFrame,
            screenFrameInGlobalTopLeftPoints: screenCapture.displayFrameInGlobalTopLeftPoints,
            screenshotSizeInPixels: CGSize(
                width: screenCapture.screenshotWidthInPixels,
                height: screenCapture.screenshotHeightInPixels
            )
        ) else {
            return nil
        }

        return ScreenAnchorCandidate(
            kind: .control(role: listedRole),
            name: name,
            screenNumber: screenCapture.screenNumber,
            frameInScreenshotPixels: frameInScreenshotPixels
        )
    }

    /// Normal windows, floating windows, modal panels and the Dock. The menu
    /// bar's layer and those above it are left out: menu bar items are not
    /// checked for overlap, and nothing else of the app sits under them.
    private static let coveringWindowLayers = 0..<24

    /// Every app's on-screen windows, front to back, that can cover the
    /// frontmost app. Clicky's own overlay and panel are left out because
    /// they are left out of the screenshots too.
    private static func currentOnScreenWindowsFrontToBack() -> [ScreenAnchorOnScreenWindow] {
        guard let windowInfoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return []
        }
        let clickyProcessIdentifier = ProcessInfo.processInfo.processIdentifier

        return windowInfoList.compactMap { windowInfo -> ScreenAnchorOnScreenWindow? in
            guard let windowLayer = windowInfo[kCGWindowLayer as String] as? Int,
                  coveringWindowLayers.contains(windowLayer),
                  let windowAlpha = windowInfo[kCGWindowAlpha as String] as? Double,
                  windowAlpha > 0,
                  let ownerProcessIdentifier = windowInfo[kCGWindowOwnerPID as String] as? Int32,
                  ownerProcessIdentifier != clickyProcessIdentifier,
                  let boundsDictionary = windowInfo[kCGWindowBounds as String] as? NSDictionary,
                  let windowBounds = CGRect(dictionaryRepresentation: boundsDictionary as CFDictionary) else {
                return nil
            }
            return ScreenAnchorOnScreenWindow(
                ownerProcessIdentifier: ownerProcessIdentifier,
                boundsInGlobalTopLeftPoints: windowBounds
            )
        }
    }

    /// One round trip to the app for all the attributes the walk needs. An
    /// attribute the element does not have comes back as an error value in
    /// its slot rather than failing the whole read.
    private static func batchedAttributes(of element: AXUIElement) -> ElementAttributes? {
        var attributeValuesArray: CFArray?
        let readResult = AXUIElementCopyMultipleAttributeValues(
            element,
            batchedAttributeNames as CFArray,
            AXCopyMultipleAttributeOptions(rawValue: 0),
            &attributeValuesArray
        )
        guard readResult == .success,
              let attributeValues = attributeValuesArray as? [AnyObject],
              attributeValues.count == batchedAttributeNames.count else {
            return nil
        }

        var presentValueByAttributeName: [String: AnyObject] = [:]
        for (attributeName, attributeValue) in zip(batchedAttributeNames, attributeValues)
            where !isAccessibilityErrorValue(attributeValue) {
            presentValueByAttributeName[attributeName] = attributeValue
        }

        let frameInGlobalTopLeftPoints: CGRect?
        if let position = cgPoint(fromAccessibilityValue: presentValueByAttributeName[kAXPositionAttribute]),
           let size = cgSize(fromAccessibilityValue: presentValueByAttributeName[kAXSizeAttribute]) {
            frameInGlobalTopLeftPoints = CGRect(origin: position, size: size)
        } else {
            frameInGlobalTopLeftPoints = nil
        }

        let children = presentValueByAttributeName[kAXVisibleChildrenAttribute] as? [AXUIElement]
            ?? presentValueByAttributeName[kAXChildrenAttribute] as? [AXUIElement]
            ?? []

        return ElementAttributes(
            role: presentValueByAttributeName[kAXRoleAttribute] as? String,
            subrole: presentValueByAttributeName[kAXSubroleAttribute] as? String,
            title: presentValueByAttributeName[kAXTitleAttribute] as? String,
            description: presentValueByAttributeName[kAXDescriptionAttribute] as? String,
            stringValue: presentValueByAttributeName[kAXValueAttribute] as? String,
            frameInGlobalTopLeftPoints: frameInGlobalTopLeftPoints,
            children: children
        )
    }

    private enum AttributeRead {
        case success(AnyObject)
        case failure(AXError)
    }

    private static func copyAttributeValue(_ attributeName: String, of element: AXUIElement) -> AttributeRead {
        var attributeValue: AnyObject?
        let readResult = AXUIElementCopyAttributeValue(element, attributeName as CFString, &attributeValue)
        guard readResult == .success else {
            return .failure(readResult)
        }
        guard let attributeValue else {
            return .failure(AXError.noValue)
        }
        return .success(attributeValue)
    }

    private static func isAccessibilityErrorValue(_ attributeValue: AnyObject) -> Bool {
        CFGetTypeID(attributeValue) == AXValueGetTypeID()
            && AXValueGetType(attributeValue as! AXValue) == .axError
    }

    private static func cgPoint(fromAccessibilityValue accessibilityValue: AnyObject?) -> CGPoint? {
        guard let accessibilityValue, CFGetTypeID(accessibilityValue) == AXValueGetTypeID() else {
            return nil
        }
        var point = CGPoint.zero
        guard AXValueGetValue(accessibilityValue as! AXValue, .cgPoint, &point) else {
            return nil
        }
        return point
    }

    private static func cgSize(fromAccessibilityValue accessibilityValue: AnyObject?) -> CGSize? {
        guard let accessibilityValue, CFGetTypeID(accessibilityValue) == AXValueGetTypeID() else {
            return nil
        }
        var size = CGSize.zero
        guard AXValueGetValue(accessibilityValue as! AXValue, .cgSize, &size) else {
            return nil
        }
        return size
    }
}

// MARK: - Text From Text Recognition

nonisolated enum ScreenAnchorTextRecognition {

    private enum ScreenTextRecognitionResult: Sendable {
        case recognized(screenNumber: Int, candidates: [ScreenAnchorCandidate])
        case failed(screenNumber: Int, errorDescription: String)
    }

    /// Screens are recognized in parallel.
    @concurrent
    static func collectTextCandidates(onScreenCaptures screenCaptures: [CompanionScreenCapture]) async -> ScreenAnchorCandidateCollection {
        let recognitionStartTime = ContinuousClock.now

        let screenResults = await withTaskGroup(of: ScreenTextRecognitionResult.self) { recognitionTasks in
            for screenCapture in screenCaptures {
                recognitionTasks.addTask {
                    recognizeText(onScreenCapture: screenCapture)
                }
            }
            var finishedScreenResults: [ScreenTextRecognitionResult] = []
            for await screenResult in recognitionTasks {
                finishedScreenResults.append(screenResult)
            }
            return finishedScreenResults
        }

        var candidates: [ScreenAnchorCandidate] = []
        var failureDescriptions: [String] = []
        for screenResult in screenResults {
            switch screenResult {
            case .recognized(_, let screenCandidates):
                candidates.append(contentsOf: screenCandidates)
            case .failed(let screenNumber, let errorDescription):
                failureDescriptions.append("screen \(screenNumber) failed: \(errorDescription)")
            }
        }

        let recognitionMilliseconds = wholeMilliseconds(of: ContinuousClock.now - recognitionStartTime)
        let failureSuffix = failureDescriptions.isEmpty ? "" : " (\(failureDescriptions.joined(separator: ", ")))"
        return ScreenAnchorCandidateCollection(
            candidates: candidates,
            description: "from \(screenCaptures.count) screen(s) in \(recognitionMilliseconds) ms\(failureSuffix)"
        )
    }

    private static func recognizeText(onScreenCapture screenCapture: CompanionScreenCapture) -> ScreenTextRecognitionResult {
        let textRequest = VNRecognizeTextRequest()
        textRequest.recognitionLevel = .accurate
        // English first: on a mixed English and Chinese screen it recognized
        // more lines in about 60% of the time the other order took.
        textRequest.recognitionLanguages = ["en-US", "zh-Hans"]
        textRequest.usesLanguageCorrection = true

        do {
            try VNImageRequestHandler(cgImage: screenCapture.pointResolutionImage, options: [:]).perform([textRequest])
        } catch {
            return .failed(screenNumber: screenCapture.screenNumber, errorDescription: error.localizedDescription)
        }

        // Vision boxes are normalized, so a box found in the point-resolution
        // capture maps straight onto the smaller model image.
        let modelImageSizeInPixels = CGSize(
            width: screenCapture.screenshotWidthInPixels,
            height: screenCapture.screenshotHeightInPixels
        )
        let candidates = (textRequest.results ?? []).compactMap { textObservation -> ScreenAnchorCandidate? in
            guard let recognizedText = textObservation.topCandidates(1).first?.string else {
                return nil
            }
            return ScreenAnchorCandidate(
                kind: .text,
                name: recognizedText,
                screenNumber: screenCapture.screenNumber,
                frameInScreenshotPixels: ScreenAnchorFrameConversion.screenshotPixelFrame(
                    forVisionNormalizedBoundingBox: textObservation.boundingBox,
                    screenshotSizeInPixels: modelImageSizeInPixels
                )
            )
        }
        return .recognized(screenNumber: screenCapture.screenNumber, candidates: candidates)
    }
}
