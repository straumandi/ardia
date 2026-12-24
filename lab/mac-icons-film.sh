set -uo pipefail
out=$PWD/target/icons; mkdir -p "$out"; v=0.2.53-nightly.10; u=https://github.com/ardia-browser/ardia/releases/download/v$v/Ardia-$v.zip
curl -fsSL --retry 3 -o "$RUNNER_TEMP/a.zip" "$u" || exit 1
tar -xzf "$(find "$AGENT_DOWNLOADS" -name artifact.tgz | head -1)" -C "$RUNNER_TEMP" || exit 1
for side in before after; do mkdir -p "$HOME/$side"; ditto -xk "$RUNNER_TEMP/a.zip" "$HOME/$side"; app=$(find "$HOME/$side" -maxdepth 2 -name '*.app' | head -1)
  [ $side = before ] || { x=$(find "$RUNNER_TEMP" -name Ardia.xz | head -1); xz -dc "$x" > "$app/Contents/MacOS/Ardia"; }
  xattr -cr "$app"; codesign --force --deep --sign - "$app" 2>&1 | tail -1; done
mkdir -p "$HOME/page"; python3 -I lab/icons-page.py "$HOME/page"
python3 -I -m http.server 8791 --bind 127.0.0.1 --directory "$HOME/page" >/dev/null 2>&1 &
for side in before after; do perl -e 'alarm 200; exec @ARGV' python3 -I lab/icons-film.py "$(find "$HOME/$side" -maxdepth 2 -name '*.app' | head -1)" $side "$out"; echo "STEP $side $?"; pkill -f "$HOME/$side" ; sleep 3; done
exit 0
