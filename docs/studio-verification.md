# Creator Studio verification

## Reproduce the portable check

Run from the repository root with Swift 6, Python 3, Pillow, FFmpeg and ffprobe.
The media checks use libx264, AAC and libass. A build with the flite filter adds
synthetic speech. Without flite the generated recording is silent and the JSON
is explicitly labeled as a test transcript. Tesseract is optional on Linux.
The scripts use a new temporary directory for every run. They accept no original
footage or existing project for approval.

~~~sh
swift test -c release
swift build -c release --product clip4x
swift run -c release clip4x -- studio help
python3 Scripts/studio-check.py
~~~

The last command prints the new package path and leaves the checked source, project,
proof frame and **checks.json** alongside the export. The script issues test-only
approvals on its own newly generated fixture after media checks. It never connects
an account, downloads footage, contacts a coding provider or publishes.

For DTD validation, provide the local XML DTD text from
[Apple's FCPXML 1.10 definition](https://developer.apple.com/documentation/professional-video-applications/document-type-definition)
and install lxml in the test environment. The browser check uses Python Playwright
and an H.264-capable Chromium. It routes requests to the package in memory with
the browser offline and runs no server.

~~~sh
python3 Scripts/studio-check.py --dtd /path/to/fcp-1.10.dtd
python3 Scripts/studio-review-check.py "$PACKAGE" --screens "$SCREENSHOT_FOLDER"
~~~

Use the path printed by the first command for **PACKAGE**. Supply **--chromium**
with a local executable path if Chromium is outside the usual search path.
To make a recording for interactive inspection without any automatic test approval,
run **python3 Scripts/studio-fixture.py /path/to/new/fixture**. It prints the
corresponding demo and face coordinates. Use **--silent** to omit synthesized speech.

## What ran

The portable release check used Swift 6.1.3 on x86-64 Linux with FFmpeg and ffprobe
7.1.5, Tesseract 5.5 and Chromium 156. The Linux package builds the Studio CLI and
shared portable components. It excludes Apple-only and publishing targets.
The original macOS package retains those targets and its AppAuth dependency.

| Check | Observed result |
| --- | --- |
| Swift debug and release tests | 63 passed in each configuration. All 62 previous tests remain, plus fractional splice undo and redo. |
| Generated recording | 60 seconds at 1600 × 900 with an original test interface, illustrated face, synthetic speech and explicitly labeled transcript |
| Quiet visual result | The held change at 00:00:28:00 placed first with no audio, no transcript and no OCR. It remained marked for comparison. |
| Linked evidence | The transcript promise at 00:00:15:00 linked to the change held for 3.2 seconds. The 0.8-second full-window distraction at 00:00:21:00 ranked below it. |
| Before and after | Source 00:00:27:18 and 00:00:28:18. New OCR lines included the failed check. These observations are fixture-specific. |
| Vertical edit | 263 frames, 1080 × 1920. The source ranges were [448, 558) and [783, 936). |
| Horizontal edit | 1,764 frames, 1920 × 1080. The source ranges were [0, 624) and [660, 1800). |
| Stream and frame checks | Both H.264/AAC edits decoded completely. The PNG posters matched decoded pixels at the chosen edit frames. At 390 px the caption lane had text during speech and cleared for the quiet result. |
| Challenging media | A 30000/1001 fps input with a six-second audio track produced 289 frames across ten clips. No automatic omission was proposed beyond measured audio. The independent silent render had no audio stream. |
| Fractional splice | All 137 picture IDs and their presentation times matched in each order. Both approved exports were byte-identical to the reviewed MP4s. |
| Edits and storage | Invalid ranges left the project intact. A second writer could not overwrite a newer revision. Rebasing an analysis on verified samples preserved cuts. A damaged cache was regenerated. |
| Review and export | Wrong review IDs, unapproved cuts, altered bytes, a changed source and changed settings failed their gates. The two approved exports matched their renders byte for byte. Pre-render outlines matched the final package. |
| Interchange | XML media references, ranges, offsets and markers matched the fixture. Both projects passed Apple's 1.10 DTD. |
| Portable reviewer | Playback, stepping, evidence seeks, the transcript quote jump, zoom and cut switching passed in an offline browser at widths from 320 through 1,440 px. |

The synthetic example demonstrates a single test scenario. Its ordering and OCR
are not a measured success rate on real recordings. Hashes of fresh renders can
vary by encoder, fonts and platform. Compare each export to its own approved file.

## Fractional splice regression

Run **python3 Scripts/studio-check.py --fractional-only** after building the
release CLI. This check also runs in the full suite. It found a seek error in
the earlier renderer. Output frames 72 and 73 both showed source picture 571.
The renderer skipped 570 even though the duration and frame count were correct.
Seeking before the in point and trimming after rate conversion fixed the cut.

The test generates 670 uniquely numbered pictures at 30000/1001 fps and original
48 kHz test tones. It decodes the source markers and verifies both frequencies
before editing. A contains source pictures 67–138 and B contains 570–634,
inclusive. The edit clock is 30 fps, so those ranges become [67, 139) and
[571, 636). The magenta gap covers all 431 intervening pictures. It carries a
distinct label, a transcript entry and a 3 kHz tone. Picture 588 in B starts
the retained 1 kHz tone and the caption **CUE TWO**.

| Order | Picture IDs at the join | Caption interval in seconds | Visible frames | 48 kHz onset, expected / observed |
| --- | --- | --- | --- | --- |
| A then B | 137, 138, 570, 571 | 2.986–3.467 | 90–104 | 143341 / 143343 |
| B then A | 633, 634, 67, 68 | 0.586–1.067 | 18–32 | 28141 / 28143 |

The check reads every encoded picture without resampling, validates every PTS,
and matches the B in-point preview and poster to pictures 570 and 588. Only
the expected caption lane frames lit up. Tesseract read **CUE TWO** in both
renders. The SRT, episode text, JSON and XML contained no gap label. The cue
edges were within 1 ms after AAC encoding. The peak 3 kHz projection stayed
below 120 against a rejection threshold of 200 and a retained peak above 12000.
No signal above the silence limit appeared outside the retained cue and its
10 ms guard on either side.

The CLI rejected packaging immediately after reordering. Each new approval
used its own review ID and checked the copied bytes and SHA-256. An inverse
move restored the edit without restoring approval. The Swift history test
separately exercises undo and redo. **checks.json** records both full picture
sequences, caption frames, audio measurements, receipt IDs and approved digests.

## Native checks still required

All Swift sources were parsed for an arm64 macOS 14 target. The Linux environment
has no Apple SDK or Final Cut. It cannot type-check SwiftUI, run AVFoundation,
exercise Vision or confirm Final Cut import. Direct file URL navigation was
restricted in the managed browser. The offline browser tests exercised the HTML
and real MP4 bytes through in-memory routing. Browser images show that reviewer.

On a Mac, use this feature branch in its own checkout. Leave the revival baseline
and its separate verification schedule alone.

1. Run **swift test**, **swift build -c release**, **swift run Clip4X** and
   **swift run clip4x -- help**. Verify Studio launches first and Quick Clips opens
   from Projects without requiring any account action.
2. Import the generated fixture. Validate Vision output independently. Pin the demo
   and face, attach the supplied JSON, and create a new Short. Confirm source
   and edit clocks, in/out marks, trim handles, waveform, reordering, split,
   undo, keyboard shortcuts and playback across a join.
3. Check word layout on a narrow display, pin alignment on rotated phone footage,
   playback of edited audio with gaps, the last frame and both canvas sizes.
   Test Whisper separately with a trusted installed model if available.
4. Render, watch, approve and export. Close and reopen the project. Change a pin,
   note or caption setting and confirm the previous approval disappears. Check a
   copied file against its original with **cmp**. Do not post.
5. Try opening the unpacked review page directly in a local browser. Import the
   FCPXML into a disposable Final Cut library, relink the synthetic recording if
   needed and verify starts, durations and notes against the source. Framing and
   burned subtitles are present in the MP4s only.
