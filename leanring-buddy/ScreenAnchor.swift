//
//  ScreenAnchor.swift
//  leanring-buddy
//
//  Screen anchors are things on screen with an exact frame: controls read
//  from the accessibility tree and lines of text found by text recognition.
//  The request lists them by id so Claude can name the thing it marks
//  instead of guessing its pixel coordinates by eye.
//
//  Everything here is pure logic with no AppKit or SwiftUI dependency, so it
//  also builds in the Swift package that runs the unit tests.
//

import CoreGraphics
import Foundation

nonisolated enum ScreenAnchorKind: Equatable {
    /// An accessibility element. `role` is its raw role, such as "AXButton".
    case control(role: String)
    /// One line of recognized text.
    case text
}

nonisolated struct ScreenAnchor: Equatable {
    /// "a1", "a2", ... unique across screens.
    let id: String
    let kind: ScreenAnchorKind
    let name: String
    /// 1-based, matching the screenshot labels.
    let screenNumber: Int
    /// Top-left origin, in the pixels of that screen's screenshot: the same
    /// space as the coordinates Claude replies with.
    let frameInScreenshotPixels: CGRect
}

/// A control or a line of text found on screen, before the list is filtered,
/// capped and numbered.
nonisolated struct ScreenAnchorCandidate: Equatable {
    let kind: ScreenAnchorKind
    let name: String
    let screenNumber: Int
    let frameInScreenshotPixels: CGRect
}

nonisolated struct ScreenAnchorCursorLocation: Equatable {
    let screenNumber: Int
    let locationInScreenshotPixels: CGPoint
}

// MARK: - Frame Conversion

nonisolated enum ScreenAnchorFrameConversion {

    /// Accessibility frames are in global Quartz points: origin at the
    /// primary display's top-left, y growing downward. Returns the part of
    /// the frame that lies on the screen, in that screen's screenshot pixels,
    /// or nil when the frame does not overlap the screen.
    static func screenshotPixelFrame(
        forAccessibilityFrameInGlobalTopLeftPoints accessibilityFrameInGlobalTopLeftPoints: CGRect,
        screenFrameInGlobalTopLeftPoints: CGRect,
        screenshotSizeInPixels: CGSize
    ) -> CGRect? {
        let partOfFrameOnScreen = accessibilityFrameInGlobalTopLeftPoints.intersection(screenFrameInGlobalTopLeftPoints)
        guard !partOfFrameOnScreen.isEmpty else {
            return nil
        }

        let horizontalPixelsPerPoint = screenshotSizeInPixels.width / screenFrameInGlobalTopLeftPoints.width
        let verticalPixelsPerPoint = screenshotSizeInPixels.height / screenFrameInGlobalTopLeftPoints.height

        return CGRect(
            x: (partOfFrameOnScreen.minX - screenFrameInGlobalTopLeftPoints.minX) * horizontalPixelsPerPoint,
            y: (partOfFrameOnScreen.minY - screenFrameInGlobalTopLeftPoints.minY) * verticalPixelsPerPoint,
            width: partOfFrameOnScreen.width * horizontalPixelsPerPoint,
            height: partOfFrameOnScreen.height * verticalPixelsPerPoint
        )
    }

    /// Vision reports boxes normalized to 0...1 with the origin at the
    /// image's bottom-left. Text recognition runs on the capture the
    /// screenshot is downscaled from, so a normalized box maps straight onto
    /// the screenshot.
    static func screenshotPixelFrame(
        forVisionNormalizedBoundingBox visionNormalizedBoundingBox: CGRect,
        screenshotSizeInPixels: CGSize
    ) -> CGRect {
        CGRect(
            x: visionNormalizedBoundingBox.minX * screenshotSizeInPixels.width,
            y: (1 - visionNormalizedBoundingBox.maxY) * screenshotSizeInPixels.height,
            width: visionNormalizedBoundingBox.width * screenshotSizeInPixels.width,
            height: visionNormalizedBoundingBox.height * screenshotSizeInPixels.height
        )
    }

    /// AppKit points have their origin at the primary display's bottom-left
    /// with y growing upward, so the vertical position is flipped against the
    /// screen's top edge.
    static func screenshotPixelPoint(
        forGlobalAppKitPoint globalAppKitPoint: CGPoint,
        screenFrameInGlobalAppKitPoints: CGRect,
        screenshotSizeInPixels: CGSize
    ) -> CGPoint {
        CGPoint(
            x: (globalAppKitPoint.x - screenFrameInGlobalAppKitPoints.minX)
                * (screenshotSizeInPixels.width / screenFrameInGlobalAppKitPoints.width),
            y: (screenFrameInGlobalAppKitPoints.maxY - globalAppKitPoint.y)
                * (screenshotSizeInPixels.height / screenFrameInGlobalAppKitPoints.height)
        )
    }
}

