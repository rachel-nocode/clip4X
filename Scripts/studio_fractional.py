"""One real splice at 30000/1001. Used by studio-check.py with fresh, synthetic media."""
import array
import hashlib
import json
import math
import shutil
import subprocess
import sys
from fractions import Fraction
from pathlib import Path

from PIL import Image, ImageDraw

# Native source picture IDs. Both source times are expressed to the CLI in
# seconds, then land on opposite sides of a half-frame of accumulated drift.
FPS = Fraction(30000, 1001)
A, B = range(67, 139), range(570, 635)
GAP = range(A.stop, B.start)
N = 670
SR = 48000
FORBIDDEN, CUE = 310, 588
LABEL = "CUE TWO"
OMIT = "FORBIDDEN GAP"
COLORS = {"A": (25, 146, 96), "B": (31, 84, 200), OMIT: (215, 23, 178), "Outside": (158, 99, 24)}


def time_at(n):
    return n / FPS


def source_kind(n):
    return "A" if n in A else "B" if n in B else OMIT if n in GAP else "Outside"


def generate(folder, ffmpeg):
    # A separate word, colour and ten-bit number are part of the picture.
    # The entire excluded interval, including both adjacent frames, is magenta.
    raw, sound = folder/"frames.rgb", folder/"signals.pcm"
    video, transcript = folder/"fractional.mov", folder/"markers.json"
    with raw.open("xb") as file:
        for number in range(N):
            kind = source_kind(number)
            image = Image.new("RGB", (160, 160), COLORS[kind])
            draw = ImageDraw.Draw(image)
            for i, bit in enumerate(f"{number:010b}"):
                x = 12 + i*14
                draw.rectangle((x, 16, x+11, 44), fill="white" if bit == "1" else "black")
            draw.text((12, 70), f"{kind}  {number:03d}", fill="white")
            file.write(image.tobytes())
    signal = array.array("h", [0]) * round(time_at(N)*SR)
    segments = []
    for picture, hz, text in [(FORBIDDEN, 3000, OMIT), (CUE, 1000, LABEL)]:
        start, end = time_at(picture), time_at(picture+12)
        a, b = round(start*SR), round(end*SR)
        for i in range(a, b):
            signal[i] = round(12000*math.sin(2*math.pi*hz*(i-a)/SR))
        segments.append(dict(start=float(start), end=float(end), text=text))
    if sys.byteorder == "big":
        signal.byteswap()
    sound.write_bytes(signal.tobytes())
    transcript.write_text(json.dumps({"fixture": "Synthetic marker tones", "segments": segments}))
    ffmpeg("-f", "rawvideo", "-pix_fmt", "rgb24", "-s", "160x160", "-framerate", FPS, "-i", raw,
           "-f", "s16le", "-ar", SR, "-ac", 1, "-i", sound,
           "-c:v", "libx264", "-preset", "veryfast", "-crf", 12, "-g", 73, "-pix_fmt", "yuv420p",
           "-video_track_timescale", 30000, "-c:a", "pcm_s16le", video)
    raw.unlink()
    sound.unlink()
    return video, transcript


def pictures(video, expected, ffmpeg, source=False):
    # In the horizontal caption layout the fitted square is 880 px high.
    # Decode one sample per actual encoded picture, with no fps conversion.
    crop = "" if source else "crop=880:880:520:0,"
    frames = ffmpeg("-i", video, "-vf", crop+"scale=80:80:flags=area", "-fps_mode", "passthrough",
                    "-pix_fmt", "rgb24", "-f", "rawvideo", "-")
    size = 80 * 80 * 3
    assert len(frames) == len(expected)*size
    ids = []
    for k, want in enumerate(expected):
        img = Image.frombytes("RGB", (80, 80), frames[k*size:(k+1)*size])
        cells = [img.getpixel((9+7*i, 15))[1] for i in range(10)]
        assert all(c < 40 or c > 215 for c in cells), ("unclear marker", k, cells)
        number = sum((c > 127) << (9-i) for i, c in enumerate(cells))
        color = img.getpixel((10, 62))
        assert number == want, f"Output frame {k} expected source picture {want}, got {number}"
        assert max(abs(a-b) for a, b in zip(color, COLORS[source_kind(want)])) < 24, (k, color)
        ids.append(number)
    if not source:
        assert not set(ids).intersection(GAP)
    return ids


