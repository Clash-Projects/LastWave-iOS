"""Photographs the demo screens on simulators, dark and light, and lays them out on contact sheets.

screenshots.py device                       prints the UDID of the main iPhone, so the tests can use the same one
screenshots.py device <iOS version>         the same on an older iOS, such as 17
screenshots.py shoot <app> <out> <plan>     takes every shot of that entry in PLANS
"""
import json
import os
import pathlib
import re
import shutil
import signal
import subprocess
import sys
import time

from PIL import Image, ImageChops, ImageDraw, ImageFont

BUNDLE_ID = "in.clashprojects.lastwave"
SCREENS_FILE = pathlib.Path(__file__).resolve().parent.parent / "LastWave/App/LaunchOptions.swift"
PRO = [r"iPhone \d+ Pro"]
SMALLEST = [r"iPhone SE .*", r"iPhone \d+ mini", r"iPhone \d+e"]
IPAD = [r"iPad Pro 11-inch .*"]

# The sets of each plan, shot one after the other: two simulators at once run the runner out of memory and take longer.
# A set: name, device models by preference, iOS major version (None: the newest), text size, screens (None: all).
PLANS = {
    "main": [
        ("iphone", PRO, None, "large", None),
        ("iphone-large-text", PRO, None, "accessibility-large",
         ["home", "nowPlaying", "lyrics", "queue", "stats", "library", "settings"]),
        ("iphone-se", SMALLEST, None, "large", ["home", "nowPlaying", "lyrics", "queue", "stats", "settings"]),
        ("ipad", IPAD, None, "large", ["home", "album", "stats", "nowPlaying", "lyrics", "queue"]),
    ],
    "older": [
        ("ios18", PRO, 18, "large", ["home", "stats", "library", "nowPlaying", "lyrics", "queue"]),
        ("ios17", PRO, 17, "large", None),
    ],
}

# Screens whose movement matters: they get a clip of this many seconds as well.
CLIPS = {("iphone", "lyrics"): 14}

START_LIMIT = 60  # seconds for the app to draw something
SETTLE_LIMIT = 10  # seconds after that for it to stop moving
LOOK_LIMIT = 5  # seconds for a switch from dark to light to show


def simctl(*args):
    result = subprocess.run(["xcrun", "simctl", *args], capture_output=True, text=True, timeout=600)
    if result.returncode:
        raise RuntimeError(f"simctl {args[0]} failed: {result.stderr.strip()}")
    return result.stdout


def swift_screens(source):
    """The case names of LaunchOptions.Screen."""
    body = re.search(r"enum Screen\b[^{]*\{(.*?)\}", source, re.S).group(1)
    names = [n.strip() for line in re.findall(r"^\s*case ([^/\n]+)", body, re.M) for n in line.split(",")]
    if not names or not all(re.fullmatch(r"\w+", n) for n in names):
        raise SystemExit(f"Cannot read the screens from {SCREENS_FILE}: {names}")
    return names


def numbers(text):
    return [int(n) for n in re.findall(r"\d+", text)]


