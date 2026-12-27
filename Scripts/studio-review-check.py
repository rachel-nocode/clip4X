#!/usr/bin/env python3
"""Offline Playwright checks for the synthetic package from studio-check.py."""
import argparse
import json
import mimetypes
import shutil
from pathlib import Path
from urllib.parse import unquote, urlparse

from playwright.sync_api import expect, sync_playwright


def timecode(frame):
    return f"{frame//108000:02}:{frame//1800%60:02}:{frame//30%60:02}:{frame%30:02}"


def mount(page, package, errors):
    """Serve bytes in memory. No web server, login, outside navigation or file upload."""
    def serve(route):
        parsed = urlparse(route.request.url)
        file = (package/unquote(parsed.path.lstrip("/"))).resolve()
        if parsed.hostname != "127.0.0.1" or package not in file.parents or not file.is_file():
            errors.append("Unexpected request " + route.request.url)
            route.abort()
            return
        data = file.read_bytes()
        headers = {"Accept-Ranges": "bytes"}
        status = 200
        if "range" in route.request.headers:
            start, end = route.request.headers["range"].split("=")[1].split("-")
            start, end = int(start), min(int(end), len(data)-1) if end else len(data)-1
            headers["Content-Range"] = f"bytes {start}-{end}/{len(data)}"
            data = data[start:end+1]
            status = 206
        route.fulfill(status=status, content_type=mimetypes.guess_type(file)[0], headers=headers, body=data)

    page.on("pageerror", lambda error: errors.append(str(error)))
    page.on("console", lambda message: errors.append(message.text) if message.type == "error" else None)
    page.route("**/*", serve)
    page.goto("http://127.0.0.1/review.html")


def wait_frame(page, frame, width):
    page.wait_for_function("""([f, w, t]) => {
        const v=document.getElementById('movie');
        return v.videoWidth===w && v.readyState>=2 && !v.seeking &&
            Math.abs(v.currentTime-f/30)<.02 && document.getElementById('tc').textContent===t
    }""", arg=[frame, width, timecode(frame)], timeout=6000)


def run(args):
    package = args.package.resolve()
    meta = json.loads((package/"episode.json").read_text())
    assert meta["title"] == "Checkout QA · Synthetic demo" and len(meta["cuts"]) == 2
    short, full = meta["cuts"]
    errors = []
    if args.screens:
        args.screens.mkdir(parents=True, exist_ok=True)

    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path=args.chromium, headless=True)
        page = browser.new_page(viewport={"width": 1480, "height": 960}, device_scale_factor=1,
                                offline=True, service_workers="block")
        page.set_default_timeout(6000)
        mount(page, package, errors)

        def capture(name, full_page=False):
            if args.screens:
                page.mouse.move(2, 2)
                page.screenshot(path=str(args.screens/f"{name}.png"), full_page=full_page)

        def compare(cut, side):
            page.locator("#"+side).click()
            wait_frame(page, cut["evidence"][side], cut["width"])
            expected = timecode(cut["evidence"]["source"+side.title()])
            assert page.locator("#srcTC").inner_text() == expected

        wait_frame(page, 0, 1080)
        assert page.locator(".cut").count() == 2
        assert page.locator("#event").inner_text() == "00:00:28:00"
        compare(short, "before")
        compare(short, "after")
        capture("Short")
        page.locator("#back").click()
        wait_frame(page, short["evidence"]["after"]-1, 1080)
        page.keyboard.press("ArrowRight")
        wait_frame(page, short["evidence"]["after"], 1080)
        page.keyboard.press("[")
        wait_frame(page, short["ranges"][1]["offset"], 1080)
        page.locator("#prev").click()
        wait_frame(page, 0, 1080)
        page.locator("#play").click()
        expect(page.locator("#tc")).not_to_have_text("00:00:00:00")
        page.locator("#play").click()
        assert page.locator("#movie").evaluate("v=>v.paused")
        if short["audio"]:
            page.locator("#sound").click()
            assert page.locator("#movie").evaluate("v=>v.muted")
            page.locator("#sound").click()
        page.locator("#zoom").focus()
        page.keyboard.press("End")
        assert page.locator("#lane").evaluate("e=>e.clientWidth>4*e.parentElement.clientWidth")
        page.keyboard.press("Home")
        page.locator("#lane").click(position={"x": 268, "y": 60})
        assert page.locator("#movie").evaluate("v=>1.5<v.currentTime<1.8")
        capture("Captions")
        page.locator("#draft").click()
        assert page.locator("#titles > div").all_text_contents() == [
            f"{i+1:02}"+title for i, title in enumerate(short["titles"])]
        assert page.locator("#copyText").inner_text() == short["social"]
        capture("Copy")
        page.locator("#checkQuote").click()
        wait_frame(page, short["quoteSource"]-short["ranges"][0]["start"], 1080)
        page.locator(".cut").nth(1).click()
        wait_frame(page, 0, 1920)
        compare(full, "before")
        compare(full, "after")
        capture("Episode")
        assert page.locator("#save").get_attribute("href") == "cut-02/approved.mp4"
        assert page.locator("#srt").get_attribute("href") == "cut-02/captions.srt"
        page.locator(".cut").first.click()
        wait_frame(page, 0, 1080)
        compare(short, "after")
        for width in [1440, 1120, 901, 900, 768, 390, 320]:
            page.set_viewport_size({"width": width, "height": 844})
            page.evaluate("window.scrollTo(0,0)")
            assert page.evaluate("document.body.scrollWidth<=innerWidth"), f"Overflow at {width}px"
            if width == 390:
                capture("Phone", full_page=True)
                page.locator(".cut").nth(1).click()
                wait_frame(page, 0, 1920)
                compare(full, "after")
                page.evaluate("window.scrollTo(0,0)")
                assert page.locator("#view").bounding_box()["height"] < 350
                capture("Phone-wide")
                page.locator(".cut").first.click()
                wait_frame(page, 0, 1080)
        assert page.evaluate("Array.from(document.images).every(i=>i.complete&&i.naturalWidth>0)")
        assert not errors, errors
        browser.close()
        print("Checked playback, comparison frames, stepping, seeking, zoom, copy, both cuts and seven widths.")


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run without -O to enable all assertions.")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("package", type=Path)
    parser.add_argument("--screens", type=Path, help="Optional destination for real browser screenshots")
    parser.add_argument("--chromium", default=shutil.which("chromium"), help="Path to a Chromium build supporting H.264")
    run(parser.parse_args())
