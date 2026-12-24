set -uo pipefail
mkdir -p target/saves; root=$PWD; v=0.2.53-nightly.10; n=Ardia-$v-linux-x64.tar.xz; u=https://github.com/ardia-browser/ardia/releases/download/v$v
(cd "$RUNNER_TEMP" && curl -fsSL --retry 3 -O "$u/$n" && curl -fsSL --retry 3 -O "$u/$n.sha256" && sha256sum -c "$n.sha256") & get=$!
for turn in 1 2 3; do bash scripts/linux/apt-install.sh xvfb openbox xdotool imagemagick ffmpeg libgtk-3-0t64 libnss3 libxss1 libasound2t64 libgbm1 dbus-x11 xz-utils > "$RUNNER_TEMP/apt.log" 2>&1 && break; done; echo "STEP tools $?"
wait $get || exit 1
sudo sysctl -qw kernel.apparmor_restrict_unprivileged_userns=0 || true
Xvfb :77 -screen 0 1280x900x24 >/dev/null 2>&1 & sleep 2; DISPLAY=:77 openbox >/dev/null 2>&1 & sleep 1
mkdir -p "$HOME/main"; tar -xJf "$RUNNER_TEMP/$n" -C "$HOME/main"
DISPLAY=:77 timeout 240 dbus-run-session -- python3 -I lab/main-film.py "$(find "$HOME/main" -maxdepth 3 -path '*bin/ardia' | head -1)" browser "$root/target/saves"; echo "STEP browser $?"
exit 0
