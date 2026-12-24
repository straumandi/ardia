set -uo pipefail
out=$PWD/target/icons; mkdir -p "$out"; v=0.2.53-nightly.10; u=https://github.com/ardia-browser/ardia/releases/download/v$v/Ardia-$v.zip
mkdir -p "$HOME/t" && curl -fsSL --retry 3 -o "$RUNNER_TEMP/a.zip" "$u" && ditto -xk "$RUNNER_TEMP/a.zip" "$HOME/t" || exit 1
app=$(find "$HOME/t" -maxdepth 2 -name '*.app' | head -1); echo "app $app $(defaults read "$app/Contents/Info" CFBundleVersion)"
xattr -dr com.apple.quarantine "$app" 2>/dev/null; system_profiler SPDisplaysDataType | grep -i resolution
perl -e 'alarm 300; exec @ARGV' python3 -I lab/dock.py "$app" "$out"; echo "STEP dock $?"
