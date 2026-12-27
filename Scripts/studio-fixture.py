#!/usr/bin/env python3
"""Generate an original QA recording. No video, fonts, voices or models are downloaded."""
import argparse
import io
import json
import shutil
import subprocess
import tempfile
from functools import lru_cache
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

W, H, FPS, SECONDS = 1600, 900, 5, 60
INK, SOFT, GREEN, CORAL = "#172A30", "#516569", "#176752", "#B54327"
PAPER = "#FBFBF6"
DEMO = "0.075,0.10,0.575,0.80"
FACE = "0.70,0.20,0.25,0.40"
SPEECH = [
    (1.0, 3.7, "I made a small test for the checkout page."),
    (7.0, 10.6, "There are three steps. A cart, an address, and the payment."),
    (15.0, 18.4, "Watch this. I'll run the checks and show which page fails."),
    (33.4, 35.8, "That address field needs a postal code."),
    (41.0, 43.4, "I can open the details and read the error."),
    (50.0, 52.7, "I'm keeping the recording with my test notes."),
]


@lru_cache(None)
def font(size, bold=False):
    family = "DejaVuSans-Bold.ttf" if bold else "DejaVuSans.ttf"
    for path in [family, "/Library/Fonts/Arial.ttf",
                 "/System/Library/Fonts/Supplemental/Arial" + (" Bold" if bold else "") + ".ttf"]:
        try:
            return ImageFont.truetype(path, size)
        except OSError:
            pass
    raise RuntimeError("Install DejaVu Sans or Arial to draw the test pattern.")


def scene(phase, blink):
    image = Image.new("RGB", (W, H), "#10242B")
    draw = ImageDraw.Draw(image)

    def label(x, y, text, size, color=INK, bold=False, anchor="lm"):
        draw.text((x, y), text, font=font(size, bold), fill=color, anchor=anchor)

    def box(x, y, w, h, color, r=12):
        draw.rounded_rectangle((x, y, x+w-1, y+h-1), radius=r, fill=color)

    def circle(x, y, r, color):
        draw.ellipse((x-r, y-r, x+r, y+r), fill=color)

    if phase == "switch":
        # A large change followed by a return to exactly the previous window.
        image.paste("#FFBA37", (0, 0, W, H))
        for x in range(-200, 1700, 250):
            draw.polygon([(x, 0), (x+100, 0), (x-250, H), (x-350, H)], fill="#FFD260")
        box(380, 264, 840, 372, PAPER, 28)
        label(800, 385, "Window switch", 72, INK, True, "mm")
        label(800, 509, "Unrelated fixture window", 38, SOFT, False, "mm")
        return image

    # The large panel and camera tile can be pinned without including app chrome.
    box(120, 90, 920, 720, PAPER, 20)
    box(168, 138, 34, 34, GREEN, 8)
    draw.line([(177, 154), (184, 161), (195, 148)], fill="white", width=4)
    label(222, 155, "Storefront", 31, INK, True)
    label(988, 155, "QA  /  04", 26, SOFT, False, "rm")
    draw.line((168, 208, 988, 208), fill="#D5DCD7", width=2)
    result = phase == "result"
    details = phase == "details"
    state = {"idle": "Ready to check", "progress": "Checking pages", "result": "1 check failed",
             "details": "Address details", "notes": "Test notes"}[phase]
    label(166, 284, state, 68, CORAL if result else INK, True)
    label(170, 359, "Checkout flow   /   Local run", 33, SOFT)
    rows = ["Cart", "Address", "Payment"]
    if details:
        rows = ["Address", "Postal code", "Required field"]
    elif phase == "notes":
        rows = ["Recording", "Error details", "Next run"]
    for i, row in enumerate(rows):
        y = 419 + i*101
        failed = result and i == 1
        fg = CORAL if failed else GREEN if result else SOFT
        box(168, y, 824, 87, "#FFE3D4" if failed else "#DFEFE8" if result else "#E9EFEC", 12)
        circle(216, y+43, 19, fg)
        if failed:
            label(216, y+43, "!", 27, "white", True, "mm")
        elif result:
            draw.line([(206, y+43), (213, y+50), (226, y+35)], fill="white", width=4)
        else:
            label(216, y+43, str(i+1), 21, PAPER, True, "mm")
        label(260, y+43, row, 35, INK, True)
        status = ("Failed" if failed else "Passed") if result else ("Running" if phase == "progress" else "—")
        label(954, y+43, status, 34, fg, True, "rm")
    box(168, 752, 824, 7, "#DCE3DF", 3)
    box(168, 752, 824 if result else 472 if phase == "progress" else 68, 7, CORAL if result else GREEN, 3)

    # A simple original geometric test avatar. No real person is depicted.
    tile = Image.new("RGB", (400, 360), "#BED7C7")
    a = ImageDraw.Draw(tile)
    a.ellipse((42, 27, 358, 342), fill="#D3E4D9")
    a.ellipse((93, 28, 301, 275), fill="#272B31")
    a.rounded_rectangle((98, 114, 294, 295), radius=54, fill="#272B31")
    a.ellipse((37, 258, 363, 477), fill="#295B52")
    a.rounded_rectangle((166, 195, 234, 297), radius=31, fill="#CE8765")
    a.ellipse((120, 64, 279, 246), fill="#F6B68C")
    a.pieslice((97, 39, 240, 139), 189, 354, fill="#272B31")
    a.polygon([(105, 90), (118, 157), (210, 78), (246, 84), (277, 147), (288, 100),
               (267, 67), (217, 43), (154, 55)], fill="#272B31")
    for x in (163, 237):
        a.ellipse((x-31, 128, x+31, 181), outline="#273E41", width=5)
        if blink:
            a.line((x-6, 154, x+6, 154), fill="#252638", width=3)
        else:
            a.ellipse((x-4, 149, x+4, 160), fill="#252638")
    a.line((193, 149, 207, 149), fill="#273E41", width=5)
    a.arc((179, 182, 221, 210), 12, 168, fill="#873C30", width=4)
    a.arc((146, 217, 254, 318), 10, 170, fill="#8FC2AB", width=6)
    image.paste(tile, (1120, 180))
    circle(1132, 600, 9, "#88D6AD")
    label(1158, 600, "Fixture camera", 29, "#E0EFE6", True)
    label(1120, 654, "Synthetic demo", 26, "#A8C1BC")
    label(1120, 697, "Local QA recording", 26, "#A8C1BC")
    return image