def check_clock(video, fps, count):
    info = json.loads(subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
        "stream=avg_frame_rate,time_base:frame=best_effort_timestamp", "-of", "json", video]))
    stream = info["streams"][0]
    assert Fraction(stream["avg_frame_rate"]) == fps
    base = Fraction(stream["time_base"])
    assert len(info["frames"]) == count
    for k, frame in enumerate(info["frames"]):
        assert frame["best_effort_timestamp"] * base == Fraction(k, 1) / fps, (k, frame)


def pcm(video, ffmpeg):
    samples = array.array("h", ffmpeg("-i", video, "-map", "0:a:0", "-ar", SR, "-ac", 1, "-f", "s16le", "-"))
    if sys.byteorder == "big":
        samples.byteswap()
    return samples


def peak_tone(samples, hz):
    # Projection on sine and cosine over successive 20 ms blocks.
    size = SR//50
    weights = [complex(math.cos(2*math.pi*hz*i/SR), math.sin(2*math.pi*hz*i/SR)) for i in range(size)]
    return max(2*abs(sum(v*w for v, w in zip(samples[a:a+size], weights)))/size
               for a in range(0, len(samples), size))


def sound_check(video, onset, ffmpeg):
    streams = json.loads(subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "a", "-show_entries",
        "stream=start_pts,sample_rate", "-of", "json", video]))["streams"]
    assert len(streams) == 1 and streams[0]["start_pts"] == 0 and int(streams[0]["sample_rate"]) == SR
    samples = pcm(video, ffmpeg)
    end = onset + round(time_at(CUE+12)*SR) - round(time_at(CUE)*SR)
    peak = peak_tone(samples, 1000)
    assert peak > 9000
    leak = peak_tone(samples, 3000)
    assert leak < 200, ("forbidden 3 kHz cue", leak)
    active = [i for i, x in enumerate(samples) if abs(x) > 3000]
    # Allow one ms for AAC ringing. All other audio, including the entire
    # other retained range, must be quiet.
    assert abs(active[0]-onset) <= 48 and abs(active[-1]+1-end) <= 48, (active[0], onset, active[-1], end)
    assert max(map(abs, samples[:onset-480]+samples[end+480:])) < 300
    return dict(expectedSample=onset, observedSample=active[0], retainedPeak=round(peak, 2),
                omittedPeak=round(leak, 2))


