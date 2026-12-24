import http.server, json, os, pathlib, socket, subprocess, sys, threading, time, urllib.parse
import numpy as np
import pyautogui
from PIL import Image
APP, OUT = sys.argv[1], pathlib.Path(sys.argv[2])
MAC = sys.platform == "darwin"
OUT.mkdir(parents=True, exist_ok=True)
pyautogui.FAILSAFE = False
STORE = "https://chromewebstore.google.com/detail/"
FIRST, SECOND = "ddkjiahejlhfcafbddmgiahcphecmpfh", "eimadpbcbfnmbkopoojfekhnkhdbieeh"
seen, verdicts = [], []
PAGE = b"""<!doctype html><title>input</title><body style="margin:0;font:20px sans-serif"><p style="padding:20px">click and type</p><input id=i style="position:fixed;left:10%;top:40%;width:80%;height:60px;font-size:24px"><script>
const say=(what,value)=>fetch('/log?'+new URLSearchParams({page:location.pathname,what,value}));
addEventListener('mousedown',e=>say('click',e.target.id||e.target.tagName),true);i.addEventListener('input',()=>say('text',i.value));</script>"""


class Site(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        url = urllib.parse.urlparse(self.path)
        if url.path == "/log":
            seen.append({k: v[0] for k, v in urllib.parse.parse_qs(url.query).items()})
        self.send_response(200)
        self.send_header("content-type", "text/html")
        self.end_headers()
        self.wfile.write(b"ok" if url.path == "/log" else PAGE)

    def log_message(self, *_):
        pass


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Site)
threading.Thread(target=server.serve_forever, daemon=True).start()
SITE = f"http://127.0.0.1:{server.server_port}/"


class Control:
    def __init__(self, data):
        if MAC:
            s = socket.socket(socket.AF_UNIX)
            s.settimeout(20)
            s.connect(str(data / "ArdiaControl.sock"))
            self.read, self.write = lambda: s.recv(1 << 16), s.sendall
        else:
            names = sorted((n for n in os.listdir("\\\\.\\pipe\\") if n.startswith("ardia-control-")), key=len)
            if not names:
                raise OSError("no control pipe yet")
            f = open("\\\\.\\pipe\\" + names[0], "r+b", buffering=0)
            self.read, self.write = lambda: f.read(1 << 16), f.write
        self.rest, self.n = b"", 0
        self("hello", protocol=4)

    def __call__(self, method, **params):
        self.n += 1
        self.write((json.dumps({"id": self.n, "method": method, "params": params}) + "\n").encode())
        while True:
            while b"\n" in self.rest:
                line, self.rest = self.rest.split(b"\n", 1)
                reply = json.loads(line)
                if reply.get("id") == self.n:
                    if reply.get("error"):
                        raise RuntimeError(f"{method}: {reply['error']}")
                    return reply.get("result")
            chunk = self.read()
            if not chunk:
                raise RuntimeError(f"{method}: closed")
            self.rest += chunk


def say(*what):
    print(time.strftime("%H:%M:%S"), *what, flush=True)


def verdict(name, good, detail=""):
    verdicts.append((name, bool(good)))
    say("VERDICT", "ok  " if good else "FAIL", name, detail)


def look(name=None):
    if MAC:
        path = OUT / "now.png"
        subprocess.run(["screencapture", "-x", str(path)], check=True)
        picture = Image.open(path).convert("RGB")
    else:
        picture = pyautogui.screenshot().convert("RGB")
    if name:
        picture.save(OUT / f"{name}.png")
    return np.asarray(picture).astype(int)


def runs(mask, wide, tall):
    found = []
    for y in np.flatnonzero(mask.sum(axis=1) >= wide):
        edge = np.flatnonzero(np.diff(np.concatenate(([0], mask[y].view(np.int8), [0]))))
        for a, b in zip(edge[::2], edge[1::2]):
            if b - a < wide:
                continue
            for one in found:
                if y - one[3] <= 14 and abs((a + b) / 2 - (one[0] + one[1]) / 2) < 25:
                    one[0], one[1], one[3] = min(one[0], a), max(one[1], b), y
                    break
            else:
                found.append([a, b, y, y])
    return [f for f in found if f[3] - f[2] >= tall]


def inside(view, frame):
    x, y, w, h = [int(v) for v in frame]
    keep = np.zeros(view.shape[:2], bool)
    keep[max(y, 0):y + h, max(x, 0):x + w] = True
    return keep


def blue(view, frame):
    r, g, b = view[..., 0], view[..., 1], view[..., 2]
    return sorted((f for f in runs((r < 70) & (g > 60) & (g < 135) & (b > 170) & inside(view, frame), 18, 24) if f[1] - f[0] >= 60), key=lambda f: f[2])