def phase(t):
    if 21 <= t < 21.8:
        return "switch"
    if 26.6 <= t < 28:
        return "progress"
    if 28 <= t < 31.2:
        return "result"
    if 39 <= t < 44:
        return "details"
    if 49 <= t:
        return "notes"
    return "idle"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--silent", action="store_true", help="Video only, with a separate labeled fixture transcript")
    output = parser.parse_args()
    folder = output.folder.resolve()
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / "storefront.mp4"
    transcript = folder / "fixture.json"
    if path.exists() or transcript.exists():
        parser.error("Choose a new fixture folder.")
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        parser.error("Install ffmpeg.")
    available = subprocess.check_output([ffmpeg, "-hide_banner", "-filters"], text=True)
    spoken = not output.silent and " flite " in available
    with tempfile.TemporaryDirectory() as tmp:
        args = [ffmpeg, "-v", "error", "-n", "-f", "image2pipe", "-framerate", str(FPS), "-i", "-"]
        if spoken:
            graph = []
            for i, (start, end, text) in enumerate(SPEECH):
                Path(tmp, f"s{i}.txt").write_text(text, encoding="utf-8")
                graph.append(f"flite=textfile=s{i}.txt:voice=slt,aresample=48000,asetpts=N/SR/TB,"
                             f"atrim=end={end-start},adelay={int(start*1000)}:all=1[s{i}]")
            sources = "".join(f"[s{i}]" for i in range(len(SPEECH)))
            graph.append(sources + f"amix=inputs={len(SPEECH)}:normalize=0,apad=whole_dur={SECONDS},asetpts=N/SR/TB[a]")
            args += ["-filter_complex", ";".join(graph), "-map", "0:v", "-map", "[a]", "-c:a", "aac"]
        args += ["-vf", "fps=30,format=yuv420p", "-c:v", "libx264", "-preset", "veryfast",
                 "-crf", "17", "-t", str(SECONDS), "-movflags", "+faststart", str(path)]
        frames = {}
        with subprocess.Popen(args, cwd=tmp, stdin=subprocess.PIPE) as enc:
            for i in range(SECONDS*FPS):
                name = phase(i/FPS)
                key = name, i % 19 == 0
                if key not in frames:
                    frames[key] = scene(*key)
                frame = frames[key].copy()
                if name != "switch":
                    x = int(670 + 74 * abs(1 - (i % 35)/17.5))
                    y = 477 + int(80 * abs(1 - (i % 40)/20))
                    ImageDraw.Draw(frame).polygon([(x, y), (x, y+31), (x+9, y+24), (x+16, y+36),
                                                   (x+22, y+32), (x+15, y+20), (x+29, y+19)],
                                                  fill=INK, outline="white", width=2)
                data = io.BytesIO()
                frame.save(data, format="PNG", compress_level=1)
                enc.stdin.write(data.getvalue())
            enc.stdin.close()
            if enc.wait():
                raise SystemExit("Fixture render failed.")
    transcript.write_text(json.dumps({
        "fixture": "Synthetic transcript for a synthetic recording. No human speaker.",
        "audio": "FFmpeg flite synthetic voice" if spoken else "No audio. Transcript is a test input.",
        "segments": [dict(start=s, end=e, text=t) for s, e, t in SPEECH],
    }, indent=2) + "\n", encoding="utf-8")
    print(path, transcript, f"--demo {DEMO} --face {FACE}", "synthetic voice" if spoken else "silent", sep="\n")


if __name__ == "__main__":
    main()