def pick_device(models, major=None):
    """UDID of a simulator of the first model that exists."""
    sdk = numbers(subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-version"], text=True))
    runtimes = [
        r for r in json.loads(simctl("list", "runtimes", "available", "-j"))["runtimes"]
        if r["name"].startswith("iOS") and numbers(r["version"])[:2] <= sdk[:2]
        and major in (None, numbers(r["version"])[0])
    ]
    if not runtimes:
        raise RuntimeError(f"iOS {major or ''} is not installed on this runner")
    runtime = max(runtimes, key=lambda r: numbers(r["version"]))
    names = {t["name"]: t["identifier"] for t in runtime["supportedDeviceTypes"]}
    matches = next(filter(None, ([n for n in names if re.fullmatch(m, n)] for m in models)), None)
    if not matches:
        raise RuntimeError(f"No simulator like {models} for {runtime['name']}")
    name = max(matches, key=numbers)
    for device in json.loads(simctl("list", "devices", "available", "-j"))["devices"].get(runtime["identifier"], []):
        if device["name"] == name:
            return device["udid"]
    return simctl("create", name, names[name], runtime["identifier"]).strip()


def thumbnail(path):
    with Image.open(path) as image:
        return image.convert("RGB").reduce(3)


def same(a, b):
    """True if fewer than 1 in 2000 pixels differ visibly: a caret or level meter may move, a transition may not."""
    if a.size != b.size:
        return False
    changed = sum(ImageChops.difference(a, b).convert("L").histogram()[12:])
    return changed * 2000 < a.width * a.height


def blank(image):
    """True for the empty launch screen: one flat colour between the status bar and the home indicator."""
    middle = image.crop((0, image.height // 10, image.width, image.height * 19 // 20))
    return all(high - low < 8 for low, high in middle.getextrema())


def running(pid):
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False


def shoot(udid, path, pid=None, springboard=None, dark=None):
    """Takes shots until two in a row match. Returns the picture and a warning or None; raises if the app never drew.

    `springboard` and `dark` show what was on screen before, so that it is not taken for the new picture.
    """
    start, drawn, previous = time.monotonic(), None, None
    while True:
        simctl("io", udid, "screenshot", "--mask=black", str(path))
        if pid and not running(pid):
            raise RuntimeError("the app crashed or quit")
        current, now = thumbnail(path), time.monotonic()
        if blank(current) or (springboard and same(current, springboard)):
            if now - start > START_LIMIT:
                raise RuntimeError(f"the app drew nothing in {START_LIMIT} s")
            previous = None
        elif dark and same(current, dark):
            if now - start > LOOK_LIMIT:
                return current, "looks the same in light as in dark"
        else:
            drawn = drawn or now
            if previous and same(current, previous):
                return current, None
            if now - drawn > SETTLE_LIMIT:
                return current, f"still moving after {SETTLE_LIMIT} s"
            previous = current
        time.sleep(0.3)


def crash_report(text, pid):
    """The useful part of a macOS .ips crash report, or None if it belongs to another process."""
    report = json.loads(text.split("\n", 1)[1])
    if report.get("pid") != pid:
        return None
    lines = [f"{report.get('exception', {}).get('type')} {report.get('termination', {}).get('indicator', '')}"]
    lines += [message for messages in report.get("asi", {}).values() for message in messages]
    images = report.get("usedImages", [])
    frames = next((t["frames"] for t in report.get("threads", []) if t.get("triggered")), [])
    for frame in frames[:25]:
        place = f" ({frame['sourceFile']}:{frame.get('sourceLine')})" if "sourceFile" in frame else ""
        lines.append(f"  {images[frame['imageIndex']].get('name', '?')}  {frame.get('symbol', '?')}{place}")
    return "\n".join(lines)


def find_crash(pid, folder):
    """Waits for the system to write the crash report, then keeps a copy in `folder`."""
    reports = pathlib.Path.home() / "Library/Logs/DiagnosticReports"
    for _ in range(30):
        for path in reports.glob("LastWave-*.ips"):
            try:
                digest = crash_report(path.read_text(), pid)
            except (ValueError, IndexError):
                continue  # still being written
            if digest:
                folder.mkdir(exist_ok=True)
                shutil.copy(path, folder)
                return digest
        time.sleep(1)
    return "No crash report was written."


def record(udid, path, seconds):
    recorder = subprocess.Popen(["xcrun", "simctl", "io", udid, "recordVideo", "--codec=h264", "--force", str(path)])
    time.sleep(seconds)
    recorder.send_signal(signal.SIGINT)  # makes it finish the file
    recorder.wait(timeout=60)


def photograph(udid, name, screen, out, springboard, notes, failures):
    output = (out / f"{name}-{screen}.txt").resolve()
    pid, picture, start = None, None, time.monotonic()
    try:
        for look in ("dark", "light"):
            path = out / f"{name}-{look}-{screen}.png"
            simctl("ui", udid, "appearance", look)
            if not pid:
                pid = int(simctl("launch", f"--stdout={output}", f"--stderr={output}", udid, BUNDLE_ID,
                                 "-demo", "YES", "-screen", screen).split(":")[-1])
            picture, warning = shoot(udid, path, pid, springboard, picture)
            if warning:
                notes.append(f"{path.name}: {warning}")
        if seconds := CLIPS.get((name, screen)):
            simctl("terminate", udid, BUNDLE_ID)
            simctl("ui", udid, "appearance", "dark")
            pid = int(simctl("launch", udid, BUNDLE_ID, "-demo", "YES", "-moves", "YES", "-screen", screen).split(":")[-1])
            record(udid, out / f"{name}-{screen}.mp4", seconds)
    except RuntimeError as error:
        said = output.read_text(errors="replace")[-2000:] if output.exists() else ""
        crash = find_crash(pid, out / "crashes") if pid and not running(pid) else ""
        failures.append(f"{path.name}: {error}\n{said}\n{crash}")
        path.unlink(missing_ok=True)
    finally:
        output.unlink(missing_ok=True)
        if pid and running(pid):
            simctl("terminate", udid, BUNDLE_ID)
    print(f"{name} {screen}: {time.monotonic() - start:.1f} s", flush=True)


def run_plan(plan, app, out, screens, notes, failures):
    booted = None
    for name, models, major, text_size, wanted in plan:
        start = time.monotonic()
        try:
            udid = pick_device(models, major)
            if booted not in (None, udid):
                simctl("shutdown", booted)
            booted = udid
            simctl("bootstatus", udid, "-b")
            simctl("install", udid, app)
            simctl("status_bar", udid, "override", "--time", "9:41", "--dataNetwork", "wifi", "--wifiMode", "active",
                   "--wifiBars", "3", "--cellularMode", "active", "--cellularBars", "4",
                   "--batteryState", "discharging", "--batteryLevel", "100")
            simctl("ui", udid, "content_size", text_size)
            simctl("ui", udid, "appearance", "dark")
            empty = out / "springboard.png"
            springboard, _ = shoot(udid, empty)
            empty.unlink()
            print(f"{name}: ready after {time.monotonic() - start:.0f} s", flush=True)
            for screen in wanted or screens:
                photograph(udid, name, screen, out, springboard, notes, failures)
        except (RuntimeError, subprocess.TimeoutExpired) as error:
            failures.append(f"{name}: {error}")
        print(f"{name}: {time.monotonic() - start:.0f} s", flush=True)


def contact_sheets(name, screens, out):
    """Dark next to light, two screens to a phone sheet and one to an iPad sheet, so text stays readable."""
    per_sheet = 1 if name == "ipad" else 2
    width = 920 // per_sheet
    font = ImageFont.load_default(28)
    folder = out / "sheets"
    folder.mkdir(exist_ok=True)
    for start in range(0, len(screens), per_sheet):
        group = screens[start:start + per_sheet]
        shots = []
        for screen in group:
            for look in ("dark", "light"):
                path = out / f"{name}-{look}-{screen}.png"
                if path.exists():
                    with Image.open(path) as image:
                        height = image.height * width // image.width
                        shots.append((f"{screen}, {look}", image.convert("RGB").resize((width, height))))
        if not shots:
            continue
        sheet = Image.new("RGB", (len(shots) * (width + 16) + 16, max(i.height for _, i in shots) + 72), "dimgray")
        draw = ImageDraw.Draw(sheet)
        for column, (label, image) in enumerate(shots):
            x = 16 + column * (width + 16)
            draw.text((x, 12), label, font=font, fill="white")
            sheet.paste(image, (x, 56))
        sheet.save(folder / f"{name}-{start // per_sheet + 1:02}-{'-'.join(group)}.png")


def main(app, out, plan):
    out.mkdir(parents=True, exist_ok=True)
    screens = swift_screens(SCREENS_FILE.read_text())
    notes, failures = [], []
    run_plan(plan, app, out, screens, notes, failures)
    for name, _, _, _, wanted in plan:
        contact_sheets(name, wanted or screens, out)

    summary = [f"### Screenshots: {len(list(out.glob('*.png')))} taken, {len(failures)} failed", ""]
    summary += [f"- {note}" for note in notes]
    for failure in failures:
        title, _, detail = failure.partition("\n")
        summary += ["", f"**{title}**", "```", detail.strip(), "```"]
        print(f"::error title=Screenshot failed::{title}")
    print("\n".join(summary))
    if "GITHUB_STEP_SUMMARY" in os.environ:
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as file:
            file.write("\n".join(summary) + "\n")
    return 1 if failures else 0


if __name__ == "__main__":
    if sys.argv[1:] == ["device"]:
        print(pick_device(PRO))
    elif len(sys.argv) == 3 and sys.argv[1] == "device":
        print(pick_device(PRO, int(sys.argv[2])))
    elif len(sys.argv) == 5 and sys.argv[1] == "shoot":
        sys.exit(main(sys.argv[2], pathlib.Path(sys.argv[3]), PLANS[sys.argv[4]]))
    else:
        sys.exit(__doc__)
