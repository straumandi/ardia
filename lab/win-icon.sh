set -uo pipefail
out=$PWD/target/icons; mkdir -p "$out"; v=0.2.53-nightly.10; T=$(cygpath -u "$RUNNER_TEMP"); u=https://github.com/ardia-browser/ardia/releases/download/v$v
(cd "$T" && curl -fsSL --retry 3 -O "$u/Ardia-$v-windows-x64-setup.exe" && curl -fsSL --retry 3 -O "$u/Ardia-$v-windows-x64-setup.exe.sha256" && sha256sum -c "Ardia-$v-windows-x64-setup.exe.sha256") & get=$!
CARGO_INCREMENTAL=0 cargo build --locked --profile ci-package -p ardia-app-host --target x86_64-pc-windows-msvc > "$out/build.log" 2>&1; b=$?; echo "STEP build $b"; [ $b = 0 ] || { grep -A12 "^error" "$out/build.log" | head -60; exit 1; }
CARGO_INCREMENTAL=0 cargo test --locked -p gpui_windows --lib -- icon > "$out/tests.log" 2>&1; echo "STEP tests $?"; grep -E "^test .*icon|test result|^error" "$out/tests.log" | head -20
wait $get || exit 1
cat > "$T/copies.ps1" <<PS
\$ErrorActionPreference='Stop'
\$r = Start-Process "\$env:RUNNER_TEMP\\Ardia-$v-windows-x64-setup.exe" -ArgumentList '/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/CURRENTUSER','/NOICONS',"/DIR=\$env:RUNNER_TEMP\\ardia" -Wait -PassThru; "installer \$(\$r.ExitCode)"
. scripts/windows/gpui-layout.ps1
foreach (\$s in 'before','after') { New-GpuiTestCopy "\$env:RUNNER_TEMP\\ardia" "\$env:RUNNER_TEMP\\\$s" }
Remove-Item "\$env:RUNNER_TEMP\\after\\ArdiaApp.dll"
Copy-Item 'target\\x86_64-pc-windows-msvc\\ci-package\\ardia_app_host.dll' "\$env:RUNNER_TEMP\\after\\ArdiaApp.dll"
PS
powershell -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w "$T/copies.ps1")"; echo "STEP copies $?"
for side in before after; do powershell -NoProfile -ExecutionPolicy Bypass -File lab/alttab.ps1 -App "$RUNNER_TEMP\\$side" -Side $side -Out "$(cygpath -w "$out")"; echo "STEP $side $?"; done
exit 0
