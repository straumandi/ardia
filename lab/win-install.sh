set -uo pipefail
out=$PWD/target/install-win; mkdir -p "$out"; v=0.2.53; T=$(cygpath -u "$RUNNER_TEMP"); u=https://github.com/ardia-browser/ardia/releases/download/v$v
(cd "$T" && curl -fsSL --retry 3 -O "$u/Ardia-$v-windows-x64-setup.exe" && curl -fsSL --retry 3 -O "$u/Ardia-$v-windows-x64-setup.exe.sha256" && sha256sum -c "Ardia-$v-windows-x64-setup.exe.sha256") & get=$!
(python -m pip -q install pyautogui pillow numpy 2>&1 | tail -2) & tools=$!
CARGO_INCREMENTAL=0 cargo build --locked --profile ci-package -p ardia-app-host --target x86_64-pc-windows-msvc > "$out/build.log" 2>&1; b=$?; echo "STEP build $b"; [ $b = 0 ] || { grep -A12 "^error" "$out/build.log" | head -60; exit 1; }
wait $get || exit 1; wait $tools; echo "STEP tools $?"
cat > "$T/copies.ps1" <<PS
\$ErrorActionPreference='Stop'
\$r = Start-Process "\$env:RUNNER_TEMP\\Ardia-$v-windows-x64-setup.exe" -ArgumentList '/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/CURRENTUSER','/NOICONS',"/DIR=\$env:RUNNER_TEMP\\ardia" -Wait -PassThru; "installer \$(\$r.ExitCode)"
. scripts/windows/gpui-layout.ps1
New-GpuiTestCopy "\$env:RUNNER_TEMP\\ardia" "\$env:RUNNER_TEMP\\after"
Remove-Item "\$env:RUNNER_TEMP\\after\\ArdiaApp.dll"
Copy-Item 'target\\x86_64-pc-windows-msvc\\ci-package\\ardia_app_host.dll' "\$env:RUNNER_TEMP\\after\\ArdiaApp.dll"
PS
powershell -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w "$T/copies.ps1")"; echo "STEP copies $?"
for turn in 1 2; do timeout 420 python lab/install-real.py "$RUNNER_TEMP\\after" "$(cygpath -w "$out/$turn")"; code=$?; echo "STEP turn $turn exit $code"; taskkill //F //IM Ardia.exe //T >/dev/null 2>&1; sleep 3; [ $code = 1 ] || break; done
exit 0
