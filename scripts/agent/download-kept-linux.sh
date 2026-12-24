#!/bin/bash
set -uo pipefail
bad=0
note() { echo "RESULT $*"; }
( scripts/lint-patterns.sh --test > "$RUNNER_TEMP/lint.log" 2>&1; echo $? > "$RUNNER_TEMP/lint.code" ) &
( node scripts/lint-render-reach.mjs > "$RUNNER_TEMP/reach.log" 2>&1; echo $? > "$RUNNER_TEMP/reach.code" ) &
( node --test scripts/gpui-invariants.test.mjs > "$RUNNER_TEMP/i.log" 2>&1; echo $? > "$RUNNER_TEMP/i.code" ) &
( node apps/browser/src/conventions.test.mjs > "$RUNNER_TEMP/c.log" 2>&1; echo $? > "$RUNNER_TEMP/c.code" ) &
if cargo fmt -p ardia-webkit -p ardia-app -- --check; then note "format ok"; else note "FORMAT differs"; bad=1; fi
wait
for name in lint reach i c; do
  if [ "$(cat "$RUNNER_TEMP/$name.code")" = 0 ]; then note "$name ok $(grep -E '^ℹ (pass|fail)' "$RUNNER_TEMP/$name.log" | tr '\n' ' ')"; else note "$name FAILED"; grep -vE "^(✔|ℹ|# Subtest)" "$RUNNER_TEMP/$name.log" | grep -E -A6 '^error' | head -30; tail -4 "$RUNNER_TEMP/$name.log"; bad=1; fi
done
if cargo clippy --locked -p ardia-webkit --all-targets -- -D warnings > "$RUNNER_TEMP/clippy.log" 2>&1; then note "clippy ok"; else note "CLIPPY failed"; grep -E "^error" -A14 "$RUNNER_TEMP/clippy.log" | head -80; bad=1; fi
if cargo test --locked -p ardia-webkit --lib > "$RUNNER_TEMP/t.log" 2>&1; then note "tests $(grep '^test result' "$RUNNER_TEMP/t.log")"; else note "TESTS failed"; tail -50 "$RUNNER_TEMP/t.log"; bad=1; fi
scripts/agent/mac-typecheck.sh || bad=1
note "done, bad=$bad"
exit "$bad"
