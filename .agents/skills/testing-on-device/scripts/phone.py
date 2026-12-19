#!/usr/bin/env python3
"""Drives Slashplayed on a real iPhone or iPad. SKILL.md, beside this folder, says when and how.

  phone.py check                      the device, its screen, whether the game is running, which build is on it
  phone.py install                    build, and install a test copy that plays touches
  phone.py start <flavor>             start a game and follow its log (stays running: use the background)
  phone.py shot <name>                screenshot, at most 1300 wide; prints the picture's path
  phone.py tap <x> <y>                these take the last screenshot's pixels
  phone.py hold <x> <y> [ms]
  phone.py drag <x0> <y0> <x1> <y1>
  phone.py pinch <x> <y> <from> <to>  two fingers side by side, that far apart
  phone.py look <x> <y> <dx> <dy>     two fingers moving together
  phone.py play                       touch lines on stdin (touchplay.m), x and y in pixels too
  phone.py log [text]                 the log's lines with that text, the last 20
  phone.py restore                    install the normal build again, and check the test hook is gone

The device is the one the companion installs on, read from its last log; SP_DEVICE=<its name> must agree if it's
set. Device and bundle IDs are never printed. Everything it writes is in $TMPDIR/sp-phone.
"""
import json, os, pathlib, plistlib, re, shutil, subprocess, sys, tempfile, time

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parents[3]
OUT = pathlib.Path(tempfile.gettempdir()) / "sp-phone"
LOG = pathlib.Path.home() / "Library/Logs/Slashplayed/companion.txt"
APP = ROOT / "build/companion/Slashplayed Companion.app"
# The device app as the companion last put it together, which is what it installed.
MADE = pathlib.Path.home() / "Library/Application Support/Slashplayed/client-ios/Slashplayed.app/Frameworks/libspAppKit.dylib"
HOOK = b"sptouch.txt"


def die(message):
    sys.exit("phone.py: " + mask(message))


def mask(text):
    text = re.sub(r"\b[0-9A-F]{8}-[0-9A-F]{16}\b", "<device>", text)
    text = re.sub(r"\b[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}\b", "<id>", text)
    return re.sub(r"\b[A-Z0-9]{10}(?=\.slashplayed)", "<team>", text)


def devicectl(*args, must=True):
    """Its JSON result, or None for a failure that needn't stop the run."""
    with tempfile.NamedTemporaryFile(suffix=".json") as f:
        r = subprocess.run(["xcrun", "devicectl", *args, "--json-output", f.name], capture_output=True, text=True)
        if r.returncode and not must:
            return None
        if r.returncode:
            die(f"devicectl {' '.join(args[:3])} failed:\n" + (r.stderr or r.stdout)[-600:])
        return json.load(open(f.name))["result"]


def read_log():
    return LOG.read_text(errors="replace") if LOG.exists() else ""


def device():
    """(name, UDID) of the device the companion installs on, so a test never lands on another paired one."""
    found = re.search(r"; device: (.+)", read_log())
    if not found:
        die(f"{LOG} names no device: open the companion with the device connected first")
    name = found[1].strip()
    wanted = os.environ.get("SP_DEVICE")
    if wanted and wanted != name:
        die(f"the companion installs on {name}, not {wanted}: pick the device in the companion")
    udids = [d["hardwareProperties"]["udid"] for d in devicectl("list", "devices")["devices"]
             if d.get("hardwareProperties", {}).get("reality") != "simulated"
             and d["hardwareProperties"].get("platform") == "iOS"
             and d.get("deviceProperties", {}).get("name") == name]
    if len(udids) != 1:
        die(f"{len(udids)} paired iPhones or iPads are named {name}; it has to be exactly one")
    return name, udids[0]


def bundle(udid):
    ids = [a["bundleIdentifier"] for a in devicectl("device", "info", "apps", "--device", udid)["apps"]
           if a.get("name") == "Slashplayed"]
    if len(ids) != 1:
        die(f"{len(ids)} apps named Slashplayed are on the device; it has to be exactly one")
    return ids[0]


def target():
    """The device and the app, looked up once per install: each lookup takes seconds."""
    saved = OUT / "target.json"
    if saved.exists():
        return json.loads(saved.read_text())
    name, udid = device()
    t = {"name": name, "udid": udid, "bundle": bundle(udid)}
    saved.write_text(json.dumps(t))
    saved.chmod(0o600)
    return t


def screen(udid):
    shown = devicectl("device", "info", "displays", "--device", udid)["displays"]
    return next((d for d in shown if d.get("active")), None), len(shown)


# ---- installing

