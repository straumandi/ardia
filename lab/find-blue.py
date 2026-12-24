import subprocess, sys
raw = subprocess.run(["convert", sys.argv[1], "-depth", "8", "rgb:-"], capture_output=True, check=True).stdout
w, h = map(int, subprocess.run(["identify", "-format", "%w %h", sys.argv[1]], capture_output=True, text=True, check=True).stdout.split())
rows = {}
for y in range(int(sys.argv[2]) if len(sys.argv) > 2 else 400, h - 40):
    run = best = end = 0
    for x in range(w):
        r, g, b = raw[(y * w + x) * 3:(y * w + x) * 3 + 3]
        run = run + 1 if r < 60 and 70 < g < 130 and b > 180 else 0
        if run > best:
            best, end = run, x
    if best >= 60:
        rows[y] = (best, end)
if not rows:
    raise SystemExit("no blue button")
ys = sorted(rows)
first = [ys[0]]
for y in ys[1:]:
    if y - first[-1] > 2:
        break
    first.append(y)
mid = first[len(first) // 2]
best, end = rows[mid]
print(end - best // 2, mid, best, len(first))
