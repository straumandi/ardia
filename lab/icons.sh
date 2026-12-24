set -uo pipefail
. scripts/lib/cargo-path.sh; ardia_cargo_on_path cargo
mkdir -p target/icons
run() { local n=$1; shift; "$@" > "target/icons/$n.log" 2>&1; echo "STEP $n $?"; grep -E "^error|^ +--> crates|FAILED|panicked|test result|(icons|symbols|bookmarks_bar)[a-z_:]*::.* (ok|FAILED)" "target/icons/$n.log" | head -60; }
run app cargo test --locked -p ardia-app --lib -- extensions:: symbols::
run ui cargo test --locked -p ardia-ui --lib -- bookmarks symbol favicon
run favicon-links node --test --test-name-pattern "WebKit|icon" scripts/gpui-invariants.test.mjs
