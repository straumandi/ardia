import json, os, pathlib, signal, subprocess, sys, time, urllib.request
source = pathlib.Path(__file__).with_name("saves.py").read_text().split("\nfor turn in range(1, TRIES + 1):")[0]
app, side, out = sys.argv[1], sys.argv[2], pathlib.Path(sys.argv[3])
sys.argv = ["saves.py", app, "film", str(out), "1"]
exec(compile(source, "saves.py", "exec"))
STORE = "https://chromewebstore.google.com/detail/ublock-origin-lite/ddkjiahejlhfcafbddmgiahcphecmpfh"
data = HOME / f"film-{side}"
data.mkdir(mode=0o700)
state = session()
state["windows"][0]["frame"] = [40, 40, 1200, 800]
(data / "session.json").write_text(json.dumps(state))
(data / "telemetry.json").write_text(json.dumps({"version": 2, "sharing": False, "installId": "99999999-2222-4333-8444-555555555555", "decidedAt": 1, "askDoneAt": 1, "epoch": "q", "crashCursor": 1}))
log = HOME / f"{data.name}.log"
log.touch()
control, pid = start(data, log)
time.sleep(6)
little = {"id": "w1"}
control("new_tab", url=STORE)
print("LITTLE", json.dumps(little)[:300], flush=True)
window = little.get("id") or little.get("window")
time.sleep(20)
shown = subprocess.run("xdotool search --onlyvisible --name '.*' | while read w; do echo $w $(xdotool getwindowname $w) $(xdotool getwindowgeometry --shell $w | tr '\\n' ' '); done", shell=True, capture_output=True, text=True, env=dict(os.environ, DISPLAY=":77")).stdout
print("WINDOWS", shown[:1200], flush=True)
shot(f"{side}-0-banner.png")
banner = subprocess.run(["python3", "-I", str(pathlib.Path(__file__).with_name("find-blue.py")), str(out / f"{side}-0-banner.png"), "150"], capture_output=True, text=True).stdout.split()
print("BANNER", banner, flush=True)
keys("mousemove", "1018", "298")
time.sleep(0.4)
keys("click", "1")
time.sleep(4)
shot(f"{side}-1-page.png")
film = subprocess.Popen(["ffmpeg", "-loglevel", "error", "-y", "-f", "x11grab", "-framerate", "60", "-video_size", "1280x900", "-i", ":77", "-c:v", "libx264", "-preset", "veryfast", "-pix_fmt", "yuv420p", "-movflags", "+faststart", str(out / f"{side}.mp4")], stdin=subprocess.PIPE)
time.sleep(1.5)
place = subprocess.run(["python3", "-I", str(pathlib.Path(__file__).with_name("find-blue.py")), str(out / f"{side}-1-page.png"), "190"], capture_output=True, text=True)
print("BUTTON", place.stdout.strip(), place.stderr[-300:], flush=True)
if not place.stdout.strip():
    film.communicate(b"q")
    raise SystemExit("no button to press")
x, y = place.stdout.split()[:2]
keys("mousemove", x, y)
time.sleep(0.5)
keys("click", "1")
time.sleep(6)
shot(f"{side}-2-after-click.png")
if False:
    keys("key", "Escape")
    time.sleep(2.5)
    shot("after-3-escape.png")
    keys("mousemove", x, y)
    time.sleep(0.5)
    keys("click", "1")
    time.sleep(4)
    keys("key", "Tab")
    time.sleep(0.4)
    shot("after-4-again.png")
    subprocess.run("true")
time.sleep(1)
film.communicate(b"q")
try:
    print("EXTENSIONS", json.dumps(control("extensions.list"))[:500], flush=True)
except RuntimeError as problem:
    print("EXTENSIONS", problem, flush=True)
os.killpg(os.getpgid(pid), signal.SIGKILL)
