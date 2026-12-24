import json, pathlib, subprocess, sys, time
source = pathlib.Path(__file__).with_name("dock-control.py").read_text()
exec(compile(source, "dock-control.py", "exec"))
app, side, out = pathlib.Path(sys.argv[1]), sys.argv[2], pathlib.Path(sys.argv[3])
SITE = "http://127.0.0.1:8791/"
data = pathlib.Path.home() / f"d-{side}"
data.mkdir(mode=0o700)
session = {"version": 2, "profiles": {"default": {"id": "default", "name": "Personal", "color": "blue", "icon": None, "createdAt": 1}}, "profileOrder": ["default"],
           "windows": [{"id": "w1", "profileId": "default", "incognito": False, "sidebarOpen": True, "frame": [20, 40, 960, 600], "createdAt": 1, "tabIds": [], "activeTabIds": {}}],
           "windowOrder": ["w1"], "focusedWindowId": "w1", "tabs": [], "groups": [], "splits": [], "closedTabs": [], "closedWindows": [], "closedGroups": [], "cleanedTabs": [],
           "settings": {"defaultProfileId": "default", "onboardingCompleted": True, "restoreSession": True, "warnBeforeQuitting": False, "cliControl": True, "bookmarksBar": "always", "showBookmarks": True, "engineMode": "webkit", "pageEngine": "webkit"}}
(data / "session.json").write_text(json.dumps(session))
(data / "telemetry.json").write_text(json.dumps({"version": 2, "sharing": False, "installId": "99999999-2222-4333-8444-555555555555", "decidedAt": 1, "askDoneAt": 1, "epoch": "q", "crashCursor": 1}))
subprocess.run(["open", "-n", "--env", f"ARDIA_DATA_DIR={data}", str(app), "--args", "--no-onboarding"], check=True)
control, last = None, None
for _ in range(200):
    try:
        control = Control(data / "ArdiaControl.sock")
        control("status")
        break
    except (OSError, RuntimeError, ValueError) as problem:
        last, control = problem, None
        time.sleep(0.3)
if control is None:
    raise SystemExit(f"no answer: {last!r}")
time.sleep(5)
for title in ("Work", "Recipes", "Travel"):
    try:
        print("FOLDER", json.dumps(control("bookmarks.addFolder", title=title))[:160], flush=True)
    except RuntimeError as problem:
        print("FOLDER", problem, flush=True)
control("new_tab", url=SITE + "icons.html")
time.sleep(8)
rows = control("tabs.list")
rows = rows if isinstance(rows, list) else rows["tabs"]
for row in rows:
    if SITE in (row.get("url") or ""):
        print("TAB", json.dumps({k: v for k, v in row.items() if k in ("url", "engine", "favicon", "faviconUrl", "icon", "title")})[:400], flush=True)
        try:
            print("GET", json.dumps(control("tabs.get", tab=row["id"]))[:900], flush=True)
        except RuntimeError as problem:
            print("GET", problem, flush=True)
subprocess.run(["screencapture", "-x", str(out / f"{side}.png")], check=True)
print("SHOT", side, flush=True)