def caption_frames(video, ffmpeg):
    # Check actual burned pixels, including the frames on either side of the cue.
    data = ffmpeg("-i", video, "-vf", "crop=1920:180:0:900,scale=480:45:flags=area",
                  "-fps_mode", "passthrough", "-pix_fmt", "gray", "-f", "rawvideo", "-")
    size = 480*45
    assert len(data) == (len(A)+len(B))*size
    lit = []
    mask = None
    for i in range(len(data)//size):
        frame = data[i*size:(i+1)*size]
        if max(frame) <= 150:
            continue
        # A second word or a substituted gap label inside the correct
        # interval must fail too. Allow small encoder variations at edges.
        glyphs = {j for j, pixel in enumerate(frame) if pixel > 150}
        if mask is None:
            mask = glyphs
        assert len(mask ^ glyphs) <= .05*len(mask), ("caption changed", i)
        lit.append(i)
    return lit


def read_burned_caption(video, tick, ffmpeg):
    # Inspect the text itself where an English OCR model is available.
    if not shutil.which("tesseract") or "eng" not in subprocess.check_output(
            ["tesseract", "--list-langs"], text=True).splitlines():
        return None
    image = ffmpeg("-ss", f"{tick/30:.6f}", "-i", video, "-vf", "crop=1920:180:0:900,negate",
                   "-frames:v", 1, "-f", "image2pipe", "-vcodec", "png", "-")
    text = subprocess.check_output(["tesseract", "stdin", "stdout", "--psm", "7"], input=image)
    result = " ".join(text.decode().split())
    assert result == LABEL, result
    return result


def check_splice(work, cli, ffmpeg):
    folder = work/"Fractional splice"
    folder.mkdir()
    project = folder/"Project"
    video, transcript = generate(folder, ffmpeg)
    check_clock(video, FPS, N)
    # Positive controls. Confirm all markers and both signals were really
    # encoded before testing their presence or absence in the edit.
    pictures(video, range(N), ffmpeg, source=True)
    signal = pcm(video, ffmpeg)
    for n, hz in [(FORBIDDEN, 3000), (CUE, 1000)]:
        start = round(time_at(n)*SR)
        assert peak_tone(signal[start:start+9600], hz) > 10000

    def state():
        return json.loads(cli("show", project, "--json"))["cuts"][0]

    def seconds(n):
        return f"{float(time_at(n)):.9f}"

    cli("create", project, video, "--transcript", transcript, "--no-ocr")
    cli("edit", project, "--restore", "source", "--trim", f"0,{seconds(A.start)},{seconds(A.stop)}",
        "--range", f"{seconds(B.start)},{seconds(B.stop)}", "--canvas", "horizontal", "--layout", "source",
        "--captions", "on", "--poster", seconds(CUE), "--name", "Fractional splice")
    before = state()["edit"]
    assert [c["range"] for c in before["timeline"]["clips"]] == [dict(start=67, end=139), dict(start=571, end=636)]
    proof = dict(sourceRate=str(FPS), editRate=30, sampleRate=SR, sourceCue=CUE,
                 omittedPictures=[GAP.start, GAP.stop-1], omittedCue=FORBIDDEN)
    for name, first, second, offset in [("AB", A, B, 72), ("BA", B, A, 0)]:
        if name == "BA":
            cli("edit", project, "--move", "1,0")
            assert "review" not in state()
            cli("package", project, "--out", folder/"Rejected", reject=True)
            assert not (folder/"Rejected").exists()
        cli("review", project)
        receipt = state()["review"]
        reviewed = project/f"review-{receipt['id']}.mp4"
        check_clock(reviewed, 30, len(A)+len(B))
        ids = pictures(reviewed, [*first, *second], ffmpeg)
        preview = folder/f"{name}-in.png"
        cli("preview", project, "--at", f"{offset/30:.6f}", "--out", preview)
        pictures(preview, [B.start], ffmpeg)
        # The marker onset is a source timestamp. Subtract the quantized
        # Studio in point, then add the real duration before B in this order.
        onset = round(time_at(CUE)*SR) + (offset-571)*1600
        sound = sound_check(reviewed, onset, ffmpeg)
        lit = caption_frames(reviewed, ffmpeg)
        assert lit == list(range(offset+18, offset+33)), (name, lit)
        assert ids[lit[0]] == CUE
        text = read_burned_caption(reviewed, lit[0], ffmpeg)
        cli("approve", project, "--review", receipt["id"])
        assert state()["review"]["approved"]
        package = Path(cli("package", project, "--out", folder/"Exports"))
        exported = package/"cut-01"/"approved.mp4"
        digest = hashlib.sha256(reviewed.read_bytes()).hexdigest()
        assert exported.read_bytes() == reviewed.read_bytes() and digest == receipt["videoSHA256"]
        cut = json.loads((package/"episode.json").read_text())["cuts"][0]
        assert cut["sha256"] == digest and cut["reviewID"] == receipt["id"]
        assert cut["poster"] == lit[0] and cut["quoteSource"] == 589
        pictures(package/"cut-01"/"thumbnail.png", [CUE], ffmpeg)
        srt = (package/"cut-01"/"captions.srt").read_text().strip().splitlines()
        times = ("00:00:02,986 --> 00:00:03,467" if name == "AB" else "00:00:00,586 --> 00:00:01,067")
        assert srt == ["1", times, LABEL], srt
        for file in ["episode.md", "episode.json", "timeline.fcpxml"]:
            assert OMIT not in (package/file).read_text()
        proof[name] = dict(retainedPictureIDs=ids, audio=sound, caption=times, litFrames=lit, captionOCR=text,
                           reviewID=receipt["id"], approvedSHA256=digest, byteIdentical=True)
    cli("edit", project, "--move", "0,1")
    assert state()["edit"] == before and "review" not in state()
    return proof
