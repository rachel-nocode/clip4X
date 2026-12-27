#!/usr/bin/env python3
"""Exercise the real Studio CLI on a fresh synthetic recording only.

Requires an existing clip4x build, FFmpeg, ffprobe and Pillow. Supply a local
Apple FCPXML 1.10 DTD for optional validation with lxml. No network or accounts.
The only approvals are test approvals on the fixture created by this invocation.
"""
import argparse
import array
import hashlib
import io
import json
import subprocess
import sys
import tempfile
import uuid
import xml.etree.ElementTree as ET
from fractions import Fraction
from pathlib import Path

from PIL import Image, ImageChops, ImageStat
from studio_fractional import check_splice

ROOT = Path(__file__).resolve().parents[1]
DEMO, FACE = "0.075,0.10,0.575,0.80", "0.70,0.20,0.25,0.40"


def run(*cmd, reject=False):
    result = subprocess.run([str(c) for c in cmd], stdin=subprocess.DEVNULL,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if reject:
        if result.returncode <= 0:
            raise AssertionError(f"Expected a handled refusal for {cmd}, got {result.returncode}")
    elif result.returncode:
        raise RuntimeError(f"{cmd} failed\n" + result.stderr.decode(errors="replace")[-3000:])
    return result.stdout


def sha(file):
    return hashlib.sha256(file.read_bytes()).hexdigest()


def ffmpeg(*args):
    return run("ffmpeg", "-nostdin", "-v", "error", "-xerror", "-n", *args)


def snapshot(path, seconds):
    png = ffmpeg("-ss", f"{seconds:.6f}", "-i", path, "-frames:v", "1",
                 "-vcodec", "png", "-f", "image2pipe", "-")
    return Image.open(io.BytesIO(png)).convert("RGB")


def pixels(img, box):
    region = img.crop(box)
    return region.get_flattened_data() if hasattr(region, "get_flattened_data") else region.getdata()


def phone_checks(path):
    # Inspect real decoded pixels in the demo, face and caption lanes at 390px.
    values = []
    for time in [1.6, 5.1, 6.4, 8.7]:
        frame = snapshot(path, time).resize((390, 694), Image.Resampling.LANCZOS)
        red = sum(r > 120 and r > g + 55 and r > b + 68
                  for r, g, b in pixels(frame, (0, 49, 390, 300)))
        lettering = sum(min(p) > 185 for p in pixels(frame, (0, 515, 390, 605)))
        face = sum(r > 195 and g > 120 and b < 178 for r, g, b in pixels(frame, (68, 317, 290, 503)))
        assert face > 3000, (time, face)
        assert (red > 900 if time > 6 else red < 50), (time, red)
        assert (lettering > 200 if time < 3 else lettering == 0), (time, lettering)
        values.append(dict(time=time, demoRed=red, captionInk=lettering, portrait=face))
    return values


def check_movie(path, frames, size, audio):
    meta = json.loads(run("ffprobe", "-v", "error", "-show_streams", "-show_format", "-of", "json", path))
    streams = meta["streams"]
    assert [s["codec_name"] for s in streams] == (["h264", "aac"] if audio else ["h264"])
    assert (streams[0]["width"], streams[0]["height"]) == size
    assert int(streams[0]["nb_frames"]) == frames and streams[0]["avg_frame_rate"] == "30/1"
    for item in [meta["format"]] + streams:
        assert abs(float(item["start_time"])) < 0.04
        assert abs(float(item["duration"]) - frames/30) < 0.05
    ffmpeg("-i", path, "-f", "null", "-")
    if audio:
        pcm = array.array("h", ffmpeg("-i", path, "-map", "0:a:0", "-ar", "8000", "-ac", "1", "-f", "s16le", "-"))
        if sys.byteorder == "big":
            pcm.byteswap()
        assert max(map(abs, pcm)) > 800
        if size[0] == 1080:
            assert max(map(abs, pcm[:3*8000])) > 800
            assert max(map(abs, pcm[5*8000:])) < 50


def check_xml(package, video, cuts, dtd):
    filename = package/"timeline.fcpxml"
    xml = ET.parse(filename)
    assert xml.getroot().attrib["version"] == "1.10"
    assert xml.find(".//media-rep").attrib["src"] == video.as_uri()
    assert len(xml.findall(".//project")) == len(cuts)
    for seq, cut in zip(xml.findall(".//sequence"), cuts):
        assert Fraction(seq.attrib["duration"][:-1]) * 30 == cut["frames"]
        clips = seq.findall("spine/asset-clip")
        assert len(clips) == len(cut["ranges"])
        for elem, row in zip(clips, cut["ranges"]):
            assert elem.attrib["ref"] == "r2"
            for key, expect in [("offset", row["offset"]), ("start", row["start"]),
                                ("duration", row["end"] - row["start"])]:
                assert Fraction(elem.attrib[key][:-1]) * 30 == expect
    assert any(m.attrib["value"] == "The address check failed" for m in xml.findall(".//marker"))
    if dtd:
        from lxml import etree
        tree = etree.parse(str(filename), etree.XMLParser(no_network=True, resolve_entities=False))
        with dtd.open("rb") as file:
            etree.DTD(file).assertValid(tree)


def check(args):
    # Never accept an existing project or video as input to this test harness.
    work = Path(tempfile.mkdtemp(prefix="clip4x-check-", dir=args.output)).resolve()
    print(f"Synthetic QA folder {work}", flush=True)
    fixture, project, silent = work/"Source", work/"Project", work/"Visual only"
    video, transcript = fixture/"storefront.mp4", fixture/"fixture.json"
    def cli(*cmd, reject=False):
        return run(args.cli, "studio", *cmd, reject=reject).decode().strip()

    def show(folder=project):
        return json.loads(cli("show", folder, "--json"))

    print("Checking every retained 30000/1001 picture, tone and caption in both orders", flush=True)
    splice = check_splice(work, cli, ffmpeg)
    report = dict(synthetic=True, fractionalSplice=splice)
    if args.fractional_only:
        (work/"checks.json").write_text(json.dumps(report, indent=2) + "\n")
        print("Verified both fractional splice orders and exact approved copies.")
        return
    run(sys.executable, ROOT/"Scripts"/"studio-fixture.py", fixture)
    audio = "flite" in json.loads(transcript.read_text())["audio"]
    report.update(audio=audio, sourceHash=sha(video))

    print("Checking the visual path with no sound, transcript or OCR", flush=True)
    ffmpeg("-i", video, "-map", "0:v:0", "-c:v", "copy", work/"silent.mp4")
    cli("create", silent, work/"silent.mp4", "--demo", DEMO, "--no-ocr")
    raw = show(silent)
    top = raw["analysis"]["selects"][0]
    assert top["cue"]["frame"] == 840 and top["cue"]["held"] == 96
    assert top["ambiguous"] and top["cue"]["newText"] == []
    assert not raw["source"]["hasAudio"] and not raw["analysis"]["transcript"]
    assert not raw["analysis"]["omittedSwitches"]
    report["visualOnly"] = top
    cli("edit", silent, "--short", "27,29", "--range", "29,31.2", "--move", "1,0")
    assert show(silent)["cuts"][-1]["edit"]["timeline"]["clips"][0]["range"]["start"] == 870
    cli("review", silent, "--cut", 2)
    quiet = show(silent)["cuts"][2]["review"]
    check_movie(silent/f"review-{quiet['id']}.mp4", 126, (1080, 1920), False)
    # Reframe the fixture without decoding the recording again. A damaged
    # cache must fall back to a new decode, never to stale analysis.
    previous = show(silent)
    index = previous["analysis"]["sampleID"]
    cli("rescan", silent, "--face", FACE)
    reused = show(silent)
    assert reused["analysis"]["sampleID"] == index and not reused["analysis"]["screenTextEnabled"]
    assert all("review" not in cut for cut in reused["cuts"])
    assert reused["cuts"][2]["edit"] == previous["cuts"][2]["edit"]
    cached = silent/f"index-{index}"/"screen.gray"
    cached.write_bytes(b"intentionally incomplete test cache")
    cli("rescan", silent, "--face", "none")
    rebuilt = show(silent)
    assert rebuilt["analysis"]["sampleID"] != index
    assert rebuilt["analysis"]["selects"][0]["cue"] == top["cue"]
    report["cacheRecovery"] = True

    if audio:
        print("Checking fractional input FPS, early audio EOF and ten cuts", flush=True)
        partial = work/"Early audio end.mp4"
        mixed = work/"Many edits"
        ffmpeg("-ss", 13, "-t", 20, "-i", video, "-vf", "fps=30000/1001", "-af", "atrim=duration=6",
               "-threads", 3, "-c:v", "libx264", "-preset", "veryfast", "-crf", 18, "-c:a", "aac", partial)
        cli("create", mixed, partial, "--demo", DEMO, "--face", FACE, "--no-ocr")
        fractional = show(mixed)
        assert fractional["source"]["frameRate"] == "30000/1001"
        assert fractional["source"]["audioSpan"]["end"] <= 181
        assert not fractional["analysis"]["omittedSwitches"]
        cli("edit", mixed, "--restore", "source", "--trim", "0,1.9,3.1", "--range", "3.1,4.43",
            "--range", "4.433,5.60", "--range", "5.6,6.13", "--range", "12.8,13.3", "--range", "13.3,13.63",
            "--range", "13.633,14.83", "--range", "14.83,15.26", "--range", "15.26,16.4667", "--range", "16.46667,18.2")
        cli("review", mixed)
        many = show(mixed)["cuts"][0]["review"]
        check_movie(mixed/f"review-{many['id']}.mp4", 289, (1080, 1920), True)
        report["fractionalInputTenEdits"] = many["length"]

    print("Checking the promise, held screen and rejected distraction", flush=True)
    cli("create", project, video, "--demo", DEMO, "--face", FACE, "--transcript", transcript,
        "--title", "Checkout QA · Synthetic demo")
    original = show()
    assert original["source"]["length"] == 1800 and original["source"]["sha256"] == sha(video)
    analysis = original["analysis"]
    first = analysis["selects"][0]
    assert first["cue"]["frame"] == 840 and first["cue"]["held"] == 96 and first["quoteFrame"] == 450
    assert len(first["ranges"]) == 2 and first["ranges"][0]["end"] < 630 < first["ranges"][1]["start"]
    flashes = [s for s in analysis["selects"] if s.get("cue", {}).get("frame") == 630]
    assert flashes and flashes[0]["priority"] < first["priority"] and flashes[0]["cue"]["global"]
    assert analysis["omittedSwitches"] == ([dict(start=624, end=660)] if audio else [])
    for frame in (828, 858):
        assert (project/f"index-{analysis['id']}"/f"frame-{frame}.jpg").is_file()
    report.update(linked=first, flash=flashes[0], omitted=analysis["omittedSwitches"])
    cli("edit", project, "--name", "Invalid", "--trim", "0,0,61", reject=True)
    assert show() == original
    cli("edit", project, "--cut", 0, "--select", 0, "--name", "Which checkout step failed?",
        "--trim", "0,14.933333,18.6", "--trim", "1,26.1,31.2", "--poster", "28.6",
        "--note", "0,Checkout test setup", "--note", "15.2,Running the checks",
        "--note", "28.6,The address check failed", "--note", "39.4,Reading the error",
        "--note", "49.4,Saving the test notes")
    cli("edit", project, "--cut", 1, "--name", "Full episode", "--restore", "source",
        "--split", "20.8", "--split", "22", "--remove", 1, "--poster", "28.6")
    assert [c["range"] for c in show()["cuts"][1]["edit"]["timeline"]["clips"]] == [
        {"start": 0, "end": 624}, {"start": 660, "end": 1800}]
    drafts = [json.loads(cli("outline", project, "--cut", i)) for i in range(2)]
    proof = work/"Framing.png"
    cli("preview", project, "--at", "1.6", "--out", proof)
    before = sha(proof)
    cli("preview", project, "--at", "6", "--out", proof, reject=True)
    assert not show()["cuts"][0].get("review") and sha(proof) == before

    reviews = []
    for i, frames, size in [(0, 263, (1080, 1920)), (1, 1764, (1920, 1080))]:
        print(f"Rendering and fully decoding {frames} frames of synthetic cut {i}", flush=True)
        cli("review", project, "--cut", i)
        review = show()["cuts"][i]["review"]
        mp4 = project/f"review-{review['id']}.mp4"
        assert not review["approved"] and review["length"] == frames
        assert sha(mp4) == review["videoSHA256"]
        check_movie(mp4, frames, size, audio)
        if i == 0:
            report["pixels390"] = phone_checks(mp4)
            diff = ImageChops.difference(snapshot(mp4, 1.6), Image.open(proof).convert("RGB"))
            assert max(ImageStat.Stat(diff).mean) < 3
        cli("package", project, "--all", "--out", work/"Blocked", reject=True)
        cli("approve", project, "--cut", i, "--review", str(uuid.uuid4()), reject=True)
        assert not show()["cuts"][i]["review"]["approved"]
        # Synthetic test receipt only. Never approve by default in application code.
        cli("approve", project, "--cut", i, "--review", review["id"])
        assert show()["cuts"][i]["review"]["approved"]
        reviews.append(mp4)
    print("Checking the approved copies, XML, timestamps and thumbnail pixels", flush=True)
    package = Path(cli("package", project, "--all", "--out", work/"Exports"))
    meta = json.loads((package/"episode.json").read_text())
    assert meta["sourceSHA256"] == sha(video) and len(meta["cuts"]) == 2
    assert "confirmedMaker" not in meta and "confirmedURL" not in meta
    assert (package/"review.html").stat().st_size > 1000 and (package/"episode.md").is_file()
    check_xml(package, video, meta["cuts"], args.dtd)
    report["dtdValidated"] = bool(args.dtd)
    report["outputs"] = []
    for i, (cut, review) in enumerate(zip(meta["cuts"], reviews)):
        assert all(cut[key] == value for key, value in drafts[i].items())
        folder = package/cut["folder"]
        mp4 = folder/"approved.mp4"
        assert mp4.read_bytes() == review.read_bytes() and sha(mp4) == cut["sha256"]
        assert cut["evidence"]["cue"] == 840 and cut["posterSource"] == 858
        assert cut["quoteSource"] == 450 and "Watch this." in cut["social"] and "http" not in cut["social"]
        assert len(set(cut["titles"])) == 3 and len(cut["chapters"]) >= 2
        assert (folder/"before.jpg").is_file() and (folder/"after.jpg").is_file()
        assert (folder/"before.jpg").read_bytes() != (folder/"after.jpg").read_bytes()
        assert "Watch this." in (folder/"captions.srt").read_text()
        thumb = Image.open(folder/"thumbnail.png").convert("RGB")
        assert thumb.tobytes() == snapshot(mp4, cut["poster"]/30).tobytes()
        report["outputs"].append({k: cut[k] for k in
                                 ["name", "frames", "sha256", "reviewID", "width", "height", "posterSource"]})

    # Simulate accidental stale files in a disposable copy. Leave the clean
    # sample project and its two already checked reviews intact for inspection.
    scratch = work/"Stale edit"
    scratch.mkdir()
    (scratch/"studio.json").write_bytes((project/"studio.json").read_bytes())
    changed = scratch/reviews[0].name
    original_bytes = reviews[0].read_bytes()
    changed.write_bytes(original_bytes[:-1] + bytes([original_bytes[-1] ^ 1]))
    cli("package", scratch, "--out", work/"Blocked", reject=True)
    changed.write_bytes(original_bytes)
    cli("edit", scratch, "--captions", "off")
    assert "review" not in show(scratch)["cuts"][0]
    cli("package", scratch, "--out", work/"Blocked", reject=True)
    assert not (work/"Blocked").exists()
    (work/"checks.json").write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    print(f"Verified test-only package\n{package}", flush=True)


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run without -O to enable all assertions.")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, default=ROOT/".build"/"release"/"clip4x")
    parser.add_argument("--fractional-only", action="store_true", help="Run just the 30000/1001 splice regression")
    parser.add_argument("--dtd", type=Path, help="Optional local Apple FCPXML 1.10 DTD")
    parser.add_argument("--output", type=Path, help="Existing parent folder for a new QA directory")
    config = parser.parse_args()
    if not config.cli.is_file():
        parser.error("Build the CLI first with swift build -c release --product clip4x")
    check(config)
