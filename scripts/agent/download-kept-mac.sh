#!/bin/bash
set -uo pipefail
out="$PWD/early-stop-out"; mkdir -p "$out"; bad=0
note() { echo "RESULT $(TZ=Asia/Kolkata date +%H:%M:%S) $*" | tee -a "$out/results.txt"; }
main=$$
( sleep 2700; pkill -TERM -P "$main"; kill -TERM "$main" ) &
watchdog=$!
disk="$RUNNER_TEMP/other-disk"
tidy() { kill "$watchdog" 2>/dev/null; hdiutil detach "$disk" -force > /dev/null 2>&1; }
trap 'note "TIME IS UP"; tidy; exit 75' TERM
trap tidy EXIT
dest=crates/ardia-webkit/src/downloads/macos/destination.rs
moves=crates/ardia-webkit/src/downloads/macos/transfer.rs
harness=crates/ardia-app/tests/macos_harnesses/webkit_native.rs
names="a download that landed leaves no hidden folder
a finished download its folder won't take is kept in the usual downloads folder
and the download says it is there
and it is marked as downloaded
and nothing of it stays in the hidden folder
a finished download no folder takes stays complete, and the download says where
a private window's download no folder takes leaves no hidden copy
a cancelled download still leaves nothing behind"
for kind in ExFAT "MS-DOS FAT32" HFS+ APFS; do
  name=$(echo "$kind" | tr -dc 'A-Za-z0-9'); spot="$RUNNER_TEMP/fs-$name"; mkdir -p "$spot"
  if hdiutil create -size 40m -fs "$kind" -volname FS -ov "$RUNNER_TEMP/fs-$name.dmg" > /dev/null 2>"$out/fs.err" && hdiutil attach "$RUNNER_TEMP/fs-$name.dmg" -nobrowse -mountpoint "$spot" > /dev/null 2>>"$out/fs.err"; then
    note "exclusive move on $kind: $(python3 -I -c '
import ctypes,os,sys
d=sys.argv[1]; os.mkdir(d+"/h"); open(d+"/h/a","w").write("x")
c=ctypes.CDLL(None,use_errno=True)
r=c.renamex_np((d+"/h/a").encode(),(d+"/a").encode(),4)
print("works" if r==0 else "FAILS: "+os.strerror(ctypes.get_errno()))' "$spot")"
    hdiutil detach "$spot" -force > /dev/null 2>&1
  else note "$kind: no such disk, $(head -1 "$out/fs.err")"; fi
done
note "macOS $(sw_vers -productVersion) $(sw_vers -buildVersion)"
build() { cargo test --locked -p ardia-app --test macos_harnesses --no-run > "$out/build.log" 2>&1; }
native() { cargo test --locked -p ardia-app --test macos_harnesses -- webkit_native > "$1" 2>&1; }
units() { cargo test --locked -p ardia-webkit --lib downloads > "$1" 2>&1; }
units "$out/units.log"; code=$?; note "unit tests: exit $code, $(grep '^test result' "$out/units.log")"; [ "$code" = 0 ] || { grep -E "FAILED|panicked|^error" -A6 "$out/units.log" | head -60; bad=1; }
grep -E "^test .*(kept|keeps|lands|stays|copy|spare)" "$out/units.log"
build || { note "BUILD failed"; tail -50 "$out/build.log"; exit 1; }
for round in 1 2 3; do
  native "$out/fix-$round.log"; code=$?; note "with the fix, round $round: exit $code, $(grep -E '^[0-9]+ passed' "$out/fix-$round.log")"
  [ "$code" = 0 ] || { grep -E "^FAIL|panicked" "$out/fix-$round.log"; bad=1; }
  while IFS= read -r name; do grep -qF "ok   $name" "$out/fix-$round.log" || { note "never passed: $name"; bad=1; }; done <<< "$names"
