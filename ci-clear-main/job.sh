#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); repo=$PWD; sides=${1:?published, fix or both}; kinds=${2:?the cases}; tries=${3:-1}; commit=${4:-}
out="${repo:?}/target/clear-mac"; mkdir -p "$out"; exec > >(tee "$out/run.log") 2>&1
stop() { echo "FATAL $1"; exit 1; }
locked() { ioreg -n Root -d1 | grep -q 'CGSSessionScreenIsLocked" *= *Yes'; }
work=$(mktemp -d); engine=8b1c61473b629158f75580b6fcc1526904ce0e6d; tag=0.2.53-nightly.10
echo "SYSTEM macOS $(sw_vers -productVersion) $(uname -m) $(sysctl -n hw.ncpu) cores"
if locked; then stop "the screen is locked"; fi; echo "NOTE the screen isn't locked"
swiftc -O -o "$work/hand" "$here/hand.swift" > "$out/swift.log" 2>&1 || { tail -20 "$out/swift.log"; stop "the helper for real clicks"; }
export HAND="$work/hand"; echo "NOTE $("$HAND" allowed || true), screen $("$HAND" screen)"
published() {
  curl -fsSL --retry 3 -o "$work/a.dmg" "https://github.com/ardia-browser/ardia/releases/download/v$tag/Ardia-$tag.dmg"
  [ "$(shasum -a 256 "$work/a.dmg" | cut -d' ' -f1)" = 970906d8d8c046bf18e3f1af9a92b835c0b20d69ec65014bd4077c27e97615d0 ] || stop "the disk image's checksum"
  mkdir "$work/published"; hdiutil attach -nobrowse -readonly -mountpoint "$work/image" "$work/a.dmg" > /dev/null; ditto "$work/image/Ardia.app" "$work/published/Ardia.app"; hdiutil detach "$work/image" > /dev/null || true
  codesign --verify --deep "$work/published/Ardia.app" || stop "the signature"
  echo "NOTE nightly.10 says it is $(plutil -extract CFBundleShortVersionString raw "$work/published/Ardia.app/Contents/Info.plist"), ${SECONDS}s"
}
fixed() {
  saved=$(find "${AGENT_DOWNLOADS:-$work/none}" -name artifact.tgz -print 2>/dev/null | sed -n 1p || true)
  mkdir "$work/fix"
  if [ -n "$saved" ]; then
    mkdir "$work/saved"; tar -xzf "$saved" -C "$work/saved"; tar -xzf "$work/saved/app.tgz" -C "$work/fix"; echo "NOTE the app of an earlier run: $(cat "$work/saved/commit.txt")"; cp "$work/saved/app.tgz" "$work/saved/commit.txt" "$out/"
  else
    git cat-file -e "$commit^{commit}" 2>/dev/null || git fetch -q --depth 1 origin "$commit"; git cat-file -e "$engine^{commit}" 2>/dev/null || git fetch -q --depth 1 origin "$engine"
    git worktree add -q --detach "$work/src" "$commit"
    ( cd "$work/src"; CARGO_PROFILE_DEV_DEBUG=0 CARGO_TARGET_DIR="$work/target" scripts/build-gpui-macos.sh --out "$work/fix" --engine-commit "$engine" ) > "$out/build.log" 2>&1 || { tail -40 "$out/build.log"; stop "the build"; }
    echo "BUILT $commit with the engine main names | ${SECONDS}s"; echo "$commit" > "$out/commit.txt"; tar -czf "$out/app.tgz" -C "$work/fix" .; echo "NOTE the app is saved, $(($(wc -c < "$out/app.tgz") >> 20)) MB"
  fi
}
exe() { local app; app=$(find "$1" -maxdepth 1 -name '*.app' | sed -n 1p); find "$app/Contents/MacOS" -maxdepth 1 -type f -iname ardia; }
case $sides in published) published ;; fix) fixed ;; both) published; fixed ;; *) stop "which side" ;; esac
"$HAND" words /dev/null 1024 > /dev/null 2>&1 || true
bad=0
for attempt in $(seq "$tries"); do for kind in ${kinds//,/ }; do for side in published fix; do
  [ -d "$work/$side" ] || continue
  name=$([ "$side" = fix ] && echo fix || echo nightly10); if locked; then stop "the screen locked itself"; fi
  code=0; caffeinate -d -i perl -e 'alarm shift; exec @ARGV' 400 node "$here/check.mjs" "$(exe "$work/$side")" "$name" "$out" "$kind" "$attempt" || code=$?
  [ $code = 0 ] || bad=1
done; done; done
echo "RAN exit $bad | ${SECONDS}s"; exit $bad
