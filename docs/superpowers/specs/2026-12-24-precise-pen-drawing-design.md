# Precise, pen-like screen drawing

## Intent

Clicky draws on the screen while it speaks, but the marks miss their targets and all look the same. The model sees the screen shrunk to a 1280-pixel JPEG and guesses pixel coordinates by eye; nothing checks a guess against what is really on screen. And although seven kinds of marks exist, the prompt steers the model to boxes and circles, all drawn in one blue at one thickness with perfect geometry.

This change makes a mark land on the real outline of the thing it names, makes the model pick the mark by what the user needs to do, and makes the marks look drawn by a pen.

## Goals

- A mark on a control or a piece of text lands on that control's or text's real frame, not on the model's estimate of it.
- The model chooses the mark by intent: underline text, circle a small control, box a region, dim everything but one area, arrow plus tag for a movement, numbered badges for steps.
- Marks look hand-drawn: slightly uneven strokes, circles that overshoot their start, and two tones: an accent for the thing to act on and a quieter tone for context.

## Non-goals

- Marks that follow scrolling or window movement after they are drawn.
- Turning on accessibility for Chrome or Electron web content (`AXManualAccessibility`). Text recognition covers text on web pages.
- A second model request to refine coordinates (zoom-in pass). It doubles latency and would put the drawing behind the speech.
- Changing the Worker.

## Anti-goals

- A mark drawn on the wrong element because a guess was "snapped" to whatever was nearby. Snapping happens only when the model names an element.
- An answer that starts noticeably later. Collecting elements must stay within a fixed time budget.

## Constraints

- All API keys stay on the Worker; the app talks only to the Worker.
- `xcodebuild` must not be run from the terminal.
- The app already asks for Accessibility permission (`WindowPositionManager`) and Screen Recording permission.
- Claude downsamples large images, so sending a bigger screenshot buys little; precision has to come from real frames.

## Approaches

| Approach | Precision | Cost | Picked |
|---|---|---|---|
| Name real elements: the app sends a numbered list of on-screen elements with exact frames (accessibility + text recognition) and the model targets them by id | Exact for anything in the list | A longer request; ~0.1–0.6 s to collect | Yes |
| Zoom-in second pass: the model gives a rough spot, the app crops a high-resolution region and asks again | Good, not exact | A second model round trip per shape; drawing lags the speech | No |
| Snap guesses: keep coordinates and move each mark to the nearest real element | Exact when the nearest element is the right one | Silently marks the wrong element when it is not | No (anti-goal) |

The approach was chosen in conversation with the user. Guessed coordinates remain for things with no real frame, such as part of an image.

## Design

### 1. Screen anchors

When the user releases the hotkey, Clicky captures every screen as today and, in parallel, collects **anchors**: things on screen with an exact frame.

```swift
struct ScreenAnchor {
    let id: String              // "a1", "a2", ... unique across screens
    let kind: ScreenAnchorKind  // .control(role: String) or .text
    let name: String            // title, description or value; recognized text for .text
    let screenNumber: Int       // 1-based, matching the screenshot labels
    let frameInScreenshotPixels: CGRect  // top-left origin, same space as model coordinates
}
```

- **Controls** come from the accessibility tree of the frontmost app (not Clicky): its menu bar items and the elements of its on-screen windows whose role is a control (button, menu button, pop-up, checkbox, radio button, text field, search field, combo box, slider, tab, link, disclosure triangle, menu bar item), plus images and static text that carry a name. An element is kept when its frame is at least 4×4 points and intersects both its window and a screen. The walk has a time budget (300 ms) and an element cap; each attribute read has a short messaging timeout.
- **Text** comes from Vision text recognition (`VNRecognizeTextRequest`, accurate, English and Simplified Chinese) on each screen's capture at point resolution (2560×1440 for a 2560-point-wide screen). The image sent to the model is downscaled from that capture, so both share one coordinate mapping. One anchor per recognized line.
- A text anchor mostly inside (≥ 70 % of its area) a named control is dropped as a duplicate.
- The list is capped at 250 anchors. Over the cap, anchors closest to the cursor are kept.
- Conversion of frames into screenshot pixels is pure: accessibility frames are global top-left points, Vision boxes are normalized bottom-left; both map into each screenshot's top-left pixel space.

### 2. Request

After each screenshot's label, the request lists that screen's anchors, one per line:

