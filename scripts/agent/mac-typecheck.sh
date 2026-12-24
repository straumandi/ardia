#!/bin/bash
set -uo pipefail
stub="$RUNNER_TEMP/stub"
mkdir -p "$stub/bin" "$stub/rt" "$stub/sdk"
printf '!<arch>\n' > "$stub/rt/libclang_rt.osx.a"
cat > "$stub/bin/clang" <<STUB
#!/bin/bash
case " \$* " in *" -print-runtime-dir "*) echo "$stub/rt"; exit 0 ;; *" --version "*) echo "Apple clang version 21.0.0"; exit 0 ;; esac
while [ \$# -gt 0 ]; do [ "\$1" = -o ] && : > "\$2"; shift; done
STUB
cat > "$stub/bin/stub-ar" <<'STUB'
#!/bin/bash
for a in "$@"; do case $a in *.a) printf '!<arch>\n' > "$a" ;; esac; done
STUB
cat > "$stub/bin/xcrun" <<STUB
#!/bin/bash
case " \$* " in *" --show-sdk-path "*) echo "$stub/sdk" ;; *" --show-sdk-version "*) echo 27.0 ;; *" --find "*|*" -f "*) echo "$stub/bin/clang" ;; *" -o "*) while [ \$# -gt 0 ]; do [ "\$1" = -o ] && : > "\$2"; shift; done ;; *) exit 1 ;; esac
STUB
chmod +x "$stub"/bin/*
export PATH="$stub/bin:$PATH" SDKROOT="$stub/sdk" MACOSX_DEPLOYMENT_TARGET=14.0
export CC_aarch64_apple_darwin="$stub/bin/clang" CXX_aarch64_apple_darwin="$stub/bin/clang" AR_aarch64_apple_darwin="$stub/bin/stub-ar"
rustup target add aarch64-apple-darwin > /dev/null 2>&1
check() {
  local name=$1; shift
  if cargo check --locked --target aarch64-apple-darwin "$@" > "$RUNNER_TEMP/$name.log" 2>&1; then echo "RESULT $name ok"; else echo "RESULT $name FAILED"; fi
  grep -E "^(error|warning: unused|warning: unreach)" -A14 "$RUNNER_TEMP/$name.log" | head -150
}
for _ in 1 2 3 4; do
  check harness -p ardia-app --test macos_harnesses > "$RUNNER_TEMP/shown.txt"
  missing=$(sed -nE "s/^error: couldn't read \`([^\`]+)\`.*/\1/p" "$RUNNER_TEMP/harness.log" | head -1)
  [ -n "$missing" ] || break
  mkdir -p "$(dirname "$missing")"
  : > "$missing"
done
cat "$RUNNER_TEMP/shown.txt"
if [ "${1:-}" = lint ]; then
  if cargo clippy --locked --target aarch64-apple-darwin -p ardia-webkit --all-targets -- -D warnings > "$RUNNER_TEMP/mac-clippy.log" 2>&1; then echo "RESULT mac clippy ardia-webkit ok"; else echo "RESULT mac clippy ardia-webkit FAILED"; grep -E "^error" -A14 "$RUNNER_TEMP/mac-clippy.log" | head -80; fi
  if cargo clippy --locked --target aarch64-apple-darwin -p ardia-app --test macos_harnesses -- -D warnings > "$RUNNER_TEMP/mac-clippy2.log" 2>&1; then echo "RESULT mac clippy harness ok"; else echo "RESULT mac clippy harness FAILED"; grep -E "^error" -A14 "$RUNNER_TEMP/mac-clippy2.log" | head -80; fi
fi
grep -q "RESULT harness ok" "$RUNNER_TEMP/shown.txt"
