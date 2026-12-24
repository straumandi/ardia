set -uo pipefail
mkdir -p target/bin; GPUI_CHECKS_OUT=$PWD/target/bundle scripts/gpui-checks.sh bundle > target/bin/build.log 2>&1; b=$?; echo "STEP bundle $b"; [ $b = 0 ] || { grep -A8 "^error" target/bin/build.log | head -40; tail -20 target/bin/build.log; exit 1; }
f=$(find target/bundle -ipath '*Contents/MacOS/ardia' -type f | head -1); ls -la "$f"; lipo -archs "$f"; [ -s "$f" ] || exit 1; xz -T0 -3 -c "$f" > target/bin/Ardia.xz; ls -la target/bin
