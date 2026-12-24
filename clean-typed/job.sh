#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); repo=$PWD; export TIMES=${1:-1}; case "${2:-}" in pause*|film) SLOTS=1 ;; esac;  out="${repo:?}/target/clean-typed"; mkdir -p "$out"; exec > >(tee "$out/run.log") 2>&1
stop() { echo "FATAL $1"; exit 1; }
work=$(mktemp -d); base=https://github.com/ardia-browser/ardia/releases/download; os=$(uname -s)
sum() { if [ "$os" = Darwin ]; then shasum -a 256 "$1"; else sha256sum "$1"; fi | cut -d' ' -f1; }
get() { curl -fsSL --retry 3 -o "$work/$2" "$base/v$1/$2" && [ "$(sum "$work/$2")" = "$3" ] || { echo "FATAL $2: not fetched, or its checksum is wrong"; return 1; }; }
[ "$os" = Linux ] || stop "Linux only"
  echo "SYSTEM $(. /etc/os-release; echo "$PRETTY_NAME") $(uname -m) $(nproc) cores"
  get 0.2.52 Ardia-0.2.52-linux-x64.tar.xz e0cd7236df2c0fb97c758a1a8fb88cbef0be6418cd801cb9b13492346a9b4414 & a=$!
  get 0.2.53-nightly.10 Ardia-0.2.53-nightly.10-linux-x64.tar.xz f00c43f38d16299fdef9a896dda0afd074d75ba0198d8aae6172faf89a5928d5 & b=$!
  sudo apt-get update -q > /dev/null 2>&1 || true; sudo DEBIAN_FRONTEND=noninteractive timeout 300 apt-get install -y -q xvfb dbus-x11 libxtst6 mesa-vulkan-drivers imagemagick x11-utils openbox xdotool tesseract-ocr ffmpeg fonts-dejavu-core > "$out/apt.log" 2>&1 || { tail -5 "$out/apt.log"; stop "apt"; }
  wait $a; wait $b; echo "NOTE fetched, ${SECONDS}s"; unpack=()
  for v in 0.2.52 0.2.53-nightly.10; do mkdir "$work/$v"; tar -xJf "$work/Ardia-$v-linux-x64.tar.xz" -C "$work/$v" & unpack+=($!); done; for p in "${unpack[@]}"; do wait "$p" || stop "unpacking"; done; echo "NOTE both packages are unpacked, ${SECONDS}s"
  chmod +x "$here/hand-linux.sh"; export HAND="$here/hand-linux.sh"; exe() { find "$work/$1" -path '*bin/ardia' -type f -perm -u+x | sed -n 1p; }
  printf '#!/usr/bin/env bash\nopenbox & w=$!; sleep 2; code=0; "$@" || code=$?; kill $w; exit $code\n' > "$work/desk.sh"; run=(xvfb-run -a -s "-screen 0 2000x1100x24" dbus-run-session -- bash "$work/desk.sh")
