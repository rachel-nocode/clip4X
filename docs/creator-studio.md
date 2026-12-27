# Creator Studio

## Baseline audit

The MIT-licensed Swift 6 package at `f9b5931` targets macOS 14. It has an AppAuth-backed
SwiftUI app, the `clip4x` executable and a shared core. There is no repository AGENTS
file. The original `AppModel` reviews a complete FFmpeg render and copies the selected
file. Its identity includes a source path, size and modification time plus the edit
and options. `ClipPipeline.analyze` extracts audio and runs Whisper before moment
selection. Both the optional CLI rankers and the heuristic receive text. In
`ClipMomentDetector.detect`, an empty list of speech segments ends the search.
Vision samples five frames for *framing* after a candidate already exists.

That makes a quiet on-screen change easy to miss. It also means a local installation
of a coding CLI can affect the old workflow. Quick Clips and the original terminal
commands stay available on macOS. Creator Studio has a separate, local-only entry
point and never resolves a ranker, connects an account, downloads a model or publishes.

## Design and data flow

1. Inspect a local source, record its digest and build a small frame index, filmstrip
   and audio peaks. Scan the entire recording for persistent changes. Compare a pinned
   demo area with its surroundings, penalize switches and returns, then match nearby
   promises. Keep the two sources of evidence separate. Speech is optional.
2. A project stores the source reference, sampled evidence, transcript, notes and
   independently editable cuts. A cut is an ordered list of half-open source ranges on
   a 30 fps editing grid. The same arithmetic drives the playhead, ripple edits, cut
   captions, FFmpeg, chapters and XML. Source time is media-relative from zero.
3. A new project proposes a Short and keeps the complete episode. Edits are reversible.
   A visual observation cannot prove that a feature works. Compare real frames and
   play the recording before choosing or extending a select.
4. Render for review, inspect streams, and bind the file digest to a revision of the
   edit. Approval is explicit and belongs only to that review. Export copies those
   bytes to a new directory, verifies the copy and stages the rest of the package
   before exposing it. There is no outgoing agent, upload or scheduling step.
5. SwiftUI and the Studio command share this core. The native viewer uses AVKit. A
   portable review page travels with the exported media and does not require a server.

## Implementation references

- [Embedding AppKit views in SwiftUI](https://developer.apple.com/documentation/swiftui/nsviewrepresentable)
  and [drag gestures](https://developer.apple.com/documentation/swiftui/draggesture).
- [AVPlayer observation and seeking](https://developer.apple.com/documentation/avfoundation/avplayer)
  and [observer lifetime](https://developer.apple.com/documentation/avfoundation/avplayer/addperiodictimeobserver%28forinterval%3Aqueue%3Ausing%3A%29).
- [Vision region coordinates](https://developer.apple.com/documentation/vision/vnimagebasedrequest/regionofinterest).
- [Apple's FCPXML structure](https://developer.apple.com/documentation/professional-video-applications/creating-fcpxml-documents),
  [media references](https://developer.apple.com/documentation/professional-video-applications/media-rep)
  and [asset clips](https://developer.apple.com/documentation/professional-video-applications/asset-clip).
