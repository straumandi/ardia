import json, pathlib, subprocess, sys, time
app, out = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
home = pathlib.Path.home()


def running():
    return [int(p) for p in subprocess.run(["pgrep", "-f", str(app / "Contents/MacOS/Ardia")], capture_output=True, text=True).stdout.split()]


def start(data):
    subprocess.run(["open", "-n", "--env", f"ARDIA_DATA_DIR={data}", str(app), "--args", "--no-onboarding"], check=True)
    for _ in range(100):
        if running():
            break
        time.sleep(0.2)
    time.sleep(15)
    print("STARTED", running()[:2], flush=True)


def end():
    for pid in running():
        subprocess.run(["kill", "-TERM", str(pid)])
    for _ in range(100):
        if not running():
            break
        time.sleep(0.2)
    time.sleep(3)
    print("ENDED", running(), flush=True)


def shot(name):
    subprocess.run(["screencapture", "-x", str(out / f"{name}.png")], check=True)
    print("SHOT", name, flush=True)


def config(data, **settings):
    folder = data / "config"
    folder.mkdir(exist_ok=True)
    fresh = folder / "config.new"
    fresh.write_text(json.dumps({"settings": settings}))
    fresh.replace(folder / "config.json")
    print("SET", settings, flush=True)


session = {"version": 2, "profiles": {"default": {"id": "default", "name": "Personal", "color": "purple", "icon": None, "createdAt": 1}}, "profileOrder": ["default"],
           "windows": [{"id": "w1", "profileId": "default", "incognito": False, "sidebarOpen": True, "frame": [40, 40, 900, 500], "createdAt": 1, "tabIds": [], "activeTabIds": {}}],
           "windowOrder": ["w1"], "focusedWindowId": "w1", "tabs": [], "groups": [], "splits": [], "closedTabs": [], "closedWindows": [], "closedGroups": [], "cleanedTabs": [],
           "settings": {"defaultProfileId": "default", "onboardingCompleted": True, "restoreSession": True, "warnBeforeQuitting": False}}
data = home / "d-dock"
data.mkdir(mode=0o700)
(data / "session.json").write_text(json.dumps(session))
(data / "telemetry.json").write_text(json.dumps({"version": 2, "sharing": False, "installId": "99999999-2222-4333-8444-555555555555", "decidedAt": 1, "askDoneAt": 1, "epoch": "q", "crashCursor": 1}))
config(data, appIconTintWithTheme=True)
start(data)
shot("1-tint-on")
for name, value in (("2-tint-off", False), ("3-tint-on-again", True), ("4-tint-off-again", False)):
    config(data, appIconTintWithTheme=value)
    time.sleep(5)
    shot(name)
end()
start(data)
shot("5-after-restart")
end()