commit=${3:-}; saved=; wanted=; fix=; before=; basic=; only=; table=prebuilt-engines-linux.tsv
for one in "${@:4}"; do case "$one" in saved=*) saved=${one#*=} ;; engine=*) wanted=${one#*=} ;; base=*) before=${one#*=} ;; only=*) only=${one#*=} ;; *) stop "unknown: $one" ;; esac; done
[ -z "$wanted" ] || [ -n "$commit" ] || stop "an engine can only be named together with a commit"
facts() {
  local manifest key from file has=unknown
  manifest=$(grep -rlF --include=manifest.json '"engine_key"' "$work/$1" 2>/dev/null | sed -n 1p || true)
  if [ -z "$manifest" ]; then says="engine not named in the package, #14460: unknown"; has14460=unknown; return; fi
  read -r key from < <(python3 -I -c 'import json,sys; m=json.load(open(sys.argv[1])); print(m.get("engine_key") or "-", m.get("source_commit") or "-")' "$manifest")
  if [[ "$from" =~ ^[0-9a-f]{40}$ ]] && file=$(curl -fsSL --retry 3 "https://raw.githubusercontent.com/ardia-browser/ardia/$from/engine/ardiacore-linux/src/ardia/linux/ac_linux_host.cc"); then
    if grep -q LinuxTabKeptAwakeNow <<< "$file"; then has=yes; else has=no; fi
  fi
  says="engine ${key:0:12} built from ${from:0:10}, #14460 in it: $has"; has14460=$has
}
if [ -n "$commit" ]; then
  [[ "$commit" =~ ^[0-9a-f]{40}$ ]] || stop "the commit has to be a full id"
  sudo apt-get install -y -q mold > /dev/null 2>&1 || true
  git cat-file -e "$commit^{commit}" 2>/dev/null || git fetch -q --depth 1 origin "$commit"; git worktree add -q --detach "$work/src" "$commit"; cd "$work/src"
  if [ -n "$wanted" ]; then
    [[ "$wanted" =~ ^[0-9a-f]{12,40}$ ]] || stop "an engine is named by at least the first 12 characters of its key"
    curl -fsSL --retry 3 -o "$work/published.tsv" "https://raw.githubusercontent.com/ardia-browser/ardia/main/packages/ardiacore/$table" || stop "the table of published engines"
    row=$(cat "packages/ardiacore/$table" "$work/published.tsv" | awk -F'\t' -v k="$wanted" 'index($1, k) == 1 && !seen { print; seen = 1 }'); [ -n "$row" ] || stop "no published Linux engine $wanted"
    IFS=$'\t' read -r key tag digest built <<< "$row"; own=$(engine/engine-key.sh --platform linux)
    printf '%s\t%s\t%s\t%s\n' "$own" "$tag" "$digest" "${built:-$key}" > "$work/named.tsv"; export ARDIACORE_PREBUILT_LINUX_TABLE="$work/named.tsv" ARDIACORE_PREBUILT_TABLE_URL=none
    echo "NOTE the build gets the named engine ${key:0:12} instead of its own ${own:0:12}"
  fi
  scripts/linux/fetch-engine.sh --nearest --deepen > "$work/pinned" 2> "$out/fetch.log" || { tail -20 "$out/fetch.log"; stop "the engine for $commit"; }
  engine=$(tail -1 "$work/pinned"); [ -f "$engine/manifest.json" ] || stop "no engine at '$engine'"
  one_side() {
    local folder=$1 at=$2 kept=$3 lib want found one
    git cat-file -e "$at^{commit}" 2>/dev/null || git fetch -q --depth 1 origin "$at"; git checkout -q --detach "$at"
    if [ -n "$saved" ] && tar -xzf "$AGENT_DOWNLOADS/$saved/artifact.tgz" -C "$work" "./$kept.so" "./$kept-source" 2>/dev/null && [ "$(cat "$work/$kept-source")" = "$at" ]; then lib=$work/$kept.so; echo "NOTE the saved app of ${at:0:10}"
    else lib=$(scripts/linux/build-gpui.sh app-lib --cpu x64 --native 2> "$out/build-$kept.log" | tail -1); [ -f "$lib" ] || { tail -60 "$out/build-$kept.log"; stop "the build of $at"; }; cp "$lib" "$work/$kept-built.so"; lib=$work/$kept-built.so; fi
    cp "$lib" "$out/$kept.so"; echo "$at" > "$out/$kept-source"
    python3 scripts/linux/package.py --out "$engine" --app-lib "$lib" --stage-only "$work/$folder" --no-ubo-seed --allow-host-glibc > "$out/package-$kept.log" 2>&1 || { tail -20 "$out/package-$kept.log"; stop "the package of $at"; }
    want=$(sum "$lib"); found=0; while IFS= read -r one; do [ "$(sum "$one")" != "$want" ] || found=1; done < <(find "$work/$folder" -type f -size +50M); [ "$found" = 1 ] || stop "the package of ${at:0:10} doesn't hold its app"
    echo "BUILT $at | ${SECONDS}s"
  }
  one_side built "$commit" app
  if [ -n "$before" ]; then [[ "$before" =~ ^[0-9a-f]{40}$ ]] || stop "the base has to be a full id"; one_side based "$before" base; basic=$(cd "$repo"; exe based); [ -x "$basic" ] || stop "no app inside the base"; fi
  cd "$repo"; fix=$(exe built); [ -x "$fix" ] || stop "no app inside the build of $commit"
fi
old=$(exe 0.2.52); new=$(exe 0.2.53-nightly.10); [ -x "$old" ] && [ -x "$new" ] || stop "no app inside a package"
echo "NOTE ready after ${SECONDS}s"; code=0; jobs=(); n=90; sets=("undo card" "asks list" "auto"); if [ -n "${2:-}" ]; then IFS=, read -r -a sets <<< "$2"; fi
sides=("0.2.52=$old" "nightly.10=$new"); [ -z "$basic" ] || sides=("base=$basic" "${sides[@]}"); [ -z "$fix" ] || sides=("fix=$fix" "${sides[@]}")
if [ -n "$only" ]; then kept=(); for one in "${sides[@]}"; do case ",$only," in *",${one%%=*},"*) kept+=("$one") ;; esac; done; sides=("${kept[@]}"); fi
for one in "${sides[@]}"; do for ways in "${sets[@]}"; do n=$((n + 1)); name="${one%%=*}-${ways%% *}"; expect=today; [ "${one%%=*}" != fix ] || expect=fixed; case "${one%%=*}" in fix) facts built ;; base) facts based ;; 0.2.52) facts 0.2.52 ;; *) facts 0.2.53-nightly.10 ;; esac; echo "ENGINE $name | $says" | tee -a "$out/engines.txt"; while [ "$(jobs -rp | wc -l)" -ge "${SLOTS:-6}" ]; do sleep 1; done
  EXPECT=$expect ENGINE_SAYS=$says ENGINE_14460=$has14460 xvfb-run -n "$n" -s "-screen 0 1300x1250x24" dbus-run-session -- bash "$work/desk.sh" timeout 1800 node "$here/clean.mjs" "${one%%=*}" "${one#*=}" "$out" $ways > "$out/$name.txt" 2>&1 & jobs+=("$!:$name")