// MARK: - Choosing Accessibility Elements

nonisolated enum ScreenAnchorAccessibilitySelection {
    static let listedRoles: Set<String> = [
        "AXButton",
        "AXMenuButton",
        "AXPopUpButton",
        "AXCheckBox",
        "AXRadioButton",
        "AXTextField",
        "AXTextArea",
        "AXComboBox",
        "AXSlider",
        "AXIncrementor",
        "AXColorWell",
        "AXDateField",
        "AXTimeField",
        "AXLink",
        "AXDisclosureTriangle",
        "AXMenuBarItem",
        "AXTab",
    ]
    /// Images and static text are mostly decoration and labels; only a named
    /// one gives Claude something to refer to.
    static let rolesListedOnlyWithAName: Set<String> = ["AXImage", "AXStaticText"]
    /// These subroles say more than their role ("AXTextField", "AXRadioButton"),
    /// so the anchor is listed under the subrole.
    static let subrolesListedInsteadOfTheirRole: Set<String> = ["AXSearchField", "AXTabButton"]

    /// The role an element is listed under, or nil when it is not listed.
    static func listedRole(role: String, subrole: String?, name: String) -> String? {
        let isListed = listedRoles.contains(role) || (rolesListedOnlyWithAName.contains(role) && !name.isEmpty)
        guard isListed else {
            return nil
        }
        if let subrole, subrolesListedInsteadOfTheirRole.contains(subrole) {
            return subrole
        }
        return role
    }

    /// The first of title, description and string value that is not blank.
    static func name(title: String?, description: String?, stringValue: String?) -> String {
        let nonBlankName = [title, description, stringValue]
            .compactMap { possibleName in possibleName?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { trimmedName in !trimmedName.isEmpty }
        return nonBlankName ?? ""
    }

    /// The part of the screen where an element's descendants can show: its
    /// window's frame, narrowed by every scroll area on the way down. Web
    /// areas and scroll views report real frames for content scrolled out of
    /// their viewport, so only a scroll area's own frame tells what is seen.
    static func visibleClipForChildren(
        ofElementWithRole role: String?,
        elementFrameInGlobalTopLeftPoints: CGRect?,
        visibleClipOfElementInGlobalTopLeftPoints: CGRect
    ) -> CGRect {
        guard role == "AXScrollArea", let elementFrameInGlobalTopLeftPoints else {
            return visibleClipOfElementInGlobalTopLeftPoints
        }
        return visibleClipOfElementInGlobalTopLeftPoints.intersection(elementFrameInGlobalTopLeftPoints)
    }

    static func isCenterInsideVisibleClip(
        elementFrameInGlobalTopLeftPoints: CGRect,
        visibleClipInGlobalTopLeftPoints: CGRect
    ) -> Bool {
        let elementCenter = CGPoint(x: elementFrameInGlobalTopLeftPoints.midX, y: elementFrameInGlobalTopLeftPoints.midY)
        return visibleClipInGlobalTopLeftPoints.contains(elementCenter)
    }

    /// Whether windows on this layer can hide the frontmost app: normal,
    /// floating and panel windows can. The Dock's layer and those above it
    /// cannot count, because the Dock keeps a transparent window over the
    /// whole screen in front of every app, and the menu bar is above it.
    static func windowLayerCanCoverTheFrontmostApplication(windowLayer: Int, dockWindowLayer: Int) -> Bool {
        windowLayer >= 0 && windowLayer < dockWindowLayer
    }

    /// Whether a point is seen on the frontmost app rather than under another
    /// window: the topmost window containing it must be one of that app's.
    /// A point inside no listed window is not on the app either.
    static func isPointOnFrontmostApplication(
        pointInGlobalTopLeftPoints: CGPoint,
        onScreenWindowsFrontToBack: [ScreenAnchorOnScreenWindow],
        frontmostApplicationProcessIdentifier: Int32
    ) -> Bool {
        let topmostWindowContainingPoint = onScreenWindowsFrontToBack.first { onScreenWindow in
            onScreenWindow.boundsInGlobalTopLeftPoints.contains(pointInGlobalTopLeftPoints)
        }
        return topmostWindowContainingPoint?.ownerProcessIdentifier == frontmostApplicationProcessIdentifier
    }
}

/// A window from the system's on-screen window list, which covers every app.
nonisolated struct ScreenAnchorOnScreenWindow: Equatable {
    let ownerProcessIdentifier: Int32
    /// The same global top-left points as accessibility frames.
    let boundsInGlobalTopLeftPoints: CGRect
}

// MARK: - Building The Anchor List

nonisolated enum ScreenAnchorListBuilder {
    static let minimumFrameSideInPoints: CGFloat = 4
    static let maximumNameCharacterCount = 60
    /// Recognized text this much inside a named control repeats the control's
    /// own name, so listing it would only lengthen the request.
    static let duplicateTextFractionInsideNamedControl: CGFloat = 0.7

    /// Filters, caps and numbers the candidates.
    ///
    /// Candidate frames are in screenshot pixels, so the 4×4-point minimum
    /// needs each screen's screenshot pixels per point. Every screen a
    /// candidate is on must have an entry.
    ///
    /// Over `maximumAnchorCount`, the anchors whose frame center is closest to
    /// the cursor are kept; anchors on other screens than the cursor's count
    /// as farther than any on its screen. Without a cursor location the first
    /// ones in id order are kept.
    ///
    /// Ids go to controls first, then text, each in reading order: by screen,
    /// then top to bottom, then left to right.
    static func anchors(
        fromCandidates candidates: [ScreenAnchorCandidate],
        screenshotPixelsPerPointByScreenNumber: [Int: CGFloat],
        maximumAnchorCount: Int,
        cursorLocation: ScreenAnchorCursorLocation?
    ) -> [ScreenAnchor] {
        let largeEnoughCandidatesWithCleanedNames = candidates
            .map { candidate in
                ScreenAnchorCandidate(
                    kind: candidate.kind,
                    name: cleanedName(candidate.name),
                    screenNumber: candidate.screenNumber,
                    frameInScreenshotPixels: candidate.frameInScreenshotPixels
                )
            }
            .filter { candidate in
                isAtLeastMinimumSize(
                    candidate,
                    screenshotPixelsPerPointByScreenNumber: screenshotPixelsPerPointByScreenNumber
                )
            }

        let controlCandidates = largeEnoughCandidatesWithCleanedNames.filter { candidate in candidate.kind != .text }
        let namedControlCandidates = controlCandidates.filter { candidate in !candidate.name.isEmpty }
        let textCandidates = largeEnoughCandidatesWithCleanedNames.filter { candidate in
            candidate.kind == .text
                && !candidate.name.isEmpty
                && !isMostlyInsideANamedControl(candidate, namedControlCandidates: namedControlCandidates)
        }

        let candidatesInIDOrder = inReadingOrder(controlCandidates) + inReadingOrder(textCandidates)
        let keptCandidatesInIDOrder = candidatesKeptWithinCap(
            candidatesInIDOrder,
            maximumAnchorCount: maximumAnchorCount,
            cursorLocation: cursorLocation
        )

        return keptCandidatesInIDOrder.enumerated().map { candidateIndex, candidate in
            ScreenAnchor(
                id: "a\(candidateIndex + 1)",
                kind: candidate.kind,
                name: candidate.name,
                screenNumber: candidate.screenNumber,
                frameInScreenshotPixels: candidate.frameInScreenshotPixels
            )
        }
    }

    /// Collapses runs of whitespace and line breaks into one space, trims, and
    /// truncates, so one anchor stays one short line in the request.
    static func cleanedName(_ rawName: String) -> String {
        let collapsedName = rawName
            .split(whereSeparator: { character in character.isWhitespace })
            .joined(separator: " ")
        return String(collapsedName.prefix(maximumNameCharacterCount))
            .trimmingCharacters(in: .whitespaces)
    }

    private static func isAtLeastMinimumSize(
        _ candidate: ScreenAnchorCandidate,
        screenshotPixelsPerPointByScreenNumber: [Int: CGFloat]
    ) -> Bool {
        guard let screenshotPixelsPerPoint = screenshotPixelsPerPointByScreenNumber[candidate.screenNumber] else {
            preconditionFailure(
                "A screen anchor candidate is on screen \(candidate.screenNumber), but no screenshot scale was given for it. "
                    + "Pass the pixels per point of every captured screen."
            )
        }
        let minimumFrameSideInPixels = minimumFrameSideInPoints * screenshotPixelsPerPoint
        return candidate.frameInScreenshotPixels.width >= minimumFrameSideInPixels
            && candidate.frameInScreenshotPixels.height >= minimumFrameSideInPixels
    }

    private static func isMostlyInsideANamedControl(
        _ textCandidate: ScreenAnchorCandidate,
        namedControlCandidates: [ScreenAnchorCandidate]
    ) -> Bool {
        let textArea = area(of: textCandidate.frameInScreenshotPixels)
        return namedControlCandidates.contains { controlCandidate in
            guard controlCandidate.screenNumber == textCandidate.screenNumber else {
                return false
            }
            let overlap = textCandidate.frameInScreenshotPixels.intersection(controlCandidate.frameInScreenshotPixels)
            return !overlap.isNull && area(of: overlap) >= duplicateTextFractionInsideNamedControl * textArea
        }
    }

    private static func area(of rect: CGRect) -> CGFloat {
        rect.width * rect.height
    }

    /// The original position breaks ties so equal frames keep a stable order.
    private static func inReadingOrder(_ candidates: [ScreenAnchorCandidate]) -> [ScreenAnchorCandidate] {
        candidates
            .enumerated()
            .sorted { firstEntry, secondEntry in
                let firstFrame = firstEntry.element.frameInScreenshotPixels
                let secondFrame = secondEntry.element.frameInScreenshotPixels
                return (firstEntry.element.screenNumber, firstFrame.minY, firstFrame.minX, firstEntry.offset)
                    < (secondEntry.element.screenNumber, secondFrame.minY, secondFrame.minX, secondEntry.offset)
            }
            .map { entry in entry.element }
    }

    private static func candidatesKeptWithinCap(
        _ candidatesInIDOrder: [ScreenAnchorCandidate],
        maximumAnchorCount: Int,
        cursorLocation: ScreenAnchorCursorLocation?
    ) -> [ScreenAnchorCandidate] {
        guard candidatesInIDOrder.count > maximumAnchorCount else {
            return candidatesInIDOrder
        }
        guard let cursorLocation else {
            return Array(candidatesInIDOrder.prefix(maximumAnchorCount))
        }

        func distanceFromCursor(_ candidate: ScreenAnchorCandidate) -> CGFloat {
            guard candidate.screenNumber == cursorLocation.screenNumber else {
                return .infinity
            }
            let frame = candidate.frameInScreenshotPixels
            return hypot(
                frame.midX - cursorLocation.locationInScreenshotPixels.x,
                frame.midY - cursorLocation.locationInScreenshotPixels.y
            )
        }

        let keptCandidateIndices = candidatesInIDOrder.indices
            .sorted { firstIndex, secondIndex in
                (distanceFromCursor(candidatesInIDOrder[firstIndex]), firstIndex)
                    < (distanceFromCursor(candidatesInIDOrder[secondIndex]), secondIndex)
            }
            .prefix(maximumAnchorCount)
            .sorted()

        return keptCandidateIndices.map { candidateIndex in candidatesInIDOrder[candidateIndex] }
    }
}

// MARK: - Listing Anchors In The Request

nonisolated enum ScreenAnchorRequestListing {

    /// The lines sent after a screenshot's label, or nil when the screen has
    /// no anchors. Numbers are rounded to whole pixels of that screenshot.
    static func elementListing(forScreenNumber screenNumber: Int, anchors: [ScreenAnchor]) -> String? {
        let anchorsOnScreen = anchors.filter { anchor in anchor.screenNumber == screenNumber }
        guard !anchorsOnScreen.isEmpty else {
            return nil
        }

        let headerLine = "elements on screen \(screenNumber) you can target (id, kind, name, x,y,w,h in this image's pixels):"
        let anchorLines = anchorsOnScreen.map { anchor in
            let frame = anchor.frameInScreenshotPixels
            let roundedFrameNumbers = [frame.minX, frame.minY, frame.width, frame.height]
                .map { frameNumber in String(Int(frameNumber.rounded())) }
                .joined(separator: ",")
            return "\(anchor.id) \(readableKindName(for: anchor.kind)) \(jsonStringLiteral(anchor.name)) \(roundedFrameNumbers)"
        }

        return ([headerLine] + anchorLines).joined(separator: "\n")
    }

    /// "AXMenuBarItem" reads as "menu bar item": the model reads plain words
    /// more reliably than accessibility constants.
    static func readableKindName(for kind: ScreenAnchorKind) -> String {
        switch kind {
        case .text:
            return "text"
        case .control(let role):
            let roleWithoutPrefix = role.hasPrefix("AX") ? String(role.dropFirst(2)) : role
            return wordsOfCamelCaseName(roleWithoutPrefix)
                .map { word in word.lowercased() }
                .joined(separator: " ")
        }
    }

    /// A new word starts at an uppercase letter that follows a lowercase one,
    /// or that ends a run of capitals and is followed by a lowercase letter,
    /// so "URLField" splits into "URL" and "Field".
    private static func wordsOfCamelCaseName(_ camelCaseName: String) -> [String] {
        let characters = Array(camelCaseName)
        var words: [String] = []
        var currentWord = ""

        for (characterIndex, character) in characters.enumerated() {
            let previousCharacter: Character? = characterIndex > 0 ? characters[characterIndex - 1] : nil
            let nextCharacter: Character? = characterIndex + 1 < characters.count ? characters[characterIndex + 1] : nil
            let followsLowercase = previousCharacter?.isLowercase == true
            let endsRunOfCapitals = previousCharacter?.isUppercase == true && nextCharacter?.isLowercase == true
            if character.isUppercase && !currentWord.isEmpty && (followsLowercase || endsRunOfCapitals) {
                words.append(currentWord)
                currentWord = ""
            }
            currentWord.append(character)
        }
        if !currentWord.isEmpty {
            words.append(currentWord)
        }
        return words
    }

    private static func jsonStringLiteral(_ text: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        // Encoding a single string cannot fail.
        let encodedText = try! encoder.encode(text)
        return String(decoding: encodedText, as: UTF8.self)
    }
}
