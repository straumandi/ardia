set -uo pipefail
. scripts/lib/cargo-path.sh; ardia_cargo_on_path cargo; mkdir -p target/icons
try() { CARGO_INCREMENTAL=0 cargo test --locked -p ardia-ui --lib -- little_ardia extension_dialogs > "target/icons/$1.log" 2>&1; echo "STEP $1 $?"; grep -E "^error|^ +--> crates|FAILED|panicked|test result|adding_an_extension" "target/icons/$1.log" | head -30; }
try with
CARGO_INCREMENTAL=0 cargo clippy --locked -p ardia-ui --all-targets --no-deps -- -D warnings > target/icons/clippy.log 2>&1; echo "STEP clippy $?"; grep -E -A6 "^(error|warning)" target/icons/clippy.log | head -30
python3 - <<'PY'
p='crates/ardia-ui/src/little_ardia/mod.rs'; s=open(p).read(); a="            .when_some(install, |this, install| {"; assert s.count(a)==1
open(p,'w').write(s.replace(a,"            .when_some(install.filter(|_| false), |this, install| {"))
PY
try without; exit 0