```
elements on screen 1 you can target (id, kind, name, x,y,w,h in this image's pixels):
a1 button "Commit" 285,4,40,14
a7 text "Source Control" 260,4,90,14
```

### 3. Reply protocol

Every shape that marks a thing takes `"target":"<anchor id>"` instead of coordinates. Coordinates remain valid when the thing has no anchor. A shape with a target needs no `screen`; the anchor carries it.

| Shape | Marks | Target or geometry |
|---|---|---|
| `point` | flies the cursor to the one thing to click | `target` or `at` |
| `ring` | a small control | `target` or `center`+`radius` |
| `highlight` | a panel, block or group | `target` or `rect` |
| `underline` (new) | a word, phrase or line of text | `target` or `rect` |
| `spotlight` (new) | the one area that matters on a busy screen; dims everything else | `target` or `rect` |
| `badge` (new) | step number N beside a target | `number` + (`target` or `at`) |
| `arrow` | a movement or flow | `from`, `to`: each `[x,y]` or an anchor id |
| `label` | a short name beside a target or at a spot | `text` + (`target` or `at`) |
| `line`, `polygon` | paths with no real outline | `points` |

Every shape takes an optional `"tone"`: `"accent"` (default) for the thing to act on, `"context"` for things named only for orientation.

Decoding resolves targets right away: a segment's shapes reach the rest of the pipeline as pixel geometry with a screen number, exactly as coordinate shapes do today. An unknown anchor id rejects the line, the same way an unknown screen number does today.

### 4. Resolved shape model

```swift
struct DrawingShape {
    let geometry: DrawingShapeGeometry
    let screenNumber: Int?      // nil: the cursor's screen
    let tone: DrawingTone       // .accent, .context
}

enum DrawingShapeGeometry {
    case point(at: CGPoint, label: String)
    case ring(around: CGRect)            // legacy center+radius becomes its bounding square
    case highlight(rect: CGRect)
    case underline(rect: CGRect)
    case spotlight(rect: CGRect)
    case badge(number: Int, placement: DrawingPlacement)
    case arrow(from: CGPoint, to: CGPoint)
    case line(points: [CGPoint])
    case polygon(points: [CGPoint])
    case label(text: String, placement: DrawingPlacement)
}

enum DrawingPlacement {
    case at(CGPoint)        // centered on a spot
    case beside(CGRect)     // next to a frame; the overlay picks the side that fits
}
```

An arrow that ends on an anchor stops at the edge of the anchor's frame, so its head does not cover the target. `ScreenshotDisplayGeometry.placed` maps the new cases into overlay points as it does the old ones, and the tone travels with the shape onto the overlay.

### 5. Pen-like rendering

- Every overlay stroke is built by pure path functions seeded from the shape's id, so a shape keeps its look across redraws and tests can pin the output.
- `ring`: an ellipse around the frame with padding, a slight tilt and radius variation, swept about 1.1 turns so the end overshoots the start.
- `highlight`: a rounded rectangle with small corner jitter whose stroke overlaps its start.
- `underline`: a gently curved stroke just under the text, slightly wider than it.
- `arrow`: a bowed shaft and a two-stroke head.
- `line`, `polygon`: the given points with a small jitter.
- `spotlight`: a dim layer over the whole screen with a rounded cutout around the frame; it fades in instead of stroking on.
- `badge`: a filled circle with the step number.
- Accent tone is the cursor blue at the current width; context tone is a translucent white at a thinner width. Both keep the dark halo.
- The stroke-on animation and the fade-out at the end of an answer are unchanged.

### 6. Prompt

The drawing section is rewritten around intent: which mark fits which need, always targeting a listed element when the thing is in the list, coordinates only for unlisted things, at most one spotlight per answer, badges numbered in speaking order, context tone for orientation marks. Every example decodes against a fixed anchor list in the tests.

## Verification

- Unit tests (Swift package): decoding of every new shape and target form; unknown ids and screens rejected; anchor frame conversion for both sources; duplicate removal and the cap; arrow edge clipping; deterministic hand-drawn paths that stay within a tolerance of the ideal shape; every prompt example decodes.
- Real app: on real windows (not the lock screen), a fixed set of "where is …" and "how do I …" questions, run once on the build before this change and once after. A hit is a mark whose resolved frame matches the ground-truth element frame read through accessibility. Record the mark kinds used and the time spent collecting anchors.

## Left to the builder

Exact paddings, jitter amplitudes, the dim level, colors within the existing design tokens, and the precise role list, within the rules above.
