import sys, time
pid, seconds = sys.argv[1], float(sys.argv[2])
IDLE = {"232", "281", "441", "7", "271"}
base = f"/proc/{pid}/task/{pid}"
def busy():
    with open(base + "/stat") as f: state = f.read().rsplit(") ", 1)[1][0]
    if state == "R": return True
    with open(base + "/syscall") as f: number = f.read().split(" ", 1)[0].strip()
    return number not in IDLE and number != "running" or number == "running"
print("ready", flush=True)
begin = time.monotonic(); since = None; spans = []; samples = 0; last_idle = begin; quiet = 0
while time.monotonic() - begin < seconds:
    now = time.monotonic(); samples += 1
    if busy():
        if since is None: since = now
        quiet = 0
    else:
        quiet += 1
        if since is not None and quiet >= 2:
            spans.append((now - since, since - begin)); since = None
    time.sleep(0.0005)
if since is not None: spans.append((time.monotonic() - since, since - begin))
spans.sort(reverse=True)
top = ", ".join(f"{1000 * length:.0f} ms at {1000 * at:.0f}" for length, at in spans[:3])
print(f"longest {1000 * (spans[0][0] if spans else 0):.0f} ms | busy in all {1000 * sum(s[0] for s in spans):.0f} ms | the three longest: {top} | {samples} samples", flush=True)