done
swap() {
  FROM=$2 TO=$3 python3 -I - "$1" <<'PY'
import os, sys
path = sys.argv[1]
text = open(path).read()
assert text.count(os.environ["FROM"]) == 1, text.count(os.environ["FROM"])
open(path, "w").write(text.replace(os.environ["FROM"], os.environ["TO"]))
PY
}
hdiutil create -size 20m -fs APFS -volname other -ov "$RUNNER_TEMP/other.dmg" > /dev/null && mkdir -p "$disk" && hdiutil attach "$RUNNER_TEMP/other.dmg" -nobrowse -mountpoint "$disk" > /dev/null || { note "no second disk"; bad=1; }
if swap "$harness" 'let usual = folder.with_file_name("Usual");' 'let usual = PathBuf::from(std::env::var("OTHER_DISK").expect("the other disk")).join("Usual");' && build; then
  OTHER_DISK="$disk" native "$out/other-disk.log"; code=$?
  note "usual folder on another disk ($(stat -f %d "$disk") against $(stat -f %d "${TMPDIR:-/tmp}")): exit $code, $(grep -E '^[0-9]+ passed' "$out/other-disk.log")"
  [ "$code" = 0 ] || { grep -E "^FAIL|panicked" "$out/other-disk.log"; bad=1; }
  find "$disk/Usual" 2>/dev/null
else note "the other-disk version did NOT build"; tail -20 "$out/build.log"; bad=1; fi
git checkout -q -- crates
without() {
  local name=$1 file=$2 must=$3 unit=$4 from=$5 to=$6
  swap "$file" "$from" "$to" || { note "without $name: did not apply"; bad=1; return; }
  units "$out/without-$name-units.log"
  build || { note "without $name: did not build"; tail -20 "$out/build.log"; bad=1; git checkout -q -- crates; return; }
  native "$out/without-$name.log"
  if grep -qF "FAIL $must" "$out/without-$name.log"; then note "without $name: caught by '$must'"; else note "without $name: NOT CAUGHT natively"; bad=1; fi
  grep -E "^FAIL" "$out/without-$name.log"
  local failed; failed=$(grep -E "^test .* FAILED" "$out/without-$name-units.log" | sed -E 's/.*::([a-z_]+) \.\.\. FAILED/\1/' | tr '\n' ' ')
  note "without $name, unit tests that fail: ${failed:-none}"
  [ "$unit" = no ] || [ -n "$failed" ] || bad=1
  git checkout -q -- crates
}
without keeping-the-file $dest "a finished download its folder won't take is kept in the usual downloads folder" yes "        Err(_) => std::fs::remove_dir(staging)," "        Err(_) => std::fs::remove_dir_all(staging),"
without clearing-the-hidden-folder $dest "a download that landed leaves no hidden folder" yes "        Ok(_) => std::fs::remove_dir_all(staging)," "        Ok(_) => std::fs::remove_dir(staging.join(\"none\")),"
without the-cancel $dest "a cancelled download still leaves nothing behind" no "        let _ = std::fs::remove_dir_all(staging);
    }
}

fn file_url" "        let _ = staging;
    }
}

fn file_url"
without the-usual-folder $moves "a finished download its folder won't take is kept in the usual downloads folder" no "        let moved = rescue_staged(&staging, &file, &usual);" "        let _ = (&staging, &usual, rescue_staged as fn(&_, &_, &_) -> _);
        let moved: std::io::Result<PathBuf> = Err(std::io::ErrorKind::Other.into());"
without leaving-it-where-it-is $moves "a finished download no folder takes stays complete, and the download says where" no "        let stays = !private && file.is_file();" "        let stays = false && !private && file.is_file();"
without clearing-up-in-a-private-window $moves "a private window's download no folder takes leaves no hidden copy" no "    if cancelled || (private && placed.is_err()) {" "    let _ = private;
    if cancelled {"
note "done, bad=$bad"
exit "$bad"