done; done
for j in "${jobs[@]}"; do one=0; wait "${j%%:*}" || one=$?; if [ "$one" = 3 ]; then [ "$code" != 0 ] || code=3; elif [ "$one" != 0 ]; then code=1; fi; echo "=== ${j#*:}"; cat "$out/${j#*:}.txt"; done
case ",${2:-}," in *,sites,*) if command -v google-chrome > /dev/null; then echo "NOTE $(google-chrome --version)"; xvfb-run -n 140 -s "-screen 0 1300x950x24" dbus-run-session -- timeout 600 node "$here/chrome-check.mjs" "$(command -v google-chrome)" || echo "NOTE the Chrome check ended early"; else echo "NOTE no Chrome on this machine"; fi ;; esac
if [ -f "$out/film-nightly.10.mp4" ] && [ -f "$out/film-fix.mp4" ]; then
  F=/usr/share/fonts/truetype/dejavu; words() { local a=$1; shift; local text= from; while [ $# -gt 1 ]; do from=$1; shift; printf ",drawtext=fontfile=$F/DejaVuSans.ttf:text='%s':fontsize=19:fontcolor=0x334155:x=$a+(720-text_w)/2:y=52:enable='between(t,%s,%s)'" "$1" "$from" "${2:-99}"; shift; done; }
  same=(0 "The same page is open twice" 2.4 "Type a message in the first tab" 5.8 "Look at the second one, then go to another tab" 9.8 "Press the Clean Up Tabs shortcut")
  left=$(words 13 "${same[@]}" 11.2 "The tab with the message is closed" 13 "Undo" 15.3 "The tab is back, the message is gone"); right=$(words 747 "${same[@]}" 11.2 "The tab with the message stays open" 15.3 "The message is still there")
  ffmpeg -v error -y -i "$out/film-nightly.10.mp4" -i "$out/film-fix.mp4" -filter_complex "[0:v]setpts=PTS-STARTPTS,scale=720:-2[a];[1:v]setpts=PTS-STARTPTS,scale=720:-2[b];color=white:s=1480x600:r=60[w];[w][a]overlay=13:88:shortest=1[c];[c][b]overlay=747:88,drawtext=fontfile=$F/DejaVuSans-Bold.ttf:text='Before':fontsize=26:fontcolor=0xb91c1c:x=13+(720-text_w)/2:y=14,drawtext=fontfile=$F/DejaVuSans-Bold.ttf:text='After':fontsize=26:fontcolor=0x15803d:x=747+(720-text_w)/2:y=14$left$right" -r 60 -c:v libx264 -crf 18 -preset slow -pix_fmt yuv420p -movflags +faststart "$out/15939-before-after.mp4" && echo "NOTE film joined, $(ffprobe -v error -show_entries format=duration -of csv=p=0 "$out/15939-before-after.mp4") s" || { echo "FATAL the film wasn't joined"; code=1; }
fi
[ "$code" != 3 ] || echo "RESULT nothing failed except what is expected until #14460; not complete before that"
echo "RAN all exit $code | ${SECONDS}s"; exit "$code"
