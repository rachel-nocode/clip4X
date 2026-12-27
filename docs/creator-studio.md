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
   At fractional source rates a picture can start just before its edit tick. For
   renders, framing proofs and extracted stills, Studio seeks up to one second
   earlier, maps video onto the editing grid and then trims. It trims the matching
   audio at 1,600 samples per tick on a 48 kHz clock.
3. A new project proposes a Short when there is evidence and a horizontal episode.
   The episode can omit tightly bounded silent switches that return to the same screen.
   The original recording is untouched. Reset the timeline to keep every frame.
   A visual observation cannot prove that a feature works. Compare real frames and
   play the recording before choosing or extending a select.
4. Render for review, inspect streams, and bind the file digest to a revision of the
   edit. Approval is explicit and belongs only to that review. Export copies those
   bytes to a new directory, verifies the copy and stages the rest of the package
   before exposing it. There is no outgoing agent, upload or scheduling step.
5. SwiftUI and the Studio command share this core. The native viewer uses AVKit. A
   portable review page travels with the exported media and does not require a server.

## Edit an episode

Drop one local recording into the macOS window or choose **Import**. Use video with
square pixels, a duration from 0.2 seconds to 24 hours and a format supported by the
local decoder. H.264 and AAC in MP4 are a useful starting point for AVFoundation.
Projects are folders in **~/Movies/Clip4X Studio**. Each contains an atomic studio.json,
local comparison frames, a filmstrip, a small monochrome screen index and any rendered
reviews. The project refers to the original file in place. Keep that file available.
**Open project** reads the folder. **Episodes** lists recent folders. Removing a
recent entry leaves the files alone.

| Workspace | Action |
| --- | --- |
| Source | Scrub the original, step through frames, or mark an in and an out. The displayed out time is the exclusive boundary immediately after the marked frame. |
| Selects | Click a suggestion and check the real screen before and after the sampled change. Compare ambiguous candidates. Click a quote to hear the original passage. |
| Edit inspector | Pin the exact demo area and an optional separate face. Add a local transcript, choose the canvas, framing and captions, then preview the current timeline frame. |
| Timelines | Make a Short from a select or marked range. Append a range, replace a cut, trim with the jade handles or numeric source times, reorder, split, or ripple-delete a clip. |
| Assembly | Play the ordered edit with original framing. The transport shows source time while inspecting Source and edit time in Assembly and Review. |
| Notes | Add notes at source frames. A note follows that source frame through reordering and repeats. Excluded footage has no chapter in the finished edit. |
| Episode | Set a poster, review the suggested copy, inspect proposed window cuts, restore the complete source or enter an exact HTTPS link and maker credit you have verified yourself. |
| Review | Render the entire edit, watch the output and approve that file. Changes to the edit remove its approval. Shared metadata, notes and rescans clear all affected reviews. |

Adding pins or timing data refreshes the selects. It preserves the edit list, so choose
**New Short** or **Use in cut** to take a new suggestion. Select **Demo + face** and
enable captions for an existing cut if you want to adopt newly available options.
If there is no compelling visual moment, create a Short manually with source marks.
The editor never needs a generated voice, music, a title card or an account.

| Shortcut | Action |
| --- | --- |
| ⌘I, ⌘O | Import a recording, open a project |
| Space, ←, → | Play or pause, step back or forward one edit frame |
| [ and ] | Jump to the previous or next edit |
| I, O, E | Mark source in, mark source out, append marked range |
| ⌘B | Split at the playhead with at least six frames on each side |
| ⌥←, ⌥→ | Move the selected clip earlier or later |
| ⌘Z, ⇧⌘Z | Undo or redo a timeline edit within the session |
| ⌘R | Render a new review or reopen the current one |

## Local terminal workflow

Build with Swift 6. Use a fresh folder for the project, a separate export destination
and an original video that you are authorized to edit. These commands use a recording
with the demo on the left and camera on the right. Adapt the normalized coordinates
to your own recording. Their origin is at the top left.

~~~sh
swift build -c release --product clip4x
studio=.build/release/clip4x
project="$HOME/Movies/Clip4X Studio/My demo"
"$studio" studio create "$project" "$HOME/Movies/My demo.mp4" \
  --demo 0.075,0.10,0.575,0.80 --face 0.70,0.20,0.25,0.40 \
  --title "My demo"
"$studio" studio show "$project"
~~~

Omit the pins to start with the full source. Add **--no-ocr** to skip text recognition.
For speech, use **--transcript** with an array of timed segments or a JSON object
containing a segments array. Each segment needs start, end and text. Optional words
have word, start and end fields. Times are source seconds. Without word timestamps,
caption timing is approximate. Use **--model** with a trusted, already installed English
Whisper .pt file and the local whisper executable to transcribe instead. Studio never
selects or downloads a model for you.

~~~sh
"$studio" studio rescan "$project" --transcript "$HOME/Movies/My demo.json" --ocr on
"$studio" studio show "$project" --json
"$studio" studio edit "$project" --new-short 0 --name "The result"
~~~

Indices in the terminal start at zero. Get the actual indices and time ranges from
**show**. An episode without selects starts with one horizontal cut. You can still
create a vertical cut with **edit --short IN,OUT**. The following example edits cut
zero on a recording of at least 32 seconds. Edits apply in order and commit together.