def install(hooked):
    built = subprocess.run([str(ROOT / "apps/companion/build.sh")], capture_output=True, text=True)
    if built.returncode:
        die("apps/companion/build.sh failed:\n" + (built.stdout + built.stderr)[-1500:])
    # A copy at a path of its own, so stopping it can't stop a companion the person has open.
    folder = pathlib.Path(tempfile.mkdtemp(prefix="app.", dir=OUT))
    app = folder / APP.name
    subprocess.run(["cp", "-R", str(APP), str(app)], check=True)
    if hooked:
        # The shim's own build line, so its flags are always the real ones, with the hook as its source.
        build = (ROOT / "shims/generated/build.sh").read_text()
        compiler = re.search(r'^\s*ios\) CC="(.+?)"', build, re.M)
        line = re.search(r"^\$CC (.* )libspAppKit\.m (-o .*)$", build, re.M)
        if not compiler or not line:
            die("shims/generated/build.sh no longer builds libspAppKit the way phone.py reads it")
        command = f'{compiler[1]} {line[1]}-I . "$HOOK" {line[2]}'
        made = subprocess.run(["sh", "-c", command], cwd=ROOT / "shims/generated", capture_output=True, text=True,
                              env={**os.environ, "HOOK": str(HERE / "touchplay.m"), "OUT": str(app / "Contents/Resources/ios")})
        if made.returncode:
            die("the touch hook didn't build:\n" + made.stderr[-1500:])
        subprocess.run(["codesign", "-f", "-s", "-", str(app)], check=True, capture_output=True)
    before = read_log()
    subprocess.run(["open", "-n", str(app), "--args", "-update"], check=True)
    failure = None
    try:
        for _ in range(100):
            time.sleep(3)
            now = read_log()
            if now.startswith(before) and before:
                continue  # the companion starts its log over, so this is still the last one's
            if "[step] done: Installed the app" in now:
                break
            if "[step] FAILED" in now:
                failure = "the install failed:\n" + now[-1200:]
                break
        else:
            failure = "no install after 5 minutes; the companion's log ends:\n" + read_log()[-1200:]
        time.sleep(3)
    finally:
        subprocess.run(["pkill", "-TERM", "-f", re.escape(str(folder))])
    if failure:
        die(failure)
    time.sleep(1)
    shutil.rmtree(folder, ignore_errors=True)
    if (HOOK in MADE.read_bytes()) != hooked:
        die("the app installed isn't the one asked for: the hook is " + ("missing" if hooked else "still in it"))
    (OUT / "target.json").unlink(missing_ok=True)
    print(f"installed the {'TEST build: run restore when done' if hooked else 'normal build, without the touch hook'},"
          f" on {target()['name']}")


# ---- playing touches

def picture():
    try:
        return json.loads((OUT / "picture.json").read_text())
    except FileNotFoundError:
        die("take a screenshot first: x and y are its pixels")


def play(lines):
    if HOOK not in MADE.read_bytes():
        die("the normal build is installed, which plays no touches: run install")
    w, h = picture()
    out, waits = [], 0.0
    for line in lines:
        p = line.split()
        if not p:
            continue
        if p[0] in ("down", "move"):
            x, y = float(p[2]), float(p[3])
            if not (0 <= x <= w and 0 <= y <= h):
                die(f"{x:g}, {y:g} is outside the {w}x{h} picture")
            line = f"{p[0]} {p[1]} {x / w:.5f} {y / h:.5f}"
        elif p[0] == "wait":
            waits += float(p[1]) / 1000
        elif p[0] == "type":
            # A key at a time, as a person types: the first one, a slash, opens the chat box, which takes a moment, and
            # a letter that came before it would be the game's shortcut for that key.
            for i, c in enumerate(p[1]):
                out += [f"type {c}", f"wait {50 if i else 700}"]
            waits += 0.7 + 0.05 * len(p[1])
            continue
        elif p[0] not in ("up", "key"):
            die(f"unknown line: {line}")
        out.append(line)
    tag = str(time.time_ns())
    t = target()
    script = OUT / "sptouch.txt"
    script.write_text("\n".join(out + [f"end {tag}", ""]))
    # The app may take the file before devicectl has looked at it again, which devicectl calls a failure. What says it
    # arrived is the app's `end`.
    devicectl("device", "copy", "to", "--device", t["udid"], "--domain-type", "appDataContainer", "--domain-identifier",
              t["bundle"], "--source", str(script), "--destination", "Documents/sptouch.txt", must=False)
    until = time.time() + waits + 10
    while time.time() < until:
        if f"[sp:play] end {tag}" in console():
            time.sleep(0.7)  # for the game to show what the last one did
            return
        time.sleep(0.2)
    die("the touches didn't finish: is the game running, from `start`?")


def console():
    path = OUT / "console.txt"
    return path.read_text(errors="replace") if path.exists() else ""