def dark(view, frame):
    found = []
    for a, b, top, bottom in runs((view.max(axis=2) < 45) & inside(view, frame), 60, 18):
        if not (95 <= b - a <= 200 and 20 <= bottom - top <= 38) or top < 12 or bottom + 12 >= len(view) or a < 12:
            continue
        around = np.concatenate([view[top - 8, a:b], view[bottom + 8, a:b], view[top:bottom, a - 4]])
        if np.median(around) > 170 and (around.min(axis=1) > 120).mean() > 0.95:
            found.append([a, b, top, bottom])
    return found


def press(x, y):
    pyautogui.moveTo(int(x), int(y), duration=0.2)
    time.sleep(0.25)
    pyautogui.click()


def frame_of(window):
    g = control("windows.geometry", window=window)
    x, y, w, h = g["frame"]
    if MAC:
        y = pyautogui.size()[1] - y - h
    return [x, y, w, h]


def wait_for(seconds, test):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        value = test()
        if value:
            return value
        time.sleep(0.4)
    return None


def store(extension, name):
    window = control("littleArdia.open", url=STORE + extension)
    window = window.get("id") or window.get("window")
    time.sleep(3)
    frame = frame_of(window)
    say("LITTLE", window, frame)
    if not wait_for(40, lambda: len(blue(look(), frame)) >= 1):
        look(f"{name}-no-page")
        raise SystemExit(f"{name}: the store page did not appear")
    time.sleep(4)
    return window, frame


def add_button(frame, name):
    for _ in range(4):
        view = look()
        buttons = blue(view, frame)
        for a, b, top, bottom in buttons[1:]:
            middle = (top + bottom) // 2
            if view[middle, a - 14].min() < 250 and b - a > 90:
                say("BANNER closed at", a - 85, middle)
                press(a - 85, middle)
                time.sleep(2)
                break
            if b - a > 90:
                return (a + b) // 2, middle, (buttons[0][2] + buttons[0][3]) // 2
        else:
            time.sleep(2)
    look(f"{name}-no-button")
    raise SystemExit(f"{name}: no Add button, blue parts {buttons}")


def ask(frame, name):
    x, y, header = add_button(frame, name)
    press(x, y)
    found = wait_for(20, lambda: dark(look(), frame))
    look(f"{name}-question")
    verdict(f"{name}: the question appears", found, found)
    if not found:
        raise SystemExit("no question")
    time.sleep(1)
    return dark(look(), frame)[-1], header


def type_in_store(frame, header, text, name):
    x, y, w, h = [int(v) for v in frame]
    area = lambda: look()[header - 14:header + 14, x + int(w * 0.36):x + int(w * 0.6)]
    press(x + w * 0.5, header)
    time.sleep(1)
    pyautogui.hotkey("command" if MAC else "ctrl", "a")
    pyautogui.press("backspace")
    time.sleep(0.8)
    empty = area()
    pyautogui.write(text, interval=0.08)
    time.sleep(1.2)
    typed = area()
    look(name)
    changed = int((np.abs(typed - empty).max(axis=2) > 60).sum())
    verdict(f"{name}: the store's search field takes a click and keys", changed > 60, f"{changed} pixels changed, look at {name}.png")
    pyautogui.hotkey("command" if MAC else "ctrl", "a")
    pyautogui.press("backspace")
    pyautogui.press("escape")
    time.sleep(1)


def type_in_page(window, path, text):
    seen.clear()
    x, y, w, h = frame_of(window)
    press(x + w * 0.55, y + h * 0.5)
    time.sleep(0.8)
    if not any(one["what"] == "click" for one in seen):
        say("no click seen at", x + w * 0.55, y + h * 0.5)
    field = None
    view = look()
    for step in range(0, 9):
        press(x + w * 0.55, y + h * (0.36 + step * 0.03))
        time.sleep(0.4)
        if any(one["what"] == "click" and one["value"] == "i" for one in seen):
            field = step
            break
    pyautogui.write(text, interval=0.08)
    time.sleep(1.2)
    got = [one for one in seen if one["page"] == path]
    look(path.strip("/"))
    verdict(f"{path}: click arrives", any(one["what"] == "click" for one in got), field)
    verdict(f"{path}: keys arrive", any(one["what"] == "text" and one["value"].endswith(text) for one in got), got[-1:] )


def installed(extension):
    rows = control("extensions.list")
    rows = rows if isinstance(rows, list) else rows.get("extensions", [])
    return any(extension in json.dumps(one) for one in rows)


data = pathlib.Path.home() / f"install-{int(time.time())}"
data.mkdir(mode=0o700)
size = pyautogui.size()
main_frame = [10, 60, 1000, 640]
state = {"version": 2, "profiles": {"default": {"id": "default", "name": "Personal", "color": "blue", "icon": None, "createdAt": 1}}, "profileOrder": ["default"],
         "windows": [{"id": "w1", "profileId": "default", "incognito": False, "sidebarOpen": True, "frame": main_frame, "createdAt": 1, "tabIds": [], "activeTabIds": {}}],
         "windowOrder": ["w1"], "focusedWindowId": "w1", "tabs": [], "groups": [], "splits": [], "closedTabs": [], "closedWindows": [], "closedGroups": [], "cleanedTabs": [],
         "settings": {"defaultProfileId": "default", "onboardingCompleted": True, "restoreSession": True, "warnBeforeQuitting": False, "cliControl": True}}