~~~sh
"$studio" studio edit "$project" --cut 0 --restore source \
  --trim 0,14.933333,18.6 --range 26.1,31.2 --poster 28.6 \
  --canvas vertical --layout pair --captions on --note "28.6,Check the result"
"$studio" studio outline "$project" --cut 0
"$studio" studio preview "$project" --cut 0 --at 1.6 --out "$project/frame.png"
"$studio" studio review "$project" --cut 0
~~~

Play the MP4 named by **review** in a local player. Confirm the voice, spelling, timing,
framing, privacy and poster for the entire edit. Only after that check, pass its exact
review ID to **approve**. The CLI records your explicit decision and cannot tell whether
you watched the video. The window also checks that playback of the current review began.

~~~sh
"$studio" studio approve "$project" --cut 0 --review "$REVIEW_ID"
"$studio" studio package "$project" --cut 0 --out "$HOME/Movies/Approved"
~~~

Use **--all** in place of **--cut 0** after approving every timeline. Run **studio help**
for the full command list. Use **--confirmed-url** and **--confirmed-maker** only for
an exact user-verified credit. URL syntax is checked locally. No site is visited.

## What the evidence means

- A full-source FFmpeg pass samples 96 × 54 brightness frames at 5 Hz. A local change
  can become a select without speech. The timecode is the sampled frame on the 30 fps
  editing grid. Onset can fall between samples. Step through the original to refine it.
- A change must settle for at least 1.6 seconds to count as held. The search measures
  holds up to four seconds. It penalizes broad switches, reappearing screens and short
  flashes, and gives a modest preference to a transition followed by a steady screen.
  Similar candidates stay marked for comparison. These scores order review, with no
  claim about the meaning, quality or likely reach of a clip.
- When enabled, Vision on macOS or an installed Tesseract on Linux checks a small
  shortlist. New text must appear in two later observations and be absent before.
  Treat it as a clue. OCR text is never a source for social claims or credits.
- A nearby English promise can add an earlier source range. Studio can close a long
  gap with no transcript between those ranges. Missing transcript words can still
  hide real speech. Listen across both sides of every join. Silence in the full
  episode is handled separately. Only brief round trips with measured quiet audio,
  no linked speech and a restored image qualify for a proposed omission.
- A rescan verifies the source digest before reusing the local screen samples,
  about 93 MB per hour. Remove the screen.gray file to reclaim that cache.
  A missing or altered index is regenerated. Raw audio samples and OCR scratch
  files are temporary. Keep project folders private. They can include unedited frames,
  text and superseded reviews even after a cut or pin changes.

## Delivery and boundaries

The approved MP4s are copied byte for byte after checking source, edit and video
SHA-256 identities, stream timing, dimensions, codecs and frame count. Undoing an
edit never reinstates an old approval. A changed project revision stops stale writes.
Each export is staged and checked before its new directory becomes visible.

Unpack the entire folder and keep **review.html** next to the cut folders. It is a
read-only browser companion with both clocks, the actual exported video, measured
waveform, chapters, frame comparisons and copy. There is no web service. If local
HTML playback is restricted, open each **approved.mp4** directly. **episode.md**
and **episode.json** contain source ranges, notes, title options, a suggested caption
and supplied credits. Quotes come from one whole included transcript segment.
The PNG poster, comparisons and review strip come from the approved output.

**timeline.fcpxml** describes the original-media edits and source markers in FCPXML
1.10. It includes an absolute local source URL, which can reveal your folder names.
Keep the package private until you check those details. The file references original
media and may need relinking. Framing, caption styling and compositing live in the
approved movie. A valid DTD does not establish successful Final Cut import or exact
frame alignment on variable-rate originals.

**Local task drafts** prepares selectable instructions for editing, QA and packaging.
There is no agent invocation, clipboard monitoring, account connection, upload,
release or background job in this workflow.

## Implementation references

- [Embedding AppKit views in SwiftUI](https://developer.apple.com/documentation/swiftui/nsviewrepresentable)
  and [drag gestures](https://developer.apple.com/documentation/swiftui/draggesture).
- [AVPlayer observation and seeking](https://developer.apple.com/documentation/avfoundation/avplayer)
  and [observer lifetime](https://developer.apple.com/documentation/avfoundation/avplayer/addperiodictimeobserver%28forinterval%3Aqueue%3Ausing%3A%29).
- [Vision region coordinates](https://developer.apple.com/documentation/vision/vnimagebasedrequest/regionofinterest).
- [AVPlayerView gravity](https://developer.apple.com/documentation/avkit/avplayerview/videogravity),
  [track insertion](https://developer.apple.com/documentation/avfoundation/avmutablecompositiontrack/inserttimerange%28_%3Aof%3Aat%3A%29)
  and [time-range intersection](https://developer.apple.com/documentation/coremedia/cmtimerange/intersection%28_%3A%29).
- [Local FFmpeg filters](https://ffmpeg.org/ffmpeg-filters.html) and
  [Homebrew ffmpeg-full](https://formulae.brew.sh/formula/ffmpeg-full).
- [Apple's FCPXML structure](https://developer.apple.com/documentation/professional-video-applications/creating-fcpxml-documents),
  [media references](https://developer.apple.com/documentation/professional-video-applications/media-rep)
  and [asset clips](https://developer.apple.com/documentation/professional-video-applications/asset-clip).
