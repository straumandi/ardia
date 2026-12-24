set -uo pipefail
mkdir -p target/saves; rm -f target/saves/*; root=$PWD; . scripts/lib/cargo-path.sh; ardia_cargo_on_path cargo
v=0.2.53-nightly.10; n=Ardia-$v-linux-x64.tar.xz; u=https://github.com/ardia-browser/ardia/releases/download/v$v
(cd "$RUNNER_TEMP" && curl -fsSL --retry 3 -O "$u/$n" && curl -fsSL --retry 3 -O "$u/$n.sha256" && sha256sum -c "$n.sha256") & get=$!
lib=$(CARGO_INCREMENTAL=0 scripts/linux/build-gpui.sh app-lib --cpu x64 --profile ci-package --native --target-dir "$root/target/lab" 2> target/saves/build.log | tail -1); echo "STEP build $? $lib"; [ -f "$lib" ] || { tail -40 target/saves/build.log; exit 1; }
for turn in 1 2 3; do bash scripts/linux/apt-install.sh xvfb openbox xdotool imagemagick ffmpeg libgtk-3-0t64 libnss3 libxss1 libasound2t64 libgbm1 dbus-x11 xz-utils > "$RUNNER_TEMP/apt.log" 2>&1 && break; done; echo "STEP tools $?"; xz -T0 -3 -c "$lib" > target/saves/little.so.xz
wait $get || exit 1
sudo sysctl -qw kernel.apparmor_restrict_unprivileged_userns=0 || true
Xvfb :77 -screen 0 1280x900x24 >/dev/null 2>&1 & sleep 2; DISPLAY=:77 openbox >/dev/null 2>&1 & sleep 1
for side in before after; do
  mkdir -p "$HOME/$side"; tar -xJf "$RUNNER_TEMP/$n" -C "$HOME/$side"
  [ "$side" = before ] || install -m 755 "$lib" "$(find "$HOME/$side" -name libardia_app.so)"
  DISPLAY=:77 timeout 240 dbus-run-session -- python3 -I lab/little-film.py "$(find "$HOME/$side" -maxdepth 3 -path '*bin/ardia' | head -1)" "$side" "$root/target/saves"; echo "STEP $side $?"
done
exit 0
