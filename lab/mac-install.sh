set -uo pipefail
out=$PWD/target/install; mkdir -p "$out"; v=0.2.53; u=https://github.com/ardia-browser/ardia/releases/download/v$v/Ardia-$v.zip
curl -fsSL --retry 3 -o "$RUNNER_TEMP/a.zip" "$u" & get=$!
python3 -m venv "$RUNNER_TEMP/py" && "$RUNNER_TEMP/py/bin/pip" -q install pyautogui pillow numpy pyobjc-framework-Quartz 2>&1 | tail -2; echo "STEP tools $?"
wait $get || exit 1
tar -xzf "$(find "$AGENT_DOWNLOADS" -name artifact.tgz | head -1)" -C "$RUNNER_TEMP" || exit 1
mkdir -p "$HOME/t"; ditto -xk "$RUNNER_TEMP/a.zip" "$HOME/t"; app=$(find "$HOME/t" -maxdepth 2 -name '*.app' | head -1)
xz -dc "$(find "$RUNNER_TEMP" -name Ardia.xz | head -1)" > "$app/Contents/MacOS/Ardia"; ls -la "$app/Contents/MacOS"
xattr -cr "$app"; codesign --force --deep --sign - "$app" 2>&1 | tail -1
for turn in 1 2; do perl -e 'alarm 420; exec @ARGV' "$RUNNER_TEMP/py/bin/python" lab/install-real.py "$app" "$out/$turn"; code=$?; echo "STEP turn $turn exit $code"; pkill -f "$app"; sleep 3; [ $code = 1 ] || break; done
exit 0