def glide(fingers, steps=20, ms=25):
    """Each finger (x0, y0, x1, y1) from its start to its end, together."""
    lines = [f"down {i} {f[0]} {f[1]}" for i, f in enumerate(fingers, 1)] + ["wait 120" if len(fingers) == 1 else "wait 40"]
    for s in range(1, steps + 1):
        for i, (x0, y0, x1, y1) in enumerate(fingers, 1):
            lines.append(f"move {i} {x0 + (x1 - x0) * s / steps} {y0 + (y1 - y0) * s / steps}")
        lines.append(f"wait {ms}")
    return lines + ["wait 200"] + [f"up {i}" for i in range(1, len(fingers) + 1)]


# ---- commands

def check():
    name, udid = device()
    shown, count = screen(udid)
    running = any("/Slashplayed.app/" in p.get("executable", "")
                  for p in devicectl("device", "info", "processes", "--device", udid)["runningProcesses"])
    print(f"device: {name}")
    print("screen: " + ("off" if not shown else "ON" + ("" if count == 1 else ", folded (the outer screen)" if shown["primary"]
                        else ", unfolded (the inner screen)") + ": someone may be using it, so ask first"))
    print(f"Slashplayed: {'RUNNING: ask before installing or starting, which closes it' if running else 'not running'}")
    print("last build made: " + ("the TEST build: run restore when done" if MADE.exists() and HOOK in MADE.read_bytes()
                                 else "the normal one"))


def start(flavor):
    games = {g["id"]: g for g in plistlib.loads((ROOT / "apps/client/flavors.plist").read_bytes())}
    if flavor not in games:
        die(f"no flavor {flavor}: {', '.join(games)}")
    t = target()
    env = {**os.environ, "DEVICECTL_CHILD_SP_LAUNCH_FLAVOR": flavor, "DEVICECTL_CHILD_SP_SKIP_INTRO": "1"}
    with open(OUT / "console.txt", "w") as log:
        code = subprocess.run(["xcrun", "devicectl", "device", "process", "launch", "--device", t["udid"], "--terminate-existing",
                               "--console", "--", t["bundle"], *games[flavor]["arguments"]],
                              stdout=log, stderr=subprocess.STDOUT, env=env).returncode
    print(f"the game ended (devicectl exit {code}); an install or another start ends it too")


def shot(name):
    t = target()
    shown, count = screen(t["udid"])
    if not shown:
        die("the screen is off")
    png, jpg = OUT / "shot.png", OUT / f"{name}.jpg"
    devicectl("device", "capture", "screenshot", "--device", t["udid"], "--display-unique-id", str(shown["uniqueId"]),
              "--destination", str(png))
    subprocess.run(["sips", "-Z", "1300", "-s", "format", "jpeg", str(png), "--out", str(jpg)], check=True, capture_output=True)
    png.unlink()
    size = subprocess.run(["sips", "-g", "pixelWidth", "-g", "pixelHeight", str(jpg)], check=True, capture_output=True, text=True)
    w, h = (int(n) for n in re.findall(r"pixel(?:Width|Height): (\d+)", size.stdout))
    (OUT / "picture.json").write_text(json.dumps([w, h]))
    print(f"{jpg}  {w}x{h}" + ("" if count == 1 else ", folded" if shown["primary"] else ", unfolded"))


def main():
    OUT.mkdir(mode=0o700, exist_ok=True)
    command, args = (sys.argv[1], sys.argv[2:]) if len(sys.argv) > 1 else ("", [])
    wants = {"check": 0, "install": 0, "restore": 0, "play": 0, "start": 1, "shot": 1, "tap": 2, "hold": 2, "drag": 4,
             "pinch": 4, "look": 4, "log": 0}
    if command not in wants or len(args) < wants[command]:
        sys.exit(__doc__)
    n = [float(a) for a in args] if command in ("tap", "hold", "drag", "pinch", "look") else []
    if command == "check": check()
    elif command == "install": install(True)
    elif command == "restore": install(False)
    elif command == "start": start(args[0])
    elif command == "shot": shot(args[0])
    elif command == "play": play(sys.stdin.read().splitlines())
    elif command == "tap": play([f"down 1 {n[0]} {n[1]}", "wait 80", "up 1"])
    elif command == "hold": play([f"down 1 {n[0]} {n[1]}", f"wait {n[2] if len(n) > 2 else 800:g}", "up 1"])
    elif command == "drag": play(glide([tuple(n[:4])]))
    elif command == "pinch":
        x, y, a, b = n[0], n[1], n[2] / 2, n[3] / 2
        play(glide([(x - a, y, x - b, y), (x + a, y, x + b, y)]))
    elif command == "look":
        x, y, dx, dy = n[:4]
        play(glide([(x - 50, y, x - 50 + dx, y + dy), (x + 50, y, x + 50 + dx, y + dy)]))
    elif command == "log":
        print(mask("\n".join([l for l in console().splitlines() if (args[0] if args else "") in l][-20:])))


main()