(data / "session.json").write_text(json.dumps(state))
(data / "telemetry.json").write_text(json.dumps({"version": 2, "sharing": False, "installId": "99999999-2222-4333-8444-555555555555", "decidedAt": 1, "askDoneAt": 1, "epoch": "q", "crashCursor": 1}))
args = ["--no-onboarding", "--use-mock-keychain"]
if MAC:
    subprocess.run(["open", "-n", "--env", f"ARDIA_DATA_DIR={data}", APP, "--args", *args], check=True)
else:
    child = subprocess.Popen([str(pathlib.Path(APP) / "Ardia.exe"), *args[:1]], cwd=APP, env=dict(os.environ, ARDIA_DATA_DIR=str(data)))
control = None
for _ in range(150):
    try:
        control = Control(data)
        control("status")
        break
    except (OSError, RuntimeError, ValueError) as problem:
        last, control = problem, None
        time.sleep(0.5)
if control is None:
    look("no-answer")
    raise SystemExit(f"no answer: {last!r}")
say("running, screen", size)
code = 0
try:
    time.sleep(5)
    rows = control("tabs.list")
    rows = rows if isinstance(rows, list) else rows["tabs"]
    main = rows[0]["window"]
    control("new_tab", url=SITE + "main")
    time.sleep(3)
    little, frame = store(FIRST, "cancel")
    look("0-store")
    accept, header = ask(frame, "cancel")
    press(accept[0] - 40, (accept[2] + accept[3]) // 2)
    gone = wait_for(8, lambda: not dark(look(), frame))
    verdict("cancel: the question goes away", gone)
    verdict("cancel: nothing was added", not installed(FIRST))
    type_in_store(frame, header, "abc", "1-after-cancel")
    accept, header = ask(frame, "add")
    press((accept[0] + accept[1]) // 2, (accept[2] + accept[3]) // 2)
    verdict("add: the extension is installed", wait_for(60, lambda: installed(FIRST)))
    time.sleep(4)
    look("2-added")
    verdict("add: the question is gone", not dark(look(), frame), dark(look(), frame))
    type_in_store(frame, header, "def", "3-after-add")
    control("littleArdia.close", window=little)
    time.sleep(2)
    little, frame = store(SECOND, "close")
    ask(frame, "close")
    x, y, w, h = [int(v) for v in frame]
    if MAC:
        view = look()
        part = view[max(y, 0):y + 60, max(x, 0):x + 90]
        spot = np.argwhere((part[..., 0] > 220) & (part[..., 1] < 120) & (part[..., 2] < 120))
        say("RED", len(spot))
        cy, cx = spot.mean(axis=0) if len(spot) else (20, 20)
        press(max(x, 0) + cx, max(y, 0) + cy)
    else:
        press(x + w - 24, y + 16)

    def closed():
        try:
            control("windows.geometry", window=little)
            return False
        except RuntimeError:
            return True
    by_hand = wait_for(6, closed)
    verdict("close: the close button closes the window while it asks", by_hand)
    look("4-closed")
    if not by_hand:
        pyautogui.hotkey(*(("command", "w") if MAC else ("ctrl", "w")))
        verdict("close: the shortcut closes it", wait_for(5, closed))
        if not closed():
            control("littleArdia.close", window=little)
    time.sleep(2)
    verdict("close: nothing was added", not installed(SECOND))
    type_in_page(main, "/main", "main")
    opened = control("littleArdia.open", url=SITE + "little")
    time.sleep(4)
    type_in_page(opened.get("id") or opened.get("window"), "/little", "little")
    control("littleArdia.close", window=opened.get("id") or opened.get("window"))
    time.sleep(1)
    little, frame = store(SECOND, "again")
    _, _, header = add_button(frame, "again")
    type_in_store(frame, header, "ghi", "5-store-after-close")
    accept, header = ask(frame, "again")
    pyautogui.press("escape")
    verdict("again: Escape answers the question", wait_for(8, lambda: not dark(look(), frame)))
    type_in_store(frame, header, "jkl", "6-after-escape")
except (SystemExit, RuntimeError, OSError) as problem:
    say("STOPPED", repr(problem))
    look("stopped")
    code = 1
(OUT / "now.png").unlink(missing_ok=True)
say("RESULT", sum(good for _, good in verdicts), "of", len(verdicts), "ok;", [name for name, good in verdicts if not good])
os._exit(code or (0 if all(good for _, good in verdicts) else 2))
